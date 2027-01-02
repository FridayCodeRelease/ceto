#!/usr/bin/env python3
"""extract_weapon_audio.py — harvest the TslGame weapon shot sounds into
assets/audio/weapon/<stem>/ (fire_01.wav ... + fire_suppressed_01.wav).

The gun sounds live inside the Wwise sound bank (TslGame-WindowsNoEditor_sound.pak ->
WwiseAudio/Windows/WeaponsBank.bnk) as compressed audio; this script dumps the bank with
vgmstream, maps the Wwise File Ids back to their source names via WeaponsBank.xml, and
copies the per-weapon `Weapon_<W>_Shot_Local_NN` takes plus the suppressed fire layer.

Prerequisites (external, like umodel for extract_weapons.py):
    VGMSTREAM=/tmp/vgmstream/build/cli/vgmstream-cli   # built from source
    PAKS=/mnt/ssd_store02/trrntz/OG_BATTLEGROUNDS/TslGame/Content/Paks

    python3 tools/extract_weapon_audio.py [stem ...]
"""
import glob, os, re, shutil, struct, subprocess, sys, zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PAKS = os.environ.get("PAKS", "/mnt/ssd_store02/trrntz/OG_BATTLEGROUNDS/TslGame/Content/Paks")
VGMSTREAM = os.environ.get("VGMSTREAM", "/tmp/vgmstream/build/cli/vgmstream-cli")
STAGE = "/tmp/ceto_audio"
BANK = "WeaponsBank"

# weapon stem -> pak sound key (the `<W>` in Weapon_<W>_Shot_Local_NN.wav)
SOUND_KEYS = {
    "ak47": "AK47", "m16": "M16A4", "hk416": "HK416", "scar_l": "SCAR-L",
    "groza": "Groza", "m249": "M249", "awm": "AWM", "kar98k": "Kar98k",
    "m24": "M24", "mk14": "M14EBR", "mini14": "Mini14", "sks": "SKS",
    "vector": "Vector", "ump": "UMP", "uzi": "MicroUzi", "thompson": "Thompson",
    "m1897": "Winchester1897", "saiga12": "Saiga12", "beretta686": "Berreta686",
}
MAX_TAKES = 3


def pak_entries(pk):
    size = os.path.getsize(pk)
    f = open(pk, "rb"); f.seek(size - 44); foot = f.read(44)
    magic, ver, idxoff, idxsize = struct.unpack_from("<IIQQ", foot, 0)
    assert magic == 0x5A6F12E1, "not a UE4 pak"
    f.seek(idxoff); idx = f.read(idxsize)
    p = 0
    l = struct.unpack_from("<i", idx, 0)[0]; p += 4 + l
    n = struct.unpack_from("<i", idx, p)[0]; p += 4
    out = {}
    for _ in range(n):
        l = struct.unpack_from("<i", idx, p)[0]; p += 4
        nm = idx[p:p + l].rstrip(b"\0").decode("utf8", "replace"); p += l
        off, size_, usize, comp = struct.unpack_from("<qqqi", idx, p); p += 28
        p += 20
        blocks = []
        if comp != 0:
            bc = struct.unpack_from("<i", idx, p)[0]; p += 4
            for _ in range(bc):
                s, e = struct.unpack_from("<qq", idx, p); p += 16
                blocks.append((s, e))
        p += 5
        out[nm] = (off, size_, blocks)
    return f, out


def extract_pak_file(pk, wanted_suffix):
    f, entries = pak_entries(pk)
    for nm, (off, size_, blocks) in entries.items():
        if nm.endswith(wanted_suffix):
            f.seek(off)
            if not blocks:
                data = f.read(size_)
            else:
                data = b""
                for s, e in blocks:
                    f.seek(s); data += zlib.decompress(f.read(e - s))
            os.makedirs(STAGE, exist_ok=True)
            out = os.path.join(STAGE, os.path.basename(nm))
            open(out, "wb").write(data)
            return out
    return None


