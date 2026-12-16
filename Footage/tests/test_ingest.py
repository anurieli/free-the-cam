import fcntl
import json
import os
import shutil
import threading
import time
from datetime import datetime
from pathlib import Path

import pytest

from footage import auto, cli, clipmeta, notes
from footage.hashing import fingerprint
from footage.index import Index
from footage.ingest import IngestError, Saved, device_label, ingest
from footage.library import read_sidecar

from .conftest import clip, place

STARTED = "2026-12-06T21:10:03-05:00"
LOCAL = datetime.fromisoformat(STARTED).astimezone().replace(tzinfo=None).isoformat()
TAKE = {
    "schema": "recorder.take/1",
    "id": None,
    "started_at": STARTED,
    "camera": "Cam / ../Pocket 3",
    "marks": [{"type": "cut", "start": 1.0, "end": 2.0, "reason": "scrap"}],
}


@pytest.fixture
def rec(world, tmp_path):
    """A 2 s take (shorter than junk_seconds) in a staging folder, with its .WAV and record."""
    d = tmp_path / "Recordings"
    mov = place(clip(2, 41), d / "REC_20261206_211003.mov")
    wav = d / "mic.WAV"
    wav.write_bytes(b"RIFF mic " * 99)
    take = d / "REC_20261206_211003.take.json"
    take.write_text(json.dumps(TAKE))
    return {**world, "dir": d, "mov": mov, "wav": wav, "take": take}


def go(w, describe_fn=lambda: None, tell=lambda _m: None, log=lambda _m: None, **kw) -> Saved:
    args = {"wav": w["wav"], "take_path": w["take"], **kw}
    return ingest(w["cfg"], w["mov"], log=log, tell=tell, describe_fn=describe_fn, **args)


def unplug(w):
    shutil.rmtree(w["drive"])


def manifest(w, saved):
    return json.loads((auto.inbox_dir(w["cfg"]) / saved.id / "clip.json").read_text())


def snapshot(d: Path):
    return {p.name: (p.read_bytes(), p.stat().st_mtime_ns) for p in d.iterdir()}


def filed_path(w):
    (row,) = w["index"].clips()
    return w["cfg"].library_root / row["rel_path"]


def test_take_lands_in_the_inbox_and_sources_are_untouched(rec):
    w = rec
    unplug(w)
    before = snapshot(w["dir"])
    told: list[str] = []
    saved = go(w, tell=told.append)
    folder = auto.inbox_dir(w["cfg"]) / saved.id
    assert {p.name for p in folder.iterdir()} == {
        "REC_20261206_211003.mov",
        "REC_20261206_211003.WAV",
        "clip.json",
    }
    assert fingerprint(folder / w["mov"].name) == fingerprint(w["mov"]) == saved.id
    assert (folder / "REC_20261206_211003.WAV").read_bytes() == w["wav"].read_bytes()
    man = manifest(w, saved)
    assert man["source"] == "Recorder" and man["companions"] == ["REC_20261206_211003.WAV"]
    assert man["captured_at"] == LOCAL and man["device"] == "cam-pocket-3"
    assert man["take"] == {**TAKE, "id": saved.id}
    assert notes.read_json(w["cfg"].state_dir / "takes" / f"{saved.id}.json") == man["take"]
    assert (w["cfg"].thumbs_dir / f"{saved.id}.jpg").exists()
    assert snapshot(w["dir"]) == before
    assert any("Saved REC_" in t for t in told)
    assert not list(auto.inbox_dir(w["cfg"]).glob(".incoming-*"))
    # Delete in the page trashes every cached path of a clip: the source must not be one
    assert w["index"].paths_for(saved.id) == []
    assert auto.read_json_file(auto.status_file(w["cfg"]))["running"] is False


def test_take_is_filed_and_survives_edits_and_reindex(rec, capsys):
    w = rec
    saved = go(w)
    assert auto.inbox_clips(w["cfg"]) == []
    dest = w["cfg"].library_root / f"2026/{LOCAL[:10]}_cam-pocket-3/{w['mov'].name}"
    assert filed_path(w) == dest and dest.with_suffix(".WAV").exists()
    assert {p.suffix for p in dest.parent.iterdir()} == {".mov", ".WAV", ".json"}
    assert read_sidecar(dest)["take"]["id"] == saved.id
    clipmeta.edit(w["cfg"], saved.id, dest, fields={"title": "Hi"}, add_tags=["x"])
    assert cli.cmd_reindex(None, w["cfg"]) == 0
    side = read_sidecar(dest)
    assert side["title"] == "Hi" and side["take"]["marks"] == TAKE["marks"]
    assert [r["id"] for r in w["index"].clips()] == [saved.id]
    assert notes.for_sidecar(w["cfg"], saved.id)["take"] == side["take"]


def test_same_bytes_twice_is_already_in(rec):
    w = rec
    unplug(w)
    first = go(w)
    again = go(w)
    assert again == Saved(first.id, w["mov"].name, already=True)
    assert len(auto.inbox_clips(w["cfg"])) == 1


def test_already_in_even_when_the_mac_is_full(rec, monkeypatch):
    w = rec
    go(w)  # filed in the library
    monkeypatch.setattr(auto, "MAC_HEADROOM", 1e18)
    assert go(w).already


def test_inbox_folder_without_its_video_is_saved_again(rec):
    w = rec
    unplug(w)
    saved = go(w)
    clip_file = auto.inbox_dir(w["cfg"]) / saved.id / w["mov"].name
    clip_file.unlink()
    assert not go(w).already and clip_file.exists()


def test_deleted_clip_is_refused(rec):
    w = rec
    w["index"].tombstone(fingerprint(w["mov"]), "deleted", "x")
    with pytest.raises(IngestError, match="deleted or hidden"):
        go(w)
    assert auto.inbox_clips(w["cfg"]) == []


