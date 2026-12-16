import http.client
import json
import threading

from footage import plan as planlib
from footage.scan import scan
from footage.server import State, make_handler

from .conftest import clip, place


def start(world):
    from http.server import ThreadingHTTPServer

    place(clip(5, 1), world["mac"] / "DJI_20261011171153_0005_D.MP4")
    plan = planlib.build(
        scan(world["cfg"], world["index"], log=lambda _m: None), world["cfg"], set()
    )
    state = State(world["cfg"], plan)
    httpd = ThreadingHTTPServer(("127.0.0.1", 0), make_handler(state))
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    return httpd, state


def call(port, method, path, headers=None, body=None):
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
    conn.request(method, path, body=json.dumps(body) if body else None, headers=headers or {})
    r = conn.getresponse()
    return r.status, r.read()


def test_token_and_host_are_required(world):
    httpd, state = start(world)
    port = httpd.server_address[1]
    try:
        assert call(port, "GET", "/api/state")[0] == 403
        assert call(port, "POST", "/api/approve", body={})[0] == 403
        evil = {"Host": "evil.example", "X-Footage-Token": state.token}
        assert call(port, "GET", "/api/state", headers=evil)[0] == 403
        ok = {"X-Footage-Token": state.token}
        status, body = call(port, "GET", "/api/state", headers=ok)
        assert status == 200 and json.loads(body)["plan"]["status"] == "draft"
        assert call(port, "GET", f"/?t={state.token}")[0] == 200
    finally:
        httpd.shutdown()
        httpd.server_close()


def test_bad_decision_is_rejected(world):
    httpd, state = start(world)
    port = httpd.server_address[1]
    try:
        path = state.plan["items"][0]["path"]
        status, _ = call(
            port,
            "POST",
            "/api/decisions",
            headers={"X-Footage-Token": state.token},
            body={"actions": {path: "nuke"}},
        )
        assert status == 400
    finally:
        httpd.shutdown()
        httpd.server_close()


def test_media_streams_plan_items_only_with_ranges(world):
    httpd, state = start(world)
    port = httpd.server_address[1]
    tok = {"X-Footage-Token": state.token}
    try:
        status, body = call(port, "GET", "/media/0", headers={**tok, "Range": "bytes=0-99"})
        assert status == 206 and len(body) == 100
        assert call(port, "GET", "/media/0")[0] == 403  # no token
        assert call(port, "GET", "/media/99", headers=tok)[0] == 404
        assert call(port, "GET", "/media/..%2F..%2Fetc%2Fpasswd", headers=tok)[0] == 404
    finally:
        httpd.shutdown()
        httpd.server_close()
