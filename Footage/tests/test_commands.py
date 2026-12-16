"""What another app can do with the library: read it all, and change it only with a confirm."""

import json
from pathlib import Path
from types import SimpleNamespace

import pytest

from footage import actions, auto, cards, cli, libview, notes, photos, published, room, tagging
from footage.hashing import fingerprint
from footage.recorded import sync

from .conftest import clip, place
from .test_auto import put_card_clip
from .test_libview import filed_clip
from .test_photos import put_photo


def quiet(_m):
    pass


@pytest.fixture
def run(world, monkeypatch, capsys):
    """Runs the real command line against the made-up world, trash included."""
    w = world
    monkeypatch.setattr(cli.config, "load", lambda: w["cfg"])
    for mod, name in (
        (actions, "delete"),
        (actions, "move"),
        (cards, "decide"),
        (photos, "delete"),
    ):
        real = getattr(mod, name)
        monkeypatch.setattr(
            mod, name, lambda *a, real=real, **k: real(*a, **{**k, "trash": w["trash"]})
        )

    def go(*argv):
        capsys.readouterr()
        code = cli.main(list(argv))
        return code, json.loads(capsys.readouterr().out)

    return go


def one(run, cid):
    return next(c for c in run("clips", "--json")[1]["clips"] if c["id"] == cid)


def files(w):
    """Every file on the made-up drives, to prove a refusal touched nothing."""
    return sorted(
        str(p) for d in ("card", "drive", "archive") for p in w[d].rglob("*") if p.is_file()
    )


def test_clips_say_everything_the_grid_shows(world, run):
    cid, _ = filed_clip(world)
    c = one(run, cid)
    assert c["title"] == "Harvest plan" and c["summary"] == "Planning a dawn shoot."
    assert c["topics"] == ["farm"] and c["sections"] == [] and c["tags"] == []
    assert c["status"] is None and c["idea"] is None and c["used_in"] == []
    assert c["has_transcript"] and c["speech"] and c["size"] > 0
    data = run("clips", "--json")[1]
    assert data["schema"] == "footage.clips/1" and "B-roll" in data["sections"]
    note = {**notes.note(world["cfg"], cid), "used_in": ["REC_1"]}
    notes.save_note(world["cfg"], cid, note)
    assert one(run, cid)["used_in"] == ["REC_1"]
    run("edit", cid, "--add-tag", "x")
    assert one(run, cid)["used_in"] == ["REC_1"]  # an edit never loses it


def test_clips_kept_on_a_card_or_left_in_place_are_listed_apart(world, run):
    cid, _ = filed_clip(world)
    left = place(clip(5, 7), world["mac"] / "kept_here.mp4")
    world["cfg"].plans_dir.mkdir(parents=True, exist_ok=True)
    item = {"id": "leftid", "path": str(left), "kind": "mac", "category": "other", "action": "skip"}
    (world["cfg"].plans_dir / "p.json").write_text(json.dumps({"status": "done", "items": [item]}))
    data = run("clips", "--json")[1]
    assert [c["id"] for c in data["clips"]] == [cid]
    assert [(c["id"], c["where"], c["file"]) for c in data["elsewhere"]] == [
        ("leftid", "mac", str(left))
    ]
    assert run("move", cid, "--to", "card:CARD01", "--confirmed")[0] == 0
    data = run("clips", "--json")[1]
    assert data["clips"] == []
    card = next(c for c in data["elsewhere"] if c["id"] == cid)
    assert card["where"] == "card" and card["drive"] == "CARD01" and card["title"] == "Harvest plan"


