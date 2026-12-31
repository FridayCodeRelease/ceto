"""Append one Mixamo FBX clip to the shipped player.glb, in place (no full rebuild).

  blender -b --python-exit-code 1 --python tools/blender/add_clip.py -- <clip.fbx> <clip_name>

Same rig, so each bone's parent-local rotation is copied over directly. Horizontal root
motion is taken out of the hips (the game moves the player); what was removed is printed as
a displacement table, because distance-matched clips (run_stop) need it. Running it again
with the same name replaces the clip. Mesh, skeleton and every other clip are untouched.
"""
import sys
from pathlib import Path
import bpy
from mathutils import Matrix, Quaternion

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(Path(__file__).resolve().parent))
from build_grips import read_glb, write_glb, PLAYER
from build_player_stances import add_accessor

FPS = 60
argv = sys.argv[sys.argv.index('--') + 1:]
src, name = argv[0], argv[1]

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.context.scene.render.fps = FPS
bpy.ops.import_scene.fbx(filepath=src)
arm = next(o for o in bpy.data.objects if o.type == 'ARMATURE')
action = arm.animation_data.action
f0, f1 = (int(round(x)) for x in action.frame_range)

doc, binary = read_glb(PLAYER)
nodes = {n['name']: i for i, n in enumerate(doc['nodes']) if 'name' in n}
bones = [b for b in arm.data.bones if b.name in nodes]
Y_UP = Matrix(((1, 0, 0, 0), (0, 0, 1, 0), (0, -1, 0, 0), (0, 0, 0, 1)))


def local_rotation(bone, matrix_of):
    m = matrix_of(bone)
    if bone.parent:
        return (matrix_of(bone.parent).to_quaternion().inverted() @ m.to_quaternion()).normalized()
    return (Y_UP @ arm.matrix_world @ m).to_quaternion().normalized()


# The clip must come from the same skeleton: hold its rest pose against the model's.
worst = 0.0
for b in bones:
    n = doc['nodes'][nodes[b.name]]
    if not b.parent or 'rotation' not in n:
        continue
    r = n['rotation']
    q = Quaternion((r[3], r[0], r[1], r[2]))
    # compare rest offsets, which do not depend on the pose stored in the node
    rest = (arm.matrix_world.to_scale().x * (b.head_local - b.parent.head_local)).length
    t = n.get('translation', (0, 0, 0))
    worst = max(worst, abs(rest - sum(x * x for x in t) ** 0.5))
print('largest bone-length difference: %.2f mm' % (worst * 1000))
assert worst < 0.005, 'this clip was made for a different skeleton'

times, rot, hips = [], {b.name: [] for b in bones}, []
for f in range(f0, f1 + 1):
    bpy.context.scene.frame_set(f)
    pose = lambda b: arm.pose.bones[b.name].matrix
    times.append((f - f0) / FPS)
    for b in bones:
        q = local_rotation(b, pose)
        k = rot[b.name]
        if k and k[-1].dot(q) < 0:
            q = -q
        k.append(q)
    root = next(b for b in bones if not b.parent)
    hips.append((Y_UP @ arm.matrix_world @ pose(root)).translation.copy())

moved = [(h.x - hips[0].x, h.z - hips[0].z) for h in hips]
print('forward displacement removed (m), every 2 frames:')
print(', '.join('%.3f' % z for _, z in moved[::2]))

hips_node = nodes[next(b for b in bones if not b.parent).name]
base = doc['nodes'][hips_node].get('translation', (0, 0, 0))
doc['animations'] = [a for a in doc['animations'] if a['name'] != name]
t_acc = add_accessor(doc, binary, [(t,) for t in times], 'SCALAR')
anim = {'name': name, 'channels': [], 'samplers': []}


def channel(node, path, values, kind):
    anim['samplers'].append({'input': t_acc, 'output': add_accessor(doc, binary, values, kind), 'interpolation': 'LINEAR'})
    anim['channels'].append({'sampler': len(anim['samplers']) - 1, 'target': {'node': node, 'path': path}})


for b in bones:
    channel(nodes[b.name], 'rotation', [(q.x, q.y, q.z, q.w) for q in rot[b.name]], 'VEC4')
channel(hips_node, 'translation', [(base[0], h.y, base[2]) for h in hips], 'VEC3')
doc['animations'].append(anim)
write_glb(PLAYER, doc, binary)
print('wrote', name, len(times), 'frames to', PLAYER)
