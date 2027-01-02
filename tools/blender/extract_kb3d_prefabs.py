# extract_kb3d_prefabs.py — turn KitBash3D Treasure-Island kit pieces into ceto prefabs.
#
#   blender -b --python tools/blender/extract_kb3d_prefabs.py
#   (normally run via tools/extract_kb3d.py, which prepares the textures first)
#
# Opens the KitBash3D native .blend, joins each selected kit piece / assembly into one
# mesh, re-centres it (bottom-centre at the origin), swaps its materials onto the 1K
# basecolour textures in /tmp/kb3d_tex_small and exports assets/prop/<stem>/<stem>.glb
# plus the prefab sidecar. Also converts the user's rock kit (assets/download/rock) into
# the rock_kit prefab used for cliffs and kit-bashed terrain.
#
# Output prefab names are `prop.<stem>`; stems and source objects live in PREFABS below.

import bpy, os, json, math
from mathutils import Vector, Matrix

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
SRC_BLEND = os.path.join(ROOT, "assets", "download", "kb3d_ti", "kb3d_treasureisland-native.blend")
TEX_SMALL = os.environ.get("KB3D_TEX_SMALL", "/tmp/kb3d_tex_small")
ROCK_GLB = os.path.join(ROOT, "assets", "download", "rock", "rock.glb")
PROP_DIR = os.path.join(ROOT, "assets", "prop")

# ---- what becomes a prefab -------------------------------------------------------------
# Single kit assets: every `<Name>_Main` object in the pack (palms, crates, barrels, ...).
SINGLE_PREFIX = "KB3D_TIS_"

# Assembled building meshes picked out of the showcase dioramas (curated for size + variety).
BUILDINGS = {
    "bldg_house_a":   "BldgMD_A_BuildingA",
    "bldg_house_b":   "BldgMD_D_BuildingA",
    "bldg_house_c":   "BldgMD_D_BuildingB",
    "bldg_house_d":   "BldgMD_F_BuildingA",
    "bldg_house_e":   "BldgMD_G_Building",
    "bldg_house_f":   "BldgMD_J_BuildingA",
    "bldg_house_g":   "BldgMD_L_BuildingA",
    "bldg_house_h":   "BldgMD_N_BuildingA",
    "bldg_house_i":   "BldgMD_H_BuildingA",
    "bldg_house_j":   "BldgMD_H_BuildingB",
    "bldg_house_k":   "BldgMD_C_BuildingB",
    "bldg_cabin_a":   "BldgLG_C_BuildingE",
    "bldg_cabin_b":   "BldgLG_C_BuildingD",
    "bldg_tower_a":   "BldgLG_D_Tower",
    "bldg_tower_b":   "BldgLG_F_TowerC",
    "bldg_tower_c":   "BldgMD_G_TowerB",
    "bldg_belltower": "BldgLG_E_BellTower",
    "bldg_warehouse": "BldgLG_I_BuildingB",
    "ship_hull":      "Ship_A_Hull",
}


def img_has_alpha(path):
    """only the 5 opacity-mapped materials (palm fronds, thatch, burlap, wicker) are cutouts"""
    return os.path.basename(path)[:-4] in ("Burlap", "CoconutPalm", "DetailAtlasA", "PalmThatch", "Wicker")


def material_for(mat_name):
    """Swap a kit material onto one basecolour texture image (jpg, or png with alpha)."""
    mat = bpy.data.materials.get(mat_name)
    if mat is None:
        return None
    path = os.path.join(TEX_SMALL, mat_name.replace(SINGLE_PREFIX, "") + ".png")
    if not os.path.exists(path):
        print("  WARNING: no small texture for", mat_name)
        mat.use_nodes = True
        nt = mat.node_tree
        nt.nodes.clear()
        out = nt.nodes.new("ShaderNodeOutputMaterial")
        bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
        bsdf.inputs["Base Color"].default_value = (0.32, 0.27, 0.21, 1)
        bsdf.inputs["Roughness"].default_value = 0.9
        nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
        return mat
    cutout = img_has_alpha(path)
    img = bpy.data.images.get(path)
    if img is None:
        img = bpy.data.images.load(path)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    tex = nt.nodes.new("ShaderNodeTexImage")
    tex.image = img
    bsdf.inputs["Roughness"].default_value = 0.88
    if "Specular IOR Level" in bsdf.inputs:
        bsdf.inputs["Specular IOR Level"].default_value = 0.25
    nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
    if cutout:
        nt.links.new(tex.outputs["Alpha"], bsdf.inputs["Alpha"])
        mat.blend_method = 'CLIP'
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    return mat


def gather(src_names, label):
    """Copy source objects into the working scene, join, recentre bottom-centre."""
    coll = bpy.context.scene.collection
    objs = []
    for name in src_names:
        src = bpy.data.objects.get(name)
        if src is None or src.type != 'MESH':
            print("  MISSING mesh object:", name)
            continue
        ob = src.copy()
        ob.data = src.data.copy()
        ob.parent = None
        ob.matrix_world = src.matrix_world.copy()
        coll.objects.link(ob)
        objs.append(ob)
    if not objs:
        return None
    for o in bpy.context.view_layer.objects:
        o.select_set(False)
    active = objs[0]
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = active
    if len(objs) > 1:
        bpy.ops.object.join()
    obj = active
    # bake world transform into the mesh, then centre: x/y bbox centre, z min = 0
    obj.data.transform(obj.matrix_world)
    obj.matrix_world = Matrix.Identity(4)
    xs = [v.co for v in obj.data.vertices]
    mn = Vector((min(v.x for v in xs), min(v.y for v in xs), min(v.z for v in xs)))
    mx = Vector((max(v.x for v in xs), max(v.y for v in xs), max(v.z for v in xs)))
    off = Vector(((mn.x + mx.x) * 0.5, (mn.y + mx.y) * 0.5, mn.z))
    obj.data.transform(Matrix.Translation(-off))
    obj.data.update()

    # rebind materials to the compressed 1K basecolour textures
    for i, slot in enumerate(obj.material_slots):
        if slot.material:
            material_for(slot.material.name)
    return obj


