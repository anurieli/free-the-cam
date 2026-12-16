import json
import subprocess

import pytest

from footage import (
    actions,
    auto,
    cards,
    execute,
    notes,
    photos,
    previews,
    published,
    recorded,
    scan,
    tagging,
)
from footage.hashing import fingerprint
from footage.index import Index
from footage.library import read_sidecar
from footage.libview import catalog

from .conftest import clip, place


def quiet(_msg):
    pass


def make_take(w, name, seed, title=None, part_of=None, project="Inbox", seconds=3):
    """A finished take, laid out the way the recording app does."""
    pack = w["mac"] / "Takes" / f"{project}.ftc"
    video = place(clip(seconds, seed), pack / "media" / f"{name}.mov")
    video.with_suffix(".WAV").write_bytes(b"RIFF mic " * 50)
    doc = pack / "takes" / f"{name}.json"
    doc.parent.mkdir(exist_ok=True)
    edit = {k: v for k, v in (("title", title), ("partOf", part_of)) if v}
    record = {"schema": "x/1", "started_at": "2026-01-02T10:00:00+00:00", "camera": "Desk Cam"}
    doc.write_text(json.dumps({"recording": record, "edit": edit}))
    return video


def rename(video, title):
    doc = video.parent.parent / "takes" / f"{video.stem}.json"
    doc.write_text(json.dumps({**json.loads(doc.read_text()), "edit": {"title": title}}))


def listed(w):
    return recorded.list_takes(w["cfg"], w["index"], w["mac"] / "Takes", quiet)


def everything(root):
    return {p: (p.stat().st_mtime, p.read_bytes()) for p in root.rglob("*") if p.is_file()}


def note_for(_clip, _text, _sheet):
    return {"title": "A title from the pictures", "summary": "Someone talks."}


def describe(w):
    recorded.describe(w["cfg"], w["index"], quiet, lambda *_a, **_k: None, note_for)


def test_takes_are_listed_where_they_are_with_no_copy(world):
    w = world
    one = make_take(w, "REC_1", 21, title="My first")
    make_take(w, "REC_2", 22)
    make_take(w, "REC_3", 23, part_of="REC_1")  # a part, inside the first
    before = everything(w["mac"] / "Takes")
    assert listed(w) == 2
    describe(w)
    assert everything(w["mac"] / "Takes") == before  # only ever read
    assert auto.inbox_clips(w["cfg"]) == [] and w["index"].clips() == []
    assert w["index"].paths_for(fingerprint(one)) == []  # Delete can never find it
    data = {c["take"]: c for c in published.clips(w["cfg"], w["index"])["clips"]}
    assert set(data) == {"REC_1", "REC_2"}
    first = data["REC_1"]
    assert first["where"] == "recorder" and first["file"] == str(one) and first["preview"]
    assert first["title"] == "My first" and first["thumbnail"] and first["device"] == "desk-cam"
    assert data["REC_2"]["title"] == "A title from the pictures"
    row = next(r for r in catalog(w["cfg"], w["index"]) if r["name"] == "REC_1.mov")
    assert row["available"] and row["title"] == "My first" and row["where"] == "recorder"


def test_a_second_look_reads_no_video_and_follows_renames_moves_and_removals(world, monkeypatch):
    w = world
    one, two = make_take(w, "REC_1", 24, title="Old name"), make_take(w, "REC_2", 25)
    listed(w)
    describe(w)
    cid = fingerprint(two)
    monkeypatch.setattr(recorded, "fingerprint", lambda _p: pytest.fail("read a video again"))
    rename(one, "New name")
    two.unlink()
    assert listed(w) == 1
    (c,) = published.clips(w["cfg"], w["index"])["clips"]
    assert c["title"] == "New name"
    assert not previews.has_preview(w["cfg"], cid)
    monkeypatch.undo()
    pack = one.parent.parent
    pack.rename(pack.with_name("Course.ftc"))  # its project was renamed
    assert listed(w) == 1
    (c,) = published.clips(w["cfg"], w["index"])["clips"]
    assert "Course.ftc" in c["file"] and c["preview"] and c["title"] == "New name"


def test_a_recordings_disk_that_is_out_loses_no_takes(world):
    w = world
    make_take(w, "REC_1", 26)
    listed(w)
    folder = w["mac"] / "Takes"
    folder.rename(w["mac"] / "away")
    assert listed(w) == 0 and len(w["index"].takes()) == 1
    assert published.clips(w["cfg"], w["index"])["clips"] == []  # not here now
    (w["mac"] / "away").rename(folder)
    assert len(published.clips(w["cfg"], w["index"])["clips"]) == 1


