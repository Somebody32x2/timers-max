#!/usr/bin/env python3
"""Generates the bundled alert sounds (App/Sounds/*.wav).

Pure standard library (wave + math): 16-bit, 44.1 kHz, mono, each under 2 s
(notification sounds must be shorter than 30 s). "none" has no file.

    python3 scripts/make_sounds.py
"""

import math
import os
import struct
import wave

RATE = 44_100
OUT_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "App", "Sounds")


def silence(seconds):
    return [0.0] * int(seconds * RATE)


def mix(into, samples, at=0.0, gain=1.0):
    """Adds `samples` into `into` starting at `at` seconds, growing it as needed."""
    start = int(at * RATE)
    end = start + len(samples)
    if end > len(into):
        into.extend([0.0] * (end - len(into)))
    for i, s in enumerate(samples):
        into[start + i] += s * gain
    return into


def tone(partials, seconds, attack=0.004):
    """Sum of decaying sines. `partials` = [(frequency, amplitude, decay per second)]."""
    n = int(seconds * RATE)
    out = []
    attack_n = max(1, int(attack * RATE))
    for i in range(n):
        t = i / RATE
        value = 0.0
        for freq, amp, decay in partials:
            value += amp * math.exp(-decay * t) * math.sin(2 * math.pi * freq * t)
        if i < attack_n:
            value *= i / attack_n
        out.append(value)
    return out


def finish(samples, peak, fade=0.05):
    """Normalizes to `peak`, fades the tail out to avoid clicks."""
    fade_n = min(len(samples), int(fade * RATE))
    for k in range(fade_n):
        samples[len(samples) - fade_n + k] *= 1 - k / fade_n
    top = max(abs(s) for s in samples) or 1.0
    return [s * peak / top for s in samples]


def write(name, samples):
    os.makedirs(OUT_DIR, exist_ok=True)
    path = os.path.join(OUT_DIR, f"{name}.wav")
    frames = b"".join(struct.pack("<h", int(max(-1.0, min(1.0, s)) * 32_767)) for s in samples)
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(frames)
    print(f"wrote {os.path.relpath(path)} ({len(samples) / RATE:.2f} s)")


def bellish(freq, seconds, decay=3.2):
    """A struck tone with a bright attack and soft harmonics."""
    return tone([
        (freq, 1.0, decay),
        (freq * 2.0, 0.35, decay * 1.8),
        (freq * 3.0, 0.12, decay * 2.6),
        (freq * 4.2, 0.05, decay * 4.0),
    ], seconds)


def chime():
    # Two rising notes (A5 then E6), like a gentle doorbell.
    out = silence(1.7)
    mix(out, bellish(880.0, 1.5, decay=3.0), at=0.0, gain=0.9)
    mix(out, bellish(1318.5, 1.45, decay=2.8), at=0.22, gain=0.8)
    return finish(out, 0.8)


def bell():
    # Church-bell partial ratios (hum, prime, tierce, quint, nominal) on a 660 Hz strike.
    f = 660.0
    out = tone([
        (f * 0.5, 0.45, 1.4),
        (f * 1.0, 1.0, 2.0),
        (f * 1.19, 0.5, 2.6),
        (f * 1.5, 0.35, 3.0),
        (f * 2.0, 0.6, 3.6),
        (f * 2.52, 0.2, 5.0),
        (f * 3.01, 0.12, 6.0),
    ], 2.0, attack=0.002)
    return finish(out, 0.8, fade=0.15)


def beep():
    # Short, clean 880 Hz with soft edges.
    n = int(0.14 * RATE)
    edge = int(0.008 * RATE)
    out = []
    for i in range(n):
        env = min(1.0, i / edge, (n - 1 - i) / edge)
        out.append(env * (math.sin(2 * math.pi * 880 * i / RATE) + 0.15 * math.sin(2 * math.pi * 1760 * i / RATE)))
    return finish(out, 0.7, fade=0.0)


def pulse():
    # Three soft, quick pulses on C6.
    out = silence(0.62)
    for k in range(3):
        blip = tone([(1046.5, 1.0, 18.0), (2093.0, 0.2, 30.0)], 0.16, attack=0.003)
        mix(out, blip, at=k * 0.18)
    return finish(out, 0.55)


def gong():
    # Low strike with inharmonic partials and a slow, shimmering decay.
    f = 98.0
    ratios = [(1.0, 1.0, 1.2), (1.47, 0.6, 1.5), (2.09, 0.45, 1.9), (2.56, 0.35, 2.3),
              (3.18, 0.25, 2.8), (4.07, 0.15, 3.4), (5.43, 0.08, 4.5)]
    n = int(2.0 * RATE)
    out = []
    for i in range(n):
        t = i / RATE
        value = 0.0
        for ratio, amp, decay in ratios:
            # Slight downward pitch glide right after the strike.
            freq = f * ratio * (1 + 0.012 * math.exp(-6 * t))
            shimmer = 1 + 0.08 * math.sin(2 * math.pi * 3.1 * t * ratio)
            value += amp * shimmer * math.exp(-decay * t) * math.sin(2 * math.pi * freq * t)
        value *= min(1.0, i / (0.006 * RATE))
        out.append(value)
    return finish(out, 0.85, fade=0.2)


if __name__ == "__main__":
    for name, make in [("chime", chime), ("bell", bell), ("beep", beep), ("pulse", pulse), ("gong", gong)]:
        write(name, make())
