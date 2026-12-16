"""What a clip is: length, when it was shot, what shot it. ffprobe plus filename rules."""

from __future__ import annotations

import json
import re
import subprocess
from dataclasses import dataclass
from datetime import datetime
from pathlib import Path

DJI_NAME = re.compile(r"DJI_(\d{14})")
CAMERA_NAME = re.compile(r"^(DJI_|GX|GH|GOPR|GP|IMG_|PXL_|VID_|C\d{4}|MVI_|DSC|A\d{3}_)", re.I)


@dataclass
class Probe:
    duration: float | None
    captured_at: str  # ISO local time
    device: str
    camera_origin: bool  # looks like it came off a camera rather than the web or a screen
    width: int | None = None
    height: int | None = None
    fps: float | None = None
    codec: str | None = None
    captured_known: bool = True  # False: captured_at is only the file's modified time


def slug(text: str) -> str:
    return re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-") or "unknown"


def ffprobe(path: Path) -> dict:
    try:
        out = subprocess.run(
            [
                "ffprobe",
                "-v",
                "quiet",
                "-print_format",
                "json",
                "-show_format",
                "-show_streams",
                str(path),
            ],
            capture_output=True,
            text=True,
            timeout=30,
            check=False,
        )
        data = json.loads(out.stdout or "{}")
        fmt = data.get("format", {})
        fmt["_streams"] = data.get("streams", [])
        return fmt
    except (subprocess.SubprocessError, json.JSONDecodeError, FileNotFoundError):
        return {}


def local_iso(stamp: object) -> str | None:
    """An ISO time as local time with no offset, the form captured_at uses. None if unreadable."""
    try:
        dt = datetime.fromisoformat(stamp.replace("Z", "+00:00"))
        return dt.astimezone().replace(tzinfo=None).isoformat(timespec="seconds")
    except (AttributeError, TypeError, ValueError, OverflowError, OSError):
        return None


def recorded_at(path: Path, fmt: dict) -> str | None:
    """When the clip was shot, from its name or its tags. None if neither says."""
    if m := DJI_NAME.search(path.name):
        try:
            return datetime.strptime(m.group(1), "%Y%m%d%H%M%S").isoformat()
        except ValueError:
            pass
    tags = {k.lower(): v for k, v in (fmt.get("tags") or {}).items()}
    for key in ("com.apple.quicktime.creationdate", "creation_time"):
        if when := local_iso(tags.get(key)):
            return when
    return None


def captured_at(path: Path, fmt: dict) -> str:
    return recorded_at(path, fmt) or datetime.fromtimestamp(path.stat().st_mtime).isoformat(
        timespec="seconds"
    )


def device_name(path: Path, fmt: dict, hint: str | None) -> str:
    if hint:
        return slug(hint)
    tags = {k.lower(): v for k, v in (fmt.get("tags") or {}).items()}
    for key in ("com.apple.quicktime.model", "model", "com.android.manufacturer", "make"):
        if val := tags.get(key):
            return slug(val)
    if path.name.upper().startswith("DJI_"):
        return "dji"
    return "unknown"


def probe(path: Path, device_hint: str | None = None) -> Probe:
    fmt = ffprobe(path)
    try:
        duration = float(fmt["duration"])
    except (KeyError, ValueError, TypeError):
        duration = None
    tags = {k.lower() for k in (fmt.get("tags") or {})}
    camera = bool(CAMERA_NAME.match(path.name)) or any("model" in t or "make" in t for t in tags)
    if "." in path.stem:  # DJI_0004_D.conformed.mp4 and the like are renders, not camera files
        camera = False
    video = next((s for s in fmt.get("_streams", []) if s.get("codec_type") == "video"), {})
    fps = None
    if rate := video.get("avg_frame_rate"):
        num, _, den = rate.partition("/")
        try:
            fps = round(float(num) / float(den or 1), 2) if float(den or 1) else None
        except ValueError:
            fps = None
    return Probe(
        duration,
        captured_at(path, fmt),
        device_name(path, fmt, device_hint),
        camera,
        video.get("width"),
        video.get("height"),
        fps,
        video.get("codec_name"),
        recorded_at(path, fmt) is not None,
    )
