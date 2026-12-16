"""The library page: every clip you have, searchable, with what was said and what it's about.

Read only. It lists clips filed in the library or the archive (from the Mac index) plus clips
you chose to leave in place, and streams them when their drive is plugged in. Notes and
transcripts live on the Mac, so the page works with the drive unplugged; only playback needs it.
"""

from __future__ import annotations

import contextlib
import json
import os
import re
import secrets
import shutil
import threading
import time
from datetime import datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from importlib import resources
from pathlib import Path

from . import actions, cards, changes, clipmeta, notes, photos, recorded
from .config import VIDEO_EXTS, Config, is_take_path
from .index import Index
from .scan import find_sources, make_thumbs
from .sections import SECTIONS
from .server import ALLOWED_HOSTS, send_file

IDLE_SECONDS = 60 * 60
LEFT_CATEGORIES = {"other", "incoming", "unfiled"}  # not editing projects, dupes or junk


def left_in_place(cfg: Config, known: set[str]) -> list[dict]:
    """Clips set to Leave in a finished plan that still exist where they were."""
    out: dict[str, dict] = {}
    if not cfg.plans_dir.is_dir():
        return []
    for plan_file in sorted(cfg.plans_dir.glob("*.json"), reverse=True):
        try:
            plan = json.loads(plan_file.read_text())
        except (OSError, json.JSONDecodeError):
            continue
        if plan.get("status") != "done":
            continue
        for i in plan.get("items", []):
            if i.get("action") != "skip" or i.get("category") not in LEFT_CATEGORIES:
                continue
            if i["id"] in known or i["id"] in out or is_take_path(Path(i["path"])):
                continue
            if not Path(i["path"]).is_file():
                continue
            out[i["id"]] = {
                "id": i["id"],
                "path": i["path"],
                "where": "card" if i.get("kind") == "camera" else "mac",
                "size": i.get("size"),
                "duration": i.get("duration"),
                "captured_at": i.get("captured_at"),
                "device": i.get("device"),
                "name": Path(i["path"]).name,
            }
    return list(out.values())


def catalog(cfg: Config, index: Index) -> list[dict]:
    """One row per clip, newest first, with its notes and transcript text for search."""
    rows: list[dict] = []
    for r in index.clips():
        loc = r["location"] or "library"
        where = "card" if loc.startswith("card:") else loc
        rows.append(
            {
                "id": r["id"],
                "path": str(cfg.root_for(loc) / r["rel_path"]),
                "where": where,
                "location": loc,
                "size": r["size"],
                "duration": r["duration"],
                "captured_at": r["captured_at"],
                "device": r["device"],
                "name": Path(r["rel_path"]).name,
                "rel_path": r["rel_path"],
                "original": r["source_path"],
            }
        )
    for t in recorded.rows(index, {r["id"] for r in rows}):
        rows.append(
            {
                **{k: t[k] for k in ("id", "path", "size", "duration", "captured_at", "device")},
                "where": recorded.WHERE,
                "name": Path(t["path"]).name,
                "title": t["title"] or None,  # until it has a note
            }
        )
    rows += left_in_place(cfg, {r["id"] for r in rows})
    for row in rows:
        row["available"] = Path(row["path"]).is_file()
        n = notes.validate_note(notes.note(cfg, row["id"]) or {})
        row.update({k: n[k] for k in notes.NOTE_FIELDS if k in n})
        t = notes.transcript(cfg, row["id"])
        row["has_transcript"] = bool(t)
        row["no_audio"] = bool(t and t.get("no_audio"))
        row["text"] = (t or {}).get("text", "")
        if "speech" not in row and t:
            row["speech"] = bool(t.get("speech"))
        row["thumb"] = (cfg.thumbs_dir / f"{row['id']}.jpg").is_file()
    rows.sort(key=lambda r: r.get("captured_at") or "", reverse=True)
    return rows


NOT_CONTENT = {".Trashes", ".Spotlight-V100", ".fseventsd", ".TemporaryItems"}


def visible_bytes(root: Path) -> int:
    """Bytes in files we can see on a volume (its Trash and system folders aside)."""
    total = 0
    for dirpath, dirnames, filenames in os.walk(root, onerror=lambda _e: None):
        dirnames[:] = [d for d in dirnames if d not in NOT_CONTENT]
        for name in filenames:
            with contextlib.suppress(OSError):
                total += os.lstat(os.path.join(dirpath, name)).st_size
    return total


