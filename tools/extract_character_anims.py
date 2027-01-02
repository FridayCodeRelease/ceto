#!/usr/bin/env python3
"""extract_character_anims.py — retarget the PUBG swimming clips and vehicle seat clips onto
the ceto player rig and append them to player.glb.

    swim_idle swim_fwd swim_back swim_left swim_right
    sit_boat_driver sit_boat_passenger sit_car_driver sit_car_passenger

    UMODEL=/tmp/UEViewer/umodel PAKS=<paks> python3 tools/extract_character_anims.py [clip ...]
"""
import glob, os, shutil, struct, subprocess, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
UMODEL = os.environ.get("UMODEL", "/tmp/UEViewer/umodel")
PAKS = os.environ.get("PAKS", "/mnt/ssd_store02/trrntz/OG_BATTLEGROUNDS/TslGame/Content/Paks")
STAGE = Path("/tmp/char_anims")
REF = Path("/tmp/weapon_anims/ref.psk")
ADD = ROOT / "tools/blender/add_psa_clip.py"

SWIM = "Animations/Battlegrounds/Anims/Swimming/"
VEH = "Animations/Battlegrounds/Anims/Vehicle/"
CLIPS = {
    "swim_idle":  SWIM + "Swim_Idle",
    "swim_fwd":   SWIM + "Swim_F",
    "swim_back":  SWIM + "Swim_B",
    "swim_left":  SWIM + "Swim_L",
    "swim_right": SWIM + "Swim_R",
    "sit_boat_driver":     VEH + "Boat/Vehicle_Boat_Driver",
    "sit_boat_passenger":  VEH + "Boat/Vehicle_Boat_Passenger1_Unarmed_Idle",
    "sit_car_driver":      VEH + "Dacia/Vehicle_Dacia_Driver",
    "sit_car_passenger":   VEH + "Dacia/Vehicle_Dacia_Passenger_Unarmed",
}


def ensure_ref():
    if REF.exists(): return REF
    out = STAGE / "ref"
    subprocess.run([UMODEL, f"-path={PAKS}", "-game=ue4.14", "-export", "-psk", f"-out={out}",
                    "Character/Avatar_Female/BaseBody/Meshes/F_BaseBody_01"],
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    hits = list(out.glob("**/*.psa")) + list(out.glob("**/*.psk"))
    psk = [h for h in hits if h.suffix == ".psk"]
    STAGE.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(psk[0], REF); return REF


def psa_info(path, seq=""):
    d = Path(path).read_bytes(); off = 0; nf = 0; rate = 30.0
    while off < len(d):
        cid = d[off:off + 20].split(b'\0')[0].decode(); _, ds, dc = struct.unpack_from("<Iii", d, off + 20)
        off += 32
        if cid == "ANIMINFO":
            nm = d[off:off + 64].split(b'\0')[0].decode()
            if not seq or nm == seq:
                o = off + 128 + 16
                _, _, rate = struct.unpack_from("<fff", d, o); o += 12
                _, _first, nf = struct.unpack_from("<iii", d, o)
                seq = nm
        off += ds * dc
    return nf, rate


def main():
    want = set(sys.argv[1:])
    ref = ensure_ref()
    for name, pkg in CLIPS.items():
        if want and name not in want: continue
        out = STAGE / name
        if out.exists(): shutil.rmtree(out)
        out.mkdir(parents=True)
        subprocess.run([UMODEL, f"-path={PAKS}", "-game=ue4.14", "-export", f"-out={out}", pkg],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        tail = pkg.rsplit("/", 1)[-1]
        psas = list(out.rglob(tail + ".psa"))
        if not psas:
            psas = [p for p in out.rglob("*.psa") if "Rifle_" not in p.name and "Skeleton" not in p.name]
        if not psas:
            print(name, "MISSING", pkg); continue
        psa = psas[0]
        nf, rate = psa_info(psa, tail)
        cmd = ["blender", "-b", "--python", str(ADD), "--", str(psa), str(ref), name, "", tail, ""]
        r = subprocess.run(cmd, capture_output=True, text=True)
        if "wrote clip" not in r.stdout:
            print(name, "FAILED", r.stdout[-300:], r.stderr[-200:]); continue
        print("%-20s %s frames @ %.1f fps = %.2f s" % (name, nf, rate, nf / rate))


if __name__ == "__main__":
    main()
