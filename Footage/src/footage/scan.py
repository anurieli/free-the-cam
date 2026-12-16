"""Find every clip: on cameras, scattered on the Mac, and on the library drive (filed or not)."""

from __future__ import annotations

import os
import subprocess
from collections.abc import Callable, Iterator
from concurrent.futures import ThreadPoolExecutor
from dataclasses import asdict, dataclass
from pathlib import Path

from .config import SKIP_DIR_SUFFIXES, SKIP_DIRS, VIDEO_EXTS, Config
from .hashing import fingerprint
from .index import Index
from .probe import probe

GENERIC_FOLDERS = {"footage", "clips", "raw content", "raw", "video", "videos", "dcim", "100media"}


@dataclass
class Source:
    kind: str  # camera | mac | drive | library
    label: str
    root: Path


@dataclass
class Entry:
    path: str
    kind: str
    source: str
    size: int
    mtime: float
    id: str
    duration: float | None
    captured_at: str
    device: str
    camera_origin: bool
    project: str | None = None  # an editing project folder this file belongs to, left alone
    width: int | None = None
    height: int | None = None
    fps: float | None = None
    codec: str | None = None


def is_camera_volume(vol: Path) -> bool:
    return (vol / "DCIM").is_dir() or (vol / "PRIVATE" / "M4ROOT").is_dir()


def find_sources(cfg: Config) -> list[Source]:
    sources: list[Source] = []
    if cfg.volumes_dir.is_dir():
        for vol in sorted(cfg.volumes_dir.iterdir()):
            if vol == cfg.library_volume or not vol.is_dir() or vol.is_symlink():
                continue
            if is_camera_volume(vol):
                sources.append(Source("camera", vol.name, vol))
    for root in cfg.mac_roots:
        if root.is_dir():
            sources.append(Source("mac", root.name, root))
    if cfg.library_volume.is_dir():
        sources.append(Source("drive", cfg.library_volume.name, cfg.library_volume))
    return sources


def walk_videos(root: Path, skip: Path | None, min_bytes: int) -> Iterator[Path]:
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = [
            d
            for d in dirnames
            if d not in SKIP_DIRS
            and not d.startswith(".")
            and not d.endswith(SKIP_DIR_SUFFIXES)
            and (skip is None or Path(dirpath, d) != skip)
        ]
        for name in filenames:
            if name.startswith("._") or Path(name).suffix.lower() not in VIDEO_EXTS:
                continue
            p = Path(dirpath, name)
            try:
                if p.stat().st_size >= min_bytes:
                    yield p
            except OSError:
                continue


def device_hint(path: Path, source: Source) -> str | None:
    if source.kind == "camera":
        return source.label
    if source.kind in ("drive", "library"):
        parent = path.parent
        if parent != source.root and parent.name.lower() not in GENERIC_FOLDERS:
            return parent.name
    return None


def project_folder(path: Path, root: Path) -> str | None:
    """A Mac file inside an editing project (a folder holding a work/ dir) belongs to it.

    Its raw copies, renders and exports are what the project needs, so they are never cleared.
    """
    for anc in path.parents:
        if anc == root or root not in anc.parents:
            return None
        if anc.name == "work":
            return str(anc.parent)
        if (anc / "work").is_dir():
            return str(anc)
    return None


def hash_cached(path: Path, index: Index, on_bytes=None) -> tuple[str, int, float]:
    st = path.stat()
    digest = index.cached_hash(path, st.st_size, st.st_mtime)
    if digest is None:
        digest = fingerprint(path, on_bytes)
        index.cache_hash(path, st.st_size, st.st_mtime, digest)
    elif on_bytes:
        on_bytes(st.st_size)
    return digest, st.st_size, st.st_mtime


def scan(cfg: Config, index: Index, log: Callable[[str], None] = print) -> dict:
    """Return {"library": {id: path}, "entries": [Entry], "sources": [Source], "unreadable": [...]}.

    A file that still fails to read after retries is listed as unreadable and left alone:
    it is never copied, cleared or trusted as a library copy.
    """
    sources = find_sources(cfg)
    library: dict[str, str] = {}
    entries: list[Entry] = []
    unreadable: list[dict] = []
    lib_root = cfg.library_root

    work: list[tuple[Path, Source]] = []
    for src in sources:
        if src.kind == "drive":
            for root in (lib_root, cfg.archive_root):
                if root.is_dir():  # what's already kept, in the library or the archive
                    lib_src = Source("library", "library", root)
                    work += [(p, lib_src) for p in walk_videos(root, None, cfg.min_bytes)]
            work += [(p, src) for p in walk_videos(src.root, lib_root, cfg.min_bytes)]
        else:
            work += [(p, src) for p in walk_videos(src.root, None, cfg.min_bytes)]

    total = sum(p.stat().st_size for p, _ in work)
    log(f"Found {len(work)} videos ({total / 1e9:.1f} GB) across {len(sources)} places.")
    done = 0

    def tick(n: int) -> None:
        nonlocal done
        done += n

    for i, (path, src) in enumerate(work, 1):
        try:
            digest, size, mtime = hash_cached(path, index, tick)
        except OSError as e:
            unreadable.append({"path": str(path), "kind": src.kind, "error": str(e)})
            log(f"  could not read {path}: {e}")
            continue
        if src.kind == "library":
            library.setdefault(digest, str(path))
            continue
        info = probe(path, device_hint(path, src))
        entries.append(
            Entry(
                str(path),
                src.kind,
                src.label,
                size,
                mtime,
                digest,
                info.duration,
                info.captured_at,
                info.device,
                info.camera_origin,
                project_folder(path, src.root) if src.kind == "mac" else None,
                info.width,
                info.height,
                info.fps,
                info.codec,
            )
        )
        if i % 10 == 0 or i == len(work):
            log(f"  fingerprinted {i}/{len(work)} ({done / max(total, 1):.0%})")
    return {"library": library, "entries": entries, "sources": sources, "unreadable": unreadable}


def make_thumbs(cfg: Config, items: list[dict]) -> None:
    cfg.thumbs_dir.mkdir(parents=True, exist_ok=True)

    def one(item: dict) -> None:
        out = cfg.thumbs_dir / f"{item['id']}.jpg"
        if out.exists():
            return
        at = min(1.0, (item.get("duration") or 2) / 2)
        subprocess.run(
            [
                "ffmpeg",
                "-v",
                "quiet",
                "-y",
                "-ss",
                f"{at:.2f}",
                "-i",
                item["path"],
                "-frames:v",
                "1",
                "-vf",
                "scale=240:-2",
                str(out),
            ],
            timeout=60,
            check=False,
        )

    with ThreadPoolExecutor(max_workers=4) as pool:
        list(pool.map(one, items))


def entry_dict(e: Entry) -> dict:
    return asdict(e)