def test_edit_changes_the_note_and_the_sidecar(world, run):
    cid, _ = filed_clip(world)
    code, out = run(
        "edit",
        cid,
        "--title",
        "Dawn",
        "--status",
        "edit",
        "--add-tag",
        "farm",
        "--add-section",
        "broll",
    )
    assert code == 0 and out["notes"][cid]["sections"] == ["B-roll"]
    c = one(run, cid)
    assert (c["title"], c["status"], c["tags"], c["sections"]) == (
        "Dawn",
        "edit",
        ["farm"],
        ["B-roll"],
    )
    side = json.loads(Path(c["file"]).with_suffix(".json").read_text())
    assert side["title"] == "Dawn" and side["sections"] == ["B-roll"]
    run("edit", cid, "--remove-section", "B-roll", "--status", "")
    assert one(run, cid)["sections"] == [] and one(run, cid)["status"] is None
    assert "sections" not in json.loads(Path(c["file"]).with_suffix(".json").read_text())


def test_edit_refuses_nonsense(world, run):
    cid, _ = filed_clip(world)
    for argv in (
        ("edit", "nope", "--title", "x"),
        ("edit", cid, "--status", "wrong"),
        ("edit", cid, "--add-section", "No such shelf"),
    ):
        code, out = run(*argv)
        assert code == 1 and out["error"]
    assert one(run, cid)["title"] == "Harvest plan"


def test_a_section_set_by_hand_survives_a_resort_and_a_late_description(world, run):
    cfg = world["cfg"]
    cid, _ = filed_clip(world)
    run("edit", cid, "--add-section", "Drone")
    rows = libview.catalog(cfg, world["index"])
    sort = lambda batch: {r["id"]: ["B-roll"] for r in batch}  # noqa: E731
    tagging.backfill(cfg, rows, quiet, resort=True, sort=sort)
    assert one(run, cid)["sections"] == ["Drone"]


def test_a_clip_in_the_inbox_can_be_edited_and_is_still_described_after(world, run):
    cfg = world["cfg"]
    put_card_clip(world)
    cid = auto.pull(cfg, world["index"], log=quiet)[0]["id"]
    assert run("edit", cid, "--title", "Mine", "--add-tag", "keep")[0] == 0
    made = lambda *_a: {"title": "Theirs", "summary": "What it shows."}  # noqa: E731
    auto._describe(cfg, quiet, made)
    c = one(run, cid)
    assert (c["title"], c["summary"], c["tags"]) == ("Mine", "What it shows.", ["keep"])
    before = files(world)
    for argv in (("delete", cid, "--confirmed"), ("move", cid, "--to", "archive", "--confirmed")):
        code, out = run(*argv)
        assert code == 1 and "waiting to be filed" in out["error"]
    assert files(world) == before and len(auto.inbox_clips(cfg)) == 1


def test_nothing_moves_or_goes_without_the_confirm(world, run):
    cid, card_clip = filed_clip(world)
    photo = put_photo(world)
    photos.pull(world["cfg"], world["index"], quiet)
    pid = fingerprint(photo)
    other = put_card_clip(world, seed=2, name="DJI_20261119101900_0009_D.MP4")
    takes = cards.all_takes(world["cfg"], world["index"])
    key = next(k for k, t in takes.items() if t["path"] == other)
    before = files(world)
    for argv in (
        ("delete", cid),
        ("move", cid, "--to", "archive"),
        ("photos", "--delete", pid),
        ("card", "--delete", key),
        ("card", "--keep", key, "--delete", key),
    ):
        code, out = run(*argv)
        assert code == 1 and "confirm" in out["error"], argv
    assert files(world) == before and world["trashed"] == []
    assert photos.catalog(world["cfg"], world["index"])


def test_move_archives_with_the_same_proofs_as_the_page(world, run, monkeypatch):
    cid, _ = filed_clip(world)
    old = Path(one(run, cid)["file"])
    code, out = run("move", cid, "--to", "archive", "--confirmed")
    assert code == 0 and out["done"][0]["ok"]
    c = one(run, cid)
    assert c["where"] == "archive" and fingerprint(Path(c["file"])) == cid and not old.exists()
    assert old in world["trashed"]
    # a copy that does not check out never costs the old one
    monkeypatch.setattr(actions, "copy_verified", lambda *_a, **_k: None)
    monkeypatch.setattr(actions, "fingerprint", lambda *_a, **_k: "wrong")
    out = run("move", cid, "--to", "library", "--confirmed")[1]
    assert out["done"][0]["ok"] is False and Path(c["file"]).exists()


