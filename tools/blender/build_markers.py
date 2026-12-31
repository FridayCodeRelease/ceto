# build_markers.py — generate the editor marker prefabs (invisible in-game).
#
#   blender -b --python tools/blender/build_markers.py
#
# Currently: `spawn.player` — a capsule the size of the knight, used as a drag-drop marker
# in Blender. Its prefab classname is `spawn.player`; the engine's Spawn_Player object draws
# nothing and just marks where (and which way) the player spawns.
#
# Output:
#   assets/spawn/player/player.glb
#   assets/spawn/player/player.prefab.json   (name/classname "spawn.player")

import bpy, os, json

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
OUT_DIR = os.path.join(ROOT, "assets", "spawn", "player")
os.makedirs(OUT_DIR, exist_ok=True)

R = 0.4   # capsule radius (m)
H = 1.8   # capsule height (m) — knight-sized

bpy.ops.wm.read_factory_settings(use_empty=True)

# capsule = two spheres + a cylinder, joined
bpy.ops.mesh.primitive_uv_sphere_add(radius=R, location=(0, 0, R), segments=16, ring_count=8)
bot = bpy.context.active_object
bpy.ops.mesh.primitive_uv_sphere_add(radius=R, location=(0, 0, H - R), segments=16, ring_count=8)
top = bpy.context.active_object
bpy.ops.mesh.primitive_cylinder_add(radius=R, depth=H - 2 * R, location=(0, 0, H / 2), vertices=16)
cyl = bpy.context.active_object

for o in bpy.data.objects:
    o.select_set(o in (bot, top, cyl))
bpy.context.view_layer.objects.active = cyl
bpy.ops.object.join()
obj = bpy.context.view_layer.objects.active
obj.name = "marker.spawn_player"
obj.data.name = "marker.spawn_player_mesh"
bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

# origin at base, centered
me = obj.data
xs = [v.co.x for v in me.vertices]
ys = [v.co.y for v in me.vertices]
zs = [v.co.z for v in me.vertices]
obj.location = (-(min(xs) + max(xs)) / 2, -(min(ys) + max(ys)) / 2, -min(zs))
bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

# a bright editor-only material so the marker is obvious in Blender
mat = bpy.data.materials.new("mat.spawn_marker")
mat.use_nodes = True
bsdf = mat.node_tree.nodes.get("Principled BSDF")
if bsdf:
    bsdf.inputs["Base Color"].default_value = (1.0, 0.1, 0.85, 1.0)
obj.data.materials.append(mat)

for o in bpy.data.objects:
    o.select_set(False)
obj.select_set(True)
bpy.context.view_layer.objects.active = obj

glb = os.path.join(OUT_DIR, "player.glb")
bpy.ops.export_scene.gltf(
    filepath=glb,
    export_format='GLB',
    use_selection=True,
    export_yup=True,
    export_apply=True,
    export_normals=True,
    export_animations=False,
    export_materials='EXPORT',
)

sidecar = {"name": "spawn.player", "classname": "spawn.player", "mesh": "player.glb"}
with open(os.path.join(OUT_DIR, "player.prefab.json"), "w") as f:
    json.dump(sidecar, f, indent=2)
    f.write("\n")

print("MARKER spawn.player: capsule %.2fx%.2f -> %s" % (R * 2, H, glb))