def card_files(cfg: Config, root: Path, index: Index) -> list[dict]:
    """Each video on a card with where it stands (see cards.takes_on) and its length."""
    takes = cards.takes_on(cfg, index, root)
    secs = cards.lengths(takes)
    out = []
    for t in takes:
        title = (notes.note(cfg, t["id"]) or {}).get("title") if t["id"] else None
        row = {k: v for k, v in t.items() if k != "path"}
        out.append({**row, "title": title, "duration": secs[t["key"]]})
    return out


_DRIVE_CACHE: dict[str, tuple[float, list[dict]]] = {}
WALK_SECONDS = 3.0
WALK_DEPTH = 5


def loose_videos(root: Path) -> list[dict]:
    """Videos on a drive that is neither the library, the archive nor a camera card, looked
    for quickly (a few levels deep, a few seconds at most) and cached for a minute."""
    key = str(root)
    hit = _DRIVE_CACHE.get(key)
    if hit and time.time() - hit[0] < 60:
        return hit[1]
    out: list[dict] = []
    stop = time.time() + WALK_SECONDS
    base = len(root.parts)
    for dirpath, dirnames, filenames in os.walk(root, onerror=lambda _e: None):
        if time.time() > stop or len(out) >= 500:
            break
        if len(Path(dirpath).parts) - base >= WALK_DEPTH:
            dirnames[:] = []
        dirnames[:] = [d for d in dirnames if not d.startswith(".") and d not in NOT_CONTENT]
        for name in filenames:
            if name.startswith("._") or Path(name).suffix.lower() not in VIDEO_EXTS:
                continue
            with contextlib.suppress(OSError):
                st = os.stat(os.path.join(dirpath, name))
                out.append(
                    {
                        "name": name,
                        "folder": str(Path(dirpath).relative_to(root)),
                        "size": st.st_size,
                        "captured_at": datetime.fromtimestamp(st.st_mtime).isoformat(
                            timespec="seconds"
                        ),
                    }
                )
    _DRIVE_CACHE[key] = (time.time(), out)
    return out


def other_volumes(cfg: Config, skip: set[Path]) -> list[Path]:
    """Plugged-in drives we can read that are not the library, archive or a camera card.
    Time Machine and system volumes refuse a listing or are named com.apple.*, so they drop out."""
    out = []
    if not cfg.volumes_dir.is_dir():
        return out
    for vol in sorted(cfg.volumes_dir.iterdir()):
        if vol in skip or vol.name.startswith((".", "com.apple")) or vol.is_symlink():
            continue
        try:
            names = os.listdir(vol)
        except OSError:
            continue
        if "Backups.backupdb" in names:
            continue
        out.append(vol)
    return out


def usage(vol: Path) -> dict:
    du = shutil.disk_usage(vol)
    return {"free": du.free, "total": du.total, "used": du.used}


def drives(cfg: Config, rows: list[dict] | None = None) -> list[dict]:
    """A tile per drive: library, archive and every camera card seen, plugged in or not."""
    rows = rows or []
    cfg.refresh_volumes()
    out = []
    for role, vol in (("library", cfg.library_volume), ("archive", cfg.archive_volume)):
        mine = [r for r in rows if r["where"] == role]
        d = {"role": role, "name": vol.name, "mounted": vol.is_dir(), "clips": len(mine)}
        d["bytes"] = sum(r.get("size") or 0 for r in mine)
        if d["mounted"]:
            d.update(usage(vol))
        out.append(d)
    try:
        seen = json.loads((cfg.state_dir / "mounts.json").read_text()).get("cards_seen") or {}
    except (OSError, json.JSONDecodeError):
        seen = {}
    plugged = {s.label: s.root for s in find_sources(cfg) if s.kind == "camera"}
    skip = {cfg.library_volume, cfg.archive_volume, *plugged.values()}
    for vol in other_volumes(cfg, skip):
        files = loose_videos(vol)
        if not files:
            continue  # a drive with no footage on it is not worth a tile
        d = {"role": "drive", "name": vol.name, "mounted": True, "files": files}
        d.update(usage(vol))
        out.append(d)
    if not (plugged or seen):
        return out
    index = Index(cfg.db_path)
    try:
        for name in sorted(set(plugged) | set(seen)):
            d = {
                "role": "card",
                "name": name,
                "mounted": name in plugged,
                "last_seen": seen.get(name),
            }
            if d["mounted"]:
                root = plugged[name]
                d.update(usage(root))
                d["files"] = card_files(cfg, root, index)
                d["photos"] = photos.card_photo_counts(cfg, index, root)
                d["hidden"] = max(0, d["used"] - visible_bytes(root))
            out.append(d)
    finally:
        index.close()
    return out


