import http.client
import json
import threading
from http.server import ThreadingHTTPServer
from pathlib import Path

import pytest

from footage import actions, auto, clipmeta, libview, notes, search
from footage.config import Config, find_volume
from footage.hashing import fingerprint
from footage.library import read_sidecar

from .test_libview import filed_clip


def rows_of(w):
    return {r["id"]: r for r in libview.catalog(w["cfg"], w["index"])}


def lib_path(w, cid):
    return Path(rows_of(w)[cid]["path"])


@pytest.fixture
def real_find_volume(monkeypatch):
    import footage.config as cfgmod

    monkeypatch.setattr(cfgmod, "find_volume", find_volume)


# --- the drive bug: a drive plugged in after the page started ---------------------------------


def test_a_drive_plugged_in_later_is_found_by_name(tmp_path, real_find_volume):
    vols = tmp_path / "Volumes"
    vols.mkdir()
    cfg = Config(
        state_dir=tmp_path / "s",
        volumes_dir=vols,
        library_volume=vols / "Drive",  # not plugged in when the page started
        library_volume_name="Drive",
        archive_volume=vols / "Arc",
        archive_volume_name="Arc",
    )
    assert not cfg.library_volume.is_dir()
    (vols / "Drive (2)").mkdir()  # mounts with a suffix, later
    cfg.refresh_volumes()
    assert cfg.library_volume == vols / "Drive (2)"


def test_page_status_sees_a_drive_plugged_in_after_start(world, real_find_volume):
    w = world
    vols = w["cfg"].volumes_dir
    w["cfg"].library_volume = vols / "Late"
    w["cfg"].library_volume_name = "Late"
    state = libview.LibState(w["cfg"])
    assert not libview.drives(state.cfg)[0]["mounted"]
    (vols / "Late (2)").mkdir()
    assert libview.drives(state.cfg)[0]["mounted"]


def test_other_drive_with_videos_gets_a_tile(world):
    w = world
    other = w["cfg"].volumes_dir / "Some SSD"
    (other / "shoots").mkdir(parents=True)
    (other / "shoots" / "a.mp4").write_bytes(b"x" * 10)
    (w["cfg"].volumes_dir / "Empty SSD").mkdir()
    libview._DRIVE_CACHE.clear()
    tiles = {d["name"]: d for d in libview.drives(w["cfg"])}
    assert tiles["Some SSD"]["role"] == "drive"
    assert tiles["Some SSD"]["files"][0]["name"] == "a.mp4"
    assert "Empty SSD" not in tiles


# --- tags, status, idea -----------------------------------------------------------------------


def test_tags_status_idea_land_in_note_and_sidecar_and_survive(world):
    w = world
    cid, _ = filed_clip(w)
    path = lib_path(w, cid)
    clipmeta.edit(w["cfg"], cid, path, fields={"status": "edit", "idea": "my-idea"})
    clipmeta.edit(w["cfg"], cid, path, add_tags=["B-roll", "b-roll", " Dawn  shoot "])
    saved = notes.note(w["cfg"], cid)
    assert saved["tags"] == ["B-roll", "Dawn shoot"]
    assert saved["status"] == "edit" and saved["idea"] == "my-idea"
    assert saved["title"] == "Harvest plan"  # untouched
    side = read_sidecar(path)
    assert side["tags"] == ["B-roll", "Dawn shoot"] and side["clip_status"] == "edit"
    assert side["status"] == "inbox"  # the sidecar's own status is left alone
    clipmeta.edit(w["cfg"], cid, path, remove_tags=["b-roll"], fields={"status": ""})
    side = read_sidecar(path)
    assert side["tags"] == ["Dawn shoot"] and "clip_status" not in side
    with pytest.raises(ValueError):
        clipmeta.edit(w["cfg"], cid, path, fields={"status": "bogus"})
    # a lost Mac note comes back from the sidecar
    assert notes.note_from_sidecar(side)["tags"] == ["Dawn shoot"]


def test_search_filters_by_tag_status_and_idea(world):
    w = world
    cid, _ = filed_clip(w)
    clipmeta.edit(w["cfg"], cid, None, add_tags=["B-roll"], fields={"status": "later"})
    rows = libview.catalog(w["cfg"], w["index"])
    assert search.search(rows, "", tags=["b-roll"])
    assert not search.search(rows, "", tags=["other"])
    assert search.search(rows, "", status="later")
    assert not search.search(rows, "", status="none")
    assert search.search(rows, "", idea="none")
    out = search.result(w["cfg"], rows[0], "")
    assert out["tags"] == ["B-roll"] and out["status"] == "later"


