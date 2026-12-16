"""Choosing takes on the card before anything is copied."""

import fcntl
import http.client
import json
import shutil
import subprocess
import threading
from http.server import ThreadingHTTPServer

import pytest

from footage import auto, cards, libview
from footage.actions import NotPossible

from .test_auto import put_card_clip

A, B, C = (f"DJI_2026111910150{n}_000{n}_D.MP4" for n in (1, 2, 3))


def quiet(_m):
    pass


@pytest.fixture
def card(world):
    world["cfg"].ask_before_import = True
    world["paths"] = {n: put_card_clip(world, seed=i, name=n) for i, n in enumerate((A, B, C), 1)}
    return world


def keys(w):
    return {t["name"]: t["key"] for t in cards.all_takes(w["cfg"], w["index"]).values()}


def statuses(w):
    return {t["name"]: t["status"] for t in cards.all_takes(w["cfg"], w["index"]).values()}


def decide(w, keep=(), drop=()):
    k = keys(w)
    return cards.decide(
        w["cfg"], w["index"], [k[n] for n in keep], [k[n] for n in drop], trash=w["trash"]
    )


def run(w, told=None):
    tell = told.append if told is not None else quiet
    auto.run(w["cfg"], log=quiet, tell=tell, describe_fn=lambda: None)


def files_of(p):
    return [p.with_suffix(e) for e in (".MP4", ".WAV", ".LRF")]


def test_nothing_is_copied_or_removed_until_you_choose(card):
    told: list[str] = []
    run(card, told)
    assert auto.inbox_clips(card["cfg"]) == [] and card["index"].clips() == []
    assert all(f.exists() for p in card["paths"].values() for f in files_of(p))
    assert set(statuses(card).values()) == {"new"}
    assert any("3 new takes on the card" in t for t in told)


def test_kept_take_imports_deleted_one_goes_to_trash_and_the_rest_wait(card):
    out = decide(card, keep=[A], drop=[B])
    assert out["kept"] == 1 and [d["name"] for d in out["deleted"]] == [B] and not out["failed"]
    assert set(files_of(card["paths"][B])) == set(card["trashed"])  # with its audio and preview
    run(card)
    assert [r["original_name"] for r in card["index"].clips()] == [A]
    assert not card["paths"][A].exists()  # filed, checked, then cleared as before
    assert all(f.exists() for f in files_of(card["paths"][C]))  # not chosen: untouched
    assert statuses(card) == {C: "new"}
    assert card["index"].keep_choices() == set()


def test_a_short_take_imports_if_you_kept_it(card):
    name = "DJI_20261119101600_0009_D.MP4"
    put_card_clip(card, seed=9, seconds=2, name=name)
    decide(card, keep=[name])
    assert [m["name"] for m in auto.pull(card["cfg"], card["index"], log=quiet)] == [name]


def test_deleting_a_take_already_on_the_mac_removes_both_copies(card):
    auto.pull(card["cfg"], card["index"], log=quiet, everything=True)
    assert statuses(card)[A] == "waiting"
    decide(card, drop=[A])
    assert not card["paths"][A].exists()
    assert sorted(m["name"] for _d, m in auto.inbox_clips(card["cfg"])) == [B, C]
    run(card)
    assert A not in {r["original_name"] for r in card["index"].clips()}


def test_a_take_put_back_from_the_trash_is_asked_about_again(card):
    auto.pull(card["cfg"], card["index"], log=quiet, everything=True)
    src = card["paths"][A]
    spare = card["cfg"].state_dir / "spare.mp4"
    shutil.copy2(src, spare)
    decide(card, drop=[A])
    shutil.copy2(spare, src)
    assert statuses(card)[A] == "new"


def test_a_filed_take_is_refused_and_nothing_else_is_touched(card):
    auto.pull(card["cfg"], card["index"], log=quiet, everything=True)
    auto.push(card["cfg"], card["index"], log=quiet)
    other = put_card_clip(card, seed=8, name="DJI_20261119101700_0010_D.MP4")
    with pytest.raises(NotPossible, match="already in the library"):
        decide(card, drop=[other.name, A])
    assert card["trashed"] == [] and other.exists()


def test_a_take_that_changed_since_it_was_shown_is_not_deleted(card):
    old = keys(card)[A]
    with open(card["paths"][A], "ab") as f:
        f.write(b"more")
    with pytest.raises(NotPossible, match="changed"):
        cards.decide(card["cfg"], card["index"], [], [old], trash=card["trash"])
    assert card["trashed"] == [] and card["paths"][A].exists()


def test_a_take_the_mac_copied_is_not_deleted_while_an_import_runs(card):
    auto.pull(card["cfg"], card["index"], log=quiet, everything=True)
    with open(card["cfg"].state_dir / "auto.lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        with pytest.raises(NotPossible, match="import is running"):
            decide(card, drop=[A])
    assert card["trashed"] == []


def test_a_take_can_not_be_kept_and_deleted(card):
    with pytest.raises(NotPossible):
        decide(card, keep=[A], drop=[A])
    assert card["trashed"] == []


def test_a_trash_failure_is_reported_and_the_others_still_go(card):
    def trash(p):
        if p.name == A:
            raise subprocess.CalledProcessError(1, "trash")
        card["trash"](p)

    k = keys(card)
    out = cards.decide(card["cfg"], card["index"], [], [k[A], k[B]], trash=trash)
    assert [f["name"] for f in out["failed"]] == [A] and [d["name"] for d in out["deleted"]] == [B]
    assert card["paths"][A].exists()


def test_page_plays_takes_by_key_and_deletes_only_after_a_confirm(card, monkeypatch):
    started = []
    monkeypatch.setattr(auto, "start_run", started.append)
    real = cards.decide
    monkeypatch.setattr(cards, "decide", lambda *a: real(*a, trash=card["trash"]))
    state = libview.LibState(card["cfg"])
    httpd = ThreadingHTTPServer(("127.0.0.1", 0), libview.make_handler(state))
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    ok = {"X-Footage-Token": state.token, "Content-Type": "application/json"}

    def call(method, path, body=None, headers=ok):
        conn = http.client.HTTPConnection("127.0.0.1", httpd.server_address[1], timeout=10)
        conn.request(method, path, json.dumps(body) if body is not None else None, headers)
        r = conn.getresponse()
        return r.status, r.read()

    try:
        data = json.loads(call("GET", "/api/library")[1])
        shown = next(d for d in data["drives"] if d["role"] == "card")["files"]
        assert data["ask"] and len(shown) == 3 and "path" not in shown[0]
        assert shown[0]["duration"] == pytest.approx(5, abs=0.2)
        k = {f["name"]: f["key"] for f in shown}
        assert call("GET", f"/card/play/{k[A]}")[1] == b"low res preview"
        assert call("GET", f"/card/full/{k[A]}")[1] == card["paths"][A].read_bytes()
        assert call("GET", f"/card/full/{k[A]}", headers={})[0] == 403
        assert call("GET", "/card/full/..%2F..%2Fetc%2Fpasswd")[0] == 404
        body = {"keep": [k[B]], "delete": [k[A]]}
        assert call("POST", "/api/card/decide", body)[0] == 400
        assert card["trashed"] == [] and started == []
        status, out = call("POST", "/api/card/decide", {**body, "confirmed": True})
        assert status == 200 and json.loads(out)["kept"] == 1
        assert not card["paths"][A].exists() and len(started) == 1
        assert statuses(card) == {B: "queued", C: "new"}
    finally:
        httpd.shutdown()
        httpd.server_close()
