"""Move and delete clips from the library page.

Locations: the library drive ("library"), the archive drive ("archive") and a camera card you
chose to keep a clip on ("card:<volume name>"). Both actions follow the safety rule in AGENTS.md:
- Move copies the clip (and its .WAV) to the new location, re-reads the copy from disk
  (F_NOCACHE) and matches its fingerprint, re-checks it once more right before touching the
  old copy, and only then sends the old copy to the Trash. Never unlink.
- Delete removes the clip from everywhere it is: its filed copy, a copy waiting in the Mac
  inbox, and any copy on a plugged-in card. Everything goes to the macOS Trash (recoverable),
  with its .WAV/.LRF and sidecar, and the index keeps a tombstone so it never re-imports.
If the drive holding a clip is not plugged in, nothing is done and the reason is returned.

Both are started by a person clicking in the page and confirming. Agents never trigger them.
"""

from __future__ import annotations

import shutil
from collections.abc import Callable
from datetime import datetime
from pathlib import Path

from . import notes, previews
from .config import COMPANION_EXTS, KEEP_COMPANION_EXTS, Config, is_take_path
from .execute import apple_double, companions, copy_verified, mac_trash
from .hashing import fingerprint
from .index import Index
from .library import (
    SIDECAR_SCHEMA,
    read_sidecar,
    shoot_folder,
    volume_uuid,
    write_sidecar,
)

Trash = Callable[[Path], None]
TAKE = (
    "recorder"  # a take its recording app keeps (recorded.py): copied from, never moved or deleted
)
KEPT_FOLDER = "DCIM/KEPT"  # where a clip moved onto a card lands if its old card folder is unknown


class NotPossible(Exception):
    """Nothing was done; the message says why, in words for the page."""


def locate(cfg: Config, index: Index, ids: list[str], rows: dict[str, dict]) -> list[dict]:
    """The clips asked for, each with its path and location. rows: the page's catalog."""
    cfg.refresh_volumes()
    filed = {r["id"]: r for r in index.clips()}
    out = []
    for cid in dict.fromkeys(ids):
        if cid in filed:
            r = filed[cid]
            loc = r["location"] or "library"
            out.append(
                {
                    "id": cid,
                    "location": loc,
                    "path": cfg.root_for(loc) / r["rel_path"],
                    "rel_path": r["rel_path"],
                    "size": r["size"] or 0,
                    "row": dict(r),
                }
            )
        elif (
            cid in rows
            and rows[cid].get("where") in ("mac", "card")
            and not is_take_path(Path(rows[cid]["path"]))
        ):
            r = rows[cid]  # left in place by an old review plan, never filed
            out.append(
                {
                    "id": cid,
                    "location": "loose",
                    "path": Path(r["path"]),
                    "size": r.get("size") or 0,
                }
            )
        elif cid in rows and is_take_path(Path(rows[cid]["path"])):
            r = rows[cid]
            row = {k: r.get(k) for k in ("id", "size", "duration", "captured_at", "device")}
            row.update(original_name=r["name"], source_path=r["path"], imported_at=None)
            out.append(
                {
                    "id": cid,
                    "location": TAKE,
                    "path": Path(r["path"]),
                    "size": r.get("size") or 0,
                    "row": row,
                }
            )
        else:
            raise NotPossible(f"No clip with id {cid} in the library.")
    return out


def trash_with_files(path: Path, trash: Trash, sidecar: bool) -> None:
    if is_take_path(path):  # the last word, whatever led here
        raise NotPossible(f"{path.name} belongs to the app that recorded it, so it stays.")
    files = [path, *companions(path, COMPANION_EXTS)]
    if sidecar:
        files.append(path.with_suffix(".json"))
    for f in files:
        for p in (f, apple_double(f)):
            if p.exists():
                trash(p)


# --- delete -----------------------------------------------------------------------------------


