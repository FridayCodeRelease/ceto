"""Fit the training long gun to the two-handed hold: iron sights + wrist sockets.

  python3 tools/blender/fit_long_gun.py        (stdlib only; safe to run again)

Run it after `build_grips.py -- demos`, which regenerates the bare mock-up. The sockets are
wrist frames in weapon space, described by where the palm rests, where the fingers point and
which way the palm faces. The sight line must agree with config.WEAPON_SIGHT.
"""
import json, math, struct
from pathlib import Path

DIR = Path(__file__).resolve().parents[2] / 'assets/item/long_gun'
GLB, SIDECAR = DIR / 'long_gun.glb', DIR / 'long_gun.prefab.json'
# (min, max) boxes: two rear posts, a front post and its base
BOXES = [((-.022, .243, .015), (-.010, .288, .030)), ((.010, .243, .015), (.022, .288, .030)),
         ((-.0035, .243, .385), (.0035, .283, .392)), ((-.016, .243, .380), (.016, .252, .398))]
SOCKETS = {  # palm centre, finger direction, palm normal
    'socket.grip.right': ((-.032, .095, .085), (.22, -.12, .97), (.97, .05, -.2)),
    'socket.grip.left': ((0, .100, .33), (-.50, .25, .83), (-.25, .95, -.1)),
}


def unit(v):
    l = math.sqrt(sum(x * x for x in v))
    return [x / l for x in v]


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


def box(lo, hi):
    pos, nrm, idx = [], [], []
    for axis in range(3):
        for side in (0, 1):
            u, v = (axis + 1) % 3, (axis + 2) % 3
            base = len(pos)
            for a, b in ((0, 0), (1, 0), (1, 1), (0, 1)):
                p = [0, 0, 0]
                p[axis] = (lo, hi)[side][axis]
                p[u] = (lo, hi)[a][u]
                p[v] = (lo, hi)[b][v]
                pos.append(p)
                n = [0, 0, 0]
                n[axis] = 1 if side else -1
                nrm.append(n)
            q = [0, 1, 2, 0, 2, 3] if side else [0, 2, 1, 0, 3, 2]
            idx += [base + i for i in q]
    return pos, nrm, idx


raw = GLB.read_bytes()
n = struct.unpack_from('<I', raw, 12)[0]
doc, binary = json.loads(raw[20:20 + n]), bytearray(raw[28 + n:])
if any(m['name'] == 'test.sights' for m in doc['materials']):
    print('sights already fitted')
else:
    pos, nrm, idx = [], [], []
    for lo, hi in BOXES:
        p, m, i = box(lo, hi)
        idx += [len(pos) + k for k in i]
        pos += p
        nrm += m

    def accessor(rows, fmt, comp, kind):
        while len(binary) % 4:
            binary.append(0)
        off = len(binary)
        for r in rows:
            binary.extend(struct.pack('<' + fmt, *r))
        doc['bufferViews'].append({'buffer': 0, 'byteOffset': off, 'byteLength': len(binary) - off})
        a = {'bufferView': len(doc['bufferViews']) - 1, 'componentType': comp, 'count': len(rows), 'type': kind}
        if kind == 'VEC3':
            a.update(min=[min(r[k] for r in rows) for k in range(3)], max=[max(r[k] for r in rows) for k in range(3)])
        doc['accessors'].append(a)
        return len(doc['accessors']) - 1

    attrs = {'POSITION': accessor(pos, '3f', 5126, 'VEC3'), 'NORMAL': accessor(nrm, '3f', 5126, 'VEC3')}
    doc['materials'].append({'name': 'test.sights', 'pbrMetallicRoughness': {'baseColorFactor': [.02, .02, .02, 1], 'metallicFactor': 0, 'roughnessFactor': .8}})
    doc['meshes'][0]['primitives'].append({'attributes': attrs, 'indices': accessor([(i,) for i in idx], 'H', 5123, 'SCALAR'), 'material': len(doc['materials']) - 1})
    while len(binary) % 4:
        binary.append(0)
    doc['buffers'][0]['byteLength'] = len(binary)
    s = json.dumps(doc, separators=(',', ':')).encode()
    s += b' ' * (-len(s) % 4)
    GLB.write_bytes(struct.pack('<4sII', b'glTF', 2, 28 + len(s) + len(binary)) + struct.pack('<II', len(s), 0x4e4f534a) + s
                    + struct.pack('<II', len(binary), 0x004e4942) + bytes(binary))
    print('fitted sights')

side = json.loads(SIDECAR.read_text())
for s in side['sockets']:
    if s['name'] in SOCKETS:
        s['position'], s['rotation'] = wrist(*SOCKETS[s['name']])
arms = {'mixamorig:' + a + b for a in ('Left', 'Right') for b in ('Arm', 'ForeArm', 'Hand')}
side['grip_pose'] = [b for b in side['grip_pose'] if b['name'] not in arms]  # fingers only
side.pop('grip_prone_pose', None)
SIDECAR.write_text(json.dumps(side, indent=2) + '\n')
