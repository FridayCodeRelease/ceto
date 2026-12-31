"""Retarget a UE4 .psa animation (PUBG CharacterBase skeleton, exported by umodel) onto the
Mixamo paladin rig and append it to assets/characters/player/player.glb in place.

  blender -b --python tools/blender/add_psa_clip.py -- <seq.psa> <ref.psk> <clip_name> [base.psa]

PUBG stores the weapon-operation body animation as a full-body base sequence plus an
additive delta sequence (AAT_LocalSpaceBase, RefPoseSeq = <seq>_Base). Pass the base psa as
the 4th argument and the two are composed (local = base_local * delta_local).

Method (world-space delta retarget):
  * source rest pose + hierarchy come from the reference .psk (same CharacterBase_Skeleton),
    source animation local keys from the .psa (UE cm, left-handed X fwd / Y right / Z up);
  * everything is converted to ceto space (-y, z, x) * 0.01  (Y up, +Z forward);
  * for each mapped bone: D(t) = W_src(t) * W_src_rest^-1 is the rotation away from rest;
    the target world rotation is D(t) * Align * W_tgt_rest, where Align is the rotation that
    takes the source rest bone direction to the target rest bone direction;
  * pelvis/hips translation is carried over, scaled by the hip-height ratio.
Unmapped source bones (face, fingers, twist bones) are ignored; fingers keep the rig's
relaxed pose. Running again with the same clip name replaces the clip.
"""
import struct, sys
from pathlib import Path

import bpy  # noqa: F401  (mathutils + Blender environment)
from mathutils import Vector, Quaternion

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(Path(__file__).resolve().parent))
from build_grips import read_glb, write_glb, PLAYER
from build_player_stances import Rig, add_accessor

argv = sys.argv[sys.argv.index('--') + 1:]
PSA_PATH, PSK_PATH, CLIP_NAME = argv[0], argv[1], argv[2]
BASE_PATH = argv[3] if len(argv) > 3 else ""
SEQ_NAME = argv[4] if len(argv) > 4 else ""
BASE_SEQ_NAME = argv[5] if len(argv) > 5 else ""

# source bone -> target (Mixamo) bone, parents before children
PAIRS = [
    ("pelvis", "Hips"), ("spine_01", "Spine"), ("spine_02", "Spine1"), ("spine_03", "Spine2"),
    ("neck_01", "Neck"), ("head", "Head"),
    ("clavicle_l", "LeftShoulder"), ("upperarm_l", "LeftArm"), ("lowerarm_l", "LeftForeArm"), ("hand_l", "LeftHand"),
    ("clavicle_r", "RightShoulder"), ("upperarm_r", "RightArm"), ("lowerarm_r", "RightForeArm"), ("hand_r", "RightHand"),
    ("thigh_l", "LeftUpLeg"), ("calf_l", "LeftLeg"), ("foot_l", "LeftFoot"), ("ball_l", "LeftToeBase"),
    ("thigh_r", "RightUpLeg"), ("calf_r", "RightLeg"), ("foot_r", "RightFoot"), ("ball_r", "RightToeBase"),
]
# direction child for rest-pose alignment (leaf bones get identity alignment)
DIR_CHILD = {
    "pelvis": "spine_01", "spine_01": "spine_02", "spine_02": "spine_03", "spine_03": "neck_01",
    "neck_01": "head", "clavicle_l": "upperarm_l", "upperarm_l": "lowerarm_l", "lowerarm_l": "hand_l",
    "clavicle_r": "upperarm_r", "upperarm_r": "lowerarm_r", "lowerarm_r": "hand_r",
    "thigh_l": "calf_l", "calf_l": "foot_l", "foot_l": "ball_l",
    "thigh_r": "calf_r", "calf_r": "foot_r", "foot_r": "ball_r",
}
QID = Quaternion((1, 0, 0, 0))


def cpos(p):
    return Vector((-p[1], p[2], p[0])) * 0.01


def cquat(q):
    # q = (x,y,z,w). Left-handed -> right-handed reflection: vector part = -C(v), C(x,y,z)=(-y,z,x)
    x, y, z, w = q
    return Quaternion((w, y, -z, -x)).normalized()


def qmul(a, b):
    return Quaternion((a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
                       a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
                       a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
                       a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w))


