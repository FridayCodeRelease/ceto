#!/usr/bin/env python3
"""extract_weapons.py — pull the TslGame (PUBG) long-gun arsenal out of the UE4 paks and
build a ceto weapon prefab for each (umodel export -> tools/blender/build_weapon.py).

Needs an external UE Viewer build and the extracted pak dir (env overridable):
    UMODEL=/tmp/UEViewer/umodel
    PAKS=/mnt/ssd_store02/trrntz/OG_BATTLEGROUNDS/TslGame/Content/Paks

    python3 tools/extract_weapons.py [stem ...]   # all, or just the named stems

The AK-47 is already hand-tuned at assets/item/ak47/; this script does the rest.
One-handed pistols need a different grip profile and are not included here.
"""
import glob, os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
UMODEL = os.environ.get("UMODEL", "/tmp/UEViewer/umodel")
PAKS = os.environ.get("PAKS", "/mnt/ssd_store02/trrntz/OG_BATTLEGROUNDS/TslGame/Content/Paks")
STAGE = "/tmp/arsenal"
GAME = "ue4.14"

# stem, package mesh path, display name, ammo, ammo_max, sight kind
WEAPONS = [
    ("m16",       "Weapon/Rifles/M16/Meshes/m16_setting",           "M16A4",      30, 30, "dot"),
    ("awm",       "Weapon/Rifles/AWM/Meshes/AWM_setting",           "AWM",         5,  5, "scope"),
    ("hk416",     "Weapon/Rifles/HK416/Meshes/HK416_setting",       "HK416",      30, 30, "holo"),
    ("scar_l",    "Weapon/Rifles/SCAR-L/Meshes/scar-L_setting",     "SCAR-L",     30, 30, "iron"),
    ("groza",     "Weapon/Rifles/GROZA/Meshes/GROZA_Set",      "Groza",      30, 30, "dot"),
    ("m249",      "Weapon/Rifles/M249/Meshes/M249_setting",         "M249",      100,100, "iron"),
    ("kar98k",    "Weapon/Rifles/Kar98k/Meshes/kar98k_setting",     "Kar98k",      5,  5, "scope"),
    ("m24",       "Weapon/Rifles/m24/Meshes/m24_setting",           "M24",         5,  5, "scope"),
    ("mk14",      "Weapon/Rifles/MK14/Meshes/MK14EBR_Set",     "MK14",       20, 20, "scope"),
    ("mini14",    "Weapon/Rifles/Mini14/Meshes/Mini14_Set",    "Mini14",     20, 20, "dot"),
    ("sks",       "Weapon/Rifles/SKS/Meshes/SKS_setting",           "SKS",        10, 10, "scope"),
    ("vector",    "Weapon/Rifles/Vector/Meshes/vector_setting",     "Vector",     13, 13, "holo"),
    ("ump",       "Weapon/Rifles/UMP/Meshes/UMP_setting",           "UMP",        25, 25, "iron"),
    ("uzi",       "Weapon/Rifles/UZI/Meshes/uzi_setting",           "Uzi",        25, 25, "iron"),
    ("thompson",  "Weapon/Rifles/Thompson/Meshes/Thompson_setting", "Thompson",   30, 30, "iron"),
    ("m1897",     "Weapon/Rifles/m1897/Meshes/m1897_setting",       "M1897",       5,  5, "iron"),
    ("saiga12",   "Weapon/Rifles/saiga-12/Meshes/Saiga12_setting",  "Saiga-12",    5,  5, "iron"),
    ("beretta686","Weapon/Rifles/Beretta686/Meshes/Beretta686_setting","Beretta 686",2, 2, "iron"),
]

# parts not baked into the assembled `_setting` mesh (separate folding/skeleton stocks)
EXTRA = {
    "hk416": ["Weapon/Rifles/HK416/Meshes/HK416_Stock_setting"],
    "vector": ["Weapon/Rifles/Vector/Meshes/Vector_Stock_setting"],
    "uzi": ["Weapon/Rifles/UZI/Meshes/uzi_stock_setting"],
}

DIFFUSE_RE = re.compile(r"(_d|_D|_diffuse|_Diffuse|_albedo|_Albedo|_basecolor|_BaseColor)\.png$")


def extract(stem, pkg, extras=()):
    out = os.path.join(STAGE, stem)
    subprocess.run(["rm", "-rf", out], check=False)
    os.makedirs(out, exist_ok=True)
    r = subprocess.run([UMODEL, f"-path={PAKS}", f"-game={GAME}", "-export", "-gltf", "-png",
                        f"-out={out}", pkg], capture_output=True, text=True)
    for e in extras:
        subprocess.run([UMODEL, f"-path={PAKS}", f"-game={GAME}", "-export", "-gltf", "-png",
                        f"-out={out}", e], capture_output=True, text=True)
    gltfs = glob.glob(os.path.join(out, "**", "*.gltf"), recursive=True)
    if not gltfs:
        print("  umodel produced no gltf for", pkg)
        print(r.stdout[-400:], r.stderr[-400:])
        return None, None
    gltf = sorted(gltfs, key=lambda p: len(p))[0]
    pngs = glob.glob(os.path.join(out, "**", "*.png"), recursive=True)
    diff = [p for p in pngs if DIFFUSE_RE.search(p)]
    if not diff:
        diff = sorted(pngs, key=lambda p: -os.path.getsize(p))[:1]
    diffuse = max(diff, key=os.path.getsize) if diff else None
    return gltf, diffuse


def main():
    want = set(sys.argv[1:])
    for stem, pkg, item_name, ammo, ammo_max, sight in WEAPONS:
        if want and stem not in want:
            continue
        print(f"=== {stem} ({item_name}) ===")
        gltf, diffuse = extract(stem, pkg, EXTRA.get(stem, []))
        if not gltf:
            continue
        extra_gltfs = [g for g in glob.glob(os.path.join(STAGE, stem, "**", "*.gltf"), recursive=True) if g != gltf]
        subprocess.run([
            "blender", "-b", "--python",
            os.path.join(ROOT, "tools", "blender", "build_weapon.py"), "--",
            gltf, stem, item_name, str(ammo), str(ammo_max), sight, diffuse or "", *extra_gltfs,
        ], check=True)


if __name__ == "__main__":
    main()
