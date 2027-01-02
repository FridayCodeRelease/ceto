# build_palette.py — build the Blender asset library ("palette") from the prefabs.
#
#   blender -b --python tools/blender/build_palette.py
#
# Scans placeable prefabs under assets/<family>/<name>/<name>.prefab.json (all families
# except world/* and characters/*). Each prefab becomes an OBJECT marked as a Blender
# Asset, carrying the custom property `prefab = "<prefab.name>"`. Save the file and register
# it as an Asset Library; the user then drags objects from the Asset Browser straight into
# the world .blend. The `prefab` property rides along and is what the world exporter reads.

import bpy, os, json, glob

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
PROP_GLOB = os.path.join(ROOT, "assets", "*", "*", "*.prefab.json")
SKIP_FAMILIES = {"world", "characters"}
OUT_BLEND = os.path.join(ROOT, "assets", "palette", "ceto_palette.blend")

bpy.ops.wm.read_factory_settings(use_empty=True)

count = 0
for manifest in sorted(glob.glob(PROP_GLOB)):
    rel = os.path.relpath(manifest, os.path.join(ROOT, "assets"))
    family = rel.split(os.sep)[0]
    if family in SKIP_FAMILIES:
        continue
    with open(manifest) as f:
        meta = json.load(f)
    prefab = meta["name"]
    if "mesh" not in meta:
        continue      # fx / logic prefabs have no mesh to place
    glb = os.path.join(os.path.dirname(manifest), meta["mesh"])
    if not meta["mesh"] or not os.path.isfile(glb):
        print("  skip (missing glb):", prefab)
        continue

    before = set(o.name for o in bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=glb)
    new = [o for o in bpy.data.objects if o.name not in before]
    meshes = [o for o in new if o.type == 'MESH']
    if not meshes:
        print("  skip (no mesh):", prefab)
        continue
    obj = meshes[0]
    for o in new:
        if o is not obj:
            bpy.data.objects.remove(o, do_unlink=True)

    obj.name = prefab
    obj.data.name = prefab + "_mesh"
    obj.location = (0, 0, 0)
    obj["prefab"] = prefab

    # mark as a Blender asset so it shows up in the Asset Browser
    obj.asset_mark()
    obj.asset_data.description = "ceto prefab: " + prefab
    obj.asset_data.author = "ceto"
    count += 1

os.makedirs(os.path.dirname(OUT_BLEND), exist_ok=True)
bpy.ops.wm.save_as_mainfile(filepath=OUT_BLEND)
print("PALETTE built: %d assets -> %s" % (count, OUT_BLEND))