def export_prefab(stem, obj):
    d = os.path.join(PROP_DIR, stem)
    os.makedirs(d, exist_ok=True)
    glb = os.path.join(d, stem + ".glb")
    for o in bpy.context.view_layer.objects:
        o.select_set(False)
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.export_scene.gltf(
        filepath=glb, export_format='GLB', use_selection=True, export_apply=True,
        export_yup=True, export_texcoords=True, export_normals=True,
        export_materials='EXPORT', export_image_format='AUTO',
        export_cameras=False, export_lights=False, export_animations=False,
        export_extras=False,
    )
    with open(os.path.join(d, stem + ".prefab.json"), "w") as f:
        json.dump({"name": "prop." + stem, "classname": "prop.static", "mesh": stem + ".glb"}, f, indent=2)
        f.write("\n")
    tris = sum(len(p.vertices) - 2 for p in obj.data.polygons)
    print("  %-18s %6d verts %6d tris  %5.1f KB  %s" % (stem, len(obj.data.vertices), tris,
          os.path.getsize(glb) / 1024.0, [round(x, 1) for x in obj.dimensions]))
    # free the temp object
    mesh = obj.data
    bpy.data.objects.remove(obj, do_unlink=True)
    bpy.data.meshes.remove(mesh)


def main():
    bpy.ops.wm.open_mainfile(filepath=SRC_BLEND)
    # drop the pack's default Cube / Camera / Light (hidden from the view layer, but still
    # selected, so the glTF exporter would drag the Cube into every prefab)
    for o in list(bpy.data.objects):
        if not o.name.startswith(SINGLE_PREFIX):
            bpy.data.objects.remove(o, do_unlink=True)
    # single `_Main` assets
    singles = {}
    for o in bpy.data.objects:
        if o.type == 'MESH' and o.name.startswith(SINGLE_PREFIX) and o.name.endswith("_Main"):
            stem = "ti_" + o.name[len(SINGLE_PREFIX):-len("_Main")].lower()
            singles[stem] = o.name
    print("SINGLES:", len(singles))
    only = os.environ.get("KB3D_ONLY", "")
    if only:
        singles = {k: v for k, v in singles.items() if k in only.split(",")}
    for stem, obj_name in sorted(singles.items()):
        o = gather([obj_name], stem)
        if o is None:
            continue
        export_prefab(stem, o)
    # buildings + ship
    if only:
        BUILDINGS_F = {k: v for k, v in BUILDINGS.items() if k in only.split(",")}
    else:
        BUILDINGS_F = BUILDINGS
    print("BUILDINGS:", len(BUILDINGS_F))
    for stem, obj_name in sorted(BUILDINGS_F.items()):
        o = gather([SINGLE_PREFIX + n for n in obj_name.split(",")], stem)
        if o is None:
            continue
        export_prefab(stem, o)

    # ---- the user's rock kit (cliffs / terrain kit-bash piece) --------------------------
    if only and "rock_kit" not in only.split(","):
        return
    print("ROCK KIT")
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=ROCK_GLB)
    meshes = [o for o in bpy.data.objects if o.type == 'MESH']
    # the rock asset (not the Ground plane) is the prefab; drop the placement copies
    rock = max(meshes, key=lambda o: len(o.data.vertices) if "Rock" in o.name or "rock" in o.name else 0)
    ob = rock.copy()
    ob.data = rock.data.copy()
    ob.parent = None
    ob.matrix_world = rock.matrix_world.copy()
    bpy.context.scene.collection.objects.link(ob)
    ob.data.transform(ob.matrix_world)
    ob.matrix_world = Matrix.Identity(4)
    xs = [v.co for v in ob.data.vertices]
    mn = Vector((min(v.x for v in xs), min(v.y for v in xs), min(v.z for v in xs)))
    mx = Vector((max(v.x for v in xs), max(v.y for v in xs), max(v.z for v in xs)))
    ob.data.transform(Matrix.Translation(-Vector(((mn.x + mx.x) * 0.5, (mn.y + mx.y) * 0.5, mn.z))))
    ob.data.update()
    for i, slot in enumerate(ob.material_slots):
        if not slot.material:
            continue
        mat = slot.material
        mat.use_nodes = True
        nt = mat.node_tree
        nt.nodes.clear()
        out = nt.nodes.new("ShaderNodeOutputMaterial")
        bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
        tex = nt.nodes.new("ShaderNodeTexImage")
        tex.image = bpy.data.images.load(os.path.join(TEX_SMALL, "RockKit.png"))
        bsdf.inputs["Roughness"].default_value = 0.9
        nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
        nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    export_prefab("rock_kit", ob)
    print("KB3D PREFABS DONE")


if __name__ == "__main__":
    main()
