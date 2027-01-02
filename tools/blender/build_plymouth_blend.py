# build_plymouth_blend.py — author assets/world/plymouth/plymouth.blend from the manifest.
#
#   blender -b --python tools/blender/build_plymouth_blend.py
#
# Reads assets/world/plymouth/plymouth.world.json (the engine-space instance list written
# by tools/build_plymouth.py) and builds the Blender authoring scene:
#   * "Terrain" collection: plymouth.glb (custom prop prefab = "world.plymouth")
#   * "Placed"  collection: every instance as an object carrying `prefab = <prefab name>`,
#     sharing one mesh per prefab (so the file stays small and edits stay cheap)
# Edit it in Blender, drag more prefabs from the ceto palette (build_palette.py), then run
# tools/blender/export_world.py (or the Ceto sidebar) to rewrite plymouth.world.json.

import bpy, os, json, math
from mathutils import Vector, Quaternion, Matrix

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
LEVEL = "plymouth"
WORLD_DIR = os.path.join(ROOT, "assets", "world", LEVEL)
MANIFEST = os.path.join(WORLD_DIR, LEVEL + ".world.json")
OUT_BLEND = os.path.join(WORLD_DIR, LEVEL + ".blend")

C = Quaternion((1.0, 0.0, 0.0), math.radians(-90.0))   # blender -> engine
C_INV = C.inverted()


def prefab_glb(prefab):
    fam, _, name = prefab.partition(".")
    path = os.path.join(ROOT, "assets", fam, name, name + ".prefab.json")
    with open(path) as f:
        meta = json.load(f)
    return os.path.join(os.path.dirname(path), meta["mesh"])


def import_mesh(glb, name):
    before = set(o.name for o in bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=glb)
    new = [o for o in bpy.data.objects if o.name not in before]
    meshes = [o for o in new if o.type == 'MESH']
    if not meshes:
        raise RuntimeError("no mesh in " + glb)
    obj = meshes[0]
    data = obj.data
    data.name = name
    for o in new:
        bpy.data.objects.remove(o, do_unlink=True)
    return data


def main():
    with open(MANIFEST) as f:
        doc = json.load(f)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    terrain_col = bpy.data.collections.new("Terrain")
    placed_col = bpy.data.collections.new("Placed")
    scene.collection.children.link(terrain_col)
    scene.collection.children.link(placed_col)

    terrain_glb = os.path.join(WORLD_DIR, LEVEL + ".glb")
    cache = {}      # prefab -> mesh datablock
    for inst in doc["instances"]:
        pf = inst["prefab"]
        if pf not in cache:
            glb = terrain_glb if pf == "world." + LEVEL else prefab_glb(pf)
            cache[pf] = import_mesh(glb, pf.replace(".", "_") + "_mesh")
        obj = bpy.data.objects.new(inst["id"], cache[pf])
        obj["prefab"] = pf
        pos = Vector(inst["position"])
        rx, ry, rz, rw = inst["rotation"]   # manifest stores [x, y, z, w]; mathutils wants (w, x, y, z)
        rot = Quaternion((rw, rx, ry, rz))
        loc_b = C_INV @ pos
        rot_b = C_INV @ rot @ C
        s = float(inst.get("scale", 1.0))
        (terrain_col if pf == "world." + LEVEL else placed_col).objects.link(obj)
        obj.rotation_mode = 'QUATERNION'
        obj.location = loc_b
        obj.rotation_quaternion = rot_b
        obj.scale = (s, s, s)

    bpy.context.view_layer.active_layer_collection = bpy.context.view_layer.layer_collection.children["Placed"]
    bpy.ops.wm.save_as_mainfile(filepath=OUT_BLEND)
    print("PLYMOUTH BLEND built: %d instances, %d prefab meshes -> %s" % (len(doc["instances"]), len(cache), OUT_BLEND))


if __name__ == "__main__":
    main()
