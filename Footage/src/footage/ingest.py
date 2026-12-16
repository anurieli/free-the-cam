"""Bring one video already on the Mac (an OpenCam take) into the inbox, then file it as usual.

The copy is made the way auto.pull makes one. Source files are only ever read: never changed,
moved or removed. Their paths stay out of the hash cache on purpose, because Delete on the
library page sends every cached path of a clip to the Trash.
"""

from __future__ import annotations

import contextlib
import fcntl
import json
import shutil
import sqlite3
import uuid
from collections.abc import Callable, Iterator
from dataclasses import dataclass
from datetime import datetime
from pathlib import Path

from . import auto, notes, previews
from .config import VIDEO_EXTS, Config
from .hashing import fingerprint
from .index import Index
from .probe import local_iso, probe, slug
from .scan import make_thumbs

Log = Callable[[str], None]


class IngestError(Exception):
    """The video is not in the inbox; the message says why, in one line."""


@dataclass
class Saved:
    id: str
    name: str
    already: bool = False


@contextlib.contextmanager
def auto_lock(cfg: Config, log: Log) -> Iterator[None]:
    """The lock `footage auto` holds. auto gives up when it is taken; a take waits for it."""
    cfg.state_dir.mkdir(parents=True, exist_ok=True)
    with open(cfg.state_dir / "auto.lock", "w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            log("another footage run is going: waiting for it to finish")
            fcntl.flock(lock, fcntl.LOCK_EX)
        yield


def read_take(path: Path | None, log: Log) -> dict | None:
    """The take record, or None. A bad record never stops the video from being saved."""
    if path is None:
        return None
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError, RecursionError) as e:
        log(f"ignoring the take record {path.name}: {e}")
        return None
    if not isinstance(data, dict):
        log(f"ignoring the take record {path.name}: it is not a JSON object")
        return None
    return data


def waiting_in_inbox(cfg: Config, clip_id: str) -> bool:
    for folder, man in auto.inbox_clips(cfg):
        if man.get("id") == clip_id:
            clip = folder / man["name"]
            return clip.is_file() and clip.stat().st_size == man["size"]
    return False


def ingest(
    cfg: Config,
    video: Path,
    wav: Path | None = None,
    take_path: Path | None = None,
    source: str = "Recorder",
    log: Log = print,
    tell: Callable[[str], None] | None = None,
    describe_fn: Callable[[], None] | None = None,
) -> Saved:
    """Save a video into the inbox, then describe it and file it if the library drive is in.

    Raises IngestError if the video did not get into the inbox. Once it has, nothing raises:
    the next `footage auto` run finishes whatever failed.
    """
    plain_log, plain_tell = log, tell or auto.notify

    def log(msg: str) -> None:  # noqa: F811 (the app that started this may be gone)
        with contextlib.suppress(OSError):
            plain_log(msg)

    video = video.expanduser().absolute()
    wav = wav.expanduser().absolute() if wav else None
    take_path = take_path.expanduser().absolute() if take_path else None
    try:
        for f in (video, wav):
            if f and not f.is_file():
                raise IngestError(f"{f} does not exist")
        if video.suffix.lower() not in VIDEO_EXTS:
            raise IngestError(f"{video.name} is not a video file")
        if not video.stat().st_size:
            raise IngestError(f"{video.name} is empty")
        with auto_lock(cfg, log):
            cfg.refresh_volumes()  # drives may have come or gone while waiting
            index = Index(cfg.db_path)
            try:
                clip_id = fingerprint(video)
                if any(r["id"] == clip_id for r in index.clips()) or waiting_in_inbox(cfg, clip_id):
                    return Saved(clip_id, video.name, already=True)
                if clip_id in index.tombstoned():
                    raise IngestError(
                        f"{video.name} was deleted or hidden in Footage before, so it was not saved"
                    )
                man = copy_to_inbox(cfg, video, wav, read_take(take_path, log), clip_id, source)
                log(f"copied {video.name} ({man['size'] / 1e9:.2f} GB) to the inbox, checked")
                finish(cfg, index, man, log, plain_tell, describe_fn)
            finally:
                index.close()
    except (OSError, ValueError, sqlite3.Error) as e:
        raise IngestError(f"could not save {video.name}: {e}") from e
    return Saved(clip_id, video.name)