def parse_psk(path):
    d = Path(path).read_bytes()
    off = 0
    bones = []
    while off < len(d):
        cid = d[off:off + 20].split(b'\0')[0].decode()
        _, ds, dc = struct.unpack_from("<Iii", d, off + 20)
        off += 32
        if cid == "REFSKELT":
            for _ in range(dc):
                name = d[off:off + 64].split(b'\0')[0].decode(); off += 64
                _, _, parent = struct.unpack_from("<Iii", d, off); off += 12
                q = struct.unpack_from("<4f", d, off); off += 16
                p = struct.unpack_from("<3f", d, off); off += 12
                off += 4 + 12
                bones.append((name, parent, q, p))
        else:
            off += ds * dc
    return bones


def parse_psa(path):
    d = Path(path).read_bytes()
    off = 0
    bones, seqs, keys_at, key_count = [], [], 0, 0
    while off < len(d):
        cid = d[off:off + 20].split(b'\0')[0].decode()
        _, ds, dc = struct.unpack_from("<Iii", d, off + 20)
        off += 32
        if cid == "BONENAMES":
            bones = []
            for _ in range(dc):
                bones.append(d[off:off + 64].split(b'\0')[0].decode())
                off += ds
        elif cid == "ANIMINFO":
            for k in range(dc):
                o = off + k * ds
                name = d[o:o + 64].split(b'\0')[0].decode(); o += 128 + 16
                _, _, rate = struct.unpack_from("<fff", d, o); o += 12
                _, first, nframes = struct.unpack_from("<iii", d, o); o += 12
                seqs.append((name, rate, nframes, first))
            off += ds * dc
        elif cid == "ANIMKEYS":
            keys_at, key_count = off, dc
            off += ds * dc
        else:
            off += ds * dc
    return d, bones, seqs, keys_at, key_count


# ---- source skeleton ----
src_bones = parse_psk(PSK_PATH)
src_quats, src_pos, src_parent = {}, {}, {}
for i, (name, parent, q, p) in enumerate(src_bones):
    src_quats[name] = cquat(q)
    src_pos[name] = cpos(p)
    src_parent[name] = src_bones[parent][0] if (parent >= 0 and parent != i) else None

src_rest_world, src_rest_pos = {}, {}


def src_world_rest(name):
    if name not in src_rest_world:
        q = src_quats.get(name, QID)
        p = src_parent.get(name)
        src_rest_world[name] = qmul(src_world_rest(p), q) if p else q
    return src_rest_world[name]


def src_world_pos_rest(name):
    if name not in src_rest_pos:
        p = src_parent.get(name)
        pos = src_pos.get(name, Vector((0, 0, 0)))
        if p:
            pos = src_world_pos_rest(p) + src_world_rest(p) @ pos
        src_rest_pos[name] = pos
    return src_rest_pos[name]


for s, _ in PAIRS:
    src_world_rest(s)
    src_world_pos_rest(s)

# ---- target rig ----
doc, binary = read_glb(PLAYER)
rig = Rig(doc, binary)
rig.reset()
tgt_rest_pos = {t: rig.world(rig.ids[t])[0].copy() for _, t in PAIRS}
tgt_rest_rot = {t: rig.rest_world[rig.ids[t]].copy() for _, t in PAIRS}

align = {s: QID for s, _ in PAIRS}
for s, t in PAIRS:
    c = DIR_CHILD.get(s)
    if c is None:
        continue
    tc = dict(PAIRS).get(c)
    sd = (src_world_pos_rest(c) - src_world_pos_rest(s)).normalized()
    td = (tgt_rest_pos[tc] - tgt_rest_pos[t]).normalized()
    align[s] = td.rotation_difference(sd)

hips_src, hips_tgt = "pelvis", "Hips"
hip_scale = tgt_rest_pos[hips_tgt].y / max(1e-4, src_world_pos_rest(hips_src).y)
print("hip height scale (target/source): %.3f" % hip_scale)

# ---- animation ----
psa_bytes, anim_bones, seqs, keys_at, key_count = parse_psa(PSA_PATH)
nbones = len(anim_bones)
seq_by_name = {s[0]: s for s in seqs}
seq_info = seq_by_name.get(SEQ_NAME, seqs[0]) if SEQ_NAME else seqs[0]
seq_name, rate, nframes, first_frame = seq_info
frames = nframes
src_index = {n: i for i, n in enumerate(anim_bones)}
pelvis_i = src_index[hips_src]
base_frames = 0
base_first = 0
if BASE_PATH:
    base_bytes, base_bones, base_seqs, base_keys, base_count = parse_psa(BASE_PATH)
    base_index = {n: i for i, n in enumerate(base_bones)}
    base_n = len(base_bones)
    bmap = {s[0]: s for s in base_seqs}
    binfo = bmap.get(BASE_SEQ_NAME, base_seqs[0]) if BASE_SEQ_NAME else base_seqs[0]
    base_frames, base_first = binfo[2], binfo[3]
    base_pelvis_i = base_index[hips_src]
