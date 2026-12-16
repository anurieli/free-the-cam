"""The list of clips other apps read: `footage clips --json`.

This is the one supported way in for another program (a recording app, an edit skill). The
database, the config file and the folders under ~/.footage are private and may change; this
output only ever gains fields, and `schema` changes if a field ever has to go or change meaning.
"""

from __future__ import annotations

from pathlib import Path

from . import auto, cards, libview, notes, photos, previews, recorded, sections
from .config import Config
from .index import Index

SCHEMA = "footage.clips/1"


# What the note and transcript say about a clip. Lists are always lists, `status` is one of
# notes.STATUSES or None, and `used_in` is the videos a clip was placed in: {"id", "title"}
# each, or a plain name.
LISTS = ("sections", "topics", "people", "places", "tags")
WORDS = ("title", "summary", "shot", "status", "idea")


def _file(path: Path) -> str | None:
    return str(path) if path.is_file() else None


def _entry(cfg: Config, clip_id: str, name: str, is_take: bool, **rest) -> dict:
    return {
        "id": clip_id,  # xxh3_128 of the whole original file: the clip's one name everywhere
        "name": name,  # the file's name when it was imported
        # set when a recording app made it: that app's own name for the take
        "take": Path(name).stem if is_take else None,
        **rest,
        "camera": cfg.camera(rest.get("device")).get("label") or rest.get("device"),
        "thumbnail": _file(cfg.thumbs_dir / f"{clip_id}.jpg"),
        # a small copy on this Mac that plays with every drive unplugged; None until made
        "preview": _file(previews.preview_path(cfg, clip_id)),
    }


def _made_by_app(cfg: Config, clip_id: str, name: str, takes: dict[str, dict]) -> bool:
    """Whether a filed clip is a take. A camera's clip that was brought into the recording app
    has the same bytes and so the same id, but it is still the camera's: its name differs."""
    if clip_id in takes:
        return Path(takes[clip_id]["path"]).stem == Path(name).stem
    record = notes.read_json(notes.takes_dir(cfg) / f"{clip_id}.json")
    return record is not None and record.get("listed_as", Path(name).stem) == Path(name).stem


def _drive(cfg: Config, location: str) -> str:
    """The drive's name as the person set it, plugged in or not."""
    named = cfg.archive_volume_name if location == "archive" else cfg.library_volume_name
    return named or cfg.volume_for(location).name


def clips(cfg: Config, index: Index) -> dict:
    """Every clip waiting on the Mac, filed on the library or archive drive, or kept as a take
    by a recording app ("recorder"), newest first. A take that is also filed is listed once, as
    filed, and its `file` is the take itself while the drive is out."""
    out: dict[str, dict] = {}
    takes = {t["id"]: t for t in recorded.rows(index, set())}
    for folder, man in auto.inbox_clips(cfg):
        out[man["id"]] = _entry(
            cfg,
            man["id"],
            man["name"],
            "take" in man,
            where="inbox",
            drive=None,
            file=_file(folder / man["name"]),
            captured_at=man.get("captured_at"),
            imported_at=man.get("pulled_at"),
            duration=man.get("duration"),
            device=man.get("device"),
            size=man.get("size"),
        )
    for r in index.clips():
        if r["id"] in out or r["location"] not in ("library", "archive"):
            continue
        name = r["original_name"] or Path(r["rel_path"]).name
        out[r["id"]] = _entry(
            cfg,
            r["id"],
            name,
            _made_by_app(cfg, r["id"], r["original_name"], takes),
            where=r["location"],
            drive=_drive(cfg, r["location"]),
            file=_file(cfg.root_for(r["location"]) / r["rel_path"])
            or takes.get(r["id"], {}).get("path"),
            captured_at=r["captured_at"],
            imported_at=r["imported_at"],
            duration=r["duration"],
            device=r["device"],
            size=r["size"],
        )
    for cid, t in takes.items():
        if cid in out:
            continue
        out[cid] = _entry(
            cfg,
            cid,
            Path(t["path"]).name,
            True,
            where=recorded.WHERE,
            drive=None,
            file=t["path"],
            captured_at=t["captured_at"],
            imported_at=None,
            duration=t["duration"],
            device=t["device"],
            size=t["size"],
        )
    for c in out.values():
        _about(cfg, c, takes.get(c["id"], {}).get("title"))
    return {
        "schema": SCHEMA,
        "clips": _newest(out.values()),
        # clips kept on a camera card, or left where an old scan found them: not filed, so not in
        # `clips`, but on the library page and here too
        "elsewhere": _elsewhere(cfg, index, set(out)),
        "sections": list(sections.SECTIONS),
    }


