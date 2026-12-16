"""The shelves every clip is sorted onto. A clip can sit on several (a city b-roll shot).

Sections are tags in the clip's note, never folders: files stay in their date folders. The list
below is a generic default; a [sections] table in ~/.footage/config.toml replaces it, and a
[section_aliases] table adds search words (paname = "Paris"). After changing the list, run
`footage tag --resort` to re-sort everything.
"""

from __future__ import annotations

import re

DEFAULT_SECTIONS: dict[str, str] = {
    "B-roll": "scenery, cutaways, establishing shots, nobody talking to the camera",
    "Talking head": "someone speaking to the camera",
    "Drone": "aerial footage shot from a drone",
    "Meetings and calls": "recorded calls, group discussions, interviews, video call recordings",
    "Product and demos": "app or product demos, launch videos, screen recordings, explainers",
    "Friends and family": "personal moments, parties, friends, family",
    "Nature and travel": "outdoors, landscapes, trips",
}

# Changed in place by configure(), so `from .sections import SECTIONS` stays current.
SECTIONS: dict[str, str] = dict(DEFAULT_SECTIONS)
ALIASES: dict[str, str] = {}
_BY_KEY: dict[str, str] = {}


def compact(text: str) -> str:
    """Lowercase letters and digits only, so "B-roll", "b roll" and "broll" all match."""
    return re.sub(r"[^a-z0-9]", "", text.lower())


def configure(sections: dict | None = None, aliases: dict | None = None) -> None:
    """Use this machine's section list (from config.toml), or the defaults when given none."""
    SECTIONS.clear()
    SECTIONS.update({str(k): str(v) for k, v in (sections or DEFAULT_SECTIONS).items()})
    _BY_KEY.clear()
    _BY_KEY.update({compact(name): name for name in SECTIONS})
    ALIASES.clear()
    for alias, name in (aliases or {}).items():
        if compact(str(name)) in _BY_KEY:
            ALIASES[compact(str(alias))] = _BY_KEY[compact(str(name))]


configure()


def clean(values) -> list[str]:
    """Known section names only, spelled as in SECTIONS, in list order, no repeats."""
    if not isinstance(values, list):
        return []
    picked = {_BY_KEY[compact(str(v))] for v in values if compact(str(v)) in _BY_KEY}
    return [name for name in SECTIONS if name in picked]


def match(word: str) -> str | None:
    """The section a search word names, if any ("broll" -> "B-roll", or an alias)."""
    key = compact(word)
    return ALIASES.get(key) or _BY_KEY.get(key)


def prompt_block() -> str:
    return "\n".join(f"- {name}: {desc}" for name, desc in SECTIONS.items())
