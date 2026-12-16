"""Turn a scan into a plan: one row per clip, a suggested action, and the options you can pick.

Nothing here touches a file. The executor only acts on a plan you approved.
"""

from __future__ import annotations

import json
import uuid
from datetime import datetime
from pathlib import Path

from .config import Config
from .library import shoot_folder

# What each row can do. Every row offers the same four choices; "never" (leave it and hide it
# from later scans) sits in the details panel.
#   import  copy into the Footage Library, checked
#   file    the same for clips already on the library drive: a move on the same drive
#   archive copy into the Footage Archive on the Archive volume, checked
#   trash   delete: Mac and drive files go to the Trash, card files are deleted with the card
#   skip    leave it where it is
_COPY = ["import", "archive", "trash", "skip", "never"]
OPTIONS = {
    "incoming": _COPY,
    "other": _COPY,
    "junk": _COPY,
    "project": _COPY,
    "unfiled": ["file", "archive", "trash", "skip", "never"],
    "duplicate": ["trash", "skip"],
}


def default_action(item: dict) -> str:
    """Suggested actions: camera cards go to the library; Downloads videos and unfiled footage
    already on the library drive go to the archive; duplicates and junk are deleted; editing
    projects and everything else stay put. Every row can be changed on the review page."""
    cat, kind, path = item["category"], item["kind"], item["path"]
    if cat in ("duplicate", "junk"):
        return "trash"
    if cat == "project":
        return "skip"
    if cat == "unfiled":
        return "archive"
    if kind == "camera":
        return "import"
    if kind == "mac" and "/Downloads/" in path:
        return "archive"
    return "import" if cat == "incoming" else "skip"


KIND_ORDER = {"drive": 0, "camera": 1, "mac": 2}
GROUP_TITLES = {
    "incoming": "Coming in",
    "other": "Other videos on the Mac",
    "junk": "Looks like junk",
    "duplicate": "Already kept",
    "unfiled": "On the library drive, not filed yet",
    "project": "In your editing projects",
}


def categorize(e: dict, cfg: Config, library: dict, seen: dict) -> tuple[str, str | None]:
    """Return (category, duplicate_of) for one scanned entry."""
    if e.get("project"):
        return "project", library.get(e["id"])
    if e["id"] in library:
        return "duplicate", library[e["id"]]
    if e["id"] in seen:
        return "duplicate", seen[e["id"]]
    if e["duration"] is not None and e["duration"] < cfg.junk_seconds:
        return "junk", None
    if e["kind"] == "drive":
        return "unfiled", None
    if e["kind"] == "mac" and not e["camera_origin"]:
        return "other", None
    return "incoming", None


def group_key(item: dict) -> str:
    cat = item["category"]
    if cat in ("incoming", "junk"):
        return f"{cat}:{item['source']}:{item['captured_at'][:10]}:{item['device']}"
    if cat == "unfiled":
        return f"{cat}:{Path(item['path']).parent.name}"
    if cat == "project":
        return f"{cat}:{item['project']}"
    return f"{cat}:{item['source']}"


def unique_dest(cfg: Config, item: dict, taken: set[str]) -> str:
    folder = shoot_folder(item["captured_at"], item["device"])
    name = Path(item["path"]).name
    rel = f"{folder}/{name}"
    stem, suffix = Path(name).stem, Path(name).suffix
    exists = (cfg.library_root / rel).exists() or (cfg.archive_root / rel).exists()
    if rel in taken or exists or f"{folder}/{stem}" in taken:
        rel = f"{folder}/{stem}_{item['id'][:8]}{suffix}"
    taken.add(rel)
    taken.add(f"{folder}/{Path(rel).stem}")
    return rel


