"""The review page's local server. Bound to 127.0.0.1, every call carries a per-run token,
and it shuts itself down when idle so nothing is left running."""

from __future__ import annotations

import json
import secrets
import shutil
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from importlib import resources
from pathlib import Path

from . import execute, notes
from . import plan as planlib
from .config import Config
from .index import Index

IDLE_SECONDS = 30 * 60
AFTER_DONE_SECONDS = 10 * 60
ALLOWED_HOSTS = ("127.0.0.1", "localhost")


class State:
    def __init__(self, cfg: Config, plan: dict):
        self.cfg = cfg
        self.plan = plan
        self.token = secrets.token_urlsafe(18)
        self.lock = threading.Lock()
        self.progress: dict = {"bytes_done": 0, "bytes_total": 0}
        self.last_seen = time.time()
        self.done_at: float | None = None

    def snapshot(self) -> dict:
        # The executor mutates the plan from its own thread; copy it, retrying a torn read.
        for _ in range(5):
            try:
                with self.lock:
                    plan = json.loads(json.dumps(self.plan, default=str))
                    progress = dict(self.progress)
                break
            except RuntimeError:
                time.sleep(0.05)
        else:
            raise RuntimeError("plan kept changing while being read")
        vol = self.cfg.library_volume
        drive = {"name": vol.name, "mounted": vol.is_dir(), "free": None}
        if drive["mounted"]:
            drive["free"] = shutil.disk_usage(vol).free
        arc = self.cfg.archive_volume
        drive["archive"] = {"name": arc.name, "mounted": arc.is_dir(), "free": None}
        if arc.is_dir():
            drive["archive"]["free"] = shutil.disk_usage(arc).free
        clip_notes = {}
        for cid in {i["id"] for i in plan["items"]}:
            n = notes.note(self.cfg, cid)
            has_t = (notes.transcripts_dir(self.cfg) / f"{cid}.json").exists()
            if n or has_t:
                clip_notes[cid] = {**notes.validate_note(n or {}), "has_transcript": has_t}
        return {
            "plan": plan,
            "summary": planlib.summarize(plan),
            "progress": progress,
            "drive": drive,
            "notes": clip_notes,
        }


def send_file(handler: BaseHTTPRequestHandler, path: Path) -> None:
    """Stream a video file with Range support, for the pages' players."""
    if not path.is_file():
        handler.send_response(404)
        handler.send_header("Content-Length", "0")
        handler.end_headers()
        return None
    size = path.stat().st_size
    start, end = 0, size - 1
    rng = handler.headers.get("Range", "")
    if rng.startswith("bytes="):
        first, _, last = rng[6:].split(",")[0].partition("-")
        if first:
            start = int(first)
            end = min(int(last), size - 1) if last else min(start + 8_000_000, size - 1)
        elif last:
            start = max(size - int(last), 0)
    if start > end:
        handler.send_response(416)
        handler.send_header("Content-Range", f"bytes */{size}")
        handler.end_headers()
        return None
    ctype = "video/quicktime" if path.suffix.lower() == ".mov" else "video/mp4"
    handler.send_response(206 if rng else 200)
    handler.send_header("Content-Type", ctype)
    handler.send_header("Accept-Ranges", "bytes")
    handler.send_header("Content-Length", str(end - start + 1))
    if rng:
        handler.send_header("Content-Range", f"bytes {start}-{end}/{size}")
    handler.end_headers()
    try:
        with open(path, "rb") as f:
            f.seek(start)
            left = end - start + 1
            while left > 0:
                chunk = f.read(min(1 << 20, left))
                if not chunk:
                    break
                handler.wfile.write(chunk)
                left -= len(chunk)
    except (BrokenPipeError, ConnectionResetError):
        pass  # the player seeked or closed; normal
    return None


