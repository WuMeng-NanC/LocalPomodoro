#!/usr/bin/env python3
"""Generate the two local mono PCM reminder chimes."""
from array import array
import math
from pathlib import Path
import sys
import wave

RESOURCE_DIR = Path(__file__).resolve().parents[1] / "Resources"
RATE = 24_000
NOTE_LENGTH = 1.04
PHRASE_STARTS = (0.0, 1.28, 2.56)

def chime(name, phrase):
    notes = [(start + offset, frequency)
             for start in PHRASE_STARTS for offset, frequency in phrase]
    duration = notes[-1][0] + NOTE_LENGTH
    samples = array("h")
    for index in range(round(RATE * duration)):
        t = index / RATE
        value = 0.0
        for start, frequency in notes:
            age = t - start
            if age < 0 or age >= NOTE_LENGTH:
                continue
            attack = 1.0 - math.exp(-age / 0.013)
            release = min(1.0, (NOTE_LENGTH - age) / 0.16)
            amp = 0.40 * attack * release * math.exp(-3.4 * age)
            fundamental = math.sin(2 * math.pi * frequency * age)
            overtone = math.sin(2 * math.pi * frequency * 2 * age)
            value += amp * (0.85 * fundamental + 0.15 * overtone)
        samples.append(round(32767 * max(-1.0, min(1.0, value))))
    if sys.byteorder != "little":
        samples.byteswap()
    with wave.open(str(RESOURCE_DIR / (name + ".wav")), "wb") as output:
        output.setparams((1, 2, RATE, len(samples), "NONE", "not compressed"))
        output.writeframes(samples.tobytes())

# A descending pair invites a break. The rising three-note pattern calls attention to study.
chime("StudyEnded", [(0, 659.255), (0.40, 523.251)])
chime("RestEnded", [(0, 523.251), (0.25, 659.255), (0.50, 783.991)])
