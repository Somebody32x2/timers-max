#!/usr/bin/env python3
"""Writes index.html for a folder of screenshots (NN-name.png), captioned by file name."""
import html
import pathlib
import sys

CAPTIONS = {
    "01-board": "Timer board — several timers running at once, one in red overtime",
    "02-program": "Interval program (Tabata) running, with the segment list",
    "03-overtime": "Overcount: counting up after zero in red",
    "04-history": "History of runs with overall stats",
    "05-stats": "Per-timer statistics and Swift Charts",
    "06-presets": "Presets library",
    "07-editor": "Timer editor with the program editor",
    "08-settings": "Settings: default count-in, sounds, AlarmKit",
    "09-dynamic-island": "Live Activity in the Dynamic Island",
    "10-lock-screen": "Live Activity on the Lock Screen",
    "11-laps": "Stopwatch laps: Lap is a calm round button beside Pause and Stop (1.2)",
    "12-laps-undo": "Right after a lap: small Undo Lap under the controls for 5 s (1.2)",
    "11-laps-before": "Before 1.2: the full-width blue Lap bar",
    "12-laps-undo-before": "Before 1.2: Undo Lap above the Lap bar",
}


def main(folder: str) -> None:
    root = pathlib.Path(folder)
    shots = sorted(p for p in root.glob("*.png"))
    figures = []
    for shot in shots:
        caption = CAPTIONS.get(shot.stem, shot.stem.replace("-", " "))
        figures.append(
            f'<figure><a href="{html.escape(shot.name)}"><img src="{html.escape(shot.name)}" '
            f'alt="{html.escape(caption)}" loading="lazy"></a><figcaption>{html.escape(caption)}</figcaption></figure>'
        )
    page = f"""<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Timers — screenshots</title>
<style>
:root {{ color-scheme: light dark; font-family: -apple-system, system-ui, sans-serif; }}
body {{ margin: 0 auto; max-width: 1400px; padding: 2rem; }}
h1 {{ margin: 0 0 .25rem; }} p {{ margin: 0 0 2rem; opacity: .75; }}
.grid {{ display: grid; grid-template-columns: repeat(auto-fill, minmax(240px, 1fr)); gap: 1.5rem; }}
figure {{ margin: 0; }} img {{ width: 100%; border-radius: 24px; box-shadow: 0 4px 20px #0003; }}
figcaption {{ margin-top: .5rem; font-size: .9rem; }}
</style></head><body>
<h1>Timers</h1>
<p>iOS multi-timer app — screenshots from the iPhone 18 Pro simulator (iOS 27.3), captured by the UI test suite.</p>
<div class="grid">
{chr(10).join(figures)}
</div></body></html>
"""
    (root / "index.html").write_text(page)


if __name__ == "__main__":
    main(sys.argv[1])