def copy_to_inbox(
    cfg: Config, video: Path, wav: Path | None, take: dict | None, clip_id: str, source: str
) -> dict:
    """Copy and check the video and its .WAV, then put them in the inbox in one rename."""
    size = video.stat().st_size
    need = size + (wav.stat().st_size if wav else 0)
    free = shutil.disk_usage(cfg.state_dir).free
    if need + auto.MAC_HEADROOM > free:
        raise IngestError(
            f"not enough space to save {video.name}: it needs {need / 1e9:.1f} GB plus "
            f"{auto.MAC_HEADROOM / 1e9:.0f} GB spare, and the Mac has {free / 1e9:.1f} GB free"
        )
    info = probe(video)
    root = auto.inbox_dir(cfg)
    tmp = root / f".incoming-{uuid.uuid4().hex[:8]}"
    try:
        auto._copy_with_retry(video, tmp / video.name, clip_id)
        extras = []
        if wav:
            extras.append(f"{video.stem}.WAV")
            auto._copy_with_retry(wav, tmp / extras[0], None)
        started = None if info.captured_known else local_iso((take or {}).get("started_at"))
        man = {
            "id": clip_id,
            "name": video.name,
            "path": str(video),
            "source": source,
            "size": size,
            "duration": info.duration,
            "captured_at": started or info.captured_at,
            "device": device_label(info.device, take, source),
            "width": info.width,
            "height": info.height,
            "fps": info.fps,
            "codec": info.codec,
            "companions": extras,
            "pulled_at": datetime.now().isoformat(timespec="seconds"),
        }
        if take is not None:
            man["take"] = {**take, "id": clip_id}
        (tmp / "clip.json").write_text(json.dumps(man, indent=1))
        final = root / clip_id
        if final.exists():  # an unusable leftover: waiting_in_inbox said it doesn't hold the clip
            shutil.rmtree(final)
        tmp.rename(final)
        return man
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def device_label(probed: str, take: dict | None, source: str) -> str:
    """Names the shoot folder, so always a slug: the file's own tags, the take's camera, or
    the source (as a card's name is for card clips)."""
    if probed != "unknown":
        return probed
    camera = (take or {}).get("camera")
    if isinstance(camera, str) and slug(camera) != "unknown":
        return slug(camera)[:60].strip("-")
    return slug(source)[:60].strip("-")


def finish(
    cfg: Config,
    index: Index,
    man: dict,
    plain_log: Log,
    plain_tell: Callable[[str], None],
    describe_fn: Callable[[], None] | None,
) -> None:
    """What auto does after a pull, short of clearing cards. The clip is already safe in the
    inbox, so a failure here is only logged."""
    done: list[str] = []

    def log(msg: str) -> None:
        plain_log(msg)
        with contextlib.suppress(OSError):
            auto.write_status(cfg, running=True, last=msg)

    def tell(msg: str) -> None:
        done.append(msg)
        with contextlib.suppress(Exception):
            plain_tell(msg)
        with contextlib.suppress(OSError):
            auto.write_status(cfg, running=True, last=msg, done=done)

    def step(what: str, fn: Callable[[], object]):
        try:
            return fn()
        except Exception as e:
            log(f"{what} failed: {e}")
            return None

    def thumb() -> None:
        clip = auto.inbox_dir(cfg) / man["id"] / man["name"]
        make_thumbs(cfg, [{"id": man["id"], "path": str(clip), "duration": man["duration"]}])

    def started() -> None:
        now = datetime.now().isoformat(timespec="seconds")
        auto.write_status(cfg, running=True, last=f"Saving {man['name']}", done=[], started=now)

    step("updating the status", started)
    try:
        if "take" in man:
            step("saving the take record", lambda: notes.save_take(cfg, man["id"], man["take"]))
        step("making a thumbnail", thumb)
        mounted = cfg.library_volume.is_dir()
        where = "Filing it next." if mounted else "Plug in the library drive to file it."
        tell(f"Saved {man['name']} ({man['size'] / 1e9:.1f} GB). {where}")
        step("transcript or summary", describe_fn or (lambda: auto.describe(cfg, log)))
        previews.for_inbox(cfg, log)  # never raises
        cfg.refresh_volumes()
        try:
            pushed = auto.push(cfg, index, log)
        except Exception as e:
            log(f"could not file on the library drive: {e}")
            tell(f"Could not file on the library drive: {e}")
            pushed = []
        if pushed:
            gb = sum(s["size"] for s in pushed) / 1e9
            tell(f"Filed {len(pushed)} clips ({gb:.1f} GB) in the Footage Library.")
    finally:
        with contextlib.suppress(OSError):
            auto.write_status(cfg, running=False, last=" ".join(done))
