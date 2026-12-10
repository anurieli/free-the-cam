"""A made-up voice with no random numbers, so Swift can build the same samples. Prints what measure.py says about it."""
import os, sys
import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))  # python3 -I leaves it out
import measure

RATE = 48000
SECONDS = 40
TONES = [(150, 0.2), (400, 0.3), (1000, 0.2), (3000, 0.08), (7000, 0.03)]


def signal():
    n = np.arange(RATE * SECONDS)
    t = n / RATE
    on = (n % int(RATE * 1.6)) < int(RATE * 1.2)
    voice = sum(a * np.sin(2 * np.pi * f * t) for f, a in TONES)
    x = np.where(on, voice, 0.0) + 0.001 * np.sin(2 * np.pi * 60 * t)
    return x.astype(np.float32)


if __name__ == "__main__":
    r = measure.measure(signal())
    print(list(r["tone"].values()))
    print(r["speech_spread_db"])