def mounted(cfg: Config) -> dict:
    """What is plugged in right now, without walking anything."""
    vols = cfg.volumes_dir
    return {
        "volumes": sorted(os.listdir(vols)) if vols.is_dir() else [],
        "library": cfg.library_volume.is_dir(),
        "archive": cfg.archive_volume.is_dir(),
        "cards": sorted(s.label for s in find_sources(cfg) if s.kind == "camera"),
    }


def auto_status(cfg: Config) -> dict:
    try:
        return json.loads((cfg.state_dir / "auto_status.json").read_text())
    except (OSError, json.JSONDecodeError):
        return {}


def previous_token(cfg: Config) -> str | None:
    """The last server's token, so a page left open keeps working after a restart (an update,
    the idle stop). The file is mode 600, like the link it holds."""
    try:
        token = url_file(cfg).read_text().strip().split("t=", 1)[1]
    except (OSError, IndexError):
        return None
    return token if re.fullmatch(r"[A-Za-z0-9_-]{20,64}", token) else None


class LibState:
    def __init__(self, cfg: Config):
        self.cfg = cfg
        self.token = previous_token(cfg) or secrets.token_urlsafe(18)
        self.code = code_stamp()
        self.last_seen = time.time()
        self.lock = threading.Lock()
        self._rows: list[dict] = []
        self.refresh()

    def refresh(self) -> list[dict]:
        self.cfg.refresh_volumes()  # a drive plugged in after the page started
        index = Index(self.cfg.db_path)
        try:
            rows = catalog(self.cfg, index)
        finally:
            index.close()
        with self.lock:
            self._rows = rows
        return rows

    def photo_rows(self) -> list[dict]:
        index = Index(self.cfg.db_path)
        try:
            return photos.catalog(self.cfg, index)
        finally:
            index.close()

    def rows(self) -> list[dict]:
        with self.lock:
            return list(self._rows)

    def by_id(self, clip_id: str) -> dict | None:
        return next((r for r in self.rows() if r["id"] == clip_id), None)

    def fill_thumbs(self) -> None:
        """Make thumbnails for clips that have none yet, then refresh so the page picks them up."""
        todo = [r for r in self.rows() if r["available"] and not r["thumb"]]
        if todo:
            make_thumbs(self.cfg, todo)
            self.refresh()


CHANGES = {  # what the page posts, and the change it asks for (changes.act)
    "/api/clips/meta": "edit",
    "/api/transcript": "transcript",
    "/api/clips/delete": "delete",
    "/api/clips/move": "move",
    "/api/photos/save": "photos-save",
    "/api/photos/delete": "photos-delete",
    "/api/card/decide": "card",
}


