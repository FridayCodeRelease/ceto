# ceto_level_tools.py — small Blender addon: the ceto level-editing conveniences.
#
# Sidebar (N) -> "Ceto" tab:
#   * Drop Selected to Ground — raycast each selected prop onto the island mesh
#   * Export World            — write assets/world/<level>/<level>.world.json
#
# Install: copy to ~/.config/blender/<ver>/scripts/addons/ and enable "Ceto Level Tools".
# The project copy lives in tools/blender/ceto_level_tools.py.

bl_info = {
    "name": "Ceto Level Tools",
    "author": "ceto",
    "version": (0, 1, 0),
    "blender": (4, 0, 0),
    "description": "Drop-to-ground and world export for the ceto pipeline",
    "category": "Object",
}

import bpy
import os
import json
import math
from mathutils import Quaternion, Vector

C = Quaternion((1.0, 0.0, 0.0), math.radians(-90.0))
C_INV = C.inverted()


def _find_island(scene):
    for o in scene.objects:
        if o.type == 'MESH' and o.get("prefab") == "world.island":
            return o
    return None


def _assets_root():
    # derive from the open .blend: .../assets/world/<level>/<level>.blend
    d = os.path.dirname(bpy.data.filepath)
    for _ in range(8):
        if os.path.basename(d) == "assets":
            return d
        nd = os.path.dirname(d)
        if nd == d:
            break
        d = nd
    return None


class CETO_OT_drop_to_ground(bpy.types.Operator):
    bl_idname = "ceto.drop_to_ground"
    bl_label = "Drop Selected to Ground"
    bl_description = "Move selected objects onto the island surface (raycast down)"

    def execute(self, context):
        scene = context.scene
        island = _find_island(scene)
        if island is None:
            self.report({'ERROR'}, "No island object (prefab=world.island) in scene")
            return {'CANCELLED'}
        inv = island.matrix_world.inverted()
        inv3 = inv.to_3x3()
        down_local = (inv3 @ Vector((0, 0, -1))).normalized()

        moved = 0
        for obj in context.selected_objects:
            if obj is island:
                continue
            x, y = obj.matrix_world.translation.x, obj.matrix_world.translation.y
            origin_local = inv @ Vector((x, y, 1000.0))
            hit, loc_local, _n, _i = island.ray_cast(origin_local, down_local)
            if hit:
                z = (island.matrix_world @ loc_local).z
                obj.location.z += z - obj.matrix_world.translation.z
                moved += 1
        self.report({'INFO'}, "Dropped %d object(s) to ground" % moved)
        return {'FINISHED'}


def _export_world(level, out_path):
    instances, used = [], {}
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
            "position": [round(float(pos_e.x), 4), round(float(pos_e.y), 4), round(float(pos_e.z), 4)],
            "rotation": [round(float(rot_e.x), 4), round(float(rot_e.y), 4), round(float(rot_e.z), 4), round(float(rot_e.w), 4)],
            "scale": round(float(scale.x), 4),
        })
    manifest = {"name": "world." + level, "instances": instances}
    with open(out_path, "w") as f:
        json.dump(manifest, f, indent=2)
        f.write("\n")
    return len(instances)


class CETO_OT_export_world(bpy.types.Operator):
    bl_idname = "ceto.export_world"
    bl_label = "Export World"
    bl_description = "Write assets/world/<level>/<level>.world.json from the scene"

    def execute(self, context):
        root = _assets_root()
        blend = bpy.data.filepath
        if not root or not blend:
            self.report({'ERROR'}, "Save the .blend under assets/world/<level>/ first")
            return {'CANCELLED'}
        level = os.path.splitext(os.path.basename(blend))[0]
        out = os.path.join(root, "world", level, level + ".world.json")
        n = _export_world(level, out)
        self.report({'INFO'}, "Exported %d instance(s) -> %s" % (n, out))
        return {'FINISHED'}


class CETO_PT_panel(bpy.types.Panel):
    bl_label = "Ceto"
    bl_idname = "CETO_PT_panel"
    bl_space_type = 'VIEW_3D'
    bl_region_type = 'UI'
    bl_category = "Ceto"

    def draw(self, context):
        col = self.layout.column()
        col.operator("ceto.drop_to_ground")
        col.operator("ceto.export_world")


classes = (CETO_OT_drop_to_ground, CETO_OT_export_world, CETO_PT_panel)


def register():
    for c in classes:
        bpy.utils.register_class(c)


def unregister():
    for c in reversed(classes):
        bpy.utils.unregister_class(c)


if __name__ == "__main__":
    register()
