"""Measure the sound of voice recordings: tone (third-octave curve over speech only), loudness, evenness, room noise."""
import json, subprocess, sys, re
import numpy as np

RATE = 48000


def load(path, skip=0.0, trim_end=0.0):
    dur = float(subprocess.check_output(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", path]).decode())
    length = max(10, dur - skip - trim_end)
    raw = subprocess.check_output(["ffmpeg", "-v", "error", "-ss", str(skip), "-t", str(length), "-i", path,
                                   "-ac", "1", "-ar", str(RATE), "-f", "f32le", "-"])
    return np.frombuffer(raw, dtype=np.float32).copy()


def ebur128(x):
    p = subprocess.run(["ffmpeg", "-hide_banner", "-f", "f32le", "-ar", str(RATE), "-ac", "1", "-i", "-",
                        "-af", "ebur128=peak=true", "-f", "null", "-"], input=x.tobytes(), capture_output=True)
    s = p.stderr.decode()
    tail = s[s.rfind("Summary:"):]
    def grab(label):
        m = re.search(label + r":\s+(-?[\d.]+|-inf)", tail)
        return float(m.group(1)) if m and m.group(1) != "-inf" else None
    return {"lufs": grab("I"), "lra": grab("LRA"), "true_peak": grab("Peak")}


def db(v):
    return 20 * np.log10(np.maximum(v, 1e-9))


def measure(x):
    frame = int(RATE * 0.05)
    n = len(x) // frame
    frames = x[: n * frame].reshape(n, frame)
    rms = np.sqrt((frames ** 2).mean(axis=1))
    heard = np.sort(rms[rms > 0])
    room, talk = heard[len(heard) // 10], heard[len(heard) * 95 // 100]
    thresh = max(room * 2.5, talk * 0.1)
    speech = rms > thresh

    # Tone: average power spectrum over speech frames, third-octave bands.
    seg = 4096
    hop = seg
    win = np.hanning(seg)
    spec = np.zeros(seg // 2 + 1)
    count = 0
    for i in range(0, len(x) - seg, hop):
        f0 = i // frame
        if speech[f0: f0 + seg // frame + 1].mean() < 0.9:
            continue
        spec += np.abs(np.fft.rfft(x[i:i + seg] * win)) ** 2
        count += 1
    freqs = np.fft.rfftfreq(seg, 1 / RATE)
    centers = [50, 63, 80, 100, 125, 160, 200, 250, 315, 400, 500, 630, 800, 1000, 1250, 1600, 2000, 2500,
               3150, 4000, 5000, 6300, 8000, 10000, 12500, 16000]
    bands = []
    for c in centers:
        lo, hi = c / 2 ** (1 / 6), c * 2 ** (1 / 6)
        sel = (freqs >= lo) & (freqs < hi)
        bands.append(10 * np.log10(spec[sel].sum() / max(count, 1) + 1e-20))
    bands = np.array(bands)
    mid = [i for i, c in enumerate(centers) if 300 <= c <= 3000]
    bands -= bands[mid].mean()

    # Evenness: spread of speech loudness in 400 ms windows (dB), and peak to average of speech.
    w = 8
    m = n // w
    blocks = rms[: m * w].reshape(m, w)
    bspeech = speech[: m * w].reshape(m, w).mean(axis=1) > 0.7
    block_db = db(np.sqrt((blocks[bspeech] ** 2).mean(axis=1)))
    spread = float(np.percentile(block_db, 90) - np.percentile(block_db, 10)) if len(block_db) else None
    sp = frames[speech]
    crest = float(np.median(db(np.abs(sp).max(axis=1)) - db(np.sqrt((sp ** 2).mean(axis=1))))) if len(sp) else None

    return {
        "tone": dict(zip([str(c) for c in centers], np.round(bands, 1).tolist())),
        "room_below_voice_db": round(float(db(talk) - db(room)), 1),
        "speech_spread_db": round(spread, 1) if spread is not None else None,
        "crest_db": round(crest, 1) if crest is not None else None,
        "speech_share": round(float(speech.mean()), 2),
    }


if __name__ == "__main__":
    out = {}
    for arg in sys.argv[1:]:
        name, path, skip, trim = arg.split("|")
        x = load(path, float(skip), float(trim))
        r = ebur128(x)
        r.update(measure(x))
        out[name] = r
        print(name, json.dumps({k: v for k, v in r.items() if k != "tone"}), file=sys.stderr)
    print(json.dumps(out, indent=1))
