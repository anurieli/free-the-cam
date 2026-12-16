"""Photos off the camera cards, with the same rule as clips: a card photo is removed only after
its copy on the library drive was re-read and matched its fingerprint.

pull   card  -> ~/.footage/photo_inbox/<id>/   copied and checked. The card is never touched.
push   inbox -> <shoot folder>/Photos/  copied, re-read and checked, then the inbox copy goes.
clear  card photos whose library copy re-reads to the same fingerprint right now, if clear_cards
       is on in config.toml.

A thumbnail and a large view (JPEG, made with sips so HEIC and RAW work too) live on the Mac, so
the Photos tab works with the drive unplugged. The original opens when its drive is plugged in.
"""

from __future__ import annotations

import errno
import os
import re
import shutil
import subprocess
import uuid
from collections.abc import Callable, Iterator
from datetime import datetime
from pathlib import Path

from .config import SKIP_DIR_SUFFIXES, SKIP_DIRS, Config, is_take_path
from .execute import copy_verified, mac_trash
from .hashing import fingerprint
from .index import Index
from .library import shoot_folder, volume_uuid
from .probe import slug

PHOTO_EXTS = {".jpg", ".jpeg", ".heic", ".heif", ".dng", ".png", ".arw", ".cr3", ".nef", ".raf"}
PHOTO_DIR = "Photos"  # inside each shoot folder, so clips and photos of a day sit together
STAMP = re.compile(r"(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})")
Log = Callable[[str], None]


def inbox_dir(cfg: Config) -> Path:
    return cfg.state_dir / "photo_inbox"


def thumb_path(cfg: Config, pid: str) -> Path:
    return cfg.state_dir / "photo_thumbs" / f"{pid}.jpg"


def view_path(cfg: Config, pid: str) -> Path:
    return cfg.state_dir / "photo_views" / f"{pid}.jpg"


def walk_photos(root: Path) -> Iterator[Path]:
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = [
            d
            for d in dirnames
            if d not in SKIP_DIRS and not d.startswith(".") and not d.endswith(SKIP_DIR_SUFFIXES)
        ]
        for name in filenames:
            if not name.startswith("._") and Path(name).suffix.lower() in PHOTO_EXTS:
                yield Path(dirpath, name)


def taken_at(path: Path) -> str:
    """When it was shot: the camera's file name (DJI_20261203163500_...), else EXIF via sips,
    else the file's time."""
    if m := STAMP.search(path.name):
        try:
            return datetime(*map(int, m.groups())).isoformat()
        except ValueError:
            pass
    try:
        out = subprocess.run(
            ["sips", "-g", "creation", str(path)], capture_output=True, text=True, timeout=15
        ).stdout
        if m := re.search(r"creation: (\d{4}):(\d{2}):(\d{2}) (\d{2}):(\d{2}):(\d{2})", out):
            return datetime(*map(int, m.groups())).isoformat()
    except (OSError, subprocess.SubprocessError, ValueError):
        pass
    return datetime.fromtimestamp(path.stat().st_mtime).isoformat(timespec="seconds")


def make_previews(cfg: Config, pid: str, src: Path) -> None:
    for out, size in ((thumb_path(cfg, pid), 480), (view_path(cfg, pid), 2400)):
        if out.is_file():
            continue
        out.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run(
            ["sips", "-s", "format", "jpeg", "-Z", str(size), str(src), "--out", str(out)],
            capture_output=True,
            timeout=60,
            check=False,
        )


def _cards(cfg: Config):
    from .scan import find_sources

    return [s for s in find_sources(cfg) if s.kind == "camera"]


def _copy(src: Path, dest: Path, expected: str | None) -> str:
    for attempt in range(2):  # a card reader can drop one read; never more than one retry
        try:
            return copy_verified(src, dest, expected, lambda _n: None)
        except OSError as e:
            if e.errno != errno.EIO or attempt == 1:
                raise
    raise AssertionError("unreachable")


