#!/usr/bin/env python3
"""Writes FOLDER/index.html for the pictures of `testSettingsScreenshots` and `testSettingsScreenshotsLarge`.

    python3 scripts/make_settings_gallery.py FOLDER

`before-*.png` in the folder are shown beside their successors.
"""
import html
import pathlib
import sys

GROUPS = [
    ("Before and after", [
        ("before-08-settings", "Settings, before"), ("s1-settings", "Settings, now"),
        ("before-06-presets", "Presets, before"), ("s10-presets", "Presets, now"),
        ("before-04-history", "History, before"), ("s11-history", "History, now")]),
    ("One level down", [
        ("s2-count-in", "Count-in"), ("s3-sounds", "Sounds and Voice"), ("s4-ringing", "Ringing and Reminders"),
        ("s5-alarms", "Alarm Permission"), ("s6-display", "Timer Display"), ("s7-quick-add", "Quick Add Buttons"),
        ("s7-start-time", "Start Time Buttons"), ("s8-data", "Export and Import"), ("s9-about", "About")]),
    ("Dark, largest text size", [
        ("l1-settings", "Settings"), ("l1-ringing", "Ringing and Reminders"), ("l1-alarms", "Alarm Permission"),
        ("l1-display", "Timer Display")]),
    ("Smallest iPhone (SE)", [
        ("se/s1-settings", "Settings"), ("se/s2-count-in", "Count-in"), ("se/s4-ringing", "Ringing and Reminders"),
        ("se/s7-quick-add", "Quick Add Buttons"), ("se/l1-settings", "Settings, largest text"),
        ("se/l1-ringing", "Ringing and Reminders, largest text")]),
]

folder = pathlib.Path(sys.argv[1])
parts = ["""<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<title>Timers Max: settings</title><style>
body{font:16px/1.5 -apple-system,sans-serif;margin:2rem auto;max-width:1100px;padding:0 1rem;color-scheme:light dark}
.row{display:flex;flex-wrap:wrap;gap:1.25rem}figure{margin:0;width:240px}img{width:100%;border-radius:18px;
border:1px solid #8884}figcaption{margin-top:.4rem}</style><h1>Settings</h1>"""]
for title, pictures in GROUPS:
    shown = [(name, text) for name, text in pictures if (folder / f"{name}.png").exists()]
    if not shown:
        continue
    parts.append(f"<h2>{html.escape(title)}</h2><div class=row>")
    parts += [f'<figure><a href="{n}.png"><img src="{n}.png" alt="{html.escape(t)}" loading="lazy"></a>'
              f"<figcaption>{html.escape(t)}</figcaption></figure>" for n, t in shown]
    parts.append("</div>")
(folder / "index.html").write_text("\n".join(parts) + "\n")
