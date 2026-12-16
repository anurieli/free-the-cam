"""Which window opens for the footage library: the app that shows it, or the page in a browser.

OpenCam has the library as a room, and answers to `freethecam://`, from its first name. When it is
installed, plugging in a card and double-clicking Footage.app open that room. When it isn't, or is
too old to know the link, they open the library page.
"""

from __future__ import annotations

import subprocess
from collections.abc import Callable
from urllib.parse import urlencode

from .config import Config

ROOM = "freethecam://library"


def open_room(cfg: Config, plugged: list[str] | None = None, page: Callable | None = None) -> int:
    """Open the library. plugged: the drives or cards that were just plugged in, so the app can
    say which. Then the app is asked in the background (`open -g`): it may be recording, and only
    it can tell, so it comes forward by itself when it isn't."""
    url = ROOM + ("?" + urlencode([("plugged", n) for n in plugged]) if plugged else "")
    cmd = ["open", *(["-g"] if plugged else []), url]
    try:
        if subprocess.run(cmd, capture_output=True, check=False, timeout=30).returncode == 0:
            return 0
    except (OSError, subprocess.SubprocessError):
        pass
    if page is None:
        from .libview import open_library as page
    return page(cfg)