def make_handler(state: State):
    page = resources.files("footage").joinpath("ui/review.html").read_text()

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):  # keep the terminal quiet
            pass

        def _ok_origin(self) -> bool:
            host = (self.headers.get("Host") or "").split(":")[0]
            return host in ALLOWED_HOSTS

        def _authed(self) -> bool:
            if not self._ok_origin():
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

        def _body(self) -> dict:
            n = int(self.headers.get("Content-Length") or 0)
            return json.loads(self.rfile.read(n) or b"{}") if n else {}

        def do_GET(self):  # noqa: N802
            state.last_seen = time.time()
            if not self._authed():
                return self._send(403, b"Open the link the footage command printed.", "text/plain")
            route = self.path.split("?", 1)[0]
            if route == "/":
                return self._send(200, page.encode(), "text/html; charset=utf-8")
            if route == "/api/state":
                return self._json(200, state.snapshot())
            if route.startswith("/api/transcript/"):
                cid = route.rsplit("/", 1)[-1]
                if cid not in {i["id"] for i in state.plan["items"]}:
                    return self._json(404, {"error": "not in this plan"})
                return self._json(200, notes.transcript(state.cfg, cid) or {})
            if route.startswith("/media/"):
                return self._media(route.rsplit("/", 1)[-1])
            if route.startswith("/thumb/"):
                name = Path(route).name
                thumb = state.cfg.thumbs_dir / name
                if name.endswith(".jpg") and thumb.is_file():
                    return self._send(200, thumb.read_bytes(), "image/jpeg")
                return self._send(404, b"", "image/jpeg")
            return self._send(404, b"not found", "text/plain")

        def _media(self, n: str):
            """Stream one plan item to the page's video player. Only plan items, never a path."""
            try:
                item = state.plan["items"][int(n)]
            except (ValueError, IndexError):
                return self._send(404, b"", "text/plain")
            return send_file(self, Path(item["path"]))

        def do_POST(self):  # noqa: N802
            state.last_seen = time.time()
            if not self._authed():
                return self._json(403, {"error": "bad token"})
            route = self.path.split("?", 1)[0]
            try:
                body = self._body()
            except json.JSONDecodeError:
                return self._json(400, {"error": "bad json"})
            if route == "/api/decisions":
                try:
                    with state.lock:
                        planlib.apply_decisions(state.plan, body)
                        planlib.save(state.plan, state.cfg)
                except ValueError as e:
                    return self._json(400, {"error": str(e)})
                return self._json(200, state.snapshot())
            if route == "/api/approve":
                try:
                    with state.lock:
                        planlib.apply_decisions(state.plan, body)
                        state.plan["status"] = "approved"
                        state.plan["approved_at"] = time.strftime("%Y-%m-%dT%H:%M:%S")
                        planlib.save(state.plan, state.cfg)
                except ValueError as e:
                    return self._json(400, {"error": str(e)})
                threading.Thread(target=run_plan, args=(state,), daemon=True).start()
                return self._json(200, state.snapshot())
            if route == "/api/shutdown":
                self._json(200, {"ok": True})
                threading.Thread(target=self.server.shutdown, daemon=True).start()
                return None
            return self._json(404, {"error": "not found"})

    return Handler


def run_plan(state: State) -> None:
    index = Index(state.cfg.db_path)

    def progress(evt: dict) -> None:
        with state.lock:
            state.progress.update({k: v for k, v in evt.items() if k != "path"})
            if "path" in evt:
                state.progress["current"] = evt["path"]

    try:
        execute.run(state.plan, state.cfg, index, progress)
    except Exception as e:  # report, never swallow silently
        state.plan["status"] = "failed"
        state.plan["error"] = f"{type(e).__name__}: {e}"
    finally:
        with state.lock:
            planlib.save(state.plan, state.cfg)
        index.close()
        state.done_at = time.time()


def serve(cfg: Config, plan: dict, port: int = 8765, on_ready=print) -> None:
    state = State(cfg, plan)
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
        while True:
            time.sleep(15)
            idle = time.time() - state.last_seen
            running = state.plan.get("status") in ("approved", "running")
            if running:
                continue
            if (state.done_at and time.time() - state.done_at > AFTER_DONE_SECONDS) or (
                idle > IDLE_SECONDS
            ):
                httpd.shutdown()
                return

    threading.Thread(target=reaper, daemon=True).start()
    on_ready(url)
    try:
        httpd.serve_forever(poll_interval=0.5)
    finally:
        httpd.server_close()
