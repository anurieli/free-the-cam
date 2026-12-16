import json
import subprocess

from footage import actions, auto, ingest, previews, published, search
from footage.libview import catalog

from .conftest import clip, place
from .test_auto import put_card_clip


def quiet(_msg):
    pass


def probe_video(path):
    out = subprocess.run(
        ["ffprobe", "-v", "error", "-show_streams", "-of", "json", str(path)],
        capture_output=True,
        check=True,
    )
    return next(s for s in json.loads(out.stdout)["streams"] if s["codec_type"] == "video")


def test_an_import_leaves_a_preview_on_the_mac(world):
    w = world
    put_card_clip(w)
    auto.run(w["cfg"], log=quiet, tell=quiet, describe_fn=lambda: None)
    (row,) = w["index"].clips()
    out = previews.preview_path(w["cfg"], row["id"])
    assert out.is_file() and out.parent == w["cfg"].state_dir / "previews"
    v = probe_video(out)
    assert v["codec_name"] == "h264" and (v["width"], v["height"]) == (64, 36)  # never scaled up
    assert not list(out.parent.glob("*.part.mp4"))


def test_a_big_clip_is_scaled_down_to_the_short_side_whichever_way_it_is_turned(world):
    w = world
    sizes = (
        ("wide", "1280x720", (960, 540)),
        ("tall", "720x1280", (540, 960)),
        ("odd", "642x362", (642, 362)),
    )
    for name, size, want in sizes:
        src = w["mac"] / f"{name}.mp4"
        source = f"testsrc=size={size}:rate=10:duration=1"
        cmd = ["ffmpeg", "-v", "quiet", "-y", "-f", "lavfi", "-i", source]
        subprocess.run([*cmd, "-c:v", "libx264", "-pix_fmt", "yuv420p", str(src)], check=True)
        v = probe_video(previews.make_preview(w["cfg"], name, src))
        assert (v["width"], v["height"]) == want


def test_previews_wait_for_an_unplugged_drive_then_catch_up(world, tmp_path):
    w = world
    put_card_clip(w)
    auto.run(w["cfg"], log=quiet, tell=quiet, describe_fn=lambda: None)
    (row,) = w["index"].clips()
    previews.remove_preview(w["cfg"], row["id"])
    away = tmp_path / "unplugged"
    w["drive"].rename(away)
    assert previews.catch_up(w["cfg"], w["index"], quiet) == {
        "made": 0,
        "failed": 0,
        "waiting": 1,
        "have": 0,
    }
    away.rename(w["drive"])
    assert previews.catch_up(w["cfg"], w["index"], quiet)["made"] == 1
    assert previews.catch_up(w["cfg"], w["index"], quiet) == {
        "made": 0,
        "failed": 0,
        "waiting": 0,
        "have": 1,
    }


def test_a_preview_is_made_from_the_inbox_copy_when_the_drive_is_out(world, tmp_path):
    w = world
    put_card_clip(w)
    w["drive"].rename(tmp_path / "unplugged")
    auto.run(w["cfg"], log=quiet, tell=quiet, describe_fn=lambda: None)
    ((_folder, man),) = auto.inbox_clips(w["cfg"])
    assert previews.has_preview(w["cfg"], man["id"])


def test_making_a_preview_only_reads_its_source(world):
    w = world
    src = put_card_clip(w)
    before = (src.stat().st_size, src.stat().st_mtime, src.read_bytes())
    assert previews.make_preview(w["cfg"], "abc", src)
    assert (src.stat().st_size, src.stat().st_mtime, src.read_bytes()) == before


def test_a_failed_preview_leaves_nothing_behind(world):
    w = world
    bad = w["mac"] / "not-a-video.mp4"
    bad.write_bytes(b"not a video at all")
    assert previews.make_preview(w["cfg"], "bad", bad) is None
    assert [p.name for p in w["cfg"].previews_dir.glob("*")] == ["bad.failed"]
    assert previews.make_preview(w["cfg"], "gone", w["mac"] / "missing.mp4") is None


def test_search_gives_the_preview_and_delete_removes_it(world):
    w = world
    put_card_clip(w)
    auto.run(w["cfg"], log=quiet, tell=quiet, describe_fn=lambda: None)
    rows = catalog(w["cfg"], w["index"])
    out = search.result(w["cfg"], rows[0], "")
    assert out["preview"] == str(previews.preview_path(w["cfg"], rows[0]["id"]))
    actions.delete(w["cfg"], w["index"], [rows[0]["id"]], {r["id"]: r for r in rows}, w["trash"])
    assert not previews.has_preview(w["cfg"], rows[0]["id"])


