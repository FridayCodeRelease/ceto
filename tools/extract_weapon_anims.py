#!/usr/bin/env python3
"""extract_weapon_anims.py — harvest the PUBG per-weapon humanoid reload animations and the
per-caliber recoil (firing) sequences from the TslGame paks, retarget them onto the ceto
rig and append them to assets/characters/player/player.glb.

  * reload:  Animations/.../WeaponOperation/<dir>/<Seq> (+ <Seq>_Base)  -> clip `reload_<stem>`
  * recoil:  Animations/.../Rifle/Recoil/Rifle_Recoil_Stand_<cal> (+ Rifle_Combat_Stand_Hipfire)
             -> clip `recoil_<cal>`
Also writes `reload_time` + `recoil_clip` params into every firearm prefab.

Prerequisites (external, like extract_weapons.py):
    UMODEL=/tmp/UEViewer/umodel
    PAKS=/mnt/ssd_store02/trrntz/OG_BATTLEGROUNDS/TslGame/Content/Paks
    blender on PATH

    python3 tools/extract_weapon_anims.py [stem ...]
"""
import glob, json, os, re, shutil, struct, subprocess, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
UMODEL = os.environ.get("UMODEL", "/tmp/UEViewer/umodel")
PAKS = os.environ.get("PAKS", "/mnt/ssd_store02/trrntz/OG_BATTLEGROUNDS/TslGame/Content/Paks")
STAGE = Path("/tmp/weapon_anims")
PLAYER = ROOT / "assets/characters/player/player.glb"
ADD_CLIP = ROOT / "tools/blender/add_psa_clip.py"

RELOADS = {
    "ak47": ("AK", "Weapon_AK_Reload_Tactical"),
    "awm": ("AWM", "Weapon_AWM_Reload_Tactical"),
    "beretta686": ("686", "Weapon_686_Reload"),
    "groza": ("Groza", "Weapon_Groza_Reload"),
    "hk416": ("HK416", "Weapon_HK416_Reload"),
    "kar98k": ("Kar98k", "Weapon_Kar98k_ReloadFast"),
    "m16": ("M16", "Weapon_M16_Reload"),
    "m24": ("M24", "Weapon_M24_Reload"),
    "m249": ("M249", "Weapon_M249_Reload"),
    "mini14": ("Mini14", "Weapon_Mini14_Reload_Tactical"),
    "mk14": ("Mk14", "Weapon_Mk14_Reload_Tactical"),
    "scar_l": ("SCARL", "Weapon_SCAR_Reload"),
    "sks": ("SKS", "Weapon_SKS_Reload_Tactical"),
    "saiga12": ("Saiga", "Weapon_Saiga_Reload_Tactical"),
    "thompson": ("Tommygun", "Weapon_Tommygun_Reload"),
    "ump": ("UMP", "Weapon_UMP_Reload"),
    "uzi": ("Uzi", "Weapon_Uzi_Reload_Tactical"),
    "vector": ("Vector", "Weapon_Vector_Reload"),
    "m1897": ("Winchester", "Weapon_Winchester_Reload"),
}
RECOIL_CALIBER = {
    "ak47": "762", "groza": "762", "m24": "762", "kar98k": "762", "sks": "762",
    "mk14": "762_EBR",
    "m16": "556", "hk416": "556", "scar_l": "556", "mini14": "556", "m249": "556",
    "ump": "9", "uzi": "9", "vector": "9", "thompson": "9",
    "saiga12": "12cal", "m1897": "12cal", "beretta686": "12cal",
    "awm": "Sniper",
}
CALIBERS = ["762", "762_EBR", "556", "9", "12cal", "Sniper"]
HIPS = "Rifle_Combat_Stand_Hipfire"