def pull(cfg: Config, index: Index, log: Log = print) -> list[dict]:
    """Copy new photos off every mounted card into the photo inbox on the Mac."""
    have = {r["id"] for r in index.photos()} | index.tombstoned()
    pulled = []
    for card in _cards(cfg):
        for path in walk_photos(card.root):
            try:
                st = path.stat()
                cached = index.cached_hash(path, st.st_size, st.st_mtime)
                if cached and cached in have:
                    continue
                tmp = inbox_dir(cfg) / f".incoming-{uuid.uuid4().hex[:8]}"
                try:
                    pid = _copy(path, tmp / path.name, None)
                    index.cache_hash(path, st.st_size, st.st_mtime, pid)
                    if pid in have:
                        continue
                    final = inbox_dir(cfg) / pid
                    if final.exists():
                        shutil.rmtree(final)
                    tmp.rename(final)
                finally:
                    shutil.rmtree(tmp, ignore_errors=True)
                row = {
                    "id": pid,
                    "rel_path": str(final / path.name),
                    "size": st.st_size,
                    "captured_at": taken_at(path),
                    "device": slug(card.label),
                    "original_name": path.name,
                    "source_path": str(path),
                    "location": "inbox",
                }
                index.upsert_photo(row)
                make_previews(cfg, pid, final / path.name)
                have.add(pid)
                pulled.append(row)
                log(f"pulled photo {path.name} from {card.label}")
            except (OSError, ValueError) as e:
                log(f"could not pull photo {path.name}: {e}")
    return pulled


def push(cfg: Config, index: Index, log: Log = print) -> list[dict]:
    """File inbox photos on the library drive, then drop the inbox copy."""
    waiting = [dict(r) for r in index.photos() if r["location"] == "inbox"]
    if not waiting or not cfg.library_volume.is_dir():
        return []
    need = sum(r["size"] or 0 for r in waiting)
    if need * 1.02 + 1e9 > shutil.disk_usage(cfg.library_volume).free:
        raise RuntimeError(f"{cfg.library_volume.name} has no room for {need / 1e9:.1f} GB")
    vol = volume_uuid(cfg.library_volume)
    pushed = []
    for r in waiting:
        src = Path(r["rel_path"])
        if not src.is_file():
            log(f"photo {r['original_name']} is missing from the Mac inbox")
            continue
        folder = f"{shoot_folder(r['captured_at'], r['device'])}/{PHOTO_DIR}"
        rel = f"{folder}/{r['original_name']}"
        if (cfg.library_root / rel).exists():
            stem, suf = Path(rel).stem, Path(rel).suffix
            rel = f"{folder}/{stem}_{r['id'][:8]}{suf}"
        try:
            copy_verified(src, cfg.library_root / rel, r["id"], lambda _n: None)
            index.upsert_photo({**r, "rel_path": rel, "location": "library", "volume_uuid": vol})
            shutil.rmtree(src.parent)  # the library copy was re-read and matched
            pushed.append(r)
            log(f"filed photo {r['original_name']} as {rel}")
        except (OSError, ValueError) as e:
            log(f"could not file photo {r['original_name']}: {e}")
    return pushed


def clear_cards(cfg: Config, index: Index, log: Log = print, delete=Path.unlink) -> list[dict]:
    """Delete card photos whose library copy exists and re-reads to the same fingerprint now.
    Does nothing unless clear_cards is on in config.toml."""
    if not cfg.clear_cards or not cfg.library_volume.is_dir():
        return []
    filed = {r["id"]: r for r in index.photos() if r["location"] == "library"}
    cleared = []
    for card in _cards(cfg):
        for path in walk_photos(card.root):
            try:
                st = path.stat()
                pid = index.cached_hash(path, st.st_size, st.st_mtime) or fingerprint(path)
                row = filed.get(pid)
                if row is None:
                    continue
                safe = cfg.library_root / row["rel_path"]
                if not safe.is_file() or fingerprint(safe, nocache=True) != pid:
                    log(f"kept photo {path.name} on the card: its library copy did not check out")
                    continue
                delete(path)
                ghost = path.with_name("._" + path.name)
                if ghost.exists():
                    delete(ghost)
                index.forget_path(path)
                cleared.append({"name": path.name, "size": st.st_size, "id": pid})
                log(f"cleared photo {path.name} from {card.label}")
            except OSError as e:
                log(f"could not clear photo {path.name}: {e}")
    return cleared


def original(cfg: Config, row) -> Path:
    if row["location"] == "inbox":
        return Path(row["rel_path"])
    return cfg.library_root / row["rel_path"]


