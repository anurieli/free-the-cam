import http.client
import json
import threading
from http.server import ThreadingHTTPServer

from footage import auto, libview

from .conftest import clip, place
from .test_auto import put_card_clip


def call(port, path, headers=None):
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
    conn.request("GET", path, headers=headers or {})
    r = conn.getresponse()
    return r.status, r.read(), dict(r.getheaders())


def filed_clip(w):
    """One Osmo clip pulled and filed, with a transcript and a summary."""
    card_clip = put_card_clip(w)
    man = auto.pull(w["cfg"], w["index"], log=lambda _m: None)[0]
    cid = man["id"]
    tdir = w["cfg"].state_dir / "transcripts"
    tdir.mkdir(parents=True, exist_ok=True)
    seg = {"start": 1.0, "end": 3.0, "text": "We should film the harvest at dawn"}
    (tdir / f"{cid}.json").write_text(
        json.dumps({"text": seg["text"], "segments": [seg], "speech": True})
    )
    ndir = w["cfg"].state_dir / "notes"
    ndir.mkdir(parents=True, exist_ok=True)
    note = {"title": "Harvest plan", "summary": "Planning a dawn shoot.", "topics": ["farm"]}
    (ndir / f"{cid}.json").write_text(json.dumps(note))
    auto.push(w["cfg"], w["index"], log=lambda _m: None)
    return cid, card_clip


def test_catalog_lists_filed_clips_with_notes_and_left_ones(world):
    w = world
    cid, _ = filed_clip(w)
    left = place(clip(5, 7), w["mac"] / "kept_here.mp4")
    w["cfg"].plans_dir.mkdir(parents=True, exist_ok=True)
    item = {
        "id": "leftid",
        "path": str(left),
        "kind": "mac",
        "category": "other",
        "action": "skip",
        "duration": 5,
    }
    (w["cfg"].plans_dir / "p.json").write_text(json.dumps({"status": "done", "items": [item]}))
    rows = {r["id"]: r for r in libview.catalog(w["cfg"], w["index"])}
    assert rows[cid]["where"] == "library" and rows[cid]["available"]
    assert rows[cid]["title"] == "Harvest plan" and "harvest at dawn" in rows[cid]["text"]
    assert rows[cid]["thumb"]  # made at pull time from the Mac copy
    assert rows["leftid"]["where"] == "mac"


def test_server_needs_token_and_never_leaks_paths(world):
    w = world
    cid, _ = filed_clip(w)
    state = libview.LibState(w["cfg"])
    httpd = ThreadingHTTPServer(("127.0.0.1", 0), libview.make_handler(state))
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    port = httpd.server_address[1]
    ok = {"X-Footage-Token": state.token}
    try:
        assert call(port, "/api/library")[0] == 403
        evil = {"Host": "evil.example", **ok}
        assert call(port, "/api/library", headers=evil)[0] == 403
        status, body, _ = call(port, "/api/library", headers=ok)
        data = json.loads(body)
        assert status == 200 and [c["id"] for c in data["clips"]] == [cid]
        assert "path" not in data["clips"][0]
        status, body, hdrs = call(port, f"/media/{cid}", headers={**ok, "Range": "bytes=0-99"})
        assert status == 206 and len(body) == 100 and hdrs["Content-Type"] == "video/mp4"
        assert call(port, "/media/not-a-clip", headers=ok)[0] == 404
        assert call(port, "/media/..%2F..%2Fetc%2Fpasswd", headers=ok)[0] == 404
        status, body, _ = call(port, f"/transcript/{cid}", headers=ok)
        assert json.loads(body)["segments"][0]["start"] == 1.0
        assert call(port, f"/thumb/{cid}", headers=ok)[0] == 200
        assert call(port, f"/?t={state.token}")[0] == 200
    finally:
        httpd.shutdown()
        httpd.server_close()


def test_running_url_finds_a_live_server_and_ignores_a_dead_one(world):
    w = world
    assert libview.running_url(w["cfg"]) is None
    ready: list[str] = []
    t = threading.Thread(
        target=libview.serve,
        args=(w["cfg"],),
        kwargs={"port": 8790, "on_ready": ready.append},
        daemon=True,
    )
    t.start()
    for _ in range(100):
        if ready:
            break
        threading.Event().wait(0.05)
    url = ready[0]
    assert libview.running_url(w["cfg"]) == url
    assert oct(libview.url_file(w["cfg"]).stat().st_mode & 0o777) == "0o600"
    libview.url_file(w["cfg"]).write_text(url.replace("t=", "t=wrong"))
    assert libview.running_url(w["cfg"]) is None  # a stale or wrong token never counts


def test_drives_report_shows_each_drive_and_what_is_on_the_card(world):
    w = world
    cid, card_clip = filed_clip(w)  # filed on the library drive, still on the card
    new = put_card_clip(w, seed=9, name="DJI_20261120090000_0012_D.MP4")
    auto.note_mounts(w["cfg"])
    rows = libview.catalog(w["cfg"], w["index"])
    by = {d["role"]: d for d in libview.drives(w["cfg"], rows)}
    assert by["library"]["mounted"] and by["library"]["clips"] == 1
    card = by["card"]
    assert card["mounted"] and card["name"] == "CARD01" and card["last_seen"]
    status = {f["name"]: f["status"] for f in card["files"]}
    assert status == {card_clip.name: "safe", new.name: "new"}
    assert card["files"][0]["captured_at"].startswith("2026-11-19T10:15")