def test_ideas_are_read_from_the_configured_folder(world, tmp_path):
    w = world
    assert clipmeta.ideas(w["cfg"]) == []
    root = tmp_path / "ideas"
    (root / "big-one").mkdir(parents=True)
    (root / "big-one" / "index.md").write_text('---\ntitle: "The big one"\n---\n')
    (root / "big-one" / "part").mkdir()
    (root / "big-one" / "part" / "index.md").write_text("# Part two\n")
    (root / "_drafts").mkdir()
    (root / "_drafts" / "index.md").write_text("x")
    w["cfg"].ideas_dir = root
    assert clipmeta.ideas(w["cfg"]) == [
        {"slug": "big-one", "title": "The big one"},
        {"slug": "big-one/part", "title": "Part two"},
    ]


def test_an_idea_keeps_its_slug_when_its_folder_moves_between_idea_folders(world, tmp_path):
    w = world
    new, doing = tmp_path / "00-ideas", tmp_path / "01-in-progress"
    for root, name in ((new, "first"), (new, "second"), (doing, "third")):
        (root / name).mkdir(parents=True)
        (root / name / "index.md").write_text(f"# {name.title()}\n")
    w["cfg"].ideas_dirs = [new, doing, tmp_path / "not-there"]
    assert [i["slug"] for i in clipmeta.ideas(w["cfg"])] == ["first", "second", "third"]
    (new / "second").rename(doing / "second")  # the idea moved on a stage
    assert [i["slug"] for i in clipmeta.ideas(w["cfg"])] == ["first", "second", "third"]
    # the same slug under two roots is one idea, and ideas_dir still counts
    (new / "third").mkdir()
    (new / "third" / "index.md").write_text("# Third again\n")
    w["cfg"].ideas_dir = new
    assert [i["slug"] for i in clipmeta.ideas(w["cfg"])].count("third") == 1
    w["cfg"].ideas_dir = tmp_path  # holds the others: never "00-ideas/first" beside "first"
    assert sorted(i["slug"] for i in clipmeta.ideas(w["cfg"])) == ["first", "second", "third"]


def test_transcript_edit_keeps_original_and_timings(world):
    w = world
    cid, _ = filed_clip(w)
    clipmeta.edit_transcript(w["cfg"], cid, lib_path(w, cid), {"0": "We film the harvest at dawn"})
    t = notes.transcript(w["cfg"], cid)
    assert t["segments"][0]["text"] == "We film the harvest at dawn"
    assert t["segments"][0]["start"] == 1.0 and t["text"] == "We film the harvest at dawn"
    orig = notes.transcripts_dir(w["cfg"]) / f"{cid}.orig.json"
    assert "should film" in orig.read_text()
    assert read_sidecar(lib_path(w, cid))["transcript"]["segments"][0]["text"].startswith("We film")
    with pytest.raises(ValueError):
        clipmeta.edit_transcript(w["cfg"], cid, None, {"5": "nope"})


# --- delete and move --------------------------------------------------------------------------


def test_delete_trashes_clip_and_files_and_tombstones(world):
    w = world
    cid, card_clip = filed_clip(w)
    path = lib_path(w, cid)
    assert path.with_suffix(".WAV").exists() and path.with_suffix(".json").exists()
    done = actions.delete(w["cfg"], w["index"], [cid], rows_of(w), trash=w["trash"])
    assert [d["id"] for d in done] == [cid]
    trashed = {p.name for p in w["trashed"]}
    assert {path.name, path.with_suffix(".WAV").name, path.with_suffix(".json").name} <= trashed
    assert not path.exists()
    assert cid in w["index"].tombstoned()
    assert cid not in {r["id"] for r in w["index"].clips()}
    # deleted from everywhere: the copy still on the card went to the Trash too
    assert not card_clip.exists() and card_clip in w["trashed"]
    assert not card_clip.with_suffix(".WAV").exists()
    # and a copy of the same clip on a card later is never pulled again
    from .test_auto import put_card_clip

    put_card_clip(w)
    assert auto.pull(w["cfg"], w["index"], log=lambda _m: None) == []


def test_delete_does_nothing_when_the_drive_is_unplugged(world):
    w = world
    cid, _ = filed_clip(w)
    rows = rows_of(w)
    w["cfg"].library_volume = w["cfg"].library_volume.parent / "gone"
    with pytest.raises(actions.NotPossible, match="not plugged in"):
        actions.delete(w["cfg"], w["index"], [cid], rows, trash=w["trash"])
    assert w["trashed"] == [] and cid not in w["index"].tombstoned()


def test_move_to_archive_checks_copy_then_trashes_library_copy(world):
    w = world
    cid, _ = filed_clip(w)
    path = lib_path(w, cid)
    done = actions.move(w["cfg"], w["index"], [cid], rows_of(w), "archive", trash=w["trash"])
    assert done[0]["ok"], done
    dest = w["cfg"].archive_root / rows_of(w)[cid]["rel_path"]
    assert fingerprint(dest) == cid and dest.with_suffix(".WAV").exists()
    assert read_sidecar(dest)["status"] == "archive"
    assert read_sidecar(dest)["title"] == "Harvest plan"
    assert not path.exists() and path in w["trashed"]
    row = next(r for r in w["index"].clips() if r["id"] == cid)
    assert row["location"] == "archive"
    # and back
    done = actions.move(w["cfg"], w["index"], [cid], rows_of(w), "library", trash=w["trash"])
    assert done[0]["ok"] and fingerprint(path) == cid and not dest.exists()