def psa_info(path, seq_wanted=""):
    """(frames, rate, animated_bone_count) of a PSA sequence (first or named)."""
    d = Path(path).read_bytes()
    off = 0
    names, kat, nb, seqs = [], 0, 0, []
    while off < len(d):
        cid = d[off:off + 20].split(b'\0')[0].decode()
        _, ds, dc = struct.unpack_from("<Iii", d, off + 20)
        off += 32
        if cid == "BONENAMES":
            names = [d[off + k * 120:off + k * 120 + 64].split(b'\0')[0].decode() for k in range(dc)]
        elif cid == "ANIMINFO":
            for k in range(dc):
                o = off + k * ds
                nm = d[o:o + 64].split(b'\0')[0].decode(); o += 128 + 16
                _, _, rate = struct.unpack_from("<fff", d, o); o += 12
                _, first, nf = struct.unpack_from("<iii", d, o)
                seqs.append((nm, rate, nf, first))
        elif cid == "ANIMKEYS":
            kat, nb = off, dc
        off += ds * dc
    n = len(names)
    info = next((s for s in seqs if s[0] == seq_wanted), seqs[0] if seqs else ("", 30.0, 0, 0))
    _, rate, frames, first = info
    moved = 0
    for i in range(n):
        for f in range(frames):
            q = struct.unpack_from("<4f", d, kat + ((first + f) * n + i) * 32 + 12)
            if abs(abs(q[3]) - 1.0) > 1e-4 or abs(q[0]) + abs(q[1]) + abs(q[2]) > 1e-4:
                moved += 1
                break
    return frames, rate, moved


