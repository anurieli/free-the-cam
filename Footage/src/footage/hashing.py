"""Content fingerprints. The fingerprint is the clip ID: same bytes, same ID, anywhere."""

from __future__ import annotations

import contextlib
import errno
import fcntl
import time
from collections.abc import Callable
from pathlib import Path

import xxhash

CHUNK = 8 * 1024 * 1024
F_NOCACHE = 48  # macOS: read from the disk, not the page cache, so a verify really re-reads


RETRIES = 3


def fingerprint(path: Path, on_bytes: Callable[[int], None] | None = None, nocache=False) -> str:
    """Hash the whole file. Card readers throw the odd I/O error, so retry from the start."""
    for attempt in range(RETRIES):
        try:
            return _fingerprint(path, on_bytes, nocache)
        except OSError as e:
            if e.errno != errno.EIO or attempt == RETRIES - 1:
                raise
            time.sleep(1 + attempt)
    raise AssertionError("unreachable")


def _fingerprint(path: Path, on_bytes, nocache) -> str:
    h = xxhash.xxh3_128()
    with open(path, "rb") as f:
        if nocache:
            with contextlib.suppress(OSError):
                fcntl.fcntl(f.fileno(), F_NOCACHE, 1)
        while chunk := f.read(CHUNK):
            h.update(chunk)
            if on_bytes:
                on_bytes(len(chunk))
    return h.hexdigest()