def other_copies(index: Index, c: dict) -> list[Path]:
    """Copies of a clip besides its filed one, wherever it was fingerprinted (a plugged-in card,
    the Mac). Only files that still hash the same count. Never a take: its app keeps that."""
    out: list[Path] = []
    for p in index.paths_for(c["id"]):
        if p == c["path"] or is_take_path(p) or not p.is_file():
            continue
        try:
            st = p.stat()
            same = index.cached_hash(p, st.st_size, st.st_mtime) or fingerprint(p)
        except OSError:
            continue
        if same == c["id"]:
            out.append(p)
    return out


def delete(
    cfg: Config, index: Index, ids: list[str], rows: dict[str, dict], trash: Trash = mac_trash
) -> list[dict]:
    """Remove clips from everywhere they are, to the Trash, and tombstone them. All or nothing
    up front: if a clip's drive is unplugged or its file is missing, nothing is touched."""
    clips = locate(cfg, index, ids, rows)
    if takes := [c for c in clips if c["location"] == TAKE]:
        raise NotPossible(
            f"{takes[0]['path'].name} belongs to the app that recorded it. Delete it there. "
            "Nothing was deleted."
        )
    for c in clips:
        if c["location"] != "loose":
            vol = cfg.volume_for(c["location"])
            if not vol.is_dir():
                raise NotPossible(f"{vol.name} is not plugged in. Plug it in, then delete again.")
        if not c["path"].is_file():
            raise NotPossible(f"{c['path'].name} isn't where the index says. Nothing was deleted.")
    inbox = cfg.state_dir / "inbox"
    done = []
    for c in clips:
        path = c["path"]
        removed = [str(path)]
        trash_with_files(path, trash, sidecar=c["location"] in ("library", "archive"))
        for other in other_copies(index, c):
            trash_with_files(other, trash, sidecar=False)
            index.forget_path(other)
            removed.append(str(other))
        waiting = inbox / c["id"]
        if waiting.is_dir():
            trash(waiting)
            removed.append(str(waiting))
        index.tombstone(c["id"], "deleted", str(path))
        index.remove_clip(c["id"])
        index.forget_path(path)
        previews.remove_preview(cfg, c["id"])  # ours, and can be made again: no Trash
        done.append({"id": c["id"], "name": path.name, "size": c["size"], "removed": removed})
    return done


# --- move -------------------------------------------------------------------------------------


def dest_rel(cfg: Config, c: dict, to: str) -> str:
    """Where the clip goes inside the new location."""
    row, name = c["row"], c["path"].name
    if to.startswith("card:"):
        card_root = cfg.root_for(to)
        src = Path(row.get("source_path") or "")
        if card_root in src.parents:
            return str(src.relative_to(card_root))
        return f"{KEPT_FOLDER}/{name}"
    if c["location"] in ("library", "archive"):
        return c["rel_path"]
    return f"{shoot_folder(row.get('captured_at') or '', row.get('device') or 'unknown')}/{name}"


def sidecar_for(cfg: Config, c: dict, dest: Path, to: str) -> dict:
    side = None if c["location"] == TAKE else read_sidecar(c["path"])
    if side is None:  # a take, or coming off a card: build it from the index row and the Mac notes
        row = c["row"]
        side = {
            "footage_schema": SIDECAR_SCHEMA,
            "id": c["id"],
            "hash_algo": "xxh3_128",
            "original_name": row.get("original_name") or dest.name,
            "original_source": row.get("source_path"),
            "size": row.get("size"),
            "duration_s": row.get("duration"),
            "captured_at": row.get("captured_at"),
            "device": row.get("device"),
            "imported_at": datetime.now().isoformat(timespec="seconds"),
        }
        side.update(notes.for_sidecar(cfg, c["id"]))
    side["status"] = "archive" if to == "archive" else "inbox"
    side["library_name"] = dest.name
    return side


def archive(cfg: Config, index: Index, ids: list[str], rows: dict[str, dict], **kw) -> list[dict]:
    return move(cfg, index, ids, rows, "archive", **kw)


