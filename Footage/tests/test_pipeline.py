import json
from pathlib import Path

import pytest

from footage import execute
from footage import plan as planlib
from footage.hashing import fingerprint
from footage.scan import scan

from .conftest import clip, place

DCIM = "DCIM/DJI_001"


def build(w):
    result = scan(w["cfg"], w["index"], log=lambda _m: None)
    return planlib.build(result, w["cfg"], w["index"].tombstoned())


def by_name(plan):
    return {Path(i["path"]).name: i for i in plan["items"]}


def run(w, plan, **kw):
    return execute.run(plan, w["cfg"], w["index"], trash=w["trash"], **kw)


def test_fingerprint_is_content_only(tmp_path):
    a = place(clip(5, 1), tmp_path / "a.mp4")
    b = place(clip(5, 1), tmp_path / "elsewhere" / "renamed.mp4")
    c = place(clip(5, 2), tmp_path / "c.mp4")
    assert fingerprint(a) == fingerprint(b) != fingerprint(c)


def test_plan_categories(world):
    w = world
    place(clip(5, 1), w["card"] / DCIM / "DJI_20261011171153_0005_D.MP4")
    place(clip(2, 2), w["card"] / DCIM / "DJI_20261011171200_0006_D.MP4")  # junk, too short
    place(clip(5, 1), w["mac"] / "DJI_20261011171153_0005_D.MP4")  # same bytes as the card
    place(clip(5, 3), w["mac"] / "funny-meme.mp4")  # not camera footage
    place(clip(5, 4), w["cfg"].library_root / "2026/2026-01-01_dji/DJI_x.MP4")
    place(clip(5, 4), w["mac"] / "old" / "DJI_x.MP4")  # already in the library
    place(clip(5, 5), w["drive"] / "Footage" / "Avata2" / "DJI_20250101120000_0001_D.MP4")

    plan = build(w)
    items = by_name(plan)
    card_clip = next(i for i in plan["items"] if i["kind"] == "camera" and i["duration"] > 4)
    assert card_clip["category"] == "incoming" and card_clip["action"] == "import"
    assert card_clip["dest"] == "2026/2026-10-11_card01/DJI_20261011171153_0005_D.MP4"
    assert items["DJI_20261011171200_0006_D.MP4"]["category"] == "junk"
    mac_copy = next(i for i in plan["items"] if i["kind"] == "mac" and i["id"] == card_clip["id"])
    assert mac_copy["category"] == "duplicate" and mac_copy["duplicate_of"] == card_clip["path"]
    assert items["funny-meme.mp4"]["category"] == "other"
    assert items["funny-meme.mp4"]["action"] == "archive"  # Downloads videos go to the archive
    assert items["DJI_x.MP4"]["category"] == "duplicate"
    avata = items["DJI_20250101120000_0001_D.MP4"]
    assert avata["category"] == "unfiled" and avata["dest"].startswith("2025/2025-01-01_avata2/")


def test_tombstoned_clips_are_hidden(world):
    w = world
    p = place(clip(5, 1), w["mac"] / "DJI_20261011171153_0005_D.MP4")
    w["index"].tombstone(fingerprint(p), "never", str(p))
    plan = build(w)
    assert plan["items"] == [] and plan["hidden_tombstoned"] == 1


def test_happy_path_copies_checks_then_clears(world):
    w = world
    mp4 = place(clip(5, 1), w["card"] / DCIM / "DJI_20261011171153_0005_D.MP4")
    wav = place(clip(5, 7), mp4.with_suffix(".WAV"))  # stands in for the mic audio
    lrf = place(clip(5, 8), mp4.with_suffix(".LRF"))
    mac = place(clip(5, 1), w["mac"] / "DJI_20261011171153_0005_D.MP4")
    plan = run(w, build(w))

    assert plan["status"] == "done"
    dest = w["cfg"].library_root / "2026/2026-10-11_card01/DJI_20261011171153_0005_D.MP4"
    assert fingerprint(dest) == fingerprint(clip(5, 1))
    assert fingerprint(dest.with_suffix(".WAV")) == fingerprint(clip(5, 7))
    assert not dest.with_suffix(".LRF").exists()  # previews are not imported
    side = json.loads(dest.with_suffix(".json").read_text())
    assert side["id"] == fingerprint(dest) and side["companions"] == [dest.with_suffix(".WAV").name]
    assert not mp4.exists() and not wav.exists() and not lrf.exists()
    assert mac in w["trashed"]  # duplicate of a verified import
    assert len(w["index"].clips()) == 1


