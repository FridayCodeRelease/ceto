# export_world.py — walk a world .blend and write the engine world manifest.
#
#   blender -b assets/world/overworld/overworld.blend --python tools/blender/export_world.py
#   (or call export_world(level='overworld') from the Ceto sidebar / the live bridge)
#
# Every object that carries the custom property `prefab` becomes a manifest instance:
#   { id, prefab, position:[x,y,z], rotation:[x,y,z,w], scale }
# Transforms are converted from Blender space (Z-up) to engine/glTF space (Y-up):
#   engine_pos = C * blender_pos
#   engine_rot = C * blender_rot * C^-1       with C = rot_x(-90 deg)
#
# Output: assets/world/<level>/<level>.world.json

import bpy, os, json, math
from mathutils import Quaternion

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
C = Quaternion((1.0, 0.0, 0.0), math.radians(-90.0))
C_INV = C.inverted()


def _round(v, n=4):
    return round(float(v), n)


def export_world(level="overworld", out_path=None):
    instances = []
    used = {}
    for obj in bpy.context.scene.objects:
        prefab = obj.get("prefab")
        if not prefab:
            continue
        loc, rot, scale = obj.matrix_world.decompose()
        pos_e = C @ loc
        rot_e = C @ rot @ C_INV

        base = obj.name
        if base in used:
            used[base] += 1
            oid = "%s_%d" % (base, used[base])
        else:
            used[base] = 0
            oid = base

        instances.append({
            "id": oid,
            "prefab": prefab,
            "position": [_round(pos_e.x), _round(pos_e.y), _round(pos_e.z)],
            "rotation": [_round(rot_e.x), _round(rot_e.y), _round(rot_e.z), _round(rot_e.w)],
            "scale": _round(scale.x),
        })

    manifest = {"name": "world." + level, "instances": instances}
    if out_path is None:
        out_path = os.path.join(ROOT, "assets", "world", level, level + ".world.json")
    with open(out_path, "w") as f:
        json.dump(manifest, f, indent=2)
        f.write("\n")
    print("WORLD exported: %d instances -> %s" % (len(instances), out_path))
    return out_path


if __name__ == "__main__":
    # derive level from the blend file name if available
    level = "overworld"
    if bpy.data.filepath:
        level = os.path.splitext(os.path.basename(bpy.data.filepath))[0]
    export_world(level)
