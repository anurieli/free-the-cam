"""A small, playable copy of every clip, kept on the Mac.

The originals live on drives that are often unplugged. A preview (short side 540 at most, H.264) is
enough to watch a clip, search it and cut against it, so the library works with no drive in.
The original is only needed for a final render.

A preview is made during the import, from the copy on the Mac, before the clip is filed on a
drive. `footage previews` makes the ones that are missing from whatever copy can be read right
now. Previews only ever read their source and can always be made again: deleting
~/.footage/previews loses nothing.
"""

from __future__ import annotations

import contextlib
import fcntl
import os
import subprocess
import time
from collections.abc import Callable
from pathlib import Path

from .config import Config
from .index import Index

Log = Callable[[str], None]

SHORT_SIDE = 540
# short side down to SHORT_SIDE, never up: a small clip keeps its own size
# and both sides even, which H.264 needs
_W, _H = (f"trunc(min({SHORT_SIDE},{side})/2)*2" for side in ("iw", "ih"))
SCALE = f"scale='if(gt(iw,ih),-2,{_W})':'if(gt(iw,ih),{_H},-2)'"
STALE_PART_SECONDS = 6 * 3600


def preview_path(cfg: Config, clip_id: str) -> Path:
    return cfg.previews_dir / f"{clip_id}.mp4"


def failed_path(cfg: Config, clip_id: str) -> Path:
    """Left when a preview could not be made, so an import does not try again on every run."""
    return cfg.previews_dir / f"{clip_id}.failed"


def has_preview(cfg: Config, clip_id: str) -> bool:
    return preview_path(cfg, clip_id).is_file()


def _seconds(path: Path, run) -> float | None:
    try:
        cmd = ["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0"]
        done = run([*cmd, str(path)], capture_output=True, text=True, timeout=60, check=False)
        return float(done.stdout.strip())
    except (OSError, ValueError, subprocess.SubprocessError):
        return None


def make_preview(
    cfg: Config, clip_id: str, source: Path, duration: float | None = None, run=subprocess.run
) -> Path | None:
    """Write the preview for one clip from `source`. Returns its path, or None if it could not
    be made. An existing preview is kept as it is. A preview shorter than its clip (the drive
    was pulled half way) is thrown away."""
    out = preview_path(cfg, clip_id)
    if out.is_file():
        return out
    if not source.is_file():
        return None
    cfg.previews_dir.mkdir(parents=True, exist_ok=True)
    part = out.with_name(f"{clip_id}.{os.getpid()}.part.mp4")  # never shared with another run
    cmd = [
        # the Mac's own video decoder when it can (about 5x faster on camera files); else software
        "ffmpeg", "-nostdin", "-v", "error", "-y", "-hwaccel", "auto", "-i", str(source),
        "-map", "0:v:0", "-map", "0:a:0?", "-sn", "-dn",
        "-vf", SCALE, "-fpsmax", "30",
        "-c:v", "libx264", "-preset", "veryfast", "-crf", "27", "-pix_fmt", "yuv420p",
        "-c:a", "aac", "-b:a", "96k", "-ac", "2",
        "-movflags", "+faststart", str(part),
    ]  # fmt: skip
    try:
        limit = max(600, int((duration or 0) * 4))
        done = run(cmd, timeout=limit, check=False, stdin=subprocess.DEVNULL)
        ok = done.returncode == 0 and part.is_file() and part.stat().st_size > 0
        if ok and duration:
            got = _seconds(part, run)
            ok = got is not None and got >= duration - max(2.0, duration * 0.02)
        if ok:
            part.replace(out)
            failed_path(cfg, clip_id).unlink(missing_ok=True)
            return out
    except (OSError, subprocess.SubprocessError):
        pass
    with contextlib.suppress(OSError):
        part.unlink(missing_ok=True)
        if source.is_file():  # not a pulled drive: this clip itself will not preview
            failed_path(cfg, clip_id).write_text(f"{source}\n")
    return None


