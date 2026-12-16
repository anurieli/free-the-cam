"""The library on the library drive: folder layout, sidecar notes, and the volume's identity."""

from __future__ import annotations

import json
import plistlib
import subprocess
from datetime import datetime
from pathlib import Path

SIDECAR_SCHEMA = 1


def volume_uuid(volume: Path) -> str | None:
    try:
        out = subprocess.run(
            ["diskutil", "info", "-plist", str(volume)],
            capture_output=True,
            timeout=15,
            check=False,
        )
        return plistlib.loads(out.stdout).get("VolumeUUID")
    except (subprocess.SubprocessError, plistlib.InvalidFileException, FileNotFoundError):
        return None


def shoot_folder(captured_at: str, device: str) -> str:
    day = captured_at[:10]
    return f"{day[:4]}/{day}_{device}"


def sidecar_path(clip_path: Path) -> Path:
    return clip_path.with_suffix(".json")


def make_sidecar(item: dict, imported_at: str | None = None) -> dict:
    side = {
        "footage_schema": SIDECAR_SCHEMA,
        "id": item["id"],
        "hash_algo": "xxh3_128",
        "original_name": Path(item["path"]).name,
        "original_source": item["path"],
        "size": item["size"],
        "duration_s": item.get("duration"),
        "captured_at": item.get("captured_at"),
        "device": item.get("device"),
        "imported_at": imported_at or datetime.now().isoformat(timespec="seconds"),
        "status": "inbox",
        "starred": False,
        "title": None,
        "summary": None,
        "topics": [],
        "transcript": None,
        "used_in": [],
    }
    if item.get("take"):  # an OpenCam take: script lines, cut marks, keepers
        side["take"] = item["take"]
    return side


def write_sidecar(clip_path: Path, data: dict) -> Path:
    path = sidecar_path(clip_path)
    tmp = path.with_suffix(".json.part")
    tmp.write_text(json.dumps(data, indent=2))
    tmp.replace(path)
    return path


def read_sidecar(clip_path: Path) -> dict | None:
    try:
        data = json.loads(sidecar_path(clip_path).read_text())
    except (OSError, json.JSONDecodeError):
        return None
    return data if isinstance(data, dict) else None


def read_sidecars(library_root: Path):
    """Yield (clip_path, sidecar) for every clip in the library that has notes."""
    for side in library_root.rglob("*.json"):
        try:
            data = json.loads(side.read_text())
        except (OSError, json.JSONDecodeError):
            continue
        if data.get("footage_schema") != SIDECAR_SCHEMA:
            continue
        clip = side.with_name(data.get("library_name") or data["original_name"])
        if not clip.exists():
            matches = [p for p in side.parent.glob(side.stem + ".*") if p.suffix != ".json"]
            clip = matches[0] if matches else clip
        yield clip, data