def build(scan_result: dict, cfg: Config, tombstoned: set[str]) -> dict:
    library = scan_result["library"]
    entries = sorted(
        (e if isinstance(e, dict) else e.__dict__ for e in scan_result["entries"]),
        key=lambda e: (KIND_ORDER.get(e["kind"], 9), e["path"]),
    )
    seen: dict[str, str] = {}
    items: list[dict] = []
    taken: set[str] = set()
    hidden = 0
    for e in entries:
        if e["id"] in tombstoned:
            hidden += 1
            continue
        cat, dup_of = categorize(e, cfg, library, seen)
        item = {**e, "category": cat, "duplicate_of": dup_of, "options": OPTIONS[cat], "dest": None}
        item["action"] = default_action(item)
        if cat != "duplicate":
            item["dest"] = unique_dest(cfg, item, taken)
        if cat in ("incoming", "other", "junk", "unfiled"):
            seen[e["id"]] = e["path"]
        item["group"] = group_key(item)
        items.append(item)

    cards = sorted({i["source"] for i in items if i["kind"] == "camera"})
    return {
        "id": datetime.now().strftime("%Y%m%d-%H%M%S-") + uuid.uuid4().hex[:6],
        "created_at": datetime.now().isoformat(timespec="seconds"),
        "status": "draft",
        "library_root": str(cfg.library_root),
        "library_mounted": cfg.library_volume.is_dir(),
        "hidden_tombstoned": hidden,
        "unreadable": scan_result.get("unreadable", []),
        "settings": {
            "clear_cards": {c: cfg.clear_cards for c in cards},
            "trash_imported_mac_files": True,
        },
        "group_titles": GROUP_TITLES,
        "items": items,
        "results": {},
    }


def apply_decisions(plan: dict, decisions: dict) -> dict:
    """Merge choices from the review page. Unknown items or options are rejected, not guessed."""
    if plan["status"] != "draft":
        raise ValueError(f"plan is {plan['status']}, not draft")
    by_id = {i["path"]: i for i in plan["items"]}
    for path, action in (decisions.get("actions") or {}).items():
        item = by_id.get(path)
        if item is None:
            raise ValueError(f"unknown item {path}")
        if action not in item["options"]:
            raise ValueError(f"{action!r} is not an option for {path}")
        item["action"] = action
    settings = decisions.get("settings") or {}
    for card, on in (settings.get("clear_cards") or {}).items():
        if card not in plan["settings"]["clear_cards"]:
            raise ValueError(f"unknown card {card}")
        plan["settings"]["clear_cards"][card] = bool(on)
    if "trash_imported_mac_files" in settings:
        plan["settings"]["trash_imported_mac_files"] = bool(settings["trash_imported_mac_files"])
    return plan


def clears_source(item: dict, settings: dict) -> bool:
    """Will running this row remove the original (after its copy checks out, if it has one)?"""
    a, kind = item["action"], item["kind"]
    if a not in ("import", "archive", "trash"):
        return False
    if kind == "camera":
        return bool(settings["clear_cards"].get(item["source"]))
    if a == "trash":
        return True
    if item["category"] == "project":
        return False  # copying a project file never takes it away from the project
    if kind == "drive":
        return a == "archive"  # moved off the library drive once the archive copy checks out
    return bool(settings["trash_imported_mac_files"])


def summarize(plan: dict) -> dict:
    """Bytes in and out, as the page shows them."""
    s = plan["settings"]
    out = {"copy_bytes": 0, "archive_bytes": 0, "file_bytes": 0, "freed_bytes": 0}
    for i in plan["items"]:
        a = i["action"]
        if a == "import":
            out["copy_bytes"] += i["size"]
        elif a == "archive":
            out["archive_bytes"] += i["size"]
        elif a == "file":
            out["file_bytes"] += i["size"]
        if clears_source(i, s):
            out["freed_bytes"] += i["size"]
    return out


def save(plan: dict, cfg: Config) -> Path:
    cfg.plans_dir.mkdir(parents=True, exist_ok=True)
    path = cfg.plans_dir / f"{plan['id']}.json"
    tmp = path.with_suffix(".part")
    tmp.write_text(json.dumps(plan, indent=2, default=str))
    tmp.replace(path)
    return path


def load(cfg: Config, plan_id: str | None = None) -> dict:
    if plan_id:
        return json.loads((cfg.plans_dir / f"{plan_id}.json").read_text())
    plans = sorted(cfg.plans_dir.glob("*.json"))
    if not plans:
        raise FileNotFoundError("no plan yet; run `footage scan` first")
    return json.loads(plans[-1].read_text())
