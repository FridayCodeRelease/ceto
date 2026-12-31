# build_world.py — create the world (level) authoring .blend with the island floor.
#
#   blender -b --python tools/blender/build_world.py
#
# Produces assets/world/overworld/overworld.blend:
#   * "Terrain" collection: the island mesh (custom prop prefab = "world.island")
#   * "Placed"  collection: empty, for the user to drag palette props into
#
# Open it in Blender, drag props from the Asset Browser onto the island, then export
# via the Ceto sidebar panel or tools/blender/export_world.py.

import bpy, os
from mathutils import Vector

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
ISLAND_GLB = os.path.join(ROOT, "assets", "world", "island", "island.glb")
SPAWN_GLB = os.path.join(ROOT, "assets", "spawn", "player", "player.glb")
OUT_BLEND = os.path.join(ROOT, "assets", "world", "overworld", "overworld.blend")

bpy.ops.wm.read_factory_settings(use_empty=True)

scene = bpy.context.scene
terrain_col = bpy.data.collections.new("Terrain")
placed_col = bpy.data.collections.new("Placed")
scene.collection.children.link(terrain_col)
scene.collection.children.link(placed_col)

# import the island mesh as the floor
before = set(o.name for o in bpy.data.objects)
bpy.ops.import_scene.gltf(filepath=ISLAND_GLB)
new = [o for o in bpy.data.objects if o.name not in before]
meshes = [o for o in new if o.type == 'MESH']
for o in new:
    if o is not meshes[0]:
        bpy.data.objects.remove(o, do_unlink=True)
island = meshes[0]
island.name = "island"
island.data.name = "island_mesh"
island["prefab"] = "world.island"
island.location = (0, 0, 0)
# move it into the Terrain collection
for c in list(island.users_collection):
    c.objects.unlink(island)
terrain_col.objects.link(island)

# make the Placed collection the active one so dragged assets land there
bpy.context.view_layer.active_layer_collection = bpy.context.view_layer.layer_collection.children["Placed"]

# default player spawn marker at the island center (drop it on the surface)
if os.path.exists(SPAWN_GLB):
    before = set(o.name for o in bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=SPAWN_GLB)
    new = [o for o in bpy.data.objects if o.name not in before]
    sp = next((o for o in new if o.type == 'MESH'), None)
    for o in new:
        if o is not sp:
            bpy.data.objects.remove(o, do_unlink=True)
    if sp is not None:
        for c in list(sp.users_collection):
            c.objects.unlink(sp)
        placed_col.objects.link(sp)
        sp.name = "spawn_player"
        sp["prefab"] = "spawn.player"
        inv = island.matrix_world.inverted()
        down = (inv.to_3x3() @ Vector((0, 0, -1))).normalized()
        hit, loc, _n, _i = island.ray_cast(inv @ Vector((0, 0, 1000.0)), down)
        z = (island.matrix_world @ loc).z if hit else 0.0
        sp.location = (0.0, 0.0, z)
        sp.rotation_euler = (0.0, 0.0, 0.0)

os.makedirs(os.path.dirname(OUT_BLEND), exist_ok=True)
bpy.ops.wm.save_as_mainfile(filepath=OUT_BLEND)
print("WORLD scene built -> %s" % OUT_BLEND)
