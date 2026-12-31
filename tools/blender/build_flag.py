# build_flag.py — generate the placeholder flag pickup prefab.
#
#   blender -b --python tools/blender/build_flag.py
#
# The downloaded flag assets were Maya .ma / GIANTS .i3d (not importable by Blender), so we
# generate a simple pole + cloth flag here. Swap the mesh later; the prefab data (classname
# item.pickup + params) is what makes it interactive.
#
# Output: assets/item/flag/flag.glb + flag.prefab.json

import bpy, os, json, math

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
OUT_DIR = os.path.join(ROOT, "assets", "item", "flag")
os.makedirs(OUT_DIR, exist_ok=True)

POLE_H = 2.4
POLE_R = 0.035

bpy.ops.wm.read_factory_settings(use_empty=True)


def new_mat(name, rgb):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    bsdf = m.node_tree.nodes.get("Principled BSDF")
    if bsdf:
        bsdf.inputs["Base Color"].default_value = (rgb[0] / 255.0, rgb[1] / 255.0, rgb[2] / 255.0, 1.0)
    return m


mat_pole = new_mat("mat.flag_pole", (120, 122, 128))
mat_cloth = new_mat("mat.flag_cloth", (170, 36, 36))
mat_gold = new_mat("mat.flag_gold", (205, 172, 62))

parts = []

# pole (base at z=0)
bpy.ops.mesh.primitive_cylinder_add(radius=POLE_R, depth=POLE_H, location=(0, 0, POLE_H / 2), vertices=12)
pole = bpy.context.active_object
pole.data.materials.append(mat_pole)
parts.append(pole)

# finial
bpy.ops.mesh.primitive_uv_sphere_add(radius=0.06, location=(0, 0, POLE_H + 0.04), segments=12, ring_count=8)
fin = bpy.context.active_object
fin.data.materials.append(mat_gold)
parts.append(fin)

# cloth: subdivided grid in XZ plane extending in +X from the pole, with a gentle wave in Y
nx, nz = 8, 4
x0, x1 = POLE_R, 0.95
z0, z1 = 1.35, 2.05
verts, faces = [], []
for j in range(nz + 1):
    for i in range(nx + 1):
        u = i / nx
        v = j / nz
        x = x0 + (x1 - x0) * u
        z = z0 + (z1 - z0) * v
        y = 0.05 * math.sin(u * 6.0) * u  # ripple that grows away from the pole
        verts.append((x, y, z))
for j in range(nz):
    for i in range(nx):
        a = j * (nx + 1) + i
        b = a + 1
        c = a + (nx + 1) + 1
        d = a + (nx + 1)
        faces.append((a, b, c, d))
mesh = bpy.data.meshes.new("flag_cloth")
mesh.from_pydata(verts, [], faces)
mesh.update()
cloth = bpy.data.objects.new("flag_cloth", mesh)
bpy.context.scene.collection.objects.link(cloth)
cloth.data.materials.append(mat_cloth)
parts.append(cloth)

# join
for o in bpy.data.objects:
    o.select_set(o in parts)
bpy.context.view_layer.objects.active = pole
bpy.ops.object.join()
obj = bpy.context.view_layer.objects.active
obj.name = "mesh.flag"
obj.data.name = "mesh.flag"
bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
# flat-ish shading is fine; shade smooth for the pole
bpy.ops.object.shade_smooth()

obj.select_set(True)
glb = os.path.join(OUT_DIR, "flag.glb")
bpy.ops.export_scene.gltf(
    filepath=glb,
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
    "name": "item.flag",
    "classname": "item.pickup",
    "mesh": "flag.glb",
    "params": {
        "interact_verb": "PICK UP",
        "item_name": "FLAG",
        "replicated": "true",
        "interact_range": "3.2",
        "hand": "right",
        "hold_x": "0.32",
        "hold_y": "0.85",
        "hold_z": "0.16",
        "hold_yaw_deg": "0",
        "hold_scale": "1.0",
        "prompt_height": "2.6",
    },
}
# The mesh generator must not erase hand-authored grip data.
sidecar_path = os.path.join(OUT_DIR, "flag.prefab.json")
if os.path.exists(sidecar_path):
    with open(sidecar_path) as f:
        existing = json.load(f)
    sidecar["params"] = existing.get("params", sidecar["params"])
    for key, value in existing.items():
        if key != "params":
            sidecar[key] = value
with open(sidecar_path, "w") as f:
    json.dump(sidecar, f, indent=2)
    f.write("\n")

print("FLAG built -> %s" % glb)