def test_bad_copy_never_clears_anything_on_that_card(world, monkeypatch):
    w = world
    good = place(clip(5, 1), w["card"] / DCIM / "DJI_20261011171153_0005_D.MP4")
    bad = place(clip(5, 2), w["card"] / DCIM / "DJI_20261011171300_0007_D.MP4")
    bad_id = fingerprint(bad)
    real = execute.fingerprint

    def flaky(path, *a, **k):
        if Path(path).name.startswith("DJI_20261011171300_0007_D.MP4") and k.get("nocache"):
            return "0" * 32  # the copy on the library drive reads back wrong
        return real(path, *a, **k)

    monkeypatch.setattr(execute, "fingerprint", flaky)
    plan = run(w, build(w))
    status = {Path(p).name: r["status"] for p, r in plan["results"].items()}
    assert status[bad.name] == "failed"
    assert status[good.name] == "kept"
    assert good.exists() and bad.exists()
    assert not list(w["cfg"].library_root.rglob("*.part"))
    assert bad_id not in {c["id"] for c in w["index"].clips()}


def test_clear_card_off_leaves_card(world):
    w = world
    mp4 = place(clip(5, 1), w["card"] / DCIM / "DJI_20261011171153_0005_D.MP4")
    plan = build(w)
    planlib.apply_decisions(plan, {"settings": {"clear_cards": {"CARD01": False}}})
    plan = run(w, plan)
    assert mp4.exists()
    assert plan["results"][str(mp4)]["status"] == "verified"


def test_duplicate_kept_when_library_copy_is_damaged(world):
    w = world
    lib = place(clip(5, 4), w["cfg"].library_root / "2026/2026-01-01_dji/DJI_x.MP4")
    mac = place(clip(5, 4), w["mac"] / "DJI_x.MP4")
    plan = build(w)
    with open(lib, "r+b") as f:  # the library copy rots after the scan
        f.seek(100)
        f.write(b"\x00" * 16)
    plan = run(w, plan)
    assert mac.exists() and plan["results"][str(mac)]["status"] == "kept"


def test_filing_moves_within_library_drive(world):
    w = world
    loose = place(clip(5, 5), w["drive"] / "Footage" / "Avata2" / "DJI_20250101120000_0001_D.MP4")
    plan = build(w)
    planlib.apply_decisions(plan, {"actions": {str(loose): "file"}})
    plan = run(w, plan)
    dest = w["cfg"].library_root / "2025/2025-01-01_avata2/DJI_20250101120000_0001_D.MP4"
    assert not loose.exists() and dest.exists()
    assert plan["results"][str(loose)]["status"] == "filed"


def test_never_tombstones_and_skip_does_nothing(world):
    w = world
    a = place(clip(5, 1), w["mac"] / "DJI_20261011171153_0005_D.MP4")
    b = place(clip(5, 2), w["mac"] / "DJI_20261011171300_0007_D.MP4")
    plan = build(w)
    planlib.apply_decisions(plan, {"actions": {str(a): "never", str(b): "skip"}})
    run(w, plan)
    assert a.exists() and b.exists() and not w["trashed"]
    assert fingerprint(a) in w["index"].tombstoned()


def test_precheck_blocks_when_library_drive_missing(world):
    w = world
    place(clip(5, 1), w["mac"] / "DJI_20261011171153_0005_D.MP4")
    plan = build(w)
    w["cfg"].library_volume = w["cfg"].library_volume.parent / "gone"
    plan = run(w, plan)
    assert plan["status"] == "failed" and "not plugged in" in plan["error"]
    assert not w["trashed"]


def test_decisions_reject_unknown_options(world):
    w = world
    a = place(clip(5, 1), w["mac"] / "DJI_20261011171153_0005_D.MP4")
    plan = build(w)
    with pytest.raises(ValueError):
        planlib.apply_decisions(plan, {"actions": {str(a): "delete-everything"}})
    with pytest.raises(ValueError):
        planlib.apply_decisions(plan, {"actions": {"/not/in/plan.mp4": "import"}})
    plan["status"] = "done"
    with pytest.raises(ValueError):
        planlib.apply_decisions(plan, {})


