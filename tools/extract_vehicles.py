#!/usr/bin/env python3
"""extract_vehicles.py — pull the PUBG vehicles (boat, Dacia, UAZ, Buggy) out of the paks
into assets/vehicle/<stem>/ (mesh glb with material textures + prefab sidecar).

    UMODEL=/tmp/UEViewer/umodel PAKS=<paks> python3 tools/extract_vehicles.py [stem ...]

Prefab classname is `vehicle.base`; the sidecar carries drive tuning, seat sockets and the
sound/clip names the game/vehicle module reads.
"""
import glob, json, os, shutil, subprocess, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
UMODEL = os.environ.get("UMODEL", "/tmp/UEViewer/umodel")
PAKS = os.environ.get("PAKS", "/mnt/ssd_store02/trrntz/OG_BATTLEGROUNDS/TslGame/Content/Paks")
STAGE = Path("/tmp/vehicles")
BUILD = ROOT / "tools/blender/build_vehicle.py"
OUT = ROOT / "assets/vehicle"

# stem: pkg, name, drive, tuning, seats (x=left, y=floor height, z=forward; driver first), clips
VEHICLES = {
    "boat": dict(
        pkg="Vehicles/Boat_PG117/Boat_PG117_setting", name="PG-117 Boat", drive="boat",
        params=dict(max_speed=19, accel=5.0, turn_rate=1.15, reverse=0.4, drag=1.1, float_y=0.0,
                    engine="assets/audio/vehicle/engine/rpm_1000.wav", engine_idle="assets/audio/vehicle/engine/idle.wav",
                    ambient="assets/audio/vehicle/common/water_loop.wav", start="assets/audio/vehicle/engine/start_01.wav",
                    seats="2", seat_clips="drive,sit_boat_passenger"),
        seats=[("socket.seat.driver", (0.205, -0.28, -0.45)), ("socket.seat.passenger1", (-0.40, -0.28, -0.57))],
    ),
    "dacia": dict(
        pkg="Vehicles/Dacia/Dacia_Mesh", name="Dacia", drive="car",
        params=dict(max_speed=26, accel=6.5, turn_rate=1.45, reverse=0.35, drag=1.2,
                    engine="assets/audio/vehicle/engine/rpm_1500.wav", engine_idle="assets/audio/vehicle/engine/idle.wav",
                    start="assets/audio/vehicle/engine/start_01.wav", horn="assets/audio/vehicle/common/horn.wav",
                    seats="4", seat_clips="drive,sit_car_passenger,sit_car_passenger,sit_car_passenger"),
        seats=[("socket.seat.driver", (0.36, 0.30, -0.10)), ("socket.seat.passenger1", (-0.36, 0.30, -0.10)),
               ("socket.seat.passenger2", (0.36, 0.30, -0.85)), ("socket.seat.passenger3", (-0.36, 0.30, -0.85))],
    ),
    "uaz": dict(
        pkg="Vehicles/Uaz/Uaz_B_Mesh", name="UAZ", drive="car",
        params=dict(max_speed=23, accel=5.5, turn_rate=1.25, reverse=0.35, drag=1.25,
                    engine="assets/audio/vehicle/engine/rpm_1000.wav", engine_idle="assets/audio/vehicle/engine/idle.wav",
                    start="assets/audio/vehicle/engine/start_01.wav", horn="assets/audio/vehicle/common/horn.wav",
                    seats="4", seat_clips="drive,sit_car_passenger,sit_car_passenger,sit_car_passenger"),
        seats=[("socket.seat.driver", (0.40, 0.60, 0.20)), ("socket.seat.passenger1", (-0.40, 0.60, 0.20)),
               ("socket.seat.passenger2", (0.40, 0.60, -0.85)), ("socket.seat.passenger3", (-0.40, 0.60, -0.85))],
    ),
    "buggy": dict(
        pkg="Vehicles/Buggy/Buggy_Mesh", name="Buggy", drive="car",
        params=dict(max_speed=24, accel=6.0, turn_rate=1.5, reverse=0.35, drag=1.15,
                    engine="assets/audio/vehicle/engine/rpm_1500.wav", engine_idle="assets/audio/vehicle/engine/idle.wav",
                    start="assets/audio/vehicle/engine/start_01.wav", horn="assets/audio/vehicle/common/horn.wav",
                    seats="2", seat_clips="sit_car_driver,sit_car_passenger"),
        seats=[("socket.seat.driver", (0.32, 0.40, -0.05)), ("socket.seat.passenger1", (-0.32, 0.40, -0.05))],
        # Buggy_Mesh uses dummy material slots; the BP plugs in Buggy_A_04's set in this order:
        mat_names=["ve_Buggy_A_04_Base_D.png", "ve_Buggy_A_04_Fabric_D.png",
                   "ve_Buggy_A_04_Frame_D.png", "ve_Buggy_A_04_Lights_D.png", "ve_Buggy_A_04_Wheel_D.png"],
        extra_pkgs=["Vehicles/Buggy/Textures/Buggy_A_04/ve_Buggy_A_04_Base_D",
                    "Vehicles/Buggy/Textures/Buggy_A_04/ve_Buggy_A_04_Fabric_D",
                    "Vehicles/Buggy/Textures/Buggy_A_04/ve_Buggy_A_04_Frame_D",
                    "Vehicles/Buggy/Textures/Buggy_A_04/ve_Buggy_A_04_Lights_D",
                    "Vehicles/Buggy/Textures/Buggy_A_04/ve_Buggy_A_04_Wheel_D"],
    ),
}