def dump_bank():
    bank = extract_pak_file(os.path.join(PAKS, "TslGame-WindowsNoEditor_sound.pak"), BANK + ".bnk")
    xml = extract_pak_file(os.path.join(PAKS, "TslGame-WindowsNoEditor_sound.pak"), BANK + ".xml")
    outdir = os.path.join(STAGE, "wav")
    if os.path.isdir(outdir) and glob.glob(os.path.join(outdir, "*.wav")):
        return xml, outdir
    os.makedirs(outdir, exist_ok=True)
    subprocess.run([VGMSTREAM, "-S", "0", "-o", os.path.join(outdir, "?n.wav"), bank],
                   check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return xml, outdir


# ---- reload sounds (Weapon_ReloadBank.bnk) ------------------------------------------
RELOAD_KEYS = {
    "ak47": "Weapon_Reload_AK47", "thompson": "Weapon_Reload_Thompson",
    "m1897": "Weapon_Reload_Winchester",
    "awm": "Weapons_Reload_AWM", "beretta686": "Weapons_Reload_Beretta686",
    "hk416": "Weapons_Reload_HK416", "kar98k": "Weapons_Reload_Kar98k",
    "m16": "Weapons_Reload_M16", "m24": "Weapons_Reload_M24",
    "scar_l": "Weapons_Reload_SCAR", "sks": "Weapons_Reload_SKS",
    "saiga12": "Weapons_Reload_Saiga12", "ump": "Weapons_Reload_UMP",
    "uzi": "Weapons_Reload_UZI", "vector": "Weapons_Reload_Vector",
    "m249": "Weapon_Reload_M249",
    # no reload bank entries in this pak build: borrow the closest relative
    "groza": "Weapon_Reload_AK47", "mini14": "Weapons_Reload_M16", "mk14": "Weapons_Reload_SKS",
}


def dump_reload_bank():
    pak = os.path.join(PAKS, "TslGame-WindowsNoEditor_sound.pak")
    bank = extract_pak_file(pak, "Weapon_ReloadBank.bnk")
    xml = extract_pak_file(pak, "Weapon_ReloadBank.xml")
    outdir = os.path.join(STAGE, "wav_reload")
    if not (os.path.isdir(outdir) and glob.glob(os.path.join(outdir, "*.wav"))):
        os.makedirs(outdir, exist_ok=True)
        subprocess.run([VGMSTREAM, "-S", "0", "-o", os.path.join(outdir, "?n.wav"), bank],
                       check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return xml, outdir


def extract_reloads():
    xml, wavdir = dump_reload_bank()
    x = open(xml, encoding="utf8").read()
    files = re.findall(r'<File Id="(\d+)"[^>]*>\s*<ShortName>([^<]+)</ShortName>', x)
    by = {fid: nm.split("\\")[-1] for fid, nm in files}

    def classify(name):
        n = name.lower()
        if "cocking" in n or "bolt" in n: return "reload_bolt.wav"
        if "mag_out" in n or "shell_out" in n or "cover_open" in n or "shell_out" in n: return "reload_out.wav"
        if "mag_in" in n or "shell_in" in n or "shell_clip_in" in n or "cover_close" in n: return "reload_in.wav"
        return None

    by_key = {}
    for fid, nm in files:
        base = nm.split("\\")[-1]
        for key in set(RELOAD_KEYS.values()):
            if base.startswith(key + "_"):
                slot = classify(base)
                if slot and (key, slot) not in by_key:
                    by_key[(key, slot)] = fid
    for stem, key in sorted(RELOAD_KEYS.items()):
        dst = os.path.join(ROOT, "assets", "audio", "weapon", stem)
        os.makedirs(dst, exist_ok=True)
        got = []
        for slot in ("reload_out.wav", "reload_in.wav", "reload_bolt.wav"):
            fid = by_key.get((key, slot))
            if fid and os.path.exists(os.path.join(wavdir, fid + ".wav")):
                shutil.copyfile(os.path.join(wavdir, fid + ".wav"), os.path.join(dst, slot))
                got.append(slot.replace("reload_", "").replace(".wav", ""))
        print("reload %-11s %s" % (stem, ",".join(got) or "NONE"))


def main():
    want = set(sys.argv[1:])
    if not want or "--reloads" in want:
        extract_reloads()
    if want == {"--reloads"}:
        return
    xml, wavdir = dump_bank()
    x = open(xml, encoding="utf8").read()
    files = re.findall(r'<File Id="(\d+)"[^>]*>\s*<ShortName>([^<]+)</ShortName>', x)
    for stem, key in sorted(SOUND_KEYS.items()):
        if want and stem not in want:
            continue
        dst = os.path.join(ROOT, "assets", "audio", "weapon", stem)
        os.makedirs(dst, exist_ok=True)
        takes = sorted(
            (int(m.group(1)), fid) for fid, nm in files
            if (m := re.fullmatch(r"Weapon_%s_Shot_Local_(\d+)\.wav" % re.escape(key), nm.split("\\")[-1]))
        )
        if not takes:
            print("  no Shot_Local takes for", stem, key); continue
        for i, (_, fid) in enumerate(takes[:MAX_TAKES]):
            src = os.path.join(wavdir, fid + ".wav")
            if os.path.exists(src):
                shutil.copyfile(src, os.path.join(dst, "fire_%02d.wav" % (i + 1)))
        # suppressed layer (same key, "Fire_Suppressed_Near_*")
        sup = [fid for fid, nm in files
               if re.match(r"Weapon_%s_Fire_Suppressed_Near_" % re.escape(key), nm.split("\\")[-1])]
        sup.sort(key=lambda fid: 0 if "Stereo" in next(nm for f2, nm in files if f2 == fid) else 1)
        if sup and os.path.exists(os.path.join(wavdir, sup[0] + ".wav")):
            shutil.copyfile(os.path.join(wavdir, sup[0] + ".wav"),
                            os.path.join(dst, "fire_suppressed_01.wav"))
        print("audio %-11s takes=%d suppressed=%s" % (stem, min(len(takes), MAX_TAKES), bool(sup)))


if __name__ == "__main__":
    main()
