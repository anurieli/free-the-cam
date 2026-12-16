"""Every change a person can make from a library screen, in one place.

The library page (libview.py) and the commands another app runs (`footage edit`, `move`, `delete`
and so on, see cli.py) both come through `act()`, so both get the same proofs, the same refusals
and the same need for a confirm. Anything that moves or trashes a file takes `confirmed`, which
only ever comes from a person's click and confirm: the page's dialog, or the app's (it then passes
`--confirmed`). Agents never pass it.
"""

from __future__ import annotations

from pathlib import Path

from . import actions, auto, cards, clipmeta, notes, photos, tagging
from .config import Config
from .index import Index

NEED_CONFIRM = "Nothing was changed. A person has to confirm this first."


def _ids(body: dict) -> list[str]:
    ids = body.get("ids") or []
    if not isinstance(ids, list) or not all(isinstance(i, str) for i in ids):
        raise ValueError("ids must be a list of clip ids")
    return ids


def _here(row: dict) -> Path | None:
    p = Path(row["path"])
    return p if p.is_file() else None


def act(
    cfg: Config,
    rows: list[dict],
    what: str,
    body: dict,
    *,
    confirmed: bool = False,
    trash: actions.Trash | None = None,
) -> dict | None:
    """Do one change. rows: libview.catalog. None: there is no such change."""
    kw = {"trash": trash} if trash else {}
    ids = _ids(body)
    by_id = {r["id"]: r for r in rows}
    inbox = {m["id"]: m for _d, m in auto.inbox_clips(cfg)}
    if what == "edit":
        fields = body.get("set") or {}
        if {"title", "summary"} & set(fields) and len(ids) != 1:
            raise ValueError("title and summary are set one clip at a time")
        for cid in ids:
            if cid not in by_id and cid not in inbox:
                raise ValueError(f"no clip {cid}")
        out = {}
        for cid in ids:
            out[cid] = clipmeta.edit(
                cfg,
                cid,
                # a clip still in the inbox has no sidecar: its note goes into one when it is filed
                _here(by_id[cid]) if cid in by_id else None,
                fields=fields,
                add_tags=body.get("add_tags"),
                remove_tags=body.get("remove_tags"),
                add_sections=body.get("add_sections"),
                remove_sections=body.get("remove_sections"),
            )
        return {"notes": out}
    if what == "used":
        for cid in ids:
            if cid not in by_id and cid not in inbox:
                raise ValueError(f"no clip {cid}")
        video = {"id": body.get("video"), "title": body.get("title")}
        on = body["on"] is True
        return {
            "used_in": {
                cid: clipmeta.used(cfg, cid, _here(by_id[cid]) if cid in by_id else None, video, on)
                for cid in ids
            }
        }
    if what == "transcript":
        cid = body["id"]
        if cid not in by_id and cid not in inbox:
            raise ValueError(f"no clip {cid}")
        path = _here(by_id[cid]) if cid in by_id else None
        data = clipmeta.edit_transcript(cfg, cid, path, body.get("lines") or {})
        return {"segments": data["segments"]}
    if what == "describe":
        # The app asks for one at a time, so it can say how far it is.
        for cid in ids:
            if cid not in by_id:
                raise ValueError("That clip is still being copied. Try again when it is done.")
        index = Index(cfg.db_path)
        try:
            names = {t["id"]: t["title"] for t in index.takes()}
        finally:
            index.close()
        out = {cid: tagging.again(cfg, by_id[cid], names.get(cid)) for cid in ids}
        if ids and not any(out.values()):
            raise ValueError("Claude gave no answer, so nothing was changed.")
        return {"notes": out}
    if what not in ("photos-save", "photos-delete", "card", "delete", "move"):
        return None

    keep, drop = body.get("keep") or [], body.get("delete") or []
    if what == "card":
        for keys in (keep, drop):
            if not isinstance(keys, list) or not all(isinstance(k, str) for k in keys):
                raise ValueError("keep and delete must be lists of takes")
    if confirmed is not True and (what in ("photos-delete", "delete", "move") or drop):
        raise ValueError(NEED_CONFIRM)
    if what in ("delete", "move"):
        for cid in ids:
            if cid not in by_id and cid in inbox:
                raise actions.NotPossible(
                    f"{inbox[cid]['name']} is on this Mac, waiting to be filed on "
                    f"{cfg.library_volume.name}. Plug that in first. Nothing was changed."
                )
    index = Index(cfg.db_path)
    try:
        if what == "photos-save":
            return photos.save_to(cfg, index, ids, str(body.get("folder", "")))
        if what == "photos-delete":
            return {"done": photos.delete(cfg, index, ids, **kw)}
        if what == "card":
            out = cards.decide(cfg, index, keep, drop, **kw)
            if out["kept"]:
                auto.start_run(cfg)
            return out
        if what == "delete":
            return {"done": actions.delete(cfg, index, ids, by_id, **kw)}
        return {"done": actions.move(cfg, index, ids, by_id, body.get("to", ""), **kw)}
    except photos.NotPossible as e:
        raise ValueError(str(e)) from e
    finally:
        index.close()


def transcripts(cfg: Config, ids: list[str]) -> dict[str, list[dict]]:
    """{clip id: its lines}, for showing what was said and searching it. No ids: every clip's."""
    folder = notes.transcripts_dir(cfg)
    if not ids and folder.is_dir():
        ids = sorted(f.stem for f in folder.glob("*.json") if not f.name.endswith(".orig.json"))
    out = {}
    for cid in ids:
        if Path(cid).name != cid:  # an id, never a path
            continue
        segs = (notes.transcript(cfg, cid) or {}).get("segments")
        if isinstance(segs, list):
            out[cid] = [
                {"start": s.get("start"), "end": s.get("end"), "text": s.get("text") or ""}
                for s in segs
            ]
    return out
