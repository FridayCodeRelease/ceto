#!/usr/bin/env python3
"""extract_vehicle_audio.py — harvest the plaintext Wwise vehicle banks from the sound pak
(Vehicle_BuggyBank: engine rpm loops + start; Vehicle_Common: water/skid/suspension/crash)
into assets/audio/vehicle/. A small synthesized horn fills in for the encrypted UAZ/Dacia
horn banks. Boat-specific RPM/water banks are encrypted in this pak build, so the boat uses
the shared engine loops + the common water loop."""
import math, os, random, re, shutil, struct, subprocess, sys, zlib, glob, wave

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PAKS = os.environ.get("PAKS", "/mnt/ssd_store02/trrntz/OG_BATTLEGROUNDS/TslGame/Content/Paks")
VGMSTREAM = os.environ.get("VGMSTREAM", "/tmp/vgmstream/build/cli/vgmstream-cli")
STAGE = "/tmp/ceto_vehicle_audio"
PAK = os.path.join(PAKS, "TslGame-WindowsNoEditor_sound.pak")


def pak_read(name):
    size = os.path.getsize(PAK); f = open(PAK, "rb"); f.seek(size - 44); foot = f.read(44)
    magic, ver, idxoff, idxsize = struct.unpack_from("<IIQQ", foot, 0)
    f.seek(idxoff); idx = f.read(idxsize)
    p = 0; l = struct.unpack_from("<i", idx, 0)[0]; p += 4 + l
    n = struct.unpack_from("<i", idx, p)[0]; p += 4
    for _ in range(n):
        l = struct.unpack_from("<i", idx, p)[0]; p += 4
        nm = idx[p:p + l].rstrip(b"\0").decode("utf8", "replace"); p += l
        off, size_, usize, comp = struct.unpack_from("<qqqi", idx, p); p += 28; p += 20
        blocks = []
        if comp != 0:
            bc = struct.unpack_from("<i", idx, p)[0]; p += 4
            for _ in range(bc):
                s, e = struct.unpack_from("<qq", idx, p); p += 16; blocks.append((s, e))
        p += 5
        if nm.endswith(name):
            f.seek(off)
            if not blocks: return f.read(size_)
            d = b""
            for s, e in blocks:
                f.seek(s); d += zlib.decompress(f.read(e - s))
            return d
    return None


def dump_bank(bank):
    os.makedirs(STAGE, exist_ok=True)
    bnk = os.path.join(STAGE, bank + ".bnk"); xml = os.path.join(STAGE, bank + ".xml")
    open(bnk, "wb").write(pak_read(bank + ".bnk")); open(xml, "wb").write(pak_read(bank + ".xml"))
    outdir = os.path.join(STAGE, "wav_" + bank)
    if not (os.path.isdir(outdir) and glob.glob(os.path.join(outdir, "*.wav"))):
        os.makedirs(outdir, exist_ok=True)
        subprocess.run([VGMSTREAM, "-S", "0", "-o", os.path.join(outdir, "?n.wav"), bnk],
                       check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    x = open(xml, encoding="utf8").read()
    files = re.findall(r'<File Id="(\d+)"[^>]*>\s*<ShortName>([^<]+)</ShortName>', x)
    return {nm.split("\\")[-1]: fid for fid, nm in files}, outdir


def synth_horn(path):
    SR = 44100; dur = 0.45; n = int(SR * dur); out = []
    rng = random.Random(3)
    for i in range(n):
        t = i / SR
        env = min(1, t / 0.02) * min(1, (dur - t) / 0.06)
        s = math.sin(2 * math.pi * 415 * t) + 0.6 * math.sin(2 * math.pi * 523 * t + 0.3) + 0.15 * rng.uniform(-1, 1)
        out.append(max(-1, min(1, s * 0.28 * env)))
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with wave.open(path, "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR)
        w.writeframes(b"".join(struct.pack("<h", int(v * 32767)) for v in out))


def main():
    eng, engdir = dump_bank("Vehicle_BuggyBank")
    com, comdir = dump_bank("Vehicle_Common")
    outs = {
        os.path.join(ROOT, "assets/audio/vehicle/engine"): {
            "idle.wav": ("Vehicle_Buggy_On_Idle.wav", eng, engdir),
            "rpm_1000.wav": ("Vehicle_Buggy_On_RPM1000.wav", eng, engdir),
            "rpm_1500.wav": ("Vehicle_Buggy_On_RPM1500.wav", eng, engdir),
            "rpm_2500.wav": ("Vehicle_Buggy_On_RPM2500.wav", eng, engdir),
            "rpm_3500.wav": ("Vehicle_Buggy_On_RPM3500.wav", eng, engdir),
            "start_01.wav": ("Vehicle_Buggy_StartUp_01.wav", com, comdir),
        },
        os.path.join(ROOT, "assets/audio/vehicle/common"): {
            "water_loop.wav": ("Vehicle_Common_Skid_LatSlip_Water_Loop_01.wav", com, comdir),
            "skid_dirt.wav": ("Vehicle_Common_Skid_LatSlip_Dirt_Loop_01.wav", com, comdir),
            "tire_dirt.wav": ("Vehicle_Common_TireSurface_Dirt_01.wav", com, comdir),
            "suspension_01.wav": ("Vehicle_Common_Suspension_01.wav", com, comdir),
            "crash_01.wav": ("Vehicle_Common_Crash_01.wav", com, comdir),
            "hit_metal.wav": ("Vehicle_Common_Hit_Metal_01.wav", com, comdir),
            "landing_01.wav": ("Vehicle_Common_Landing_01.wav", com, comdir),
        },
    }
    for d, takes in outs.items():
        os.makedirs(d, exist_ok=True)
        for out_name, (src_name, ids, wavdir) in takes.items():
            fid = ids.get(src_name)
            src = os.path.join(wavdir, fid + ".wav") if fid else None
            if src and os.path.exists(src):
                shutil.copyfile(src, os.path.join(d, out_name))
                print("got", out_name)
            else:
                print("MISSING", src_name)
    synth_horn(os.path.join(ROOT, "assets/audio/vehicle/common/horn.wav"))
    print("synth horn.wav")


if __name__ == "__main__":
    main()