def move(
    cfg: Config,
    index: Index,
    ids: list[str],
    rows: dict[str, dict],
    to: str,
    trash: Trash = mac_trash,
    log: Callable[[str], None] = lambda _m: None,
) -> list[dict]:
    """Move clips to "library", "archive" or "card:<name>", each copy proven before the old one
    goes to the Trash. Clips already there are left as they are. A take its recording app keeps is
    copied to a drive the same way, and the take itself stays."""
    if to not in ("library", "archive") and not (to.startswith("card:") and len(to) > 5):
        raise NotPossible("Clips move to the library drive, the archive drive or a camera card.")
    clips = [c for c in locate(cfg, index, ids, rows) if c["location"] != to]
    if any(c["location"] == "loose" for c in clips):
        raise NotPossible(
            "Some picked clips aren't filed yet (still on the Mac or a card from an old scan). "
            "Run footage scan to file them first."
        )
    if not clips:
        return []
    if to.startswith("card:") and any(c["location"] == TAKE for c in clips):
        raise NotPossible("A take is filed on the library or archive drive, not on a card.")
    target = cfg.volume_for(to)
    for vol in {target, *(cfg.volume_for(c["location"]) for c in clips if c["location"] != TAKE)}:
        if not vol.is_dir():
            raise NotPossible(f"{vol.name} is not plugged in. Plug it in, then try again.")
    need = sum(c["size"] for c in clips)
    free = shutil.disk_usage(target).free
    if need * 1.02 + 2e8 > free:
        raise NotPossible(
            f"{target.name} needs {need / 1e9:.1f} GB but has {free / 1e9:.1f} GB free."
        )
    vol_id = volume_uuid(target)
    done = []
    for c in clips:
        src = c["path"]
        rel = dest_rel(cfg, c, to)
        dest = cfg.root_for(to) / rel
        try:
            if not src.is_file():
                raise ValueError("its file is missing")
            if dest.exists() and fingerprint(dest, nocache=True) != c["id"]:
                raise ValueError(f"a different file already sits at {dest}")
            if not dest.exists():
                copy_verified(src, dest, c["id"], lambda _n: None)
            extras = []
            for comp in companions(src, KEEP_COMPANION_EXTS):
                tgt = dest.with_suffix(comp.suffix)
                want = fingerprint(comp)
                if not (tgt.exists() and fingerprint(tgt, nocache=True) == want):
                    copy_verified(comp, tgt, want, lambda _n: None)
                extras.append((tgt, want))
            side = None
            if not to.startswith("card:"):
                side = sidecar_for(cfg, c, dest, to)
                write_sidecar(dest, side)
            # the rule: re-read the new copies right before the old copy goes
            if fingerprint(dest, nocache=True) != c["id"] or any(
                fingerprint(t, nocache=True) != h for t, h in extras
            ):
                raise ValueError("the new copy did not check out")
            row = c["row"]
            index.upsert_clip(
                {
                    "id": c["id"],
                    "size": row["size"],
                    "duration_s": row["duration"],
                    "captured_at": row["captured_at"],
                    "device": row["device"],
                    "original_name": row["original_name"],
                    "original_source": row["source_path"],
                    "imported_at": row["imported_at"] or (side or {}).get("imported_at"),
                    "status": (side or {}).get("status", "card"),
                },
                rel,
                vol_id,
                to,
            )
            st = dest.stat()
            index.cache_hash(dest, st.st_size, st.st_mtime, c["id"])
            if c["location"] == TAKE:
                index.untombstone(c["id"])  # filed on purpose, whatever was deleted before
            else:
                trash_with_files(src, trash, sidecar=c["location"] in ("library", "archive"))
                index.forget_path(src)
            done.append({"id": c["id"], "name": src.name, "size": c["size"], "ok": True})
            log(f"moved {src.name} to {dest}")
        except (OSError, ValueError) as e:
            done.append(
                {"id": c["id"], "name": src.name, "size": c["size"], "ok": False, "error": str(e)}
            )
            log(f"kept {src.name} where it was: {e}")
    return done