def _newest(rows) -> list[dict]:
    return sorted(rows, key=lambda c: c["captured_at"] or "", reverse=True)


def _about(cfg: Config, c: dict, title: str | None = None) -> None:
    """Add what is known about the clip: its note, and whether it says anything."""
    raw = notes.note(cfg, c["id"]) or {}
    note = notes.validate_note(raw)
    for key in WORDS:
        c[key] = note.get(key) or None
    c["title"] = c["title"] or title or None
    for key in LISTS:
        c[key] = note.get(key) or []
    said = notes.transcript(cfg, c["id"])
    c["has_transcript"] = bool(said and said.get("segments"))
    c["speech"] = note.get("speech", bool(said.get("speech")) if said else None)
    c["used_in"] = notes.used_in(raw)


def _elsewhere(cfg: Config, index: Index, known: set[str]) -> list[dict]:
    out = []
    for r in libview.catalog(cfg, index):
        if r["where"] not in ("card", "mac") or r["id"] in known:
            continue
        location = r.get("location") or ""
        entry = _entry(
            cfg,
            r["id"],
            r["name"],
            False,
            where=r["where"],
            drive=cfg.volume_for(location).name if location.startswith("card:") else None,
            file=_file(Path(r["path"])),
            captured_at=r["captured_at"],
            imported_at=None,
            duration=r["duration"],
            device=r["device"],
            size=r["size"],
        )
        _about(cfg, entry)
        out.append(entry)
    return _newest(out)


def photo_list(cfg: Config, index: Index) -> dict:
    """Every photo, newest first, with its pictures on this Mac and its original if it is here."""
    rows = {r["id"]: r for r in index.photos()}
    out = photos.catalog(cfg, index)
    for p in out:
        original = photos.original(cfg, rows[p["id"]])
        p["drive"] = _drive(cfg, "library") if p["where"] == "library" else None
        p["camera"] = cfg.camera(p.get("device")).get("label") or p.get("device")
        p["thumbnail"] = _file(photos.thumb_path(cfg, p["id"]))
        p["view"] = _file(photos.view_path(cfg, p["id"]))
        p["file"] = _file(original)
    return {"schema": "footage.photos/1", "photos": _newest(out)}


def drive_list(cfg: Config, index: Index, thumbs: bool = False) -> dict:
    """The drives and cards, each card with its takes: where each one stands, its length, a file
    that plays right now (`play`) and the key that Keep and Delete name it by. thumbs: also make
    the takes' missing thumbnails, which reads the card."""
    tiles = libview.drives(cfg, libview.catalog(cfg, index))
    takes = cards.all_takes(cfg, index)
    for d in tiles:
        if d["role"] != "card":
            d.pop("files", None)  # a plain drive's loose videos: only their count matters here
            continue
        for f in d.get("files") or []:
            take = takes.get(f["key"])
            if take is None:
                continue
            f["file"] = _file(take["path"])
            f["play"] = _file(cards.preview(take["path"]))
            made = cards.thumb(cfg, take) if thumbs else cfg.thumbs_dir / f"{f['key']}.jpg"
            f["thumbnail"] = _file(made)
    return {"schema": "footage.drives/1", "drives": tiles, **progress(cfg)}


def progress(cfg: Config) -> dict:
    """What an import is doing and what is plugged in. Cheap: it never walks a card."""
    cfg.refresh_volumes()
    return {
        "import": libview.auto_status(cfg),
        "ask": cfg.ask_before_import,
        "mounted": libview.mounted(cfg),
        "library": _drive(cfg, "library"),
        "archive": _drive(cfg, "archive"),
    }
