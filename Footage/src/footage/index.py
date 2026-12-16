"""The search index on the Mac. Small, works with the drive unplugged, rebuildable from sidecars."""

from __future__ import annotations

import sqlite3
from datetime import datetime
from pathlib import Path

SCHEMA = """
CREATE TABLE IF NOT EXISTS hash_cache (
  path TEXT PRIMARY KEY, size INTEGER NOT NULL, mtime REAL NOT NULL, hash TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS clips (
  id TEXT PRIMARY KEY,
  rel_path TEXT NOT NULL,
  volume_uuid TEXT,
  size INTEGER, duration REAL, captured_at TEXT, device TEXT,
  original_name TEXT, source_path TEXT, imported_at TEXT,
  status TEXT NOT NULL DEFAULT 'inbox',
  location TEXT NOT NULL DEFAULT 'library'
);
CREATE TABLE IF NOT EXISTS photos (
  id TEXT PRIMARY KEY,
  rel_path TEXT NOT NULL,
  volume_uuid TEXT,
  size INTEGER, captured_at TEXT, device TEXT,
  original_name TEXT, source_path TEXT, imported_at TEXT,
  location TEXT NOT NULL DEFAULT 'inbox'
);
CREATE TABLE IF NOT EXISTS takes (
  path TEXT PRIMARY KEY,
  id TEXT NOT NULL,
  root TEXT NOT NULL,
  size INTEGER, mtime REAL, duration REAL, captured_at TEXT, device TEXT, title TEXT
);
CREATE TABLE IF NOT EXISTS tombstones (
  id TEXT PRIMARY KEY, reason TEXT, last_path TEXT, created_at TEXT
);
CREATE TABLE IF NOT EXISTS keep_choices (
  key TEXT PRIMARY KEY, path TEXT, created_at TEXT
);
"""


