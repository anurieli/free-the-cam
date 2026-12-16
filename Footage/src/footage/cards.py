"""Takes on a camera card: play them and choose, before anything is copied.

With `ask_before_import` on (the default), `footage auto` copies a card clip only after a person
marked it Keep in the library page. Until then it stays on the card, untouched, and the page
asks again the next time it opens.

A take marked Delete may have no other copy anywhere, so this is the one place footage removes
something it never copied (rule 6 in AGENTS.md). It takes a click plus a confirm in the page,
only touches files on a plugged-in camera card (and that take's own copy in the Mac inbox),
only if the file is still exactly the one the page showed, and everything goes to the Trash.
Agents never trigger it.
"""

from __future__ import annotations

import contextlib
import fcntl
import hashlib
import os
import re
import subprocess
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime
from pathlib import Path

from .actions import NotPossible, Trash, trash_with_files
from .config import Config
from .execute import companions, mac_trash
from .index import Index
from .probe import ffprobe
from .scan import find_sources, make_thumbs, walk_videos

PREVIEW_EXTS = {".lrf"}  # the camera's own small copy: plays at once, even off a slow card
CHOOSABLE = {"new", "queued", "waiting"}
CARD_NAME = re.compile(r"(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})")


def file_key(path: Path, st: os.stat_result) -> str:
    """Names this exact file without reading it. A changed file gets a different key."""
    raw = f"{path}|{st.st_size}|{st.st_mtime}"
    return "card-" + hashlib.sha256(raw.encode()).hexdigest()[:24]


def card_roots(cfg: Config) -> list[Path]:
    return [s.root for s in find_sources(cfg) if s.kind == "camera"]


def takes_on(cfg: Config, index: Index, root: Path) -> list[dict]:
    """Every video on a card with where it stands:

    kept     you moved it onto this card, it stays here
    safe     filed on the library or archive drive
    waiting  copied to the Mac, not filed yet
    deleted  you deleted it from the library before, so it is never imported
    queued   you chose Keep, it copies on the next import
    new      not imported; waits for you to choose when ask_before_import is on
    """
    rows = index.clips()
    filed = {r["id"] for r in rows}
    kept = {r["id"] for r in rows if r["location"] == f"card:{root.name}"}
    inbox = cfg.state_dir / "inbox"
    waiting = {d.name for d in inbox.iterdir()} if inbox.is_dir() else set()
    gone = index.tombstoned()
    chosen = index.keep_choices()
    out = []
    for path in sorted(walk_videos(root, None, 0)):
        try:
            st = path.stat()
        except OSError:
            continue
        key = file_key(path, st)
        cid = index.cached_hash(path, st.st_size, st.st_mtime)
        if cid in kept:
            status = "kept"
        elif cid in filed:
            status = "safe"
        elif cid in waiting:
            status = "waiting"
        elif cid in gone:
            status = "deleted"
        else:
            status = "queued" if key in chosen else "new"
        m = CARD_NAME.search(path.name)
        shot = (
            f"{m[1]}-{m[2]}-{m[3]}T{m[4]}:{m[5]}:{m[6]}"
            if m
            else datetime.fromtimestamp(st.st_mtime).isoformat(timespec="seconds")
        )
        out.append(
            {
                "key": key,
                "path": path,
                "name": path.name,
                "size": st.st_size,
                "captured_at": shot,
                "id": cid,
                "status": status,
            }
        )
    return out


def all_takes(cfg: Config, index: Index) -> dict[str, dict]:
    return {t["key"]: t for root in card_roots(cfg) for t in takes_on(cfg, index, root)}


def undecided(cfg: Config, index: Index) -> list[dict]:
    """New takes on plugged-in cards that nobody has chosen about yet."""
    if not cfg.ask_before_import:
        return []
    return [t for t in all_takes(cfg, index).values() if t["status"] == "new"]


# --- playing a take from the card -------------------------------------------------------------

_LENGTHS: dict[str, float | None] = {}


