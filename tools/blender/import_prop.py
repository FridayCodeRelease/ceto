# import_prop.py — turn a downloaded source model into a ceto prefab.
#
#   blender -b --python tools/blender/import_prop.py -- <src.glb> <prefab.name> [target_height] [decimate_ratio]
#
# Output (per docs/CONVENTIONS.md):
#   assets/prop/<name>/<name>.glb          normalized mesh (origin at base, ~target height)
#   assets/prop/<name>/<name>.prefab.json  sidecar, classname "prop.static"
#
# Normalization done here (the "artist cleans up on import" step):
#   * join all meshes into one object
#   * optional decimate (keeps the poly budget in 2007 territory)
#   * scale so height == target_height (0 = keep source scale)
#   * move so the base sits at Z=0 and XY is centered
#   * downscale textures above MAX_TEX (keeps VRAM sane and era-appropriate)
#   * export Y-up GLB with embedded textures, animations off

import bpy, os, sys, json

MAX_TEX = 1024

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
if len(argv) < 2:
    print("usage: blender -b --python import_prop.py -- <src.glb> <prefab.name> [target_height] [decimate_ratio]")
    sys.exit(1)

SRC = argv[0]
PREFAB = argv[1]                         # e.g. "prop.rock_00101" or "prop.tree_09_round_green"
TARGET_H = float(argv[2]) if len(argv) > 2 else 0.0
DECIMATE = float(argv[3]) if len(argv) > 3 else 1.0

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
family = PREFAB.split(".")[0]
stem = PREFAB.split(".")[-1]
OUT_DIR = os.path.join(ROOT, "assets", family, stem)
os.makedirs(OUT_DIR, exist_ok=True)
OUT_GLB = os.path.join(OUT_DIR, stem + ".glb")
OUT_JSON = os.path.join(OUT_DIR, stem + ".prefab.json")


def deselect_all():
    for o in bpy.context.view_layer.objects:
        o.select_set(False)


bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=SRC)

meshes = [o for o in bpy.data.objects if o.type == 'MESH']
if not meshes:
    print("ERROR: no mesh objects in", SRC)
    sys.exit(1)

# detach from any parents/empties, keeping world transform
for o in meshes:
    w = o.matrix_world.copy()
    o.parent = None
    o.matrix_world = w

# join into a single object
deselect_all()
for o in meshes:
    o.select_set(True)
bpy.context.view_layer.objects.active = meshes[0]
if len(meshes) > 1:
    bpy.ops.object.join()
obj = bpy.context.view_layer.objects.active
deselect_all()
obj.select_set(True)

# bake transforms into the mesh
bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

# optional decimation (poly budget)
if DECIMATE < 1.0:
    mod = obj.modifiers.new("Decimate", 'DECIMATE')
    mod.ratio = DECIMATE
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.modifier_apply(modifier=mod.name)

# downscale textures
for img in bpy.data.images:
    try:
        if img.size[0] > MAX_TEX or img.size[1] > MAX_TEX:
            w, h = img.size
            s = MAX_TEX / float(max(w, h))
            img.scale(max(1, int(w * s)), max(1, int(h * s)))
    except Exception as e:
        print("  (texture scale skipped:", img.name, e, ")")

# normalize scale to target height (Blender Z is up)
cur_h = obj.dimensions.z
if TARGET_H > 0 and cur_h > 0:
    s = TARGET_H / cur_h
    obj.scale = (s, s, s)
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

# origin at base, centered on XY
me = obj.data
xs = [v.co.x for v in me.vertices]
ys = [v.co.y for v in me.vertices]
zs = [v.co.z for v in me.vertices]
cx = (min(xs) + max(xs)) * 0.5
cy = (min(ys) + max(ys)) * 0.5
minz = min(zs)
obj.location = (-cx, -cy, -minz)
bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

tris = sum(len(p.vertices) - 2 for p in me.polygons)

# export the prefab glb
deselect_all()
obj.select_set(True)
bpy.ops.export_scene.gltf(
    filepath=OUT_GLB,
    export_format='GLB',
    use_selection=True,
    export_yup=True,
    export_apply=True,
    export_normals=True,
    export_animations=False,
    export_materials='EXPORT',
    export_vertex_color='NONE',
)

sidecar = {
    "name": PREFAB,
    "classname": "prop.static",
    "mesh": stem + ".glb",
}
with open(OUT_JSON, "w") as f:
    json.dump(sidecar, f, indent=2)
    f.write("\n")

print("PROP %s: tris=%d height=%.2f -> %s (%.1f KB)" % (
    PREFAB, tris, obj.dimensions.z, OUT_GLB, os.path.getsize(OUT_GLB) / 1024.0))