def test_move_keeps_library_copy_when_the_check_fails(world, monkeypatch):
    w = world
    cid, _ = filed_clip(w)
    path = lib_path(w, cid)
    real = actions.fingerprint

    def lying(p, *a, **k):
        return "bad" if w["cfg"].archive_root in Path(p).parents and k.get("nocache") else real(p)

    monkeypatch.setattr(actions, "fingerprint", lying)
    monkeypatch.setattr(actions, "copy_verified", lambda *a, **k: None)
    done = actions.move(w["cfg"], w["index"], [cid], rows_of(w), "archive", trash=w["trash"])
    assert not done[0]["ok"]
    assert path.exists() and w["trashed"] == []
    assert next(r for r in w["index"].clips() if r["id"] == cid)["location"] == "library"


def test_move_needs_both_drives(world):
    w = world
    cid, _ = filed_clip(w)
    rows = rows_of(w)
    w["cfg"].archive_volume = w["cfg"].archive_volume.parent / "gone"
    with pytest.raises(actions.NotPossible, match="not plugged in"):
        actions.move(w["cfg"], w["index"], [cid], rows, "archive", trash=w["trash"])


# --- the page's change endpoints ---------------------------------------------------------------


def post(port, path, body, token, ctype="application/json"):
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
    headers = {"Content-Type": ctype}
    if token:
        headers["X-Footage-Token"] = token
    conn.request("POST", path, body=json.dumps(body), headers=headers)
    r = conn.getresponse()
    return r.status, json.loads(r.read() or b"null")


def test_post_needs_header_token_json_and_confirm(world):
    w = world
    cid, _ = filed_clip(w)
    state = libview.LibState(w["cfg"])
    httpd = ThreadingHTTPServer(("127.0.0.1", 0), libview.make_handler(state))
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    port = httpd.server_address[1]
    try:
        meta = {"ids": [cid], "add_tags": ["B-roll"]}
        assert post(port, "/api/clips/meta", meta, None)[0] == 403
        assert post(port, f"/api/clips/meta?t={state.token}", meta, None)[0] == 403
        assert post(port, "/api/clips/meta", meta, state.token, "text/plain")[0] == 415
        code, out = post(port, "/api/clips/meta", meta, state.token)
        assert code == 200 and out["notes"][cid]["tags"] == ["B-roll"]
        code, out = post(port, "/api/clips/delete", {"ids": [cid]}, state.token)
        assert code == 400 and "confirm" in out["error"]
        code, _ = post(
            port, "/api/clips/meta", {"ids": [cid, cid], "set": {"title": "x"}}, state.token
        )
        assert code == 400
    finally:
        httpd.shutdown()
        httpd.server_close()


def test_move_to_card_keeps_it_there_and_back(world):
    w = world
    cid, card_clip = filed_clip(w)
    lib = lib_path(w, cid)
    card_name = w["card"].name
    auto.clear_cards(w["cfg"], w["index"], log=lambda _m: None)  # card cleared as usual
    assert not card_clip.exists()
    done = actions.move(
        w["cfg"], w["index"], [cid], rows_of(w), f"card:{card_name}", trash=w["trash"]
    )
    assert done[0]["ok"], done
    assert fingerprint(card_clip) == cid  # back where the camera wrote it
    assert card_clip.with_suffix(".WAV").exists()
    assert not lib.exists() and lib in w["trashed"]
    row = rows_of(w)[cid]
    assert row["where"] == "card" and row["available"] and row["title"] == "Harvest plan"
    # the card is never cleared of a clip you chose to keep there, and it isn't pulled again
    assert auto.clear_cards(w["cfg"], w["index"], log=lambda _m: None) == []
    assert card_clip.exists()
    assert auto.pull(w["cfg"], w["index"], log=lambda _m: None) == []
    tiles = {d["name"]: d for d in libview.drives(w["cfg"])}
    assert tiles[card_name]["files"][0]["status"] == "kept"
    # and back to the library drive, with a sidecar rebuilt from the notes
    done = actions.move(w["cfg"], w["index"], [cid], rows_of(w), "library", trash=w["trash"])
    assert done[0]["ok"], done
    assert fingerprint(lib) == cid and read_sidecar(lib)["title"] == "Harvest plan"
    assert not card_clip.exists()


def test_move_to_a_card_that_is_not_plugged_in_does_nothing(world):
    w = world
    cid, _ = filed_clip(w)
    with pytest.raises(actions.NotPossible, match="not plugged in"):
        actions.move(w["cfg"], w["index"], [cid], rows_of(w), "card:NOPE", trash=w["trash"])
    assert lib_path(w, cid).exists()