else:
    base_bytes = None
    base_index = {}


def local_quat(buf, bones_n, idx, keys_at_, first, bone, f, missing):
    i = idx.get(bone)
    if i is None:
        return missing
    off = keys_at_ + ((first + f) * bones_n + i) * 32
    q = struct.unpack_from("<4f", buf, off + 12)
    if abs(abs(q[3]) - 1.0) < 1e-6 and q[0] == 0 and q[1] == 0 and q[2] == 0:
        return missing  # track absent -> caller supplies rest (base) or identity (delta)
    return cquat(q)


print("sequence %s: %d bones, %d frames @ %.2f fps (%.2f s)" % (
    seq_name, nbones, frames, rate, frames / rate) + ("  + base %s" % Path(BASE_PATH).name if BASE_PATH else ""))

source_of = {t: s for s, t in PAIRS}
mapped = [t for _, t in PAIRS if t in rig.ids]

times, out_rot, out_hip = [], {t: [] for t in mapped}, []
for f in range(frames):
    times.append(f / rate)
    base = keys_at + (first_frame + f) * nbones * 32
    w = {}
    for s, _ in PAIRS:
        qd = local_quat(psa_bytes, nbones, src_index, keys_at, first_frame, s, f, QID)
        if base_bytes is not None:
            fb = min(base_frames - 1, int(f * base_frames / max(1, frames)))
            qb = local_quat(base_bytes, base_n, base_index, base_keys, base_first, s, fb, src_quats.get(s, QID))
            q = qmul(qb, qd)
        else:
            q = qmul(src_quats.get(s, QID), qd) if False else qd
        p = src_parent.get(s)
        w[s] = qmul(w.get(p, QID), q) if p else q
    rig.reset()
    for t in mapped:
        s = source_of[t]
        d = qmul(w[s], src_rest_world[s].inverted())
        rig.set_rot(t, qmul(d, qmul(align[s], tgt_rest_rot[t])))
    if base_bytes is not None:
        fb = min(base_frames - 1, int(f * base_frames / max(1, frames)))
        hip_world = cpos(struct.unpack_from("<3f", base_bytes, base_keys + ((base_first + fb) * base_n + base_pelvis_i) * 32))
    else:
        hip_world = cpos(struct.unpack_from("<3f", psa_bytes, base + pelvis_i * 32))
    delta = (hip_world - src_world_pos_rest(hips_src)) * hip_scale
    hi = rig.ids[hips_tgt]
    rig.t[hi] = rig.rest_t[hi] + delta
    rig.cache.clear()
    for t in mapped:
        q = rig.q[rig.ids[t]].normalized()
        k = out_rot[t]
        if k and k[-1].dot(q) < 0:
            q = -q
        k.append(q)
    out_hip.append(rig.t[hi].copy())

print("retargeted %s: %d frames, %.2f s" % (CLIP_NAME, frames, frames / rate))

# ---- append to player.glb ----
hips_node = rig.ids[hips_tgt]
doc['animations'] = [a for a in doc['animations'] if a['name'] != CLIP_NAME]
t_acc = add_accessor(doc, binary, [(t,) for t in times], 'SCALAR')
anim = {'name': CLIP_NAME, 'channels': [], 'samplers': []}


def channel(node, path, values, kind):
    anim['samplers'].append({'input': t_acc, 'output': add_accessor(doc, binary, values, kind), 'interpolation': 'LINEAR'})
    anim['channels'].append({'sampler': len(anim['samplers']) - 1, 'target': {'node': node, 'path': path}})


for t in mapped:
    channel(rig.ids[t], 'rotation', [(q.x, q.y, q.z, q.w) for q in out_rot[t]], 'VEC4')
channel(hips_node, 'translation', [(p.x, p.y, p.z) for p in out_hip], 'VEC3')
doc['animations'].append(anim)
write_glb(PLAYER, doc, binary)
print("wrote clip '%s' to %s" % (CLIP_NAME, PLAYER))
