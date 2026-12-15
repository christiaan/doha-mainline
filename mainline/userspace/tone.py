#!/usr/bin/env python3
"""Write the speaker test tone for doha's mainline test init (#155).

48 kHz, stereo, 16 bit (the format of the primary MI2S port), three
1 kHz beeps of 0.8 s with 0.4 s of silence between them, at -20 dBFS
with 20 ms fades, so the speaker never sees a full-scale signal or a
click. Usage: tone.py OUT.wav
"""
import math
import struct
import sys
import wave

RATE = 48000
LEVEL = 10 ** (-20 / 20) * 32767	# -20 dBFS peak
FREQ = 1000
BEEP, GAP, FADE = 0.8, 0.4, 0.02

frames = bytearray()
for beep in range(3):
    n = int(BEEP * RATE)
    for i in range(n):
        t = i / RATE
        env = min(1.0, t / FADE, (BEEP - t) / FADE)
        v = int(LEVEL * env * math.sin(2 * math.pi * FREQ * t))
        frames += struct.pack('<hh', v, v)
    frames += bytes(4 * int(GAP * RATE))

with wave.open(sys.argv[1], 'wb') as w:
    w.setnchannels(2)
    w.setsampwidth(2)
    w.setframerate(RATE)
    w.writeframes(bytes(frames))
