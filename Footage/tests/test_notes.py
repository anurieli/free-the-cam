import json

from footage import execute, notes
from footage import plan as planlib
from footage.scan import scan

from .conftest import clip, place


def test_validate_note_keeps_only_known_shapes():
    out = notes.validate_note(
        {
            "title": " Balcony talk ",
            "topics": ["ai agents", "", 3],
            "speech": True,
            "people": "not a list",
            "evil": "<script>",
        }
    )
    assert out == {"title": "Balcony talk", "topics": ["ai agents", "3"], "speech": True}


def test_import_copies_transcript_and_summary_into_sidecar(world):
    w = world
    src = place(clip(5, 1), w["card"] / "DCIM/DJI_001/DJI_20261011171153_0005_D.MP4")
    plan = planlib.build(scan(w["cfg"], w["index"], log=lambda _m: None), w["cfg"], set())
    cid = plan["items"][0]["id"]
    notes.transcripts_dir(w["cfg"]).mkdir(parents=True)
    notes.notes_dir(w["cfg"]).mkdir(parents=True)
    (notes.transcripts_dir(w["cfg"]) / f"{cid}.json").write_text(
        json.dumps(
            {
                "model": "faster-whisper-small",
                "language": "en",
                "segments": [{"start": 0.0, "end": 2.0, "text": "pick one agent"}],
            }
        )
    )
    (notes.notes_dir(w["cfg"]) / f"{cid}.json").write_text(
        json.dumps(
            {
                "title": "Pick one agent",
                "summary": "Why to start with one.",
                "topics": ["ai agents"],
            }
        )
    )
    execute.run(plan, w["cfg"], w["index"], trash=w["trash"])
    side = json.loads(
        (w["cfg"].library_root / plan["items"][0]["dest"]).with_suffix(".json").read_text()
    )
    assert side["title"] == "Pick one agent" and side["topics"] == ["ai agents"]
    assert side["transcript"]["segments"][0]["text"] == "pick one agent"
    assert not src.exists()


def test_clips_to_transcribe_skips_done_projects_and_duplicates(world):
    w = world
    a = place(clip(5, 1), w["mac"] / "DJI_20261011171153_0005_D.MP4")
    place(clip(5, 1), w["mac"] / "copy" / "DJI_20261011171153_0005_D.MP4")
    (w["mac"] / "proj" / "work").mkdir(parents=True)
    place(clip(5, 3), w["mac"] / "proj" / "work" / "render.mp4")
    plan = planlib.build(scan(w["cfg"], w["index"], log=lambda _m: None), w["cfg"], set())
    todo = notes.clips_to_transcribe(plan, w["cfg"])
    assert [c["path"] for c in todo] == [str(a)]