def catalog(cfg: Config, index: Index) -> list[dict]:
    """Every photo, newest first, for the Photos tab."""
    out = []
    for r in index.photos():
        out.append(
            {
                "id": r["id"],
                "name": r["original_name"],
                "captured_at": r["captured_at"],
                "device": r["device"],
                "size": r["size"],
                "where": "library" if r["location"] == "library" else "mac",
                "available": original(cfg, r).is_file(),
                "rel_path": r["rel_path"] if r["location"] == "library" else None,
            }
        )
    return out


def card_photo_counts(cfg: Config, index: Index, root: Path) -> dict:
    """How many photos on a card are safe on the drive, waiting on the Mac, or new."""
    state = {r["id"]: r["location"] for r in index.photos()}
    counts = {"safe": 0, "waiting": 0, "new": 0}
    for path in walk_photos(root):
        try:
            st = path.stat()
        except OSError:
            continue
        loc = state.get(index.cached_hash(path, st.st_size, st.st_mtime) or "")
        counts["safe" if loc == "library" else "waiting" if loc == "inbox" else "new"] += 1
    return counts


class NotPossible(Exception):
    """A photo action that can't be done right now; nothing was changed."""


def _rows(index: Index, ids: list[str]) -> list:
    by_id = {r["id"]: r for r in index.photos()}
    missing = [i for i in ids if i not in by_id]
    if missing:
        raise NotPossible(f"No photo with id {missing[0]}.")
    return [by_id[i] for i in ids]


def safe_folder_name(name: str) -> str:
    name = re.sub(r"[/\\:\x00-\x1f]", " ", name or "").strip(" .")
    return name[:80] or "Photos"


def save_to(cfg: Config, index: Index, ids: list[str], folder: str, base: Path | None = None):
    """Copy originals into ~/Downloads/<folder>, each copy re-read and checked.
    Every original must be readable first, so a half-done save never happens."""
    rows = _rows(index, ids)
    for r in rows:
        if not original(cfg, r).is_file():
            raise NotPossible(
                f"{r['original_name']} is on {cfg.library_volume.name}, which isn't plugged in."
            )
    dest_dir = (base or Path.home() / "Downloads") / safe_folder_name(folder)
    saved = []
    for r in rows:
        src = original(cfg, r)
        dest = dest_dir / r["original_name"]
        if dest.exists():
            if fingerprint(dest) == r["id"]:
                saved.append(str(dest))  # already saved there
                continue
            dest = dest.with_name(f"{dest.stem}_{r['id'][:8]}{dest.suffix}")
        copy_verified(src, dest, r["id"], lambda _n: None)
        saved.append(str(dest))
    return {"folder": str(dest_dir), "saved": saved}


def other_copies(index: Index, pid: str, skip: Path) -> list[Path]:
    """Copies of a photo seen elsewhere (the camera card) that still hash the same."""
    out = []
    for p in index.paths_for(pid):
        if p == skip or is_take_path(p) or not p.is_file():
            continue
        try:
            st = p.stat()
            if (index.cached_hash(p, st.st_size, st.st_mtime) or fingerprint(p)) == pid:
                out.append(p)
        except OSError:
            continue
    return out


def delete(cfg: Config, index: Index, ids: list[str], trash=mac_trash) -> list[dict]:
    """Remove photos from everywhere they are (the Mac inbox, the library drive, a plugged-in
    card) to the Trash, and tombstone them so they never import again. Checked up front: if a
    filed photo's drive is unplugged, nothing is touched. Copies you saved elsewhere stay."""
    rows = _rows(index, ids)
    for r in rows:
        if r["location"] == "library" and not cfg.library_volume.is_dir():
            raise NotPossible(
                f"{r['original_name']} is on {cfg.library_volume.name}. "
                "Plug it in, then delete again."
            )
    done = []
    for r in rows:
        main = original(cfg, r)
        removed = []
        if main.is_file():
            trash(main.parent if r["location"] == "inbox" else main)
            removed.append(str(main))
        for other in other_copies(index, r["id"], main):
            trash(other)
            ghost = other.with_name("._" + other.name)
            if ghost.exists():
                trash(ghost)
            index.forget_path(other)
            removed.append(str(other))
        for f in (thumb_path(cfg, r["id"]), view_path(cfg, r["id"])):
            f.unlink(missing_ok=True)
        index.tombstone(r["id"], "deleted", str(main))
        index.remove_photo(r["id"])
        done.append({"id": r["id"], "name": r["original_name"], "removed": removed})
    return done
