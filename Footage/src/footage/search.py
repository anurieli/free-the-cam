"""Find clips by what was said, what they show and which sections they sit in.

Used by `footage search` (people and any AI agent: `--json`) and mirrors the library page.
Words naming a section ("b-roll", or an alias from config) filter by section; the other words must
all appear somewhere in the clip's title, summary, topics, people, places, shot or transcript.
"""

from __future__ import annotations

from . import notes, previews
from .sections import SECTIONS, compact, match

WEIGHTS = (
    ("title", 6),
    ("sections", 5),
    ("tags", 5),
    ("topics", 3),
    ("places", 3),
    ("people", 3),
    ("summary", 2),
    ("shot", 2),
    ("name", 1),
)


def split_query(query: str) -> tuple[list[str], list[str]]:
    """(section names asked for, remaining words)."""
    words = query.split()
    wanted: list[str] = []
    rest: list[str] = []
    i = 0
    while i < len(words):
        pair = compact(" ".join(words[i : i + 2])) if i + 1 < len(words) else None
        two = next((n for n in SECTIONS if pair and compact(n) == pair), None)
        if two:
            wanted.append(two)
            i += 2
            continue
        one = match(words[i])
        if one:
            wanted.append(one)
        else:
            rest.append(words[i])
        i += 1
    return list(dict.fromkeys(wanted)), rest


def field_text(row: dict, key: str) -> str:
    v = row.get(key)
    return " ".join(v) if isinstance(v, list) else str(v or "")


def search(
    rows: list[dict],
    query: str,
    section: str | None = None,
    limit: int = 20,
    tags: list[str] | None = None,
    status: str | None = None,
    idea: str | None = None,
) -> list[dict]:
    """tags: the clip must carry every one (case-blind). status: a STATUSES key, or "none" for
    clips with no status. idea: an idea slug, or "none" for clips linked to no idea."""
    rows = [r for r in rows if keep(r, tags, status, idea)]
    wanted, words = split_query(query)
    if section:
        wanted.append(match(section) or section)
    keys = [compact(w) for w in words if compact(w)]
    out = []
    for r in rows:
        have = set(r.get("sections") or [])
        if any(s not in have for s in wanted):
            continue
        fields = {k: compact(field_text(r, k)) for k, _w in WEIGHTS}
        said = compact(r.get("text") or "")
        if not all(any(k in f for f in fields.values()) or k in said for k in keys):
            continue
        score = sum(w for k in keys for f, w in WEIGHTS if k in fields[f])
        score += sum(min(said.count(k), 5) for k in keys) + 5 * len(wanted)
        out.append((score, r))
    out.sort(key=lambda x: (-x[0], x[1].get("captured_at") or ""))
    return [r for _s, r in out[:limit]]


def keep(row: dict, tags, status, idea) -> bool:
    have = {t.lower() for t in row.get("tags") or []}
    if any(t.strip().lower() not in have for t in tags or []):
        return False
    if status and (row.get("status") or "none") != status:
        return False
    return not idea or (row.get("idea") or "none") == idea


def moments(cfg, row: dict, query: str, most: int = 5) -> list[dict]:
    """Transcript lines that contain the search words, with their start time in seconds."""
    _wanted, words = split_query(query)
    keys = [compact(w) for w in words if compact(w)]
    if not keys or not row.get("has_transcript"):
        return []
    segs = (notes.transcript(cfg, row["id"]) or {}).get("segments", [])
    hits = [s for s in segs if any(k in compact(s.get("text", "")) for k in keys)]
    return [{"start": s["start"], "text": s["text"]} for s in hits[:most]]


def result(cfg, row: dict, query: str) -> dict:
    keep = (
        "id",
        "title",
        "summary",
        "sections",
        "tags",
        "status",
        "idea",
        "topics",
        "people",
        "places",
        "shot",
        "captured_at",
        "device",
        "duration",
        "size",
        "where",
        "path",
        "available",
        "name",
    )
    preview = previews.preview_path(cfg, row["id"])
    return {
        **{k: row.get(k) for k in keep},
        # a small copy on the Mac that plays with the drive unplugged; None until it is made
        "preview": str(preview) if preview.is_file() else None,
        "moments": moments(cfg, row, query),
    }
