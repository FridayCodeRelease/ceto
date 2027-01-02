#!/usr/bin/env python3
"""add_reload_sfx.py — attach the reload sound triggers (mag out / mag in / bolt) to every
weapon prefab, using the takes extracted by tools/extract_weapon_audio.py --reloads.
Idempotent: replaces any existing `trigger: reload` fx.sound children."""
import glob, json, os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ITEMS = os.path.join(ROOT, "assets", "item")
TAKES = (("reload_out.wav", "0.20", "0.75"), ("reload_in.wav", "0.55", "0.75"), ("reload_bolt.wav", "0.86", "0.7"))

for p in sorted(glob.glob(os.path.join(ITEMS, "*", "*.prefab.json"))):
    stem = os.path.basename(os.path.dirname(p))
    d = json.load(open(p))
    if d.get("params", {}).get("kind") != "weapon" or d.get("params", {}).get("two_handed") != "true":
        continue
    kids = [k for k in d.get("children", []) if not (k.get("prefab") == "fx.sound" and k.get("params", {}).get("trigger") == "reload")]
    added = 0
    for fname, at, vol in TAKES:
        path = "assets/audio/weapon/%s/%s" % (stem, fname)
        if not os.path.exists(os.path.join(ROOT, path)):
            continue
        kids.append({"socket": "socket.muzzle", "prefab": "fx.sound", "params": {
            "sound": path, "trigger": "reload", "at": at, "volume": vol,
            "pitch_jitter": "0.03", "range": "45", "cooldown": "0.02"}})
        added += 1
    if added:
        d["children"] = kids
        open(p, "w").write(json.dumps(d, indent=2) + "\n")
        print("%-11s +%d reload sounds" % (stem, added))