def main():
    want = set(sys.argv[1:])
    for stem, v in VEHICLES.items():
        if want and stem not in want:
            continue
        outdir = STAGE / stem
        if outdir.exists(): shutil.rmtree(outdir)
        outdir.mkdir(parents=True)
        subprocess.run([UMODEL, f"-path={PAKS}", "-game=ue4.14", "-export", "-gltf", "-png",
                        f"-out={outdir}", v["pkg"]], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        for extra in v.get("extra_pkgs", []):
            subprocess.run([UMODEL, f"-path={PAKS}", "-game=ue4.14", "-export", "-png",
                            f"-out={outdir}", extra], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        gltfs = [g for g in outdir.rglob("*.gltf") if "Skeleton" not in g.name]
        if not gltfs:
            print("%-7s MISSING %s" % (stem, v["pkg"])); continue
        gltf = sorted(gltfs, key=lambda p: len(str(p)))[0]
        # textures live in the exported asset folder(s)
        pngs = {p.name: p for p in outdir.rglob("*_D.png") if "Example" not in str(p)}
        d = OUT / stem
        d.mkdir(parents=True, exist_ok=True)
        texmap = ""
        if v.get("mat_names"):
            parts = []
            for i, nm in enumerate(v["mat_names"]):
                if nm in pngs: parts.append("%d=%s" % (i, pngs[nm]))
            texmap = ";".join(parts)
        r = subprocess.run(["blender", "-b", "--python", str(BUILD), "--", str(gltf),
                            str(d / (stem + ".glb")), str(outdir), texmap], capture_output=True, text=True)
        if "VEHICLE" not in r.stdout:
            print("  FAILED", stem, r.stdout[-300:], r.stderr[-300:]); continue
        params = {"item_name": v["name"], "drive": v["drive"], "interact_range": "3.2", "prompt_height": "1.4"}
        params.update({k: str(x) for k, x in v["params"].items()})
        sockets = [{"name": n, "position": list(p), "rotation": [0, 0, 0, 1], "scale": 1}
                   for n, p in v["seats"]]
        (d / (stem + ".prefab.json")).write_text(json.dumps({
            "name": "vehicle." + stem, "classname": "vehicle.base", "mesh": stem + ".glb",
            "params": params, "sockets": sockets,
        }, indent=2) + "\n")
        print("%-7s %s (%s) -> %s" % (stem, v["name"], v["drive"], d))


if __name__ == "__main__":
    main()
