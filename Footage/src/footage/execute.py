"""Carry out an approved plan.

The one rule: a source file is removed only after a copy of it has been re-read from the
library and matched its fingerprint. Mac files go to the Trash. Camera files are deleted
only when "clear card" is on and nothing from that card failed.
"""

from __future__ import annotations

import errno
import os
import shutil
import subprocess
from collections.abc import Callable
from datetime import datetime
from pathlib import Path

import xxhash

from . import notes
from .config import COMPANION_EXTS, KEEP_COMPANION_EXTS, Config, is_take_path
from .hashing import CHUNK, fingerprint
from .index import Index
from .library import make_sidecar, volume_uuid, write_sidecar
from .plan import clears_source

TAKE_STAYS = "it belongs to the app that recorded it"


class Aborted(Exception):
    pass


TRASH = "/usr/bin/trash"  # comes with macOS 15 and later
FINDER_TRASH = """on run argv
tell application "Finder" to delete (POSIX file (item 1 of argv) as alias)
end run"""


def mac_trash(path: Path) -> None:
    """Move a file to the Trash. On macOS 14 Finder does it, and macOS asks once to allow that."""
    cmd = [TRASH] if os.path.exists(TRASH) else ["/usr/bin/osascript", "-e", FINDER_TRASH]
    subprocess.run([*cmd, str(path)], check=True, capture_output=True, timeout=60)


def hard_delete(path: Path) -> None:
    path.unlink()


def companions(path: Path, kinds: set[str] = COMPANION_EXTS) -> list[Path]:
    """Same-name files beside a clip (DJI: .WAV mic audio, .LRF preview)."""
    out = []
    for p in sorted(path.parent.glob(path.stem + ".*")):
        if p != path and p.suffix.lower() in kinds and not p.name.startswith("._"):
            out.append(p)
    return out


def apple_double(path: Path) -> Path:
    return path.with_name("._" + path.name)


def copy_verified(
    src: Path, dest: Path, expected: str | None, on_bytes: Callable[[int], None]
) -> str:
    """Copy src to dest, hashing as it reads, then re-read dest from disk and compare.

    expected=None (companion files): the hash taken while reading the source is the reference.
    Returns the fingerprint.
    """
    dest.parent.mkdir(parents=True, exist_ok=True)
    part = dest.with_name(dest.name + ".part")
    h = xxhash.xxh3_128()
    try:
        with open(src, "rb") as fi, open(part, "wb") as fo:
            while chunk := fi.read(CHUNK):
                h.update(chunk)
                fo.write(chunk)
                on_bytes(len(chunk))
            fo.flush()
            os.fsync(fo.fileno())
        if expected is None:
            expected = h.hexdigest()
        elif h.hexdigest() != expected:
            raise ValueError("source changed since the scan")
        if fingerprint(part, nocache=True) != expected:
            raise ValueError(f"copy at {dest.parent} does not match the original")
        shutil.copystat(src, part)
        part.replace(dest)
        return expected
    finally:
        if part.exists():
            part.unlink()


def precheck(plan: dict, cfg: Config) -> None:
    if not cfg.library_volume.is_dir():
        raise Aborted(f"{cfg.library_volume} is not plugged in")
    for action, vol in (("import", cfg.library_volume), ("archive", cfg.archive_volume)):
        need = sum(i["size"] for i in plan["items"] if i["action"] == action)
        if not need:
            continue
        if not vol.is_dir():
            raise Aborted(f"{vol} is not plugged in")
        free = shutil.disk_usage(vol).free
        if need * 1.02 + 1e9 > free:
            raise Aborted(f"{vol.name} needs {need / 1e9:.1f} GB but has {free / 1e9:.1f} GB free")


