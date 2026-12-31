# build_weapon.py — turn an umodel-extracted UE weapon glTF into a ceto two-handed weapon
# prefab (static mesh + diffuse texture, grip sockets, sight line, finger curls).
#
#   blender -b --python tools/blender/build_weapon.py -- \
#       <src.gltf> <stem> <item_name> <ammo> <ammo_max> <sight_kind> [diffuse.png]
#
# Output: assets/item/<stem>/<stem>.glb + <stem>.prefab.json  (prefab name item.<stem>)
# sight_kind: iron | dot | holo | scope  (data for game/ui_reticle.odin)
# Usually driven by tools/extract_weapons.py; run this directly for a single weapon.
import bpy, math, json, os, sys

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
if len(argv) < 6:
    print("usage: ... -- <src.gltf> <stem> <item_name> <ammo> <ammo_max> <sight_kind> [diffuse.png]")
    sys.exit(1)
SRC, STEM, ITEM_NAME, AMMO, AMMO_MAX, SIGHT = argv[0], argv[1], argv[2], argv[3], argv[4], argv[5]
DIFFUSE = argv[6] if len(argv) > 6 else ""
EXTRA = argv[7:]  # optional extra part glTFs (stocks etc.) in the same weapon space

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
OUT_DIR = os.path.join(ROOT, "assets", "item", STEM)
OUT_GLB = os.path.join(OUT_DIR, STEM + ".glb")
OUT_JSON = os.path.join(OUT_DIR, STEM + ".prefab.json")
os.makedirs(OUT_DIR, exist_ok=True)


def unit(v):
    l = math.sqrt(sum(x * x for x in v)); return [x / l for x in v]
def cross(a, b):
    return [a[1]*b[2]-a[2]*b[1], a[2]*b[0]-a[0]*b[2], a[0]*b[1]-a[1]*b[0]]
def wrist(palm, fingers, normal):
    y = unit(fingers)
    d = sum(a * b for a, b in zip(normal, y))
    n = unit([a - d * b for a, b in zip(normal, y)])
    x = cross(y, n)
    w = math.sqrt(max(1e-9, 1 + x[0] + y[1] + n[2])) / 2
    q = [(y[2]-n[1])/(4*w), (n[0]-x[2])/(4*w), (x[1]-y[0])/(4*w), w]
    return [round(p - .085*a - .03*b, 5) for p, a, b in zip(palm, y, n)], [round(v, 6) for v in q]

# two-hand grasp orientation (same convention as the AK): fingers/palm in item space
FINGERS_R, NORMAL_R = (0.15, -0.30, 0.94), (0.95, 0.05, -0.20)
FINGERS_L, NORMAL_L = (-0.40, 0.22, 0.89), (-0.20, 0.95, -0.05)

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=SRC)
for extra in EXTRA:
    bpy.ops.import_scene.gltf(filepath=extra)

for o in list(bpy.data.objects):
    if o.type == 'MESH' and o.name.startswith("Icosphere"):
        bpy.data.objects.remove(o, do_unlink=True)
for o in list(bpy.data.objects):
    if o.type == 'MESH':
        bpy.context.view_layer.objects.active = o
        for mod in list(o.modifiers):
            try: bpy.ops.object.modifier_apply(modifier=mod.name)
            except Exception: pass
for o in list(bpy.data.objects):
    if o.type == 'ARMATURE':
        bpy.data.objects.remove(o, do_unlink=True)

meshes = [o for o in bpy.data.objects if o.type == 'MESH']
bpy.ops.object.select_all(action='DESELECT')
for m in meshes: m.select_set(True)
bpy.context.view_layer.objects.active = meshes[0]
if len(meshes) > 1: bpy.ops.object.join()
obj = bpy.context.view_layer.objects.active
bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
obj.name = "mesh." + STEM; obj.data.name = "mesh." + STEM

obj.data.materials.clear()
mat = bpy.data.materials.new("mat." + STEM)
mat.use_nodes = True
if DIFFUSE and os.path.exists(DIFFUSE):
    nt = mat.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    tex = nt.nodes.new("ShaderNodeTexImage"); tex.image = bpy.data.images.load(DIFFUSE)
    if bsdf: nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
obj.data.materials.append(mat)

# Assembled UE `<W>_setting` skeletal meshes point muzzle +X, while the static part meshes
# point +Z. Detect which, and rotate X-forward meshes so muzzle is +Z (Blender Z by -90).
bx = [v.co.x for v in obj.data.vertices]
by = [v.co.y for v in obj.data.vertices]
if (max(bx) - min(bx)) > (max(by) - min(by)):
    from mathutils import Matrix
    obj.data.transform(Matrix.Rotation(-math.pi / 2, 4, 'Z'))
    obj.data.update()

# glTF space bounds: gltf = (bx, bz, -by)
pts = [(v.co.x, v.co.z, -v.co.y) for v in obj.data.vertices]
xs = [p[0] for p in pts]; ys = [p[1] for p in pts]; zs = [p[2] for p in pts]
zmin, zmax = min(zs), max(zs)
ymin, ymax = min(ys), max(ys)
L = zmax - zmin; H = ymax - ymin
# front-sight height = tallest point in the front fifth of the barrel
front = [p[1] for p in pts if p[2] >= zmin + 0.80 * L]
front_tip = max(front) if front else ymax

sight_y = round(front_tip - 0.004, 3)
sight_z = round(zmin + 0.33 * L, 3)
sockets = []
for name, palm, fingers, normal in (
    ("socket.grip.right", (0.0, ymin + 0.28 * H, zmin + 0.30 * L), FINGERS_R, NORMAL_R),
    ("socket.grip.left",  (0.0, ymin + 0.40 * H, zmin + 0.58 * L), FINGERS_L, NORMAL_L),
):
    pos, rot = wrist(palm, fingers, normal)
    sockets.append({"name": name, "position": pos, "rotation": rot, "scale": 1})

bpy.ops.object.select_all(action='DESELECT'); obj.select_set(True)
bpy.context.view_layer.objects.active = obj
bpy.ops.export_scene.gltf(filepath=OUT_GLB, export_format='GLB', use_selection=True,
                          export_yup=True, export_apply=True, export_normals=True,
                          export_animations=False, export_materials='EXPORT')

# finger curls are rig-global: reuse the AK prefab's grip_pose
grip_pose = []
ak = os.path.join(ROOT, "assets", "item", "ak47", "ak47.prefab.json")
if os.path.exists(ak):
    grip_pose = json.load(open(ak)).get("grip_pose", [])

sidecar = {
    "name": "item." + STEM,
    "classname": "item.pickup",
    "mesh": STEM + ".glb",
    "params": {
        "item_name": ITEM_NAME,
        "hand": "right",
        "two_handed": "true",
        "replicated": "true",
        "interact_range": "2.5",
        "prompt_height": "0.8",
        "hold_scale": "1.0",
        "ammo": AMMO,
        "ammo_max": AMMO_MAX,
        "sight": SIGHT,
        "sight_x": "0.0",
        "sight_y": str(sight_y),
        "sight_z": str(sight_z),
    },
    "sockets": sockets,
    "grip_pose": grip_pose,
}
with open(OUT_JSON, "w") as f:
    json.dump(sidecar, f, indent=2); f.write("\n")
print("WEAPON %s built L=%.2f sight=(%.3f, %.3f) -> %s" % (STEM, L, sight_y, sight_z, OUT_GLB))
