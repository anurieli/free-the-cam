import json
import shutil
from pathlib import Path

from footage import auto
from footage.hashing import fingerprint

from .conftest import clip, place

DCIM = "DCIM/DJI_001"


def put_card_clip(w, seed=1, seconds=5, name="DJI_20261119101500_0008_D.MP4"):
    p = place(clip(seconds, seed), w["card"] / DCIM / name)
    wav = p.with_suffix(".WAV")
    wav.write_bytes(b"RIFF fake mic audio " * 50)
    p.with_suffix(".LRF").write_bytes(b"low res preview")
    return p


def test_pull_copies_to_inbox_and_leaves_card(world):
    w = world
    card_clip = put_card_clip(w)
    got = auto.pull(w["cfg"], w["index"], log=lambda _m: None)
    assert len(got) == 1
    man = got[0]
    folder = auto.inbox_dir(w["cfg"]) / man["id"]
    assert fingerprint(folder / card_clip.name) == fingerprint(card_clip) == man["id"]
    assert (folder / "DJI_20261119101500_0008_D.WAV").exists()
    assert not (folder / "DJI_20261119101500_0008_D.LRF").exists()  # previews are never kept
    assert card_clip.exists() and card_clip.with_suffix(".WAV").exists()  # card untouched
    # a second plug-in pulls nothing new
    assert auto.pull(w["cfg"], w["index"], log=lambda _m: None) == []


def test_pull_skips_junk_and_kept(world):
    w = world
    put_card_clip(w, seed=2, seconds=2, name="DJI_20261119101600_0009_D.MP4")  # under 4 s
    assert auto.pull(w["cfg"], w["index"], log=lambda _m: None) == []


def test_push_files_into_library_and_empties_inbox(world):
    w = world
    card_clip = put_card_clip(w)
    auto.pull(w["cfg"], w["index"], log=lambda _m: None)
    pushed = auto.push(w["cfg"], w["index"], log=lambda _m: None)
    assert len(pushed) == 1
    dest = w["cfg"].library_root / "2026/2026-11-19_card01/DJI_20261119101500_0008_D.MP4"
    assert dest.exists() and fingerprint(dest) == fingerprint(card_clip)
    assert dest.with_suffix(".WAV").exists()
    side = json.loads(dest.with_suffix(".json").read_text())
    assert side["original_source"] == str(card_clip) and side["companions"] == [
        "DJI_20261119101500_0008_D.WAV"
    ]
    assert auto.inbox_clips(w["cfg"]) == []
    assert {r["id"] for r in w["index"].clips()} == {side["id"]}
    assert card_clip.exists()  # clearing the card stays on the review page
    # plugging the card in again pulls nothing: it is already kept
    assert auto.pull(w["cfg"], w["index"], log=lambda _m: None) == []


def test_push_waits_for_the_library_drive(world):
    w = world
    put_card_clip(w)
    auto.pull(w["cfg"], w["index"], log=lambda _m: None)
    shutil.rmtree(w["drive"])  # library drive unplugged
    assert auto.push(w["cfg"], w["index"], log=lambda _m: None) == []
    assert len(auto.inbox_clips(w["cfg"])) == 1


def test_push_keeps_inbox_copy_when_check_fails(world, monkeypatch):
    w = world
    put_card_clip(w)
    auto.pull(w["cfg"], w["index"], log=lambda _m: None)

    def bad_copy(*_a, **_k):
        raise ValueError("copy does not match the original")

    monkeypatch.setattr(auto, "copy_verified", bad_copy)
    assert auto.push(w["cfg"], w["index"], log=lambda _m: None) == []
    assert len(auto.inbox_clips(w["cfg"])) == 1


def test_run_does_both_steps_and_notifies(world):
    w = world
    put_card_clip(w)
    told: list[str] = []
    auto.run(w["cfg"], log=lambda _m: None, tell=told.append, describe_fn=lambda: None)
    assert auto.inbox_clips(w["cfg"]) == []
    assert any("Copied 1 new clips" in t for t in told)
    assert any("Filed 1 clips" in t for t in told)
    assert any("Cleared 1 clips" in t for t in told)
    assert not any((w["card"] / DCIM).glob("*.MP4"))  # moved: on the library drive, off the card


def test_agent_plist_runs_on_mount(world):
    pl = auto.agent_plist(world["cfg"], "/x/footage")
    assert pl["StartOnMount"] is True and pl["ProgramArguments"] == ["/x/footage", "auto"]
    assert Path(pl["StandardOutPath"]).name == "auto.log"
    assert pl["ProcessType"] == "Standard"  # Background clamps CPU, transcripts crawl


def test_pull_ignores_old_leave_choices_now_the_card_auto_clears(world):
    w = world
    card_clip = put_card_clip(w)
    w["cfg"].plans_dir.mkdir(parents=True)
    item = {"id": fingerprint(card_clip), "kind": "camera", "action": "skip"}
    plan = {"status": "done", "items": [item]}
    (w["cfg"].plans_dir / "p.json").write_text(json.dumps(plan))
    assert len(auto.pull(w["cfg"], w["index"], log=lambda _m: None)) == 1


def filed(w, **kw):
    card_clip = put_card_clip(w, **kw)
    auto.pull(w["cfg"], w["index"], log=lambda _m: None)
    auto.push(w["cfg"], w["index"], log=lambda _m: None)
    return card_clip