def make_handler(state: LibState):
    page = resources.files("footage").joinpath("ui/library.html")

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def _authed(self) -> bool:
            host = (self.headers.get("Host") or "").split(":")[0]
            if host not in ALLOWED_HOSTS:
                return False
            if self.headers.get("X-Footage-Token") == state.token:
                return True
            return f"t={state.token}" in (self.path.split("?", 1) + [""])[1]

        def _send(self, code: int, body: bytes, ctype="application/json") -> None:
            self.send_response(code)
            self.send_header("Content-Type", ctype)
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def _json(self, code: int, data) -> None:
            self._send(code, json.dumps(data, default=str).encode())

        def do_GET(self):  # noqa: N802
            state.last_seen = time.time()
            if not self._authed():
                return self._send(403, b"Open the link the footage command printed.", "text/plain")
            route = self.path.split("?", 1)[0]
            if route == "/":
                return self._send(200, page.read_bytes(), "text/html; charset=utf-8")
            if route == "/api/library":
                rows = state.refresh() if "fresh=1" in self.path else state.rows()
                public = [{k: v for k, v in r.items() if k != "path"} for r in rows]
                return self._json(
                    200,
                    {
                        "clips": public,
                        "drives": drives(state.cfg, rows),
                        "sections": list(SECTIONS),
                        "cameras": {
                            k: {f: v[f] for f in ("label", "card") if v.get(f)}
                            for k, v in state.cfg.cameras.items()
                        },
                        "status": auto_status(state.cfg),
                        "ask": state.cfg.ask_before_import,
                        "clears": state.cfg.clear_cards,
                        "photos": state.photo_rows(),
                    },
                )
            if route == "/api/ideas":
                return self._json(200, {"ideas": clipmeta.ideas(state.cfg)})
            if route == "/api/status":  # polled every few seconds: cheap, no card walking
                state.cfg.refresh_volumes()
                return self._json(
                    200,
                    {
                        "status": auto_status(state.cfg),
                        "mounted": mounted(state.cfg),
                        "code": state.code,
                    },
                )
            parts = route.strip("/").split("/")  # /media/<id>, /thumb/<id>, /transcript/<id>
            if len(parts) == 3 and parts[0] == "photo":  # /photo/<thumb|view|original>/<id>
                return self._photo(parts[1], parts[2])
            if len(parts) == 3 and parts[0] == "card":  # /card/<thumb|play|full>/<key>
                return self._take(parts[1], parts[2])
            if len(parts) == 2:
                kind, cid = parts
                row = state.by_id(cid)
                if row is None:
                    return self._send(404, b"", "text/plain")
                if kind == "media":
                    return send_file(self, Path(row["path"]))
                if kind == "thumb":
                    thumb = state.cfg.thumbs_dir / f"{cid}.jpg"
                    if thumb.is_file():
                        return self._send(200, thumb.read_bytes(), "image/jpeg")
                    return self._send(404, b"", "image/jpeg")
                if kind == "transcript":
                    return self._json(200, notes.transcript(state.cfg, cid) or {})
            return self._send(404, b"not found", "text/plain")

        def _take(self, kind: str, key: str):
            """A take on a plugged-in card, by the key the page was given, never by path."""
            index = Index(state.cfg.db_path)
            try:
                take = cards.all_takes(state.cfg, index).get(key)
            finally:
                index.close()
            if take is None:
                return self._send(404, b"", "text/plain")
            if kind == "play":
                return send_file(self, cards.preview(take["path"]))
            if kind == "full":
                return send_file(self, take["path"])
            if kind == "thumb":
                f = cards.thumb(state.cfg, take)
                if f.is_file():
                    return self._send(200, f.read_bytes(), "image/jpeg")
            return self._send(404, b"", "text/plain")

        def _photo(self, kind: str, pid: str):
            """A photo's thumbnail or large view (on the Mac), or its original (needs its drive).
            Only ids in the index, never a path from the request."""
            index = Index(state.cfg.db_path)
            try:
                row = next((r for r in index.photos() if r["id"] == pid), None)
            finally:
                index.close()
            if row is None:
                return self._send(404, b"", "text/plain")
            if kind in ("thumb", "view"):
                f = (photos.thumb_path if kind == "thumb" else photos.view_path)(state.cfg, pid)
                if not f.is_file():
                    photos.make_previews(state.cfg, pid, photos.original(state.cfg, row))
                if f.is_file():
                    return self._send(200, f.read_bytes(), "image/jpeg")
                return self._send(404, b"", "image/jpeg")
            if kind == "original":
                f = photos.original(state.cfg, row)
                if not f.is_file():
                    return self._send(404, b"Plug in the drive it lives on.", "text/plain")
                body = f.read_bytes()
                self.send_response(200)
                self.send_header("Content-Type", "application/octet-stream")
                self.send_header("Content-Disposition", f'attachment; filename="{f.name}"')
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
                return None
            return self._send(404, b"", "text/plain")

        def do_POST(self):  # noqa: N802
            """Changes from the page. Header token only (never the URL) and a JSON body, so a
            link or a form on another site can't make them."""
            state.last_seen = time.time()
            host = (self.headers.get("Host") or "").split(":")[0]
            if host not in ALLOWED_HOSTS or self.headers.get("X-Footage-Token") != state.token:
                return self._send(403, b"", "text/plain")
            if not (self.headers.get("Content-Type") or "").startswith("application/json"):
                return self._send(415, b"", "text/plain")
            try:
                n = int(self.headers.get("Content-Length") or 0)
                body = json.loads(self.rfile.read(min(n, 2_000_000)) or b"{}")
                if not isinstance(body, dict):
                    raise ValueError("expected an object")
                result = self._act(self.path.split("?", 1)[0], body)
            except (actions.NotPossible, ValueError, KeyError, TypeError) as e:
                return self._json(400, {"error": str(e)})
            if result is None:
                return self._send(404, b"not found", "text/plain")
            return self._json(200, result)

        def _act(self, route: str, body: dict):
            what = CHANGES.get(route)
            if what is None:
                return None
            result = changes.act(
                state.cfg, state.rows(), what, body, confirmed=body.get("confirmed") is True
            )
            if what in ("edit", "transcript", "delete", "move"):
                state.refresh()
            return result

    return Handler


