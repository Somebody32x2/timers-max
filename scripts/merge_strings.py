#!/usr/bin/env python3
"""Resolves a merge conflict in Shared/Localizable.xcstrings: keeps both sides' keys.

    python3 scripts/merge_strings.py        during a conflicted merge, from the repo root

Starts from the incoming side and applies what this side added, changed or removed since the merge base.
A key both sides changed differently is reported, and this side's entry is kept.
"""
import json
import subprocess
import sys

PATH = "Shared/Localizable.xcstrings"


def stage(number: int) -> str:
    return subprocess.run(["git", "show", f":{number}:{PATH}"], check=True, capture_output=True, text=True).stdout


def dump(catalog: dict) -> str:
    return json.dumps(catalog, indent=2, separators=(",", " : "), ensure_ascii=False)


base, ours, theirs = (json.loads(stage(n)) for n in (1, 2, 3))
if dump(theirs) != stage(3).rstrip("\n"):
    print("note: the incoming file is not in this script's formatting; the diff may be larger", file=sys.stderr)
merged = theirs["strings"]
order = list(merged)
previous = None
# In this side's order, so a new key lands after the same neighbour and no existing line moves.
for key in list(ours["strings"]) + [k for k in base["strings"] if k not in ours["strings"]]:
    old, mine, other = (c["strings"].get(key) for c in (base, ours, theirs))
    if mine != old and mine != other:
        if other != old:
            print(f"changed on both sides, kept this side's: {key!r}")
        if mine is None:
            if other is not None:
                order.remove(key)
        else:
            if other is None:
                order.insert(order.index(previous) + 1 if previous in order else 0, key)
            merged[key] = mine
    if key in order:
        previous = key
theirs["strings"] = {key: merged[key] for key in order}
with open(PATH, "w", encoding="utf-8") as f:
    f.write(dump(theirs) + ("\n" if stage(3).endswith("\n") else ""))
