#!/usr/bin/env python3
"""add_weapon_fx.py — give every two-handed firearm prefab its muzzle socket and fx children.

Idempotent: (re)computes `socket.muzzle` from the mesh's front tip (barrel centre) and writes
the `children` bindings that the generic fire-tree drives:

    fx.muzzle_flash   at socket.muzzle
    fx.sound          unsuppressed takes (unless "suppressed")
    fx.sound          suppressed take   (when  "suppressed")

Audio takes come from assets/audio/weapon/<stem>/ (tools/extract_weapon_audio.py).

    python3 tools/add_weapon_fx.py [stem ...]
"""
import glob, json, os, struct, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ITEM_DIR = os.path.join(ROOT, "assets", "item")

# fire mode + rate (rounds/min) per weapon (PUBG values)
FIRE = {
    "ak47": ("auto", 600), "m16": ("burst", 900), "hk416": ("auto", 700),
    "scar_l": ("auto", 600), "groza": ("auto", 750), "m249": ("auto", 750),
    "awm": ("semi", 35), "kar98k": ("semi", 30), "m24": ("semi", 35),
    "mk14": ("auto", 600), "mini14": ("semi", 400), "sks": ("semi", 300),
    "vector": ("auto", 1100), "ump": ("auto", 650), "uzi": ("auto", 1000),
    "thompson": ("auto", 700), "m1897": ("semi", 80), "saiga12": ("semi", 240),
    "beretta686": ("semi", 150),
}


def glb_positions(path):
    d = open(path, "rb").read()
    clen, _ = struct.unpack_from("<II", d, 12)
    j = json.loads(d[20:20 + clen])
    off = 20 + clen
    blen, _ = struct.unpack_from("<II", d, off)
    buf = d[off + 8:off + 8 + blen]
    out = []
    for m in j.get("meshes", []):
        for p in m["primitives"]:
            a = j["accessors"][p["attributes"]["POSITION"]]
            bv = j["bufferViews"][a["bufferView"]]
            start = bv.get("byteOffset", 0) + a.get("byteOffset", 0)
            stride = bv.get("byteStride", 12)
            n = a["count"]
            if stride == 12:
                v = struct.unpack_from("<%df" % (n * 3), buf, start)
                out += [(v[i * 3], v[i * 3 + 1], v[i * 3 + 2]) for i in range(n)]
            else:
                for i in range(n):
                    out.append(struct.unpack_from("<3f", buf, start + i * stride))
    return out


def muzzle_of(pts):
    zmin = min(p[2] for p in pts); zmax = max(p[2] for p in pts)
    L = zmax - zmin
    front = [p for p in pts if p[2] >= zmax - 0.04 * L]
    if not front:
        front = [p for p in pts if p[2] >= zmax - 0.1 * L]
    cx = sum(p[0] for p in front) / len(front)
    cy = sum(p[1] for p in front) / len(front)
    return [round(cx, 4), round(cy, 4), round(zmax - 0.012, 4)]


IMPACT_SOUNDS = ",".join("assets/audio/impact/dirt_%02d.wav" % i for i in (1, 2, 3))


def fx_children(stem):
    children = [
        {"socket": "socket.muzzle", "prefab": "fx.muzzle_flash", "params": {}},
        {"socket": "socket.muzzle", "prefab": "fx.tracer", "params": {}},
        {"socket": "socket.muzzle", "prefab": "fx.decal", "params": {}},
    ]
    adir = os.path.join(ROOT, "assets", "audio", "weapon", stem)
    takes = sorted(os.path.basename(p) for p in glob.glob(os.path.join(adir, "fire_[0-9]*.wav")))
    if not takes:
        return children
    sound_list = ",".join("assets/audio/weapon/%s/%s" % (stem, t) for t in takes)
    children.append({
        "socket": "socket.muzzle", "prefab": "fx.sound",
        "params": {
            "sound": sound_list, "volume": "0.85", "pitch_jitter": "0.05",
            "range": "160", "unless": "suppressed",
        },
    })
    sup = "assets/audio/weapon/%s/fire_suppressed_01.wav" % stem
    if os.path.exists(os.path.join(ROOT, sup)):
        sup_params = {"sound": sup, "volume": "0.55", "pitch_jitter": "0.03", "range": "70",
                      "when": "suppressed"}
    else:  # no suppressed take for this weapon: dull the same sound down
        sup_params = {"sound": sound_list, "volume": "0.38", "pitch": "0.92",
                      "pitch_jitter": "0.03", "range": "70", "when": "suppressed"}
    children.append({"socket": "socket.muzzle", "prefab": "fx.sound", "params": sup_params})
    children.append({
        "socket": "socket.muzzle", "prefab": "fx.sound",
        "params": {
            "sound": IMPACT_SOUNDS, "trigger": "impact", "volume": "0.55",
            "pitch_jitter": "0.08", "range": "80", "cooldown": "0.02",
        },
    })
    for fname, at, vol in (("reload_out.wav", "0.20", "0.75"), ("reload_in.wav", "0.55", "0.75"), ("reload_bolt.wav", "0.86", "0.7")):
        rp = "assets/audio/weapon/%s/%s" % (stem, fname)
        if os.path.exists(os.path.join(ROOT, rp)):
            children.append({"socket": "socket.muzzle", "prefab": "fx.sound", "params": {
                "sound": rp, "trigger": "reload", "at": at, "volume": vol,
                "pitch_jitter": "0.03", "range": "45", "cooldown": "0.02"}})
    return children


def main():
    want = set(sys.argv[1:])
    stems = sorted(os.path.basename(d) for d in glob.glob(os.path.join(ITEM_DIR, "*"))
                   if os.path.isdir(os.path.join(ITEM_DIR, d)))
    for stem in stems:
        if want and stem not in want:
            continue
        pf_path = os.path.join(ITEM_DIR, stem, stem + ".prefab.json")
        glb = os.path.join(ITEM_DIR, stem, stem + ".glb")
        if not os.path.exists(pf_path) or not os.path.exists(glb):
            continue
        pf = json.load(open(pf_path))
        if pf.get("params", {}).get("two_handed") != "true":
            continue
        pts = glb_positions(glb)
        sockets = [s for s in pf.get("sockets", []) if s.get("name") != "socket.muzzle"]
        sockets.append({"name": "socket.muzzle", "position": muzzle_of(pts),
                        "rotation": [0, 0, 0, 1], "scale": 1})
        pf["sockets"] = sockets
        pf["children"] = fx_children(stem)
        mode, rpm = FIRE.get(stem, ("semi", 300))
        pf.setdefault("params", {})["fire_mode"] = mode
        pf["params"]["fire_rate"] = str(rpm)
        if mode == "burst":
            pf["params"]["burst"] = "3"
        with open(pf_path, "w") as f:
            json.dump(pf, f, indent=2); f.write("\n")
        print("%-11s muzzle=%s children=%d" % (stem, sockets[-1]["position"], len(pf["children"])))


if __name__ == "__main__":
    main()
