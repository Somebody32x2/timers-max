#!/usr/bin/env python3
"""Renders the Timers app icon (1024x1024 PNG) with the standard library only.

Design: warm orange-to-red diagonal gradient, a thick white progress ring at
75 % with rounded caps over a faint track, a knob at the ring's end and two
short tick marks. Shapes are anti-aliased analytically from signed distances.
Writes the default (opaque), dark and tinted appearances.

    python3 scripts/make_icon.py
"""

import math
import os
import struct
import zlib

SIZE = 1024
OUT_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..",
                       "App", "Assets.xcassets", "AppIcon.appiconset")

CX = CY = SIZE / 2
RING_R = 300.0          # ring centerline radius
RING_H = 48.0           # half thickness
SWEEP = 270.0           # degrees, clockwise from 12 o'clock
KNOB_R = 64.0
KNOB_DOT_R = 24.0
TICK_H = 15.0           # tick half width (capsule radius)
TICKS = [  # capsule segments (x1, y1, x2, y2): 12 and 3 o'clock, inside the ring
    (CX, CY - 205, CX, CY - 160),
    (CX + 205, CY, CX + 160, CY),
]

START = (CX, CY - RING_R)
END_ANGLE = math.radians(-90 + SWEEP)
END = (CX + RING_R * math.cos(END_ANGLE), CY + RING_R * math.sin(END_ANGLE))


def coverage(distance):
    """Pixel coverage from a signed distance (negative inside)."""
    return min(1.0, max(0.0, 0.5 - distance))


def capsule(px, py, x1, y1, x2, y2, radius):
    dx, dy = x2 - x1, y2 - y1
    t = max(0.0, min(1.0, ((px - x1) * dx + (py - y1) * dy) / (dx * dx + dy * dy)))
    return math.hypot(px - (x1 + t * dx), py - (y1 + t * dy)) - radius


def lerp(a, b, t):
    return tuple(a[i] + (b[i] - a[i]) * t for i in range(3))


def over(base, color, alpha):
    return tuple(base[i] + (color[i] - base[i]) * alpha for i in range(3))


def warm(x, y):
    """The brand gradient: orange (top-left) to red (bottom-right), with a soft top glow."""
    t = (x + y) / (2 * SIZE)
    color = lerp((255, 164, 28), (232, 52, 64), t)
    glow = max(0.0, 1 - math.hypot(x - SIZE * 0.3, y - SIZE * 0.2) / (SIZE * 0.75))
    return over(color, (255, 214, 120), 0.22 * glow * glow)


def render():
    default_rows, dark_rows, tinted_rows = [], [], []
    white = (255, 255, 255)
    for y in range(SIZE):
        d_row, k_row, t_row = bytearray(), bytearray(), bytearray()
        py = y + 0.5
        for x in range(SIZE):
            px = x + 0.5
            dx, dy = px - CX, py - CY
            dist = math.hypot(dx, dy)

            band = abs(dist - RING_R) - RING_H
            track = coverage(band)
            arc = 0.0
            if band < 1.0:
                angle = (math.degrees(math.atan2(dy, dx)) + 90) % 360
                if angle <= SWEEP:
                    arc = coverage(band)
                else:
                    cap = min(math.hypot(px - START[0], py - START[1]),
                              math.hypot(px - END[0], py - END[1])) - RING_H
                    arc = coverage(cap)
            knob_d = math.hypot(px - END[0], py - END[1])
            knob = coverage(knob_d - KNOB_R)
            dot = coverage(knob_d - KNOB_DOT_R)
            tick = 0.0
            for seg in TICKS:
                tick = max(tick, coverage(capsule(px, py, *seg, TICK_H)))

            brand = warm(px, py)

            # Default: white artwork on the warm gradient.
            c = brand
            c = over(c, white, 0.24 * track)
            c = over(c, white, arc)
            c = over(c, white, knob)
            c = over(c, brand, dot)
            c = over(c, white, 0.92 * tick)
            d_row += bytes(int(round(v)) for v in c)

            # Dark: warm artwork on a near-black gradient.
            t = (px + py) / (2 * SIZE)
            bg = lerp((44, 40, 40), (14, 12, 14), t)
            c = bg
            c = over(c, brand, 0.18 * track)
            c = over(c, brand, arc)
            c = over(c, brand, knob)
            c = over(c, bg, dot)
            c = over(c, (255, 196, 120), 0.9 * tick)
            k_row += bytes(int(round(v)) for v in c)

            # Tinted: grayscale, light artwork on black (the system applies the tint).
            g = 18 * (1 - t)
            bg = (g, g, g)
            c = bg
            c = over(c, white, 0.25 * track)
            c = over(c, white, arc)
            c = over(c, white, knob)
            c = over(c, bg, dot)
            c = over(c, (200, 200, 200), 0.9 * tick)
            t_row += bytes(int(round(v)) for v in c)
        default_rows.append(bytes(d_row))
        dark_rows.append(bytes(k_row))
        tinted_rows.append(bytes(t_row))
    return default_rows, dark_rows, tinted_rows


def write_png(path, rows):
    def chunk(kind, data):
        body = kind + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)

    raw = b"".join(b"\x00" + row for row in rows)
    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", SIZE, SIZE, 8, 2, 0, 0, 0))  # 8-bit RGB, opaque
    png += chunk(b"IDAT", zlib.compress(raw, 9))
    png += chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)
    print(f"wrote {os.path.relpath(path)}")


if __name__ == "__main__":
    os.makedirs(OUT_DIR, exist_ok=True)
    default_rows, dark_rows, tinted_rows = render()
    write_png(os.path.join(OUT_DIR, "AppIcon.png"), default_rows)
    write_png(os.path.join(OUT_DIR, "AppIcon-Dark.png"), dark_rows)
    write_png(os.path.join(OUT_DIR, "AppIcon-Tinted.png"), tinted_rows)