def lengths(takes: list[dict]) -> dict[str, float | None]:
    """{key: seconds}, read once per file and remembered while the page's server runs."""

    def one(t: dict) -> None:
        try:
            _LENGTHS[t["key"]] = float(ffprobe(t["path"])["duration"])
        except (KeyError, TypeError, ValueError):
            _LENGTHS[t["key"]] = None

    todo = [t for t in takes if t["key"] not in _LENGTHS]
    if todo:
        with ThreadPoolExecutor(max_workers=4) as pool:
            list(pool.map(one, todo))
    return {t["key"]: _LENGTHS.get(t["key"]) for t in takes}


def preview(path: Path) -> Path:
    """The camera's small preview of a take if it wrote one, else the take itself."""
    small = companions(path, PREVIEW_EXTS)
    return small[0] if small else path


def thumb(cfg: Config, take: dict) -> Path:
    out = cfg.thumbs_dir / f"{take['key']}.jpg"
    if not out.is_file():
        make_thumbs(cfg, [{"id": take["key"], "path": str(preview(take["path"])), "duration": 2}])
    return out


# --- choosing ---------------------------------------------------------------------------------


@contextlib.contextmanager
def no_import_running(cfg: Config):
    """Hold auto's lock, or say why not: an import could be filing the very take being deleted."""
    cfg.state_dir.mkdir(parents=True, exist_ok=True)
    with open(cfg.state_dir / "auto.lock", "w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise NotPossible(
                "An import is running and may be using these takes. Nothing was changed. "
                "Try again when it finishes."
            ) from None
        yield


def decide(
    cfg: Config, index: Index, keep: list[str], drop: list[str], trash: Trash = mac_trash
) -> dict:
    """Mark takes to import, and send the others to the Trash. Keys come from takes_on().

    Everything is checked before anything is touched. Deleting a take also removes its copy in
    the Mac inbox. No tombstone: a take put back from the Trash is simply asked about again.
    """
    keep, drop = list(dict.fromkeys(keep)), list(dict.fromkeys(drop))
    if set(keep) & set(drop):
        raise NotPossible("A take can't be both kept and deleted. Nothing was changed.")
    takes = all_takes(cfg, index)
    for key in keep + drop:
        if key not in takes:
            raise NotPossible(
                "One of these takes is no longer on a plugged-in card, or it changed since the "
                "page showed it. Nothing was changed. Reload and choose again."
            )
        if takes[key]["status"] not in CHOOSABLE:
            raise NotPossible(
                f"{takes[key]['name']} is already in the library. Nothing was changed. "
                "Delete it from the library page instead."
            )
    # a take nobody chose is never being copied, so it can go while an import runs
    busy = any(takes[k]["status"] != "new" for k in drop) or (drop and not cfg.ask_before_import)
    with no_import_running(cfg) if busy else contextlib.nullcontext():
        deleted, failed = [], []
        for key in drop:
            t = takes[key]
            try:
                # looked up again: an import may have finished between the check and the lock
                now = file_key(t["path"], t["path"].stat())
                if now != key or (t["id"] and t["id"] in {r["id"] for r in index.clips()}):
                    raise OSError("it changed or was just filed")
                trash_with_files(t["path"], trash, sidecar=False)
                copy = cfg.state_dir / "inbox" / t["id"] if t["id"] else None
                if copy is not None and copy.is_dir():
                    trash(copy)
                index.forget_path(t["path"])
                index.forget_choice(key)
                (cfg.thumbs_dir / f"{key}.jpg").unlink(missing_ok=True)
                deleted.append({"name": t["name"], "size": t["size"]})
            except (OSError, subprocess.SubprocessError) as e:
                failed.append({"name": t["name"], "error": str(e)})
        kept = [k for k in keep if takes[k]["status"] != "waiting"]
        for key in kept:
            index.choose_keep(key, str(takes[key]["path"]))
    return {"deleted": deleted, "kept": len(kept), "failed": failed}