def test_delete_goes_to_the_trash_and_needs_the_drive(world, run):
    cid, _ = filed_clip(world)
    away = world["drive"].with_name("away")
    hidden = world["cfg"].state_dir / "away"
    world["drive"].rename(hidden)
    code, out = run("delete", cid, "--confirmed")
    assert code == 1 and "not plugged in" in out["error"] and world["trashed"] == []
    hidden.rename(world["drive"])
    assert not away.exists()
    assert run("delete", cid, "--confirmed")[0] == 0
    assert run("clips", "--json")[1]["clips"] == [] and world["trashed"]


def test_a_take_is_never_moved_or_deleted_by_a_command(world, run, tmp_path):
    folder = tmp_path / "Recordings"
    movie = place(clip(5, 9), folder / "Day.ftc" / "media" / "REC_1.mov")
    (folder / "Day.ftc" / "edits").mkdir(parents=True)
    (folder / "Day.ftc" / "takes").mkdir()
    for d in ("edits", "takes"):
        (folder / "Day.ftc" / d / "REC_1.json").write_text("{}")
    sync(world["cfg"], folder, log=quiet, only_list=True)
    rows = run("clips", "--json")[1]["clips"]
    if not rows:
        pytest.fail("the take was not listed")
    cid = rows[0]["id"]
    code, out = run("delete", cid, "--confirmed")
    assert code == 1 and "Delete it there" in out["error"]
    assert run("move", cid, "--to", "archive", "--confirmed")[0] == 0  # filed as a copy
    assert movie.exists() and world["trashed"] == []


def test_transcripts_read_search_and_correct(world, run):
    cid, _ = filed_clip(world)
    lines = run("transcript")[1]["transcripts"][cid]
    assert lines[0]["start"] == 1.0 and "harvest" in lines[0]["text"]
    assert run("transcript", cid, "--line=0:We film the olives")[0] == 0
    assert run("transcript", cid)[1]["transcripts"][cid][0]["text"] == "We film the olives"
    assert list(run("transcript")[1]["transcripts"]) == [cid]  # not the kept original
    assert run("transcript", cid, "--line=7:x")[0] == 1
    # A line can start with a dash, hold a colon, or have no number, and the answer is still JSON.
    for words in ("-ish", "--confirmed", "at 10:30: we film", "-a: b"):
        assert run("transcript", cid, f"--line=0:{words}")[0] == 0
        said = run("transcript", cid)[1]["transcripts"][cid]
        assert said[0]["text"] == words
    for bad in ("no number", "x:y"):
        code, out = run("transcript", cid, f"--line={bad}")
        assert code == 1 and out["error"]
    assert run("transcript", "../library")[1]["transcripts"] == {}


def test_photos_come_out_and_are_saved_and_deleted(world, run, monkeypatch, tmp_path):
    put_photo(world)
    pid = photos.pull(world["cfg"], world["index"], quiet)[0]["id"]
    p = run("photos", "--json")[1]["photos"][0]
    assert p["id"] == pid and all(Path(p[k]).is_file() for k in ("thumbnail", "view", "file"))
    monkeypatch.setattr(Path, "home", lambda: tmp_path / "home")
    assert run("photos", "--save", pid, "--folder", "Day one")[1]["folder"].endswith("Day one")
    assert run("photos", "--delete", pid, "--confirmed")[0] == 0
    assert run("photos")[1]["photos"] == []