def export_psa(pkg, outdir):
    """Returns (psa_path, seq_name) for the requested animation (may live in a multi-seq psa)."""
    outdir.mkdir(parents=True, exist_ok=True)
    subprocess.run([UMODEL, f"-path={PAKS}", "-game=ue4.14", "-export", f"-out={outdir}", pkg],
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    tail = pkg.rsplit("/", 1)[-1]
    hits = list(outdir.glob(f"**/{tail}.psa"))
    if hits:
        return hits[0], tail
    # multi-sequence skeleton psa: look for one containing this sequence
    for hit in outdir.glob("**/*.psa"):
        if tail in psa_sequence_names(hit):
            return hit, tail
    return None, tail


def psa_sequence_names(path):
    d = Path(path).read_bytes()
    off = 0
    out = []
    while off < len(d):
        cid = d[off:off + 20].split(b'\0')[0].decode()
        _, ds, dc = struct.unpack_from("<Iii", d, off + 20)
        off += 32
        if cid == "ANIMINFO":
            for k in range(dc):
                out.append(d[off + k * ds:off + k * ds + 64].split(b'\0')[0].decode())
        off += ds * dc
    return out


def props_info(outdir, seq_name):
    """(additive, base_package) from the exported <seq>.props.txt (first AdditiveAnimType /
    RefPoseSeq block is the sequence itself)."""
    hits = list(outdir.glob(f"**/{seq_name}.props.txt"))
    if not hits:
        return False, ""
    txt = hits[0].read_text(errors="replace")
    m = re.search(r"AdditiveAnimType\s*=\s*([A-Za-z0-9_]+)", txt)
    additive = bool(m) and m.group(1) != "AAT_None"
    base_pkg = ""
    r = re.search(r"RefPoseSeq\s*=\s*AnimSequence4?'?/?Game/([^']+?)'", txt)
    if r:
        base_pkg = r.group(1).split(".")[0]
    return additive, base_pkg


def ensure_base(base_pkg, base_name, outdir):
    """Find the already-exported base psa in outdir, or export its package."""
    for hit in outdir.glob("**/*.psa"):
        if base_name in psa_sequence_names(hit):
            return hit, base_name
    if base_pkg:
        return export_psa(base_pkg, outdir)
    return None, ""


def ensure_ref_psk():
    ref = STAGE / "ref.psk"
    if ref.exists():
        return ref
    out = STAGE / "ref"
    subprocess.run([UMODEL, f"-path={PAKS}", "-game=ue4.14", "-export", "-psk", f"-out={out}",
                    "Character/Avatar_Female/BaseBody/Meshes/F_BaseBody_01"],
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    hits = list(out.glob("**/*.psk"))
    if not hits:
        raise SystemExit("could not export the reference skeleton psk")
    STAGE.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(hits[0], ref)
    return ref


def build_clip(seq_psa, seq_name, base_psa, base_name, name, ref):
    cmd = ["blender", "-b", "--python", str(ADD_CLIP), "--", str(seq_psa), str(ref), name]
    if base_psa:
        cmd += [str(base_psa), seq_name, base_name]
    elif len(psa_sequence_names(seq_psa)) > 1:
        cmd += ["", seq_name, ""]
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0 or "wrote clip" not in r.stdout:
        print("  FAILED", name, r.stdout[-800:], r.stderr[-400:])
        return False
    return True


def main():
    want = set(sys.argv[1:])
    ref = ensure_ref_psk()

    # ---- per-weapon reload ----
    reload_time = {}
    for stem, (folder, seq) in RELOADS.items():
        if want and stem not in want:
            continue
        outdir = STAGE / stem
        main_psa, main_name = export_psa(f"Animations/Battlegrounds/Anims/WeaponOperation/{folder}/{seq}", outdir)
        if main_psa is None:
            print("reload %-11s MISSING %s/%s" % (stem, folder, seq)); continue
        frames, rate, moved = psa_info(main_psa, main_name)
        additive, base_pkg = props_info(outdir, main_name)
        base_psa, base_name = None, ""
        if not additive:
            # multi-sequence packages have no per-sequence props.txt: a matching <seq>_Base
            # sequence in the same psa means this is an additive delta as well
            b_psa, b_name = ensure_base("", main_name + "_Base", outdir)
            if b_psa is not None:
                additive, base_psa, base_name = True, b_psa, b_name
        if additive and base_psa is None:
            if len(psa_sequence_names(main_psa)) > 1:
                base_psa, base_name = ensure_base(base_pkg, base_pkg.rsplit("/", 1)[-1] if base_pkg else main_name + "_Base", outdir)
            else:
                base_psa, base_name = export_psa(base_pkg or f"Animations/Battlegrounds/Anims/WeaponOperation/{folder}/{seq}_Base", outdir)
        dur = frames / rate
        if build_clip(main_psa, main_name, base_psa, base_name, "reload_" + stem, ref):
            reload_time[stem] = round(dur, 3)
            print("reload %-11s %d frames @ %.1f fps = %.2f s%s" % (
                stem, frames, rate, dur, " (base+delta)" if additive else ""))
        else:
            print("reload %-11s retarget failed" % stem)

    # ---- per-caliber recoil (firing) ----
    recoil_time = {}
    idle_dir = STAGE / "idle"
    hip_psa = export_psa(f"Animations/Battlegrounds/Anims/Rifle/Idling/{HIPS}", idle_dir)
    if hip_psa[0] is None:
        hip_psa = (None, "")
    for cal in CALIBERS:
        if want and not any(RECOIL_CALIBER.get(s) == cal and s in want for s in RECOIL_CALIBER):
            continue
        outdir = STAGE / ("recoil_" + cal)
        r_psa, r_name = export_psa(f"Animations/Battlegrounds/Anims/Rifle/Recoil/Rifle_Recoil_Stand_{cal}", outdir)
        if r_psa is None:
            print("recoil %-8s MISSING" % cal); continue
        frames, rate, moved = psa_info(r_psa, r_name)
        base = hip_psa if moved < 60 else None
        dur = frames / rate
        if build_clip(r_psa, r_name, base[0] if base else None, base[1] if base else "", "recoil_" + cal.lower(), ref):
            recoil_time[cal] = round(dur, 3)
            print("recoil %-8s %d frames @ %.1f fps = %.2f s%s" % (
                cal, frames, rate, dur, " (hipfire+delta)" if base else ""))
        else:
            print("recoil %-8s retarget failed" % cal)

    # ---- write prefab params ----
    for stem in RELOADS:
        pf_path = ROOT / "assets/item" / stem / (stem + ".prefab.json")
        if not pf_path.exists():
            continue
        pf = json.loads(pf_path.read_text())
        params = pf.setdefault("params", {})
        if stem in reload_time:
            params["reload_time"] = str(reload_time[stem])
        cal = RECOIL_CALIBER.get(stem)
        if cal and cal in recoil_time:
            params["recoil_clip"] = "recoil_" + cal.lower()
            params["recoil_time"] = str(recoil_time[cal])
        pf_path.write_text(json.dumps(pf, indent=2) + "\n")
    print("prefab params updated")


if __name__ == "__main__":
    main()
