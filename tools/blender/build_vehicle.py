# build_vehicle.py — turn a umodel-extracted PUBG vehicle mesh into a ceto prefab mesh.
#
#   blender -b --python tools/blender/build_vehicle.py -- <src.gltf> <out.glb> <texdir> [map]
#
# Joins the parts, drops the rig, rotates X-forward -> +Z forward, keeps every material
# slot and hooks each up to its diffuse texture (`<material>_D.png` in texdir, or the
# optional `map` "0=path;1=path;..." override for procedural/dummy slots).
import bpy, os, sys
from mathutils import Matrix

argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
SRC, OUT = argv[0], argv[1]
TEXDIR = argv[2] if len(argv) > 2 else ""
MAP = {}
if len(argv) > 3 and argv[3]:
    for part in argv[3].split(";"):
        if "=" in part:
            k, v = part.split("=", 1)
            MAP[int(k)] = v

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=SRC)
for o in list(bpy.data.objects):
    if o.type == 'MESH' and o.name.startswith('Icosphere'):
        bpy.data.objects.remove(o, do_unlink=True)
for o in list(bpy.data.objects):
    if o.type == 'MESH':
        bpy.context.view_layer.objects.active = o
        for m in list(o.modifiers):
            try: bpy.ops.object.modifier_apply(modifier=m.name)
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
# PUBG vehicle meshes point +X; ceto wants +Z forward.
obj.data.transform(Matrix.Rotation(-1.57079632679, 4, 'Z'))
obj.data.update()

stem = os.path.splitext(os.path.basename(OUT))[0]
obj.name = 'mesh.' + stem; obj.data.name = 'mesh.' + stem

# index every exported diffuse texture by lowercase name (they live in nested folders)
index = {}
if TEXDIR and os.path.isdir(TEXDIR):
    for root, _dirs, files in os.walk(TEXDIR):
        for f in files:
            if f.lower().endswith("_d.png") and "examplecontent" not in root.lower():
                index.setdefault(f.lower(), os.path.join(root, f))

for i, mat in enumerate(obj.data.materials):
    if mat is None: continue
    mat.use_nodes = True
    nt = mat.node_tree; bsdf = nt.nodes.get('Principled BSDF')
    tex_path = MAP.get(i, "")
    if not tex_path and TEXDIR:
        cand = index.get((mat.name + "_D.png").lower(), "")
        if cand: tex_path = cand
    if tex_path and os.path.exists(tex_path):
        tex = nt.nodes.new('ShaderNodeTexImage'); tex.image = bpy.data.images.load(tex_path)
        if bsdf: nt.links.new(tex.outputs['Color'], bsdf.inputs['Base Color'])
    else:
        # glass / untextured slot: dark tinted
        if bsdf:
            col = (0.03, 0.04, 0.05, 1) if 'glass' in mat.name.lower() else (0.35, 0.35, 0.35, 1)
            bsdf.inputs['Base Color'].default_value = col

bpy.ops.object.select_all(action='DESELECT'); obj.select_set(True)
bpy.context.view_layer.objects.active = obj
bpy.ops.export_scene.gltf(filepath=OUT, export_format='GLB', use_selection=True,
                          export_yup=True, export_apply=True, export_animations=False)
print('VEHICLE', stem, len(obj.data.vertices), 'verts,', len(obj.data.materials), 'mats ->', OUT)