def test_unreadable_file_is_listed_and_left_alone(world, monkeypatch):
    import errno

    from footage import scan as scanmod

    w = world
    flaky = place(clip(5, 1), w["card"] / DCIM / "DJI_20261011171153_0005_D.MP4")
    place(clip(5, 2), w["card"] / DCIM / "DJI_20261011171300_0007_D.MP4")
    real = scanmod.fingerprint

    def eio(path, *a, **k):
        if Path(path) == flaky:
            raise OSError(errno.EIO, "Input/output error")
        return real(path, *a, **k)

    monkeypatch.setattr(scanmod, "fingerprint", eio)
    plan = build(w)
    assert [u["path"] for u in plan["unreadable"]] == [str(flaky)]
    assert str(flaky) not in {i["path"] for i in plan["items"]}
    monkeypatch.undo()
    run(w, plan)
    assert flaky.exists()


def test_fingerprint_retries_a_passing_io_error(tmp_path, monkeypatch):
    import errno

    from footage import hashing

    p = place(clip(5, 1), tmp_path / "a.mp4")
    calls = {"n": 0}
    real = hashing._fingerprint

    def once_bad(*a):
        calls["n"] += 1
        if calls["n"] == 1:
            raise OSError(errno.EIO, "Input/output error")
        return real(*a)

    monkeypatch.setattr(hashing, "_fingerprint", once_bad)
    monkeypatch.setattr(hashing.time, "sleep", lambda _s: None)
    assert hashing.fingerprint(p) == real(p, None, False)


def test_editing_projects_are_left_alone(world):
    w = world
    proj = w["mac"] / "Shorts" / "ai-agents"
    (proj / "work" / "raw").mkdir(parents=True)
    raw = place(clip(5, 1), proj / "work" / "raw" / "DJI_20261011171153_0005_D.MP4")
    export = place(clip(5, 2), proj / "ai-agents.mp4")
    render = place(clip(5, 3), proj / "work" / "media" / "DJI_20261011171153_0005_D.vertical.mp4")
    loose = place(clip(5, 1), w["mac"] / "DJI_20261011171153_0005_D.MP4")  # same bytes as raw
    plan = build(w)
    items = {i["path"]: i for i in plan["items"]}
    for p in (raw, export, render):
        assert items[str(p)]["category"] == "project" and items[str(p)]["action"] == "skip"
    assert items[str(loose)]["category"] == "incoming"
    planlib.apply_decisions(plan, {"actions": {str(export): "import"}})
    run(w, plan)
    assert raw.exists() and export.exists() and render.exists()
    assert loose in w["trashed"]  # the loose copy was imported and verified
    assert (w["cfg"].library_root / items[str(export)]["dest"]).exists()


def test_archive_copies_to_the_archive_volume_then_clears(world):
    w = world
    dl = place(clip(5, 1), w["mac"] / "DJI_20260203040506_0013_D.MP4")
    drone = place(clip(5, 5), w["drive"] / "Footage" / "Drone" / "DJI_20260102030405_0001_D.MP4")
    plan = build(w)
    items = {i["path"]: i for i in plan["items"]}
    assert items[str(dl)]["action"] == "archive" and items[str(drone)]["action"] == "archive"
    plan = run(w, plan)
    a_root = w["cfg"].archive_root
    assert fingerprint(a_root / items[str(dl)]["dest"]) == fingerprint(clip(5, 1))
    assert fingerprint(a_root / items[str(drone)]["dest"]) == fingerprint(clip(5, 5))
    assert dl in w["trashed"] and drone in w["trashed"]
    assert {c["location"] for c in w["index"].clips()} == {"archive"}
    assert plan["results"][str(dl)]["status"] == "archived+trashed"


def test_delete_is_offered_everywhere_and_goes_to_trash(world):
    w = world
    proj = w["mac"] / "Shorts" / "x"
    (proj / "work").mkdir(parents=True)
    render = place(clip(5, 3), proj / "work" / "render.mp4")
    meme = place(clip(5, 2), w["mac"] / "funny-meme.mp4")
    plan = build(w)
    for i in plan["items"]:
        assert "trash" in i["options"]
    planlib.apply_decisions(plan, {"actions": {str(render): "trash", str(meme): "trash"}})
    run(w, plan)
    assert render in w["trashed"] and meme in w["trashed"]
    assert not list(w["cfg"].library_root.rglob("*.MP4")) and not w["index"].clips()


def test_archive_copy_failure_keeps_the_source(world, monkeypatch):
    w = world
    dl = place(clip(5, 1), w["mac"] / "DJI_20260203040506_0013_D.MP4")
    real = execute.fingerprint
    monkeypatch.setattr(
        execute,
        "fingerprint",
        lambda p, *a, **k: "0" * 32 if k.get("nocache") else real(p, *a, **k),
    )
    plan = run(w, build(w))
    assert dl.exists() and not w["trashed"]
    assert plan["results"][str(dl)]["status"] == "failed"