def test_drives_say_what_is_on_the_card_and_what_the_import_does(world, run, monkeypatch):
    world["cfg"].ask_before_import = True
    put_card_clip(world)
    auto.write_status(world["cfg"], running=True, last="copying", done=["Copied 1"])
    quick = run("drives", "--quick")[1]
    assert quick["import"]["running"] and quick["mounted"]["cards"] == ["CARD01"] and quick["ask"]
    data = run("drives", "--json")[1]
    card = next(d for d in data["drives"] if d["role"] == "card")
    take = card["files"][0]
    assert (
        take["status"] == "new" and take["play"].endswith(".LRF") and Path(take["file"]).is_file()
    )
    started = []
    monkeypatch.setattr(auto, "start_run", started.append)
    assert run("card", "--keep", take["key"])[1]["kept"] == 1 and started
    assert run("card", "--delete", take["key"], "--confirmed")[0] == 0
    assert not Path(take["file"]).exists()


def test_the_app_opens_when_it_is_here_and_the_page_when_it_is_not(world, monkeypatch):
    asked, pages = [], []
    code = {"open": 0}

    def fake(cmd, **_k):
        asked.append(cmd)
        return SimpleNamespace(returncode=code["open"])

    monkeypatch.setattr(room.subprocess, "run", fake)
    page = lambda c: pages.append(c) or 0  # noqa: E731
    assert room.open_room(world["cfg"], ["CARD 01", "Big & Co"], page=page) == 0
    # in the background: the app may be recording, so it decides itself when to come forward
    assert asked == [["open", "-g", "freethecam://library?plugged=CARD+01&plugged=Big+%26+Co"]]
    room.open_room(world["cfg"], page=page)
    assert asked[-1] == ["open", "freethecam://library"] and pages == []
    code["open"] = 1  # nothing on this Mac answers to the link
    assert room.open_room(world["cfg"], ["CARD01"], page=page) == 0 and len(pages) == 1


def test_published_is_quick_about_progress(world):
    """Asked every few seconds while an import runs: never walks a card."""
    assert published.progress(world["cfg"])["import"] == {}


def test_a_clip_says_which_videos_it_is_in(world, run):
    cid, _ = filed_clip(world)
    before = files(world)
    side = next(p for p in world["drive"].rglob("*.json") if cid in p.read_text())

    def used(*argv):
        return run("used", cid, "--json", *argv)

    assert used("--video", "REC_1", "--title", "My take", "--on") == (
        0,
        {"used_in": {cid: [{"id": "REC_1", "title": "My take"}]}},
    )
    used("--video", "REC_2", "--on")
    used("--video", "REC_1", "--title", "A better name", "--on")  # listed once, renamed
    want = [{"id": "REC_1", "title": "A better name"}, {"id": "REC_2"}]
    c = one(run, cid)
    assert c["used_in"] == want and c["title"] == "Harvest plan"
    assert json.loads(side.read_text())["used_in"] == want
    assert notes.for_sidecar(world["cfg"], cid)["used_in"] == want  # for a clip filed later
    # It comes back from the sidecar, and an edit or a new description never loses it.
    (world["cfg"].state_dir / "notes" / f"{cid}.json").unlink()
    assert notes.note_from_sidecar(json.loads(side.read_text()))["used_in"] == want
    notes.save_note(world["cfg"], cid, {"title": "x", "used_in": want})
    run("edit", cid, "--add-tag", "y")
    assert one(run, cid)["used_in"] == want and json.loads(side.read_text())["used_in"] == want

    assert used("--video", "REC_1", "--off")[1]["used_in"][cid] == [{"id": "REC_2"}]
    assert used("--video", "REC_1", "--off")[0] == 0  # twice is fine
    used("--video", "REC_2", "--off")
    assert one(run, cid)["used_in"] == [] and json.loads(side.read_text())["used_in"] == []
    assert files(world) == before
    assert run("used", "nope", "--video", "REC_1", "--on") == (1, {"error": "no clip nope"})
    assert used("--video", " ", "--on")[0] == 1
    # A name some other program wrote stays.
    notes.save_note(world["cfg"], cid, {"used_in": ["An old name"]})
    assert used("--video", "REC_3", "--on")[1]["used_in"][cid] == ["An old name", {"id": "REC_3"}]