def test_clear_removes_card_clip_and_its_files_once_safe_on_library_drive(world):
    w = world
    card_clip = filed(w)
    junk = put_card_clip(w, seed=3, seconds=2, name="DJI_20261119101700_0011_D.MP4")
    cleared = auto.clear_cards(w["cfg"], w["index"], log=lambda _m: None)
    assert [c["name"] for c in cleared] == [card_clip.name]
    for ext in (".MP4", ".WAV", ".LRF"):
        assert not card_clip.with_suffix(ext).exists()
    dest = w["cfg"].library_root / "2026/2026-11-19_card01" / card_clip.name
    assert dest.exists() and dest.with_suffix(".WAV").exists()  # the library copy is untouched
    assert junk.exists()  # never filed, so never cleared
    assert auto.clear_cards(w["cfg"], w["index"], log=lambda _m: None) == []


def test_clear_keeps_card_clip_when_library_drive_copy_is_damaged(world):
    w = world
    card_clip = filed(w)
    dest = w["cfg"].library_root / "2026/2026-11-19_card01" / card_clip.name
    with open(dest, "r+b") as f:
        f.seek(100)
        f.write(b"XXXX")
    logs: list[str] = []
    assert auto.clear_cards(w["cfg"], w["index"], log=logs.append) == []
    assert card_clip.exists() and any("did not check out" in m for m in logs)


def test_clear_keeps_card_clip_when_its_audio_is_not_on_library_drive(world):
    w = world
    card_clip = filed(w)
    (w["cfg"].library_root / "2026/2026-11-19_card01" / card_clip.with_suffix(".WAV").name).unlink()
    assert auto.clear_cards(w["cfg"], w["index"], log=lambda _m: None) == []
    assert card_clip.exists() and card_clip.with_suffix(".WAV").exists()


def test_clear_does_nothing_with_the_library_drive_unplugged(world):
    w = world
    card_clip = filed(w)
    shutil.rmtree(w["drive"])
    assert auto.clear_cards(w["cfg"], w["index"], log=lambda _m: None) == []
    assert card_clip.exists()


def test_library_opens_only_when_the_library_drive_or_a_card_is_newly_plugged_in(world):
    w = world
    put_card_clip(w)  # makes the card a camera volume
    opened: list = []

    def run():
        auto.run(
            w["cfg"],
            log=lambda _m: None,
            tell=lambda _m: None,
            describe_fn=lambda: None,
            opener=lambda _cfg, fresh: opened.append(fresh),
        )

    run()
    assert len(opened) == 1  # library drive and card both newly seen: one page, not two
    run()
    assert len(opened) == 1  # same drives still plugged in: nothing new
    card = w["card"]
    hidden = card.parent.parent / "CARD01-away"  # out of /Volumes
    card.rename(hidden)  # unplug the card (the agent also runs on unmount)
    run()
    assert len(opened) == 1
    hidden.rename(card)  # plug it back in
    run()
    assert len(opened) == 2
    status = json.loads(auto.status_file(w["cfg"]).read_text())
    assert status["running"] is False and status["updated"]


def test_status_file_tracks_a_run(world):
    w = world
    put_card_clip(w)
    auto.run(w["cfg"], log=lambda _m: None, tell=lambda _m: None, describe_fn=lambda: None)
    status = json.loads(auto.status_file(w["cfg"]).read_text())
    assert status["running"] is False
    assert any("Cleared 1 clips" in d for d in status["done"])


def test_agent_watches_volumes_for_unplugging_too(world):
    pl = auto.agent_plist(world["cfg"], "/x/footage")
    assert pl["WatchPaths"] == ["/Volumes"] and pl["StartOnMount"] is True


def test_a_card_is_never_cleared_unless_the_owner_turned_it_on(world, tmp_path):
    from footage import config, photos, plan, scan

    w = world
    w["cfg"].clear_cards = False
    card_clip = put_card_clip(w)
    auto.run(w["cfg"], log=lambda _m: None, tell=lambda _m: None, describe_fn=lambda: None)
    assert len(w["index"].clips()) == 1  # filed and checked
    assert card_clip.exists() and card_clip.with_suffix(".WAV").exists()
    assert auto.clear_cards(w["cfg"], w["index"], log=lambda _m: None) == []
    assert photos.clear_cards(w["cfg"], w["index"], log=lambda _m: None) == []
    made = plan.build(scan.scan(w["cfg"], w["index"], log=lambda _m: None), w["cfg"], set())
    assert made["settings"]["clear_cards"] == {"CARD01": False}

    toml = tmp_path / "config.toml"
    for words, on in (("", False), ('clear_cards = "no"', False), ("clear_cards = true", True)):
        toml.write_text(words)
        assert config.load(toml).clear_cards is on


def test_trash_uses_finder_where_macos_has_no_trash_command(monkeypatch, tmp_path):
    from footage import execute

    ran = []
    monkeypatch.setattr(execute.subprocess, "run", lambda cmd, **_k: ran.append(cmd))
    monkeypatch.setattr(execute, "TRASH", str(tmp_path / "missing"))
    execute.mac_trash(tmp_path / 'a "b".mov')
    # the path is an argument, never part of the script
    assert ran[0][0] == "/usr/bin/osascript" and ran[0][-1] == str(tmp_path / 'a "b".mov')
    assert ran[0][2] == execute.FINDER_TRASH