def test_the_published_list_names_each_clip_once_for_other_apps(world, tmp_path):
    w = world
    cfg = w["cfg"]
    cfg.cameras["card01"] = {"label": "Pocket cam"}
    put_card_clip(w)
    auto.run(cfg, log=quiet, tell=quiet, describe_fn=lambda: None)
    take = place(clip(3, 9), w["mac"] / "REC_20260101_101010.mov")
    record = w["mac"] / "take.json"
    record.write_text('{"schema": "x/1"}')
    w["drive"].rename(tmp_path / "unplugged")  # the take waits on the Mac
    ingest.ingest(cfg, take, take_path=record, log=quiet, tell=quiet, describe_fn=lambda: None)
    data = published.clips(cfg, w["index"])
    assert data["schema"] == "footage.clips/1"
    by_where = {c["where"]: c for c in data["clips"]}
    assert set(by_where) == {"inbox", "library"}
    filed, waiting = by_where["library"], by_where["inbox"]
    assert filed["take"] is None and filed["file"] is None  # its drive is out
    assert filed["preview"] and filed["thumbnail"]  # but it still plays from the Mac
    assert filed["camera"] == "Pocket cam" and filed["drive"] == "Footage Library"
    assert waiting["take"] == "REC_20260101_101010" and waiting["file"] and waiting["preview"]
    assert waiting["drive"] is None


def test_a_take_from_the_mac_gets_a_preview_and_a_deleted_clip_loses_its(world):
    w = world
    cfg = w["cfg"]
    take = place(clip(3, 11), w["mac"] / "REC_20260202_101010.mov")
    saved = ingest.ingest(cfg, take, log=quiet, tell=quiet, describe_fn=lambda: None)
    assert previews.has_preview(cfg, saved.id)
    w["index"].tombstone(saved.id, "deleted", "somewhere")
    previews.catch_up(cfg, w["index"], quiet)
    assert not previews.has_preview(cfg, saved.id)


def test_only_one_run_catches_up_at_a_time_and_old_leftovers_are_cleared(world):
    import fcntl
    import os

    w = world
    cfg = w["cfg"]
    put_card_clip(w)
    auto.run(cfg, log=quiet, tell=quiet, describe_fn=lambda: None)
    (row,) = w["index"].clips()
    previews.remove_preview(cfg, row["id"])
    old = cfg.previews_dir / f"{row['id']}.123.part.mp4"
    fresh = cfg.previews_dir / "other.456.part.mp4"  # an import may be writing this right now
    for f in (old, fresh):
        f.write_bytes(b"half a file")
    os.utime(old, (0, 0))
    with open(cfg.state_dir / "previews.lock", "w") as held:
        fcntl.flock(held, fcntl.LOCK_EX)
        assert previews.catch_up_alone(cfg, quiet) is None  # someone else is at it
        assert old.exists() and not previews.has_preview(cfg, row["id"])
    assert previews.catch_up_alone(cfg, quiet)["made"] == 1
    assert sorted(p.name for p in cfg.previews_dir.iterdir()) == sorted(
        [f"{row['id']}.mp4", fresh.name]
    )


def test_a_clip_that_will_not_preview_is_not_tried_again_by_imports(world):
    w = world
    cfg = w["cfg"]
    put_card_clip(w)
    calls = []

    def broken(cmd, **kw):
        calls.append(cmd[0])
        return subprocess.CompletedProcess(cmd, 1)

    w["drive"].rename(w["drive"].with_name("unplugged"))  # so the clip waits in the inbox
    auto.pull(cfg, w["index"], quiet)
    assert previews.for_inbox(cfg, quiet, run=broken) == 0
    assert previews.for_inbox(cfg, quiet, run=broken) == 0
    assert calls == ["ffmpeg"]  # once, then left alone
    assert previews.catch_up(cfg, w["index"], quiet)["made"] == 1  # asked for by hand: tried again
    assert not list(cfg.previews_dir.glob("*.failed"))


def test_a_preview_shorter_than_its_clip_is_thrown_away(world):
    w = world
    src = put_card_clip(w)
    assert previews.make_preview(w["cfg"], "short", src, duration=60) is None
    assert not previews.has_preview(w["cfg"], "short")
