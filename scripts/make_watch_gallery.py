#!/usr/bin/env python3
"""Writes index.html for a folder of Apple Watch screenshots (NN-name.png), captioned by file name."""
import html
import pathlib
import sys

CAPTIONS = {
    "01-list-empty": "Start screen with nothing running",
    "02-library": "Library: your iPhone timers and the built-in presets",
    "03-quick-timer": "Quick timer set with the Digital Crown",
    "04-running": "A countdown running",
    "05-paused": "Paused",
    "06-program": "Interval program (Tabata) with the next segment",
    "07-stopwatch-first-lap": "Stopwatch: the first lap",
    "08-stopwatch-laps-live": "Stopwatch: the current lap against the best one",
    "09-lap-list": "Lap list, newest first",
    "10-stopwatch-paused": "Stopwatch paused",
    "11-overtime": "Overtime: counting up after zero",
    "12-stopwatch-stopped": "Stopwatch stopped, result kept until dismissed",
    "13-list-running": "Several timers at once",
    "14-list-with-iphone": "Timers running on the iPhone, and its library",
    "15-library-synced": "Library with the timers synced from the iPhone",
    "16-iphone-timer": "A timer that alerts on the iPhone",
    "17-iphone-stopwatch": "The iPhone's stopwatch",
    "20-complications-1": "Complications: countdown",
    "20-complications-2": "Complications: interval program",
    "20-complications-3": "Complications: stopwatch with laps",
    "20-complications-4": "Complications: overtime",
    "20-complications-5": "Complications: a timer running on the iPhone",
    "20-complications-6": "Complications: nothing running",
    "30-iphone-board": "iPhone board with the timers running on Apple Watch",
    "31-iphone-board-list": "The same in the list layout",
}

# Section title and the first digit of the file names it holds.
SECTIONS = [
    ("Watch app", "01"),
    ("Complications and Smart Stack", "2"),
    ("iPhone", "3"),
]


def figure(shot: pathlib.Path) -> str:
    name = html.escape(shot.name)
    caption = html.escape(CAPTIONS.get(shot.stem, shot.stem[3:].replace("-", " ")))
    return (
        f'<figure><a href="{name}"><img src="{name}" alt="{caption}" loading="lazy"></a>'
        f"<figcaption>{caption}</figcaption></figure>"
    )


def main(folder: str) -> None:
    root = pathlib.Path(folder)
    shots = sorted(root.glob("*.png"))
    sections = []
    for title, digits in SECTIONS:
        figures = [figure(shot) for shot in shots if shot.name[0] in digits]
        if figures:
            sections.append(f'<h2>{title}</h2>\n<div class="grid">\n{chr(10).join(figures)}\n</div>')
    page = f"""<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Timers Max for Apple Watch</title>
<style>
:root {{ color-scheme: dark; font-family: -apple-system, system-ui, sans-serif; }}
body {{ margin: 0 auto; max-width: 1200px; padding: 2rem; background: #111113; color: #eee; }}
h1 {{ margin: 0; }} h2 {{ margin: 2.5rem 0 1rem; font-size: 1.2rem; }}
.grid {{ display: flex; flex-wrap: wrap; align-items: flex-start; gap: 1.5rem; }}
figure {{ margin: 0; width: 208px; max-width: 100%; }}
img {{ display: block; width: 100%; height: auto; border-radius: 36px; background: #000; outline: 1px solid #333; }}
figcaption {{ margin-top: .5rem; font-size: .85rem; opacity: .75; }}
</style></head><body>
<h1>Timers Max for Apple Watch</h1>
{chr(10).join(sections)}
</body></html>
"""
    (root / "index.html").write_text(page)


if __name__ == "__main__":
    main(sys.argv[1])
