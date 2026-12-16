"""What you set on a clip by hand from the library page: title, summary, sections, tags, status, the
idea it belongs to, and fixes to its transcript.

Everything lands in the clip's note on the Mac (~/.footage/notes) and, when its drive is plugged
in, in the sidecar beside the clip, so it survives `footage reindex` and a lost Mac.
"""

from __future__ import annotations

import json
import re
import shutil
from pathlib import Path

from . import notes, sections
from .config import Config

TEXT_LIMIT = 2000


def ideas(cfg: Config) -> list[dict]:
    """Every idea folder (a folder holding an index.md) under the configured idea folders, read
    now so new ideas show up without a restart. [] when none is set.

    An idea's slug is its path inside its own root, so a clip keeps its link when the idea's
    folder moves from one root to another (ideas, then in progress, then published). The same
    slug under two roots is listed once, from the first root."""
    out, seen = [], set()
    for root in cfg.idea_roots:
        if not root.is_dir():
            continue
        for index in sorted(root.rglob("index.md")):
            folder = index.parent
            parts = folder.relative_to(root).parts
            if folder == root or any(p.startswith((".", "_")) for p in parts):
                continue
            slug = folder.relative_to(root).as_posix()
            if slug in seen:
                continue
            seen.add(slug)
            out.append({"slug": slug, "title": idea_title(index) or slug})
    return out


def idea_title(index: Path) -> str | None:
    try:
        head = index.read_text(errors="replace")[:4000]
    except OSError:
        return None
    m = re.search(r'^title:\s*"?(.*?)"?\s*$', head, re.M) or re.search(r"^#\s+(.+)$", head, re.M)
    return m[1].strip() if m else None


def edit(
    cfg: Config,
    clip_id: str,
    clip_path: Path | None,
    *,
    fields: dict | None = None,
    add_tags: list[str] | None = None,
    remove_tags: list[str] | None = None,
    add_sections: list[str] | None = None,
    remove_sections: list[str] | None = None,
) -> dict:
    """Apply changes to one clip's note and return the saved note.

    fields: title, summary (text), status (a STATUSES key or "" to clear), idea (slug or "").
    A title, summary or section list changed here is marked as set by hand, so describing or
    re-sorting the clip later leaves it alone.
    """
    note = dict(notes.note(cfg, clip_id) or {})
    by_hand = set(note.get("by_hand") or [])
    for key, value in (fields or {}).items():
        if key not in ("title", "summary", "status", "idea"):
            raise ValueError(f"{key} can't be edited here")
        if value in (None, ""):
            note.pop(key, None)
            by_hand.discard(key)
            continue
        if not isinstance(value, str):
            raise ValueError(f"{key} must be text")
        if key == "status" and value not in notes.STATUSES:
            raise ValueError(f"status must be one of {', '.join(notes.STATUSES)}")
        note[key] = value.strip()[:TEXT_LIMIT]
        if key in ("title", "summary"):
            by_hand.add(key)
    if add_tags or remove_tags:
        drop = {t.strip().lower() for t in remove_tags or []}
        tags = [t for t in note.get("tags", []) if t.lower() not in drop]
        note["tags"] = notes.clean_tags(tags + list(add_tags or []))
        if not note["tags"]:
            note.pop("tags")
    if add_sections or remove_sections:
        drop = set(sections.clean(remove_sections or []))
        if unknown := [s for s in add_sections or [] if not sections.clean([s])]:
            raise ValueError(f"there is no section called {unknown[0]}")
        have = [s for s in sections.clean(note.get("sections")) if s not in drop]
        note["sections"] = sections.clean(have + list(add_sections or []))
        by_hand.add("sections")
    note.pop("by_hand", None)
    if by_hand:
        note["by_hand"] = sorted(by_hand)
    clean = notes.validate_note(note)
    # keep fields validate_note doesn't know about rather than dropping them silently
    saved = {**{k: v for k, v in note.items() if k not in notes.NOTE_FIELDS}, **clean}
    notes.save_note(cfg, clip_id, saved)
    if clip_path is not None:
        notes.update_sidecar(clip_path, clean)
    return clean


def used(cfg: Config, clip_id: str, clip_path: Path | None, video: dict, on: bool) -> list:
    """Say that a video uses this clip, or no longer does, and return the clip's whole list.

    video: {"id", "title"}. One video is listed once, whatever it is called now. Nothing else in
    the note changes, and entries other programs wrote are left as they are."""
    vid = str(video.get("id") or "").strip()[:200]
    if not vid:
        raise ValueError("say which video")
    had = notes.note(cfg, clip_id)
    note = dict(had or {})
    before = notes.used_in(note)
    title = " ".join(str(video.get("title") or "").split())[:200]
    entry = {"id": vid, **({"title": title} if title else {})}
    after, put = [], not on
    for v in before:
        if (v.get("id") if isinstance(v, dict) else v) != vid:
            after.append(v)
        elif not put:
            after.append(entry)
            put = True
    if not put:
        after.append(entry)
    if after != before:
        note.pop("used_in", None)
        if after:
            note["used_in"] = after
        notes.save_note(cfg, clip_id, note)
    if clip_path is not None:
        notes.update_used_in(clip_path, after)
    return after


def edit_transcript(cfg: Config, clip_id: str, clip_path: Path | None, lines: dict) -> dict:
    """Replace the text of transcript lines {index: new text}. The first edit keeps the
    machine transcript as <id>.orig.json beside it. Timings never change."""
    path = notes.transcripts_dir(cfg) / f"{clip_id}.json"
    data = notes.read_json(path)
    if not data or not isinstance(data.get("segments"), list):
        raise ValueError("this clip has no transcript to edit")
    segs = data["segments"]
    for key, text in lines.items():
        i = int(key)
        if not 0 <= i < len(segs):
            raise ValueError(f"line {i} is not in the transcript")
        if not isinstance(text, str):
            raise ValueError("a line must be text")
        segs[i]["text"] = " ".join(text.split())[:TEXT_LIMIT]
    backup = path.with_name(f"{clip_id}.orig.json")
    if not backup.exists():
        shutil.copy2(path, backup)
    data["text"] = " ".join(s.get("text", "").strip() for s in segs if s.get("text")).strip()
    data["edited"] = True
    tmp = path.with_name(path.name + ".part")
    tmp.write_text(json.dumps(data, ensure_ascii=False))
    tmp.replace(path)
    if clip_path is not None:
        notes.update_sidecar(clip_path, notes.validate_note(notes.note(cfg, clip_id) or {}), data)
    return data
