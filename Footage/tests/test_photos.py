import subprocess

from footage import photos
from footage.hashing import fingerprint

DCIM = "DCIM/DJI_001"
NAME = "DJI_20261203163500_0005_D.JPG"


def put_photo(w, seed=1, name=NAME):
    p = w["card"] / DCIM / name
    p.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        [
            "ffmpeg",
            "-v",
            "quiet",
            "-y",
            "-f",
            "lavfi",
            "-i",
            f"color=c=0x{seed:06x}:s=64x48",
            "-frames:v",
            "1",
            str(p),
        ],
        check=True,
    )
    return p


def quiet(_m):
    pass


def test_pull_push_clear(world):
    w, cfg, index = world, world["cfg"], world["index"]
    card_photo = put_photo(w)
    got = photos.pull(cfg, index, quiet)
    assert len(got) == 1 and got[0]["captured_at"] == "2026-12-03T16:35:00"
    pid = got[0]["id"]
    assert pid == fingerprint(card_photo)
    assert photos.thumb_path(cfg, pid).is_file() and photos.view_path(cfg, pid).is_file()
    assert card_photo.exists()  # pulling never touches the card
    assert photos.pull(cfg, index, quiet) == []  # nothing new the second time
    assert [p["where"] for p in photos.catalog(cfg, index)] == ["mac"]

    filed = photos.push(cfg, index, quiet)
    assert len(filed) == 1
    dest = cfg.library_root / f"2026/2026-12-03_card01/Photos/{NAME}"
    assert fingerprint(dest) == pid
    assert not list(photos.inbox_dir(cfg).glob(pid))  # inbox copy gone after the check
    row = photos.catalog(cfg, index)[0]
    assert row["where"] == "library" and row["available"]

    cleared = photos.clear_cards(cfg, index, quiet)
    assert [c["name"] for c in cleared] == [NAME] and not card_photo.exists()


def test_clear_keeps_photo_whose_library_copy_is_bad(world):
    w, cfg, index = world, world["cfg"], world["index"]
    card_photo = put_photo(w, seed=2)
    photos.pull(cfg, index, quiet)
    photos.push(cfg, index, quiet)
    dest = cfg.library_root / f"2026/2026-12-03_card01/Photos/{NAME}"
    dest.write_bytes(b"corrupted")
    assert photos.clear_cards(cfg, index, quiet) == []
    assert card_photo.exists()


def test_nothing_filed_without_library_drive(world):
    w, cfg, index = world, world["cfg"], world["index"]
    card_photo = put_photo(w, seed=3)
    photos.pull(cfg, index, quiet)
    cfg.library_volume = cfg.library_volume.parent / "unplugged"
    assert photos.push(cfg, index, quiet) == []
    assert photos.clear_cards(cfg, index, quiet) == []
    assert card_photo.exists()


def test_save_to_downloads_and_delete_everywhere(world, tmp_path):
    w, cfg, index = world, world["cfg"], world["index"]
    card_photo = put_photo(w, seed=4)
    pid = photos.pull(cfg, index, quiet)[0]["id"]
    photos.push(cfg, index, quiet)
    downloads = tmp_path / "Downloads"
    out = photos.save_to(cfg, index, [pid], "Osmo/../photos", base=downloads)
    saved = downloads / "Osmo .. photos" / NAME
    assert out["saved"] == [str(saved)] and fingerprint(saved) == pid
    # saving again into the same folder is a no-op, not a second copy
    assert photos.save_to(cfg, index, [pid], "Osmo/../photos", base=downloads)["saved"] == [
        str(saved)
    ]

    trashed = []
    done = photos.delete(cfg, index, [pid], trash=lambda p: (trashed.append(p), p.unlink()))
    assert done[0]["id"] == pid
    assert card_photo in trashed and not card_photo.exists()  # the card copy goes too
    assert not (cfg.library_root / f"2026/2026-12-03_card01/Photos/{NAME}").exists()
    assert saved.exists()  # what you saved stays
    assert photos.catalog(cfg, index) == []
    assert pid in index.tombstoned()
    assert photos.pull(cfg, index, quiet) == []  # never imported again


def test_delete_refuses_with_drive_unplugged(world):
    w, cfg, index = world, world["cfg"], world["index"]
    card_photo = put_photo(w, seed=5)
    pid = photos.pull(cfg, index, quiet)[0]["id"]
    photos.push(cfg, index, quiet)
    cfg.library_volume = cfg.library_volume.parent / "unplugged"
    import pytest

    with pytest.raises(photos.NotPossible):
        photos.delete(cfg, index, [pid], trash=lambda p: p.unlink())
    assert card_photo.exists()