def test_a_take_is_never_deleted_from_the_library_and_filing_it_copies(world):
    w = world
    cfg = w["cfg"]
    video = make_take(w, "REC_1", 27, title="Keeper")
    st = video.stat()
    cid = fingerprint(video)
    w["index"].cache_hash(video, st.st_size, st.st_mtime, cid)  # an old scan of the Mac saw it
    listed(w)
    describe(w)
    before = everything(w["mac"] / "Takes")

    def rows():
        return {r["id"]: r for r in catalog(cfg, w["index"])}

    with pytest.raises(actions.NotPossible, match="belongs to the app"):
        actions.delete(cfg, w["index"], [cid], rows(), w["trash"])
    with pytest.raises(actions.NotPossible, match="not on a card"):
        actions.move(cfg, w["index"], [cid], rows(), "card:CARD01", w["trash"])
    (done,) = actions.move(cfg, w["index"], [cid], rows(), "library", w["trash"])
    assert done["ok"], done
    (row,) = w["index"].clips()
    filed = cfg.library_root / row["rel_path"]
    assert fingerprint(filed) == cid and filed.with_suffix(".WAV").is_file()
    side = read_sidecar(filed)
    assert side["title"] == "Keeper" and side["take"]["camera"] == "Desk Cam"
    (c,) = published.clips(cfg, w["index"])["clips"]
    assert c["where"] == "library" and c["take"] == "REC_1"  # one clip, not two
    assert everything(w["mac"] / "Takes") == before and w["trashed"] == []

    # deleting the filed copy leaves the take, and it is listed on its own again
    actions.delete(cfg, w["index"], [cid], rows(), w["trash"])
    assert everything(w["mac"] / "Takes") == before
    assert all("Takes" not in str(p) for p in w["trashed"])
    (c,) = published.clips(cfg, w["index"])["clips"]
    assert c["where"] == "recorder" and c["file"] == str(video)
    assert previews.catch_up(cfg, w["index"], quiet)["made"] == 1


def test_a_filed_take_plays_from_the_take_while_the_drive_is_out(world, tmp_path):
    w = world
    video = make_take(w, "REC_1", 28)
    listed(w)
    rows = {r["id"]: r for r in catalog(w["cfg"], w["index"])}
    actions.move(w["cfg"], w["index"], list(rows), rows, "library", w["trash"])
    w["drive"].rename(tmp_path / "unplugged")
    (c,) = published.clips(w["cfg"], w["index"])["clips"]
    assert c["file"] == str(video)


def test_broken_records_and_a_failing_description_do_not_lose_the_list(world):
    w = world
    video = make_take(w, "REC_1", 29)
    docs = video.parent.parent / "takes"
    (docs / "REC_bad.json").write_text("{not json")
    (docs / "REC_odd.json").write_text('["a list"]')

    def fail(*_a):
        raise OSError("no space")

    assert recorded.sync(w["cfg"], w["mac"] / "Takes", quiet, fail) == 1
    index = Index(w["cfg"].db_path)
    assert len(index.takes()) == 1
    index.close()


def test_a_hand_edited_title_stays_until_the_take_is_renamed(world):
    w = world
    video = make_take(w, "REC_1", 30, title="From the app")
    listed(w)
    describe(w)
    cid = fingerprint(video)
    tagging.save_note(w["cfg"], cid, {**notes.note(w["cfg"], cid), "title": "By hand"})
    listed(w)
    assert notes.note(w["cfg"], cid)["title"] == "By hand"
    rename(video, "Renamed")
    listed(w)
    assert notes.note(w["cfg"], cid)["title"] == "Renamed"


# --- nothing here can remove a take, whatever led to it ------------------------------------------


def file_copy(w, video):
    """File a listed take on the library drive, as the page does."""
    rows = {r["id"]: r for r in catalog(w["cfg"], w["index"])}
    (done,) = actions.move(w["cfg"], w["index"], [fingerprint(video)], rows, "library", w["trash"])
    assert done["ok"], done


@pytest.mark.parametrize("filed", [False, True])
def test_a_scan_and_its_plan_never_see_a_take(world, filed):
    w = world  # the recordings folder is in Downloads, which a scan looks through
    video = make_take(w, "REC_1", 31)
    listed(w)
    if filed:
        file_copy(w, video)
    assert not [e for e in scan.scan(w["cfg"], w["index"], quiet)["entries"] if "REC" in e.path]


@pytest.mark.parametrize(
    "action,category",
    [("archive", "new"), ("trash", "duplicate"), ("trash", "new"), ("file", "unfiled")],
)
def test_an_old_saved_plan_cannot_remove_a_take(world, action, category):
    w = world
    video = make_take(w, "REC_1", 32)
    listed(w)
    file_copy(w, video)
    (row,) = w["index"].clips()
    before = everything(w["mac"] / "Takes")
    item = {
        "path": str(video),
        "id": fingerprint(video),
        "size": video.stat().st_size,
        "kind": "mac",
        "source": "Takes",
        "category": category,
        "action": action,
        "dest": "2026/elsewhere/REC_1.mov",
        "duplicate_of": str(w["cfg"].library_root / row["rel_path"]),
        "captured_at": "2026-01-02T10:00:00",
        "device": "desk-cam",
        "duration": 3,
    }
    plan = {"items": [item], "settings": {"trash_imported_mac_files": True, "clear_cards": True}}
    out = execute.run(plan, w["cfg"], w["index"], trash=w["trash"], delete=w["trash"])
    assert out["status"] == "done", out
    assert everything(w["mac"] / "Takes") == before and w["trashed"] == []