def test_full_mac_is_a_clear_error(rec, monkeypatch):
    monkeypatch.setattr(auto, "MAC_HEADROOM", 1e18)
    with pytest.raises(IngestError, match="not enough space"):
        go(rec)


@pytest.mark.parametrize("content", [b"{oops", b"[1]", b"\xff\xfe", None])
def test_bad_take_record_does_not_block_the_video(rec, content):
    w = rec
    unplug(w)
    w["take"].unlink()
    if content is not None:
        w["take"].write_bytes(content)
    logs: list[str] = []
    saved = go(w, log=logs.append)
    man = manifest(w, saved)
    assert "take" not in man and man["device"] == "recorder"
    assert any("ignoring the take record" in m for m in logs)


@pytest.mark.parametrize("stamp", [None, 5, "soon"])
def test_bad_start_time_falls_back_to_the_file_time(rec, stamp):
    w = rec
    unplug(w)
    w["take"].write_text(json.dumps({**TAKE, "started_at": stamp, "camera": 7}))
    man = manifest(w, go(w))
    mtime = datetime.fromtimestamp(w["mov"].stat().st_mtime)
    assert man["captured_at"] == mtime.isoformat(timespec="seconds")


def test_device_from_the_file_wins():
    assert device_label("iphone", TAKE, "Recorder") == "iphone"
    assert device_label("unknown", {"camera": "../.."}, "My Source") == "my-source"


def test_wav_and_take_beside_the_video_are_not_picked_up(rec):
    w = rec
    unplug(w)
    w["wav"].rename(w["mov"].with_suffix(".WAV"))
    man = manifest(w, go(w, wav=None, take_path=None))
    assert man["companions"] == [] and "take" not in man


def test_failed_describe_push_and_notify_still_count_as_saved(rec, monkeypatch):
    w = rec

    def boom(*_a, **_k):
        raise Exception("boom")

    monkeypatch.setattr(auto, "push", boom)
    monkeypatch.setattr("footage.ingest.make_thumbs", boom)
    monkeypatch.setattr(notes, "save_take", boom)
    monkeypatch.setattr(auto, "write_status", lambda *_a, **_k: (_ for _ in ()).throw(OSError()))
    logs: list[str] = []
    saved = go(w, describe_fn=boom, tell=boom, log=logs.append)
    assert not saved.already and len(auto.inbox_clips(w["cfg"])) == 1
    assert any("could not file on the library drive" in m for m in logs)


def test_lost_output_does_not_stop_the_save(rec):
    def gone(_m):
        raise BrokenPipeError

    assert not go(rec, log=gone).already


def test_failed_copy_leaves_nothing_behind(rec, monkeypatch):
    w = rec

    def bad(_src, dest, *_a):
        dest.parent.mkdir(parents=True)
        dest.write_bytes(b"half")
        raise ValueError("copy does not match the original")

    monkeypatch.setattr(auto, "copy_verified", bad)
    with pytest.raises(IngestError, match="does not match"):
        go(w)
    assert list(auto.inbox_dir(w["cfg"]).iterdir()) == []
    assert w["mov"].exists()


def test_never_clears_or_pulls_a_card(rec):
    w = rec
    card_clip = place(clip(5, 42), w["card"] / "DCIM/DJI_001/DJI_20261119101500_0008_D.MP4")
    auto.pull(w["cfg"], w["index"], log=lambda _m: None)
    go(w)  # files both, so the card clip would now be safe to clear
    assert len(w["index"].clips()) == 2 and card_clip.exists()


def test_waits_for_a_running_auto(rec):
    w = rec
    unplug(w)
    logs: list[str] = []
    out: list = []
    with open(w["cfg"].state_dir / "auto.lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        t = threading.Thread(target=lambda: out.append(go(w, log=logs.append)))
        t.start()
        for _ in range(100):
            if logs:
                break
            time.sleep(0.05)
        assert "waiting" in logs[0] and not out and auto.inbox_clips(w["cfg"]) == []
    t.join(30)
    assert out and not out[0].already


def run_cli(w, monkeypatch, *argv):
    monkeypatch.setattr(cli.config, "load", lambda: w["cfg"])
    monkeypatch.setattr(auto, "notify", lambda _m: None)
    monkeypatch.setattr(auto, "describe", lambda *_a, **_k: None)
    monkeypatch.setenv("PATH", os.environ["PATH"])
    return cli.main(["ingest", *map(str, argv)])


def test_cli_prints_a_final_line(rec, monkeypatch, capsys):
    w = rec
    args = (w["mov"], "--wav", w["wav"], "--take", w["take"])
    assert run_cli(w, monkeypatch, *args) == 0
    cid = fingerprint(w["mov"])
    assert capsys.readouterr().out.splitlines()[-1] == f"Saved {w['mov'].name} as {cid}"
    assert run_cli(w, monkeypatch, *args) == 0
    assert "already in Footage" in capsys.readouterr().out.splitlines()[-1]


def test_cli_errors_are_one_line_on_stderr(rec, monkeypatch, capsys):
    w = rec
    empty = w["dir"] / "empty.mov"
    empty.touch()
    for argv in (
        (w["dir"] / "nope.mov",),
        (w["take"],),
        (empty,),
        (w["mov"], "--wav", w["dir"] / "nope.WAV"),
    ):
        assert run_cli(w, monkeypatch, *argv) == 1
        assert len(capsys.readouterr().err.splitlines()) == 1
    index = Index(w["cfg"].db_path)
    assert index.clips() == [] and auto.inbox_clips(w["cfg"]) == []
    index.close()
