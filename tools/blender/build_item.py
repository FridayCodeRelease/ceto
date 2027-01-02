# build_item.py — turn a umodel-extracted PUBG attachment mesh (glTF) into a ceto item mesh.
#
#   blender -b --python tools/blender/build_item.py -- <src.gltf> <out.glb> [diffuse.png] [rotate] [strip-glass]
#
# rotate: X-forward (UE setting meshes) -> ceto +Z forward, keeping the mount origin.
# strip-glass: drop faces whose material is glass/reticle (sights: the lens is open; the
#              reticle is drawn by game/ui_reticle.odin).
import bpy, os, sys, re
import bmesh
from mathutils import Matrix

argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
SRC, OUT = argv[0], argv[1]
DIFFUSE = argv[2] if len(argv) > 2 and argv[2] else ""
ROTATE = len(argv) > 3 and argv[3] == 'rotate'
STRIP = len(argv) > 4 and argv[4] == 'strip-glass'

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=SRC)
for o in list(bpy.data.objects):
    if o.type == 'MESH' and (o.name.startswith('Icosphere') or o.name.endswith('_Reticle')):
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

if STRIP:
    bm = bmesh.new(); bm.from_mesh(obj.data)
    glass = set()
    for i, mat in enumerate(obj.data.materials):
        if mat and re.search(r'glass|reticle', mat.name, re.I):
            glass.add(i)
    if glass:
        bmesh.ops.delete(bm, geom=[f for f in bm.faces if f.material_index in glass], context='FACES')
    bm.to_mesh(obj.data); bm.free()

if ROTATE:
    obj.data.transform(Matrix.Rotation(-1.57079632679, 4, 'Z'))
    obj.data.update()

stem = os.path.splitext(os.path.basename(OUT))[0]
obj.name = 'mesh.' + stem; obj.data.name = 'mesh.' + stem
obj.data.materials.clear()
mat = bpy.data.materials.new('mat.' + stem); mat.use_nodes = True
if DIFFUSE and os.path.exists(DIFFUSE):
    nt = mat.node_tree; bsdf = nt.nodes.get('Principled BSDF')
    tex = nt.nodes.new('ShaderNodeTexImage'); tex.image = bpy.data.images.load(DIFFUSE)
    if bsdf: nt.links.new(tex.outputs['Color'], bsdf.inputs['Base Color'])
else:
    nt = mat.node_tree; bsdf = nt.nodes.get('Principled BSDF')
    if bsdf: bsdf.inputs['Base Color'].default_value = (0.06, 0.06, 0.07, 1)
obj.data.materials.append(mat)
bpy.ops.object.select_all(action='DESELECT'); obj.select_set(True)
bpy.context.view_layer.objects.active = obj
bpy.ops.export_scene.gltf(filepath=OUT, export_format='GLB', use_selection=True,
                          export_yup=True, export_apply=True, export_animations=False)
print('ITEM', stem, len(obj.data.vertices), 'verts ->', OUT)