def test_recordings_kept_on_a_card_are_never_cleared_or_imported(world):
    w = world
    w["mac"] = w["card"]
    video = make_take(w, "REC_1", 33)
    photo = video.parent.parent / "cache" / "room.jpg"
    photo.parent.mkdir()
    photo.write_bytes(b"a picture")
    listed(w)
    file_copy(w, video)
    before = everything(w["card"] / "Takes")
    assert auto.clear_cards(w["cfg"], w["index"], quiet) == []
    assert list(photos.walk_photos(w["card"])) == []
    assert cards.all_takes(w["cfg"], w["index"]) == {}
    assert everything(w["card"] / "Takes") == before


def test_delete_leaves_parts_moved_projects_and_other_spellings_alone(world, tmp_path):
    w = world
    cfg, index = w["cfg"], w["index"]
    video = make_take(w, "REC_1", 34)
    listed(w)
    file_copy(w, video)
    cid = fingerprint(video)
    twin = make_take(w, "REC_2", 34, part_of="REC_1")  # a part is never in the list
    link = tmp_path / "link"
    link.symlink_to(video.parent)  # a path that doesn't say .ftc
    for p in (video, twin, link / video.name):
        index.cache_hash(p, p.stat().st_size, p.stat().st_mtime, cid)
    index.remove_take(str(video))  # and the list is out of date
    before = everything(w["mac"] / "Takes")
    actions.delete(cfg, index, [cid], {}, w["trash"])
    assert everything(w["mac"] / "Takes") == before
    stale = {"id": cid, "where": "mac", "path": str(video), "name": video.name, "size": 1}
    with pytest.raises(actions.NotPossible, match="belongs to the app"):
        actions.delete(cfg, index, [cid], {cid: stale}, w["trash"])
    with pytest.raises(actions.NotPossible):
        actions.trash_with_files(video, w["trash"], sidecar=False)
    assert everything(w["mac"] / "Takes") == before


# --- titles, labels and one failing take -------------------------------------------------------


def test_moving_a_take_keeps_a_title_set_here(world):
    w = world
    video = make_take(w, "REC_1", 35, title="From the app")
    listed(w)
    describe(w)
    cid = fingerprint(video)
    tagging.save_note(w["cfg"], cid, {**notes.note(w["cfg"], cid), "title": "By hand"})
    video.parent.parent.rename(w["mac"] / "Takes" / "Course.ftc")
    listed(w)
    assert notes.note(w["cfg"], cid)["title"] == "By hand"


def test_clearing_the_name_in_the_app_clears_it_here(world):
    w = world
    video = make_take(w, "REC_1", 36, title="Oops")
    listed(w)
    describe(w)
    rename(video, "")
    listed(w)
    (c,) = published.clips(w["cfg"], w["index"])["clips"]
    assert c["title"] is None


def test_a_camera_clip_brought_into_the_app_is_still_the_cameras(world):
    w = world
    video = make_take(w, "REC_1", 37, title="DJI_0004", seconds=5)
    cid = fingerprint(video)
    cam = place(video, w["card"] / "DCIM" / "DJI_001" / "DJI_0004.MP4")
    auto.pull(w["cfg"], w["index"], quiet)
    auto.push(w["cfg"], w["index"], quiet)
    assert fingerprint(cam) == cid
    tagging.save_note(w["cfg"], cid, {"title": "A good title"})
    listed(w)
    (c,) = published.clips(w["cfg"], w["index"])["clips"]
    assert c["take"] is None and c["title"] == "A good title"
    video.unlink()
    listed(w)
    (c,) = published.clips(w["cfg"], w["index"])["clips"]
    assert c["take"] is None


def test_one_take_that_fails_does_not_stop_the_next(world, monkeypatch):
    w = world
    make_take(w, "REC_1", 38)
    make_take(w, "REC_2", 39)
    listed(w)
    real = tagging.make_sheet
    stuck = w["index"].takes()[0]["id"]

    def sheet(cfg, cid, *rest):
        if cid == stuck:
            raise subprocess.TimeoutExpired("ffmpeg", 1)
        return real(cfg, cid, *rest)

    monkeypatch.setattr(tagging, "make_sheet", sheet)
    describe(w)
    assert len(list(notes.notes_dir(w["cfg"]).glob("*.json"))) == 1


def test_a_take_renamed_while_it_is_described_gets_the_new_name(world):
    w = world
    video = make_take(w, "REC_1", 40, title="Old")
    listed(w)

    def slow(*_a):
        rename(video, "New")
        listed(w)  # not held up by the describing
        return {"title": "x", "summary": "y"}

    recorded.describe(w["cfg"], w["index"], quiet, lambda *_a, **_k: None, slow)
    assert notes.note(w["cfg"], fingerprint(video))["title"] == "New"
