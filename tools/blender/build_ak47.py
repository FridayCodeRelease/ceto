# build_ak47.py — turn the extracted PUBG AK-47 (umodel glTF export) into the ceto weapon
# prefab: a static mesh + diffuse texture, two-handed grip sockets, sight line and finger
# curls. Replaces the blocky demo long gun.
#
# Source (assets/download/ak47/, from TslGame Paks via UE Viewer):
#   AK-47_03.gltf + AK-47_03.bin + AK-47_01_d.png
# Output:
#   assets/item/ak47/ak47.glb + ak47.prefab.json
#
# Run: blender -b --python tools/blender/build_ak47.py
import bpy, math, json, os

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
SRC = os.path.join(ROOT, "assets", "download", "ak47", "AK-47_03.gltf")
TEX = os.path.join(ROOT, "assets", "download", "ak47", "AK-47_01_d.png")
OUT_DIR = os.path.join(ROOT, "assets", "item", "ak47")
OUT_GLB = os.path.join(OUT_DIR, "ak47.glb")
OUT_JSON = os.path.join(OUT_DIR, "ak47.prefab.json")
os.makedirs(OUT_DIR, exist_ok=True)

# ---- wrist frame helper (same convention as fit_long_gun.py): palm centre, finger dir, palm normal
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

# AK two-hand grasp (engine item space: +Z muzzle, +Y up, origin at pistol grip):
#   right hand wraps the pistol grip; left supports the handguard.
SOCKETS = {
    "socket.grip.right": ((0.000, -0.010, 0.010), (0.15, -0.30, 0.94), (0.95, 0.05, -0.20)),
    "socket.grip.left":  ((-0.005, 0.030, 0.270), (-0.40, 0.22, 0.89), (-0.20, 0.95, -0.05)),
}

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=SRC)

# drop helper meshes / armature, bake mesh at rest pose
for o in list(bpy.data.objects):
    if o.type == 'MESH' and o.name.startswith("Icosphere"):
        bpy.data.objects.remove(o, do_unlink=True)
for o in list(bpy.data.objects):
    if o.type == 'MESH':
        bpy.context.view_layer.objects.active = o
        for mod in list(o.modifiers):
            try: bpy.ops.object.modifier_apply(modifier=mod.name)
            except Exception as e: print("modifier apply skipped:", e)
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
obj.name = "mesh.ak47"; obj.data.name = "mesh.ak47"

# material with the baked diffuse texture
obj.data.materials.clear()
mat = bpy.data.materials.new("mat.ak47")
mat.use_nodes = True
nt = mat.node_tree
bsdf = nt.nodes.get("Principled BSDF")
img = bpy.data.images.load(TEX)
tex = nt.nodes.new("ShaderNodeTexImage"); tex.image = img
if bsdf: nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
obj.data.materials.append(mat)

# recompute glTF-space bounds for the sight line (gltf = (bx, bz, -by))
def g(v): return (v.x, v.z, -v.y)
pts = [g(v.co) for v in obj.data.vertices]
zs = [p[2] for p in pts]; ys = [p[1] for p in pts]
front_tip = max((p[1] for p in pts if 0.40 <= p[2] <= 0.60), default=0.0)
rear_top = max((p[1] for p in pts if 0.02 <= p[2] <= 0.20), default=0.0)
print("AK gltf bbox z=[%.3f, %.3f] y=[%.3f, %.3f] front_tip=%.3f rear_top=%.3f" % (
    min(zs), max(zs), min(ys), max(ys), front_tip, rear_top))

bpy.ops.object.select_all(action='DESELECT'); obj.select_set(True)
bpy.context.view_layer.objects.active = obj
bpy.ops.export_scene.gltf(filepath=OUT_GLB, export_format='GLB', use_selection=True,
                          export_yup=True, export_apply=True, export_normals=True,
                          export_animations=False, export_materials='EXPORT')

# preserve an existing grip_pose (fingers) or copy it from the old long gun
grip_pose = []
if os.path.exists(OUT_JSON):
    grip_pose = json.load(open(OUT_JSON)).get("grip_pose", [])
if not grip_pose:
    lg = os.path.join(ROOT, "assets", "item", "long_gun", "long_gun.prefab.json")
    if os.path.exists(lg):
        grip_pose = json.load(open(lg)).get("grip_pose", [])

sight_y = round(front_tip - 0.012, 3)
sockets = []
for name, (palm, fingers, normal) in SOCKETS.items():
    pos, rot = wrist(palm, fingers, normal)
    sockets.append({"name": name, "position": pos, "rotation": rot, "scale": 1})

sidecar = {
    "name": "item.ak47",
    "classname": "item.pickup",
    "mesh": "ak47.glb",
    "params": {
        "item_name": "AK-47",
        "hand": "right",
        "two_handed": "true",
        "replicated": "true",
        "interact_range": "2.5",
        "prompt_height": "0.8",
        "hold_scale": "1.0",
        "ammo": "30",
        "ammo_max": "30",
        "sight_x": "0.0",
        "sight_y": str(sight_y),
        "sight_z": "-0.16",
    },
    "sockets": sockets,
    "grip_pose": grip_pose,
}
with open(OUT_JSON, "w") as f:
    json.dump(sidecar, f, indent=2); f.write("\n")
print("AK47 built ->", OUT_GLB, os.path.getsize(OUT_GLB), "sight_y", sight_y)