def run(
    plan: dict,
    cfg: Config,
    index: Index,
    progress: Callable[[dict], None] = lambda _: None,
    trash: Callable[[Path], None] = mac_trash,
    delete: Callable[[Path], None] = hard_delete,
) -> dict:
    results: dict[str, dict] = plan.setdefault("results", {})
    items = plan["items"]
    settings = plan["settings"]
    total = sum(i["size"] for i in items if i["action"] in ("import", "archive"))
    moved = 0

    def report(item: dict, status: str, detail: str = "") -> None:
        results[item["path"]] = {"status": status, "detail": detail}
        progress(
            {
                "path": item["path"],
                "status": status,
                "detail": detail,
                "bytes_done": moved,
                "bytes_total": total,
            }
        )

    def tick(n: int) -> None:
        nonlocal moved
        moved += n
        progress({"bytes_done": moved, "bytes_total": total})

    plan["status"] = "running"
    try:
        precheck(plan, cfg)
    except Aborted as e:
        plan["status"] = "failed"
        plan["error"] = str(e)
        progress({"error": str(e)})
        return plan

    vol_ids = {"library": volume_uuid(cfg.library_volume)}
    if cfg.archive_volume.is_dir():
        vol_ids["archive"] = volume_uuid(cfg.archive_volume)
    verified: set[str] = set()  # fingerprints now safely in the library or the archive

    def record(item: dict, dest: Path, extras: list[Path], where: str = "library") -> None:
        root = cfg.archive_root if where == "archive" else cfg.library_root
        side = make_sidecar(item)
        side.update(notes.for_sidecar(cfg, item["id"]))
        side["library_name"] = dest.name
        side["companions"] = [p.name for p in extras]
        side["status"] = "archive" if where == "archive" else "inbox"
        write_sidecar(dest, side)
        index.upsert_clip(side, str(dest.relative_to(root)), vol_ids.get(where), where)
        verified.add(item["id"])

    # 1. File loose library-drive clips into the library: a rename on the same drive, no copy.
    for item in items:
        if item["action"] != "file":
            continue
        src, dest = Path(item["path"]), cfg.library_root / item["dest"]
        if is_take_path(src):
            report(item, "kept", TAKE_STAYS)
            continue
        try:
            if src.stat().st_size != item["size"]:
                raise ValueError("file changed since the scan")
            dest.parent.mkdir(parents=True, exist_ok=True)
            if dest.exists():
                raise ValueError(f"{dest} already exists")
            src.rename(dest)
            extras = []
            for comp in companions(src, KEEP_COMPANION_EXTS):
                target = dest.with_suffix(comp.suffix)
                comp.rename(target)
                extras.append(target)
            index.forget_path(src)
            record(item, dest, extras)
            report(item, "filed", item["dest"])
        except (OSError, ValueError) as e:
            report(item, "failed", str(e))

    # 2. Copy clips into the library or the archive, each one checked.
    for item in items:
        if item["action"] not in ("import", "archive"):
            continue
        where = "archive" if item["action"] == "archive" else "library"
        dest = cfg.root_for(item["action"]) / item["dest"]
        try:
            src = Path(item["path"])
            for attempt in range(2):  # a card reader can drop one read; never more than one retry
                start = moved
                try:
                    copy_verified(src, dest, item["id"], tick)
                    break
                except OSError as e:
                    moved = start
                    if e.errno != errno.EIO or attempt == 1:
                        raise
            extras = []
            try:
                for comp in companions(src, KEEP_COMPANION_EXTS):
                    target = dest.with_suffix(comp.suffix)
                    copy_verified(comp, target, None, lambda _n: None)
                    extras.append(target)
            finally:
                # The clip itself is safe either way; a failed companion keeps the source.
                record(item, dest, extras, where)
            report(item, "verified" if where == "library" else "archived", item["dest"])
        except (OSError, ValueError) as e:
            report(item, "failed", str(e))

    # 3. Never offer again.
    for item in items:
        if item["action"] == "never":
            index.tombstone(item["id"], "never", item["path"])
            report(item, "never")

    # 4. Duplicates: re-read the library copy before believing it.
    lib_ok: dict[str, bool] = {}
    for item in items:
        if item["category"] != "duplicate" or item["action"] != "trash":
            continue
        fid = item["id"]
        if fid not in verified and fid not in lib_ok:
            dup = Path(item["duplicate_of"] or "")
            kept = dup.is_relative_to(cfg.library_root) or dup.is_relative_to(cfg.archive_root)
            in_lib = kept and dup.exists()
            lib_ok[fid] = bool(in_lib and fingerprint(dup, nocache=True) == fid)
            if lib_ok[fid]:
                verified.add(fid)

    # 5. Clear sources, only for fingerprints that are verified in the library.
    failed_cards = {
        i["source"]
        for i in items
        if i["kind"] == "camera" and results.get(i["path"], {}).get("status") == "failed"
    }
    for item in items:
        path, kind, action = Path(item["path"]), item["kind"], item["action"]
        copied = action in ("import", "archive")
        if copied and results.get(item["path"], {}).get("status") not in ("verified", "archived"):
            continue
        if not clears_source(item, settings):
            continue
        if is_take_path(path):  # copied or not, the take stays
            if not copied:
                report(item, "kept", TAKE_STAYS)
            continue
        if action == "trash" and item["category"] == "duplicate" and item["id"] not in verified:
            report(item, "kept", "library copy could not be verified")
            continue
        try:
            if kind == "camera":
                card = item["source"]
                if card in failed_cards:
                    report(item, "kept", "something on this card failed, so the card was left")
                    continue
                comps = companions(path)
                for comp in comps:
                    delete(comp)
                delete(path)
                for ghost in [apple_double(path), *map(apple_double, comps)]:
                    if ghost.exists():
                        delete(ghost)
                report(
                    item,
                    "deleted"
                    if action == "trash"
                    else f"{results[item['path']]['status']}+cleared",
                )
            else:
                trash(path)
                for comp in companions(path):
                    trash(comp)
                index.forget_path(path)
                report(
                    item,
                    "trashed"
                    if action == "trash"
                    else f"{results[item['path']]['status']}+trashed",
                )
        except (OSError, subprocess.SubprocessError) as e:
            report(item, "clear-failed", str(e))

    plan["status"] = "done"
    plan["finished_at"] = datetime.now().isoformat(timespec="seconds")
    progress({"done": True})
    return plan
