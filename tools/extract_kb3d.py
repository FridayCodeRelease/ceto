#!/usr/bin/env python3
"""extract_kb3d.py — KitBash3D Treasure-Island kit + rock kit -> ceto prop prefabs.

  python3 tools/extract_kb3d.py      (needs pillow; runs Blender headless)

Steps:
  1. downsample the pack's 2K basecolours (and opacity cutouts) from
     assets/download/kb3d_treasureisland.png.2k.zip to 512 px PNGs in /tmp/kb3d_tex_small,
     plus the rock kit's basecolour from assets/download/rock/textures;
  2. run tools/blender/extract_kb3d_prefabs.py to join each kit piece / building / the
     ship hull into a ceto prefab under assets/prop/<stem>/ (bottom-centre pivot, one
     shared 512 px texture set, prop.static classname -> solid for bullets and vehicles).
Then `make palette` (or `make kb3d`) refreshes the Blender asset library.
"""
import io, os, subprocess, sys, zipfile
from pathlib import Path
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
ZIP = ROOT / "assets/download/kb3d_treasureisland.png.2k.zip"
ROCK_TEX = ROOT / "assets/download/rock/textures/rock_basecolor.png"
OUT = Path(os.environ.get("KB3D_TEX_SMALL", "/tmp/kb3d_tex_small"))
SIZE = 512


def prep_textures():
    OUT.mkdir(parents=True, exist_ok=True)
    z = zipfile.ZipFile(ZIP)
    names = set(z.namelist())
    mats = sorted(n[len("KB3D_TIS_"):-len("_basecolor.png")] for n in names if n.endswith("_basecolor.png"))
    for m in mats:
        bc = Image.open(io.BytesIO(z.read("KB3D_TIS_%s_basecolor.png" % m))).convert("RGB")
        bc.thumbnail((SIZE, SIZE), Image.LANCZOS)
        opn = "KB3D_TIS_%s_opacity.png" % m
        if opn in names:                      # cutout (palm fronds, thatch, burlap, wicker)
            op = Image.open(io.BytesIO(z.read(opn))).convert("L").resize(bc.size, Image.LANCZOS)
            bc = bc.convert("RGBA")
            bc.putalpha(op)
        bc.save(OUT / (m + ".png"), optimize=True)
    # the user's rock kit (cliffs / terrain kit-bash block) and a neutral fill for the
    # pack's un-materialed helper faces
    im = Image.open(ROCK_TEX).convert("RGB")
    im.thumbnail((SIZE, SIZE), Image.LANCZOS)
    im.save(OUT / "RockKit.png", optimize=True)
    Image.new("RGB", (64, 64), (82, 69, 54)).save(OUT / "Material.png")
    print("textures: %d materials -> %s" % (len(mats), OUT))


def main():
    prep_textures()
    cmd = [os.environ.get("BLENDER", "blender"), "-b", "--python",
           str(ROOT / "tools/blender/extract_kb3d_prefabs.py")]
    if not os.environ.get("DISPLAY"):
        cmd = ["xvfb-run", "-a"] + cmd
    print("running:", " ".join(cmd))
    sys.exit(subprocess.call(cmd))


if __name__ == "__main__":
    main()