class Index:
    def __init__(self, path: Path):
        path.parent.mkdir(parents=True, exist_ok=True)
        self.db = sqlite3.connect(path, check_same_thread=False)
        self.db.row_factory = sqlite3.Row
        self.db.executescript(SCHEMA)
        cols = {r["name"] for r in self.db.execute("PRAGMA table_info(clips)")}
        if "location" not in cols:  # index made before the archive existed
            self.db.execute("ALTER TABLE clips ADD COLUMN location TEXT NOT NULL DEFAULT 'library'")

    def close(self) -> None:
        self.db.close()

    # hash cache: avoid re-reading big files whose size and mtime haven't changed
    def cached_hash(self, path: Path, size: int, mtime: float) -> str | None:
        row = self.db.execute(
            "SELECT hash FROM hash_cache WHERE path=? AND size=? AND mtime=?",
            (str(path), size, mtime),
        ).fetchone()
        return row["hash"] if row else None

    def cache_hash(self, path: Path, size: int, mtime: float, digest: str) -> None:
        self.db.execute(
            "INSERT OR REPLACE INTO hash_cache VALUES (?,?,?,?)", (str(path), size, mtime, digest)
        )
        self.db.commit()

    def paths_for(self, digest: str) -> list[Path]:
        """Every path last seen with this fingerprint (camera cards, the Mac, the drives)."""
        rows = self.db.execute("SELECT path FROM hash_cache WHERE hash=?", (digest,))
        return [Path(r["path"]) for r in rows]

    def forget_path(self, path: Path) -> None:
        self.db.execute("DELETE FROM hash_cache WHERE path=?", (str(path),))
        self.db.commit()

    # clips
    def upsert_clip(
        self, clip: dict, rel_path: str, volume_uuid: str | None, location: str = "library"
    ) -> None:
        self.db.execute(
            """INSERT OR REPLACE INTO clips
               (id, rel_path, volume_uuid, size, duration, captured_at, device,
                original_name, source_path, imported_at, status, location)
               VALUES (?,?,?,?,?,?,?,?,?,?,?,?)""",
            (
                clip["id"],
                rel_path,
                volume_uuid,
                clip.get("size"),
                clip.get("duration_s"),
                clip.get("captured_at"),
                clip.get("device"),
                clip.get("original_name"),
                clip.get("original_source"),
                clip.get("imported_at"),
                clip.get("status", "inbox"),
                location,
            ),
        )
        self.db.commit()

    def clips(self) -> list[sqlite3.Row]:
        return self.db.execute("SELECT * FROM clips ORDER BY captured_at DESC").fetchall()

    def remove_clip(self, clip_id: str) -> None:
        self.db.execute("DELETE FROM clips WHERE id=?", (clip_id,))
        self.db.commit()

    def clear_clips(self) -> None:
        self.db.execute("DELETE FROM clips")
        self.db.commit()

    # takes: videos a recording app keeps, listed where they are (see recorded.py)
    def upsert_take(self, t: dict) -> None:
        keys = ["path", "id", "root", "size", "mtime", "duration", "captured_at", "device", "title"]
        self.db.execute(
            f"INSERT OR REPLACE INTO takes ({','.join(keys)}) VALUES (?,?,?,?,?,?,?,?,?)",
            [t.get(k) for k in keys],
        )
        self.db.commit()

    def takes(self) -> list[sqlite3.Row]:
        return self.db.execute("SELECT * FROM takes ORDER BY captured_at DESC").fetchall()

    def remove_take(self, path: str) -> None:
        self.db.execute("DELETE FROM takes WHERE path=?", (path,))
        self.db.commit()

    # photos: location is "inbox" (rel_path is the Mac copy) or "library" (relative to the library)
    def upsert_photo(self, p: dict) -> None:
        self.db.execute(
            """INSERT OR REPLACE INTO photos
               (id, rel_path, volume_uuid, size, captured_at, device,
                original_name, source_path, imported_at, location)
               VALUES (?,?,?,?,?,?,?,?,?,?)""",
            (
                p["id"],
                p["rel_path"],
                p.get("volume_uuid"),
                p.get("size"),
                p.get("captured_at"),
                p.get("device"),
                p.get("original_name"),
                p.get("source_path"),
                p.get("imported_at") or datetime.now().isoformat(timespec="seconds"),
                p.get("location", "inbox"),
            ),
        )
        self.db.commit()

    def photos(self) -> list[sqlite3.Row]:
        return self.db.execute("SELECT * FROM photos ORDER BY captured_at DESC").fetchall()

    def remove_photo(self, photo_id: str) -> None:
        self.db.execute("DELETE FROM photos WHERE id=?", (photo_id,))
        self.db.commit()

    # takes on a card a person chose to import (key: cards.file_key)
    def choose_keep(self, key: str, path: str) -> None:
        self.db.execute(
            "INSERT OR REPLACE INTO keep_choices VALUES (?,?,?)",
            (key, path, datetime.now().isoformat(timespec="seconds")),
        )
        self.db.commit()

    def keep_choices(self) -> set[str]:
        return {r["key"] for r in self.db.execute("SELECT key FROM keep_choices")}

    def forget_choice(self, key: str) -> None:
        self.db.execute("DELETE FROM keep_choices WHERE key=?", (key,))
        self.db.commit()

    # tombstones: clips you said never to offer again
    def tombstone(self, clip_id: str, reason: str, last_path: str) -> None:
        self.db.execute(
            "INSERT OR REPLACE INTO tombstones VALUES (?,?,?,?)",
            (clip_id, reason, last_path, datetime.now().isoformat(timespec="seconds")),
        )
        self.db.commit()

    def untombstone(self, clip_id: str) -> None:
        self.db.execute("DELETE FROM tombstones WHERE id=?", (clip_id,))
        self.db.commit()

    def tombstoned(self) -> set[str]:
        return {r["id"] for r in self.db.execute("SELECT id FROM tombstones")}