def code_stamp() -> str:
    """Changes whenever the package's code does, so a page server started before an update is
    not reused after it."""
    files = sorted(Path(__file__).parent.glob("*.py"))
    return str(max(f.stat().st_mtime_ns for f in files)) + f"-{len(files)}"


def url_file(cfg: Config) -> Path:
    return cfg.state_dir / "library.url"


def running_url(cfg: Config) -> str | None:
    """The URL of a library server that is up right now and runs today's code, or None.
    (One from before an update is left to stop on its own; its tabs keep working until then.)"""
    import urllib.request

    try:
        url = url_file(cfg).read_text().strip()
        token = url.split("t=", 1)[1]
        req = urllib.request.Request(
            url.split("/?", 1)[0] + "/api/status", headers={"X-Footage-Token": token}
        )
        with urllib.request.urlopen(req, timeout=3) as r:
            return url if json.load(r).get("code") == code_stamp() else None
    except (OSError, IndexError, ValueError):
        return None


def open_library(cfg) -> int:
    """Open the library page in the browser, starting a server first if none is running.
    What the Footage app runs. The server stops itself after an idle hour."""
    import subprocess
    import sys

    url = running_url(cfg)
    if url is None:
        cfg.state_dir.mkdir(parents=True, exist_ok=True)
        with open(cfg.state_dir / "library.log", "a") as log:
            subprocess.Popen(
                [sys.executable, "-m", "footage.cli", "library"],
                stdout=log,
                stderr=log,
                stdin=subprocess.DEVNULL,
                start_new_session=True,
            )
        for _ in range(60):
            time.sleep(0.25)
            if url := running_url(cfg):
                break
    if url is None:
        print("The library didn't start. See ~/.footage/library.log", file=sys.stderr)
        return 1
    subprocess.run(["open", url], check=False)
    print(url)
    return 0


def serve(cfg: Config, port: int = 8770, on_ready=print) -> None:
    state = LibState(cfg)
    httpd = None
    for p in range(port, port + 20):
        try:
            httpd = ThreadingHTTPServer(("127.0.0.1", p), make_handler(state))
            break
        except OSError:
            continue
    if httpd is None:
        raise OSError(f"no free port between {port} and {port + 19}")
    url = f"http://127.0.0.1:{httpd.server_address[1]}/?t={state.token}"

    def reaper():
        while time.time() - state.last_seen < IDLE_SECONDS:
            time.sleep(15)
        httpd.shutdown()

    threading.Thread(target=reaper, daemon=True).start()
    threading.Thread(target=state.fill_thumbs, daemon=True).start()
    cfg.state_dir.mkdir(parents=True, exist_ok=True)
    marker = url_file(cfg)
    marker.write_text(url)
    marker.chmod(0o600)  # the token is the only lock on the page
    on_ready(url)
    try:
        httpd.serve_forever(poll_interval=0.5)
    finally:
        httpd.server_close()
        # the link stays on disk so the next server reuses its token; running_url() checks
        # that a server actually answers before anyone opens it
