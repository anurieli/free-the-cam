"""Transcribe clips with faster-whisper. Runs inside the WhisperX env, not footage's own venv,
so it imports nothing from the footage package.

stdin:  {"model": "small", "out_dir": "...", "clips": [{"id": "...", "path": "..."}]}
stdout: one JSON line per clip as it finishes: {"id", "ok", "seconds", "error"?}
Writes <out_dir>/<id>.json with language, timestamped segments and the full text.
"""

import json
import sys
import time
from pathlib import Path


def has_audio(path: str) -> bool:
    import av

    with av.open(path) as f:
        return len(f.streams.audio) > 0


def write(out_dir: Path, clip_id: str, data: dict) -> None:
    tmp = out_dir / f"{clip_id}.json.part"
    tmp.write_text(json.dumps(data, ensure_ascii=False, indent=1))
    tmp.replace(out_dir / f"{clip_id}.json")


def main() -> int:
    job = json.load(sys.stdin)
    from faster_whisper import WhisperModel  # heavy import after reading the job

    model = WhisperModel(job.get("model", "small"), device="cpu", compute_type="int8")
    out_dir = Path(job["out_dir"])
    out_dir.mkdir(parents=True, exist_ok=True)
    for clip in job["clips"]:
        t0 = time.time()
        try:
            if not has_audio(clip["path"]):  # drones like the Mini 4 record no sound at all
                write(
                    out_dir,
                    clip["id"],
                    {
                        "id": clip["id"],
                        "model": f"faster-whisper-{job.get('model', 'small')}",
                        "language": None,
                        "speech": False,
                        "no_audio": True,
                        "segments": [],
                        "text": "",
                    },
                )
                print(json.dumps({"id": clip["id"], "ok": True, "seconds": 0}), flush=True)
                continue
            segs, info = model.transcribe(
                clip["path"], vad_filter=True, beam_size=1, condition_on_previous_text=False
            )
            segments = [
                {"start": round(s.start, 2), "end": round(s.end, 2), "text": s.text.strip()}
                for s in segs
                if s.text.strip() and s.no_speech_prob < 0.6
            ]
            text = " ".join(s["text"] for s in segments)
            data = {
                "id": clip["id"],
                "model": f"faster-whisper-{job.get('model', 'small')}",
                "language": info.language,
                "language_probability": round(info.language_probability, 2),
                "speech": len(text.split()) >= 5,
                "segments": segments,
                "text": text,
            }
            write(out_dir, clip["id"], data)
            print(
                json.dumps({"id": clip["id"], "ok": True, "seconds": round(time.time() - t0)}),
                flush=True,
            )
        except Exception as e:  # one bad file must not stop the rest
            print(
                json.dumps({"id": clip["id"], "ok": False, "error": f"{type(e).__name__}: {e}"}),
                flush=True,
            )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
