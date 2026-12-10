"""Throwaway: make before/after clips of a take, matched in tone and evenness to reference recordings."""
import json, os, subprocess, sys
import numpy as np
sys.path.insert(0, os.path.dirname(__file__))
from measure import RATE, ebur128, measure

TAKE = os.path.expanduser("~/Recordings/Recorder/Inbox.ftc/media/REC_20261208_134607.WAV")
OUT = os.path.expanduser("~/Downloads/sound-references/examples")
START, LENGTH = 222, 30
results = json.load(open(sys.argv[1]))
you = results["You (raw take, Dec 8)"]["tone"]

# name: (reference, compressor threshold (linear), ratio)
VERSIONS = {
    "1 Original": (None, None, None),
    "2 Clean": (None, 0.1, 3.0),
    "3 Like Nate Herk": ("Nate Herk", 0.05, 4.0),
    "4 Like Hormozi": ("Hormozi", 0.08, 2.5),
    "5 Like Huberman": ("Huberman", 0.1, 1.8),
}


def pcm(path, start=None, length=None):
    cmd = ["ffmpeg", "-v", "error"] + (["-ss", str(start), "-t", str(length)] if start is not None else []) + \
          ["-i", path, "-ac", "1", "-ar", str(RATE), "-f", "f32le", "-"]
    return np.frombuffer(subprocess.check_output(cmd), dtype=np.float32).copy()


def run(x, af):
    return np.frombuffer(subprocess.run(
        ["ffmpeg", "-v", "error", "-f", "f32le", "-ar", str(RATE), "-ac", "1", "-i", "-", "-af", af, "-f", "f32le", "-"],
        input=x.tobytes(), capture_output=True, check=True).stdout, dtype=np.float32).copy()


def eq_curve(ref):
    bands = [int(b) for b in you]
    diff = np.array([results[ref]["tone"][str(b)] - you[str(b)] for b in bands])
    diff = np.convolve(np.pad(diff, 1, mode="edge"), np.ones(3) / 3, "valid")  # smooth over neighbours
    diff = np.clip(diff, -6, 6)
    for i, b in enumerate(bands):  # leave the rumble cut and the very top alone
        if b < 100 or b > 12500:
            diff[i] = 0
    return dict(zip(bands, np.round(diff, 1).tolist()))


def to_lufs(x, target):
    g = 10 ** ((target - ebur128(x)["lufs"]) / 20)
    return x * g


os.makedirs(OUT, exist_ok=True)
take = pcm(TAKE, START, LENGTH)
take = to_lufs(take, -20)
report = {}
for name, (ref, thr, ratio) in VERSIONS.items():
    chain = []
    curve = None
    if thr is not None:
        chain.append("highpass=f=80")
    if ref:
        curve = eq_curve(ref)
        chain.append("firequalizer=gain_entry='" + ";".join(f"entry({b},{g})" for b, g in curve.items()) + "'")
    if thr is not None:
        chain.append(f"acompressor=threshold={thr}:ratio={ratio}:attack=5:release=120:knee=4")
    y = run(take, ",".join(chain)) if chain else take
    y = to_lufs(y, -14)
    y = run(y, "alimiter=limit=0.89:level=false")
    path = os.path.join(OUT, f"{name}.wav")
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "f32le", "-ar", str(RATE), "-ac", "1", "-i", "-",
                    "-c:a", "pcm_s24le", path], input=y.tobytes(), check=True)
    m = measure(y)
    m.update(ebur128(y))
    m["eq"] = curve
    report[name] = m
json.dump(report, open(os.path.join(os.path.dirname(sys.argv[1]), "examples.json"), "w"), indent=1)
for name, m in report.items():
    print(name, {k: m[k] for k in ("lufs", "true_peak", "speech_spread_db", "room_below_voice_db")})