def remove_preview(cfg: Config, clip_id: str) -> None:
    with contextlib.suppress(OSError):
        preview_path(cfg, clip_id).unlink(missing_ok=True)
        failed_path(cfg, clip_id).unlink(missing_ok=True)


def for_inbox(cfg: Config, log: Log = print, run=subprocess.run) -> int:
    """A step of the import: a preview of each clip waiting on the Mac, from its Mac copy, before
    it is filed on a drive. One that failed before is left to `footage previews`. Never raises."""
    from . import auto  # auto imports this module

    made = 0
    try:
        for folder, man in auto.inbox_clips(cfg):
            cid = man["id"]
            if has_preview(cfg, cid) or failed_path(cfg, cid).exists():
                continue
            log(f"making a preview of {man['name']}")
            if make_preview(cfg, cid, folder / man["name"], man.get("duration"), run=run):
                made += 1
            else:
                log(f"could not make a preview of {man['name']}")
    except Exception as e:  # previews are a bonus; never fail an import on them
        with contextlib.suppress(Exception):
            log(f"previews failed: {e}")
    return made


def readable_sources(cfg: Config, index: Index) -> list[tuple[str, Path | None, float | None]]:
    """(clip id, a copy that can be read now or None, duration) for every clip the library
    knows: the ones waiting in the Mac inbox and the ones filed on a drive."""
    from . import auto  # auto imports this module

    out: dict[str, tuple[str, Path | None, float | None]] = {}
    for folder, man in auto.inbox_clips(cfg):
        out[man["id"]] = (man["id"], folder / man["name"], man.get("duration"))
    for row in index.takes():  # kept by a recording app on this Mac
        if row["id"] not in out and Path(row["path"]).is_file():
            out[row["id"]] = (row["id"], Path(row["path"]), row["duration"])
    for row in index.clips():
        if row["id"] in out:
            continue
        path = cfg.root_for(row["location"]) / row["rel_path"]
        out[row["id"]] = (row["id"], path if path.is_file() else None, row["duration"])
    return list(out.values())


def catch_up(cfg: Config, index: Index, log: Log = print, run=subprocess.run) -> dict:
    """Make every missing preview that can be made right now, ones that failed before included.
    Returns counts: made, failed, waiting (no copy can be read: its drive is unplugged), have."""
    cfg.refresh_volumes()
    # deleted, perhaps some other way than the library page; a take its app still keeps is not
    gone = index.tombstoned() - {r["id"] for r in index.takes()}
    for clip_id in gone:
        remove_preview(cfg, clip_id)
    known = [s for s in readable_sources(cfg, index) if s[0] not in gone]
    todo = [s for s in known if not has_preview(cfg, s[0])]
    counts = {"made": 0, "failed": 0, "waiting": 0, "have": len(known) - len(todo)}
    ready = [s for s in todo if s[1] is not None]
    counts["waiting"] = len(todo) - len(ready)
    for n, (clip_id, source, duration) in enumerate(ready, 1):
        log(f"making preview {n} of {len(ready)}: {source.name}")
        if make_preview(cfg, clip_id, source, duration, run=run):
            counts["made"] += 1
        else:
            counts["failed"] += 1
            log(f"could not make a preview of {source.name}")
    return counts


def catch_up_alone(
    cfg: Config, log: Log = print, wait: bool = False, run=subprocess.run
) -> dict | None:
    """catch_up, one at a time: a second run gives up (None), or with wait=True takes its turn.
    Half-made files left long ago by a run that was stopped are cleared first."""
    cfg.state_dir.mkdir(parents=True, exist_ok=True)
    with open(cfg.state_dir / "previews.lock", "w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | (0 if wait else fcntl.LOCK_NB))
        except BlockingIOError:
            return None
        if cfg.previews_dir.is_dir():
            for left in cfg.previews_dir.glob("*.part.mp4"):
                with contextlib.suppress(OSError):
                    if time.time() - left.stat().st_mtime > STALE_PART_SECONDS:
                        left.unlink()
        index = Index(cfg.db_path)
        try:
            return catch_up(cfg, index, log, run=run)
        finally:
            index.close()
