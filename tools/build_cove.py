#!/usr/bin/env python3
"""build_cove.py — the ocean test level: a crescent island, its sea floor, things that float.

  python3 tools/build_cove.py       (needs numpy and pillow; safe to run again)

Writes assets/world/cove (mesh, heightmap, map, manifest), the floating and sea-floor props,
and the two textures the water shader is painted with (assets/ocean). Those two are meant to
be replaced by hand-painted ones: see docs/OCEAN.md for what each channel is.
"""
import json, math, struct
from pathlib import Path
import numpy as np
from PIL import Image
from meshkit import Mesh

ROOT = Path(__file__).resolve().parents[1]
SIZE, CELLS = 768.0, 384
rng = np.random.default_rng(7)
smooth = lambda a, b, x: (lambda t: t*t*(3-2*t))(np.clip((x-a)/(b-a), 0, 1))


# ---- noise ----------------------------------------------------------------------------
def tile_noise(n, freq, seed):
    """smooth value noise that wraps, n x n, 0..1"""
    g = np.random.default_rng(seed).random((freq, freq))
    t = np.arange(n)*freq/n; i = t.astype(int); f = t-i; f = f*f*(3-2*f)
    a, b = i % freq, (i+1) % freq
    top = g[a][:, a]*(1-f)+g[a][:, b]*f; bot = g[b][:, a]*(1-f)+g[b][:, b]*f
    return top*(1-f[:, None])+bot*f[:, None]


def fbm(n, freq, seed, octaves=4):
    s, a, tot = 0, 1, 0
    for o in range(octaves): s = s+a*tile_noise(n, freq << o, seed+o); tot += a; a *= .5
    return s/tot


def cells(n, count, seed, warp):
    """tileable Worley: distance to the second nearest point minus the nearest"""
    p = np.random.default_rng(seed).random((count, 2))
    y, x = np.mgrid[0:n, 0:n]/n
    x, y = x+warp[0], y+warp[1]
    d = np.full((2, n, n), 9.)
    for px, py in p:
        q = np.hypot((x-px+.5) % 1-.5, (y-py+.5) % 1-.5)
        d[1] = np.where(q < d[0], d[0], np.minimum(d[1], q)); d[0] = np.minimum(d[0], q)
    return (d[1]-d[0])*math.sqrt(count)


def uniform(v):
    """rescale so every brightness is equally common: then `texture > 1-x` covers exactly x"""
    r = np.empty(v.size); r[np.argsort(v, axis=None)] = np.linspace(0, 1, v.size)
    return r.reshape(v.shape)


def textures():
    d = ROOT/'assets/ocean'; d.mkdir(parents=True, exist_ok=True)
    n = 512
    warp = [(fbm(n, 6, s, 3)-.5)*.10 for s in (1, 2)]
    lace = np.minimum(cells(n, 70, 3, warp), 1.3*cells(n, 260, 4, [w*.5 for w in warp]))
    lace = uniform(-lace+.45*(fbm(n, 5, 9)-.5))
    bubbles = uniform(-cells(n, 900, 5, [w*.3 for w in warp])+.5*(fbm(n, 9, 12)-.5))
    cloud = uniform(fbm(n, 4, 20, 5)); k = np.ones(5)/5
    for ax in (0, 1): cloud = np.apply_along_axis(lambda v: np.convolve(np.r_[v[-2:], v, v[:2]], k, 'valid'), ax, cloud)
    cloud = uniform(cloud); noise = uniform(fbm(n, 16, 30, 3))
    Image.fromarray((np.dstack([lace, bubbles, cloud, noise])*255).astype('u1'), 'RGBA').save(d/'foam.png')


# ---- the island -----------------------------------------------------------------------
def height(x, z):
    """metres above sea level; works on arrays"""
    def smin(a, b, k): h = np.clip(.5+.5*(b-a)/k, 0, 1); return b*(1-h)+a*h-k*h*(1-h)
    wob = 7*np.sin(x*.045+1)+6*np.sin(z*.051+x*.02)+3*np.sin(x*.11-z*.09)
    d = np.hypot(x, z+45)-78
    d = smin(d, np.hypot(x+72, z+8)-40, 30); d = smin(d, np.hypot(x-76, z+2)-36, 30)
    d = -smin(-d, np.hypot(x-2, z-52)-44, 26)          # bite out the bay, facing +z
    d = smin(d, np.hypot(x-150, z-95)-13, 8)           # a sand bar islet
    d = d+wob*smooth(-10, 60, np.abs(d)+20)*.6         # metres outside the waterline
    beach = smooth(-25, 25, z+.25*np.abs(x)+18)        # sandy towards the bay, rocky behind
    inland = -d
    dune = np.minimum(inland/13, 1.9)+smooth(22, 75, inland)*(9+4*np.sin(x*.05)*np.cos(z*.06))
    cliff = np.minimum(inland*.75, 7.5)+smooth(8, 60, inland)*8
    up = dune*beach+cliff*(1-beach)
    s = np.maximum(d, 0)
    shelf = s/13*beach+np.minimum(s*.7, 6)*(1-beach)
    down = np.minimum(shelf, 4.2+2.2*(1-beach))+np.maximum(s-46, 0)*.085+smooth(70, 190, s)*9+smooth(150, 300, s)*16
    lumps = (np.sin(x*.07+np.sin(z*.05)*2)*np.cos(z*.063+np.sin(x*.041)*2))
    down = down-lumps*1.1*smooth(18, 60, s)
    return np.where(d < 0, up, -np.minimum(down, 46))


def write_glb(path, prims, image=None):
    """prims: [(pos, nrm, col u1x4, uv, idx)]"""
    doc = {'asset': {'version': '2.0', 'generator': 'ceto build_cove.py'}, 'scene': 0, 'scenes': [{'nodes': [0]}], 'nodes': [{'mesh': 0, 'name': path.stem}],
           'meshes': [{'primitives': []}], 'materials': [{'pbrMetallicRoughness': {'baseColorFactor': [1, 1, 1, 1], 'metallicFactor': 0}}], 'accessors': [], 'bufferViews': [], 'buffers': []}
    blob = bytearray()

    def view(raw):
        while len(blob) % 4: blob.append(0)
        doc['bufferViews'].append({'buffer': 0, 'byteOffset': len(blob), 'byteLength': len(raw)}); blob.extend(raw)
        return len(doc['bufferViews'])-1

    def acc(a, comp, kind, **kw):
        doc['accessors'].append({'bufferView': view(a.tobytes()), 'componentType': comp, 'count': len(a), 'type': kind, **kw})
        return len(doc['accessors'])-1
    for p, n, c, uv, i in prims:
        doc['meshes'][0]['primitives'].append({'material': 0, 'indices': acc(i.astype('<u2'), 5123, 'SCALAR'), 'attributes': {
            'POSITION': acc(p.astype('<f4'), 5126, 'VEC3', min=p.min(0).tolist(), max=p.max(0).tolist()), 'NORMAL': acc(n.astype('<f4'), 5126, 'VEC3'),
            'COLOR_0': acc(c.astype('u1'), 5121, 'VEC4', normalized=True), 'TEXCOORD_0': acc(uv.astype('<f4'), 5126, 'VEC2')}})
    if image:
        doc['images'] = [{'bufferView': view(image), 'mimeType': 'image/png'}]; doc['samplers'] = [{}]
        doc['textures'] = [{'source': 0, 'sampler': 0}]; doc['materials'][0]['pbrMetallicRoughness']['baseColorTexture'] = {'index': 0}
    while len(blob) % 4: blob.append(0)
    doc['buffers'] = [{'byteLength': len(blob)}]
    j = json.dumps(doc).encode(); j += b' '*(-len(j) % 4)
    path.write_bytes(struct.pack('<4sII', b'glTF', 2, 28+len(j)+len(blob))+struct.pack('<II', len(j), 0x4e4f534a)+j+struct.pack('<II', len(blob), 0x4e4942)+bytes(blob))


def island():
    d = ROOT/'assets/world/cove'; d.mkdir(parents=True, exist_ok=True)
    n = CELLS+1; t = np.linspace(-SIZE/2, SIZE/2, n)
    x, z = np.meshgrid(t, t)
    h = height(x, z).astype('<f4')
    (d/'cove.height').write_bytes(b'CETH'+struct.pack('<If', n, SIZE)+h.tobytes())
    gz, gx = np.gradient(h, t, t)
    nrm = np.dstack([-gx, np.ones_like(h), -gz]); nrm /= np.linalg.norm(nrm, axis=2, keepdims=True)
    # paint: sand, grass, rock, and on the sea floor pale sand with patches of weed
    big = fbm(n, 9, 40, 4)
    sand, pale = np.array([216, 193, 146.]), np.array([206, 196, 160.])
    grass, rock, weed = np.array([92, 122, 58.]), np.array([116, 110, 102.]), np.array([62, 88, 62.])
    c = np.where(h[..., None] > 0, sand, pale)*(.93+.14*big[..., None])
    mix = lambda a, b, w: a*(1-w[..., None])+b*w[..., None]
    c = mix(c, grass*(.75+.5*big[..., None]), smooth(1.9, 3.0, h+2*(big-.5)))
    c = mix(c, weed*(.7+.6*big[..., None]), smooth(.56, .68, big)*smooth(-3, -5, h)*.85)
    c = mix(c, rock*(.8+.4*big[..., None]), smooth(.84, .70, nrm[..., 1]))
    col = np.dstack([np.clip(c, 0, 255), np.full(h.shape, 255.)])
    # one grey tile for everything: fine grain and wind ripples, multiplied over the paint
    m = 512; yy, xx = np.mgrid[0:m, 0:m]/m
    rip = .5+.5*np.sin(2*np.pi*(yy*14+1.1*fbm(m, 4, 50, 2)+.5*np.sin(2*np.pi*xx*2)))
    g = .84+.09*rip*tile_noise(m, 4, 51)+.13*(fbm(m, 32, 52, 4)-.5)+.05*(np.random.default_rng(5).random((m, m))-.5)
    import io; b = io.BytesIO(); Image.fromarray((np.clip(g, 0, 1)*255).astype('u1')).convert('RGB').save(b, 'PNG')
    prims, K = [], 64
    for j in range(0, CELLS, K):
        for i in range(0, CELLS, K):
            s = np.s_[j:j+K+1, i:i+K+1]
            if h[s].max() < -44: continue      # nobody can see down there
            a = (np.arange(K)[:, None]*(K+1)+np.arange(K)).ravel()
            idx = np.stack([a, a+K+1, a+1, a+1, a+K+1, a+K+2], 1).ravel()
            P = np.dstack([x[s], h[s], z[s]]).reshape(-1, 3)
            prims.append((P, nrm[s].reshape(-1, 3), col[s].reshape(-1, 4), P[:, [0, 2]]/3.2, idx))
    write_glb(d/'cove.glb', prims, b.getvalue())
    # map, north (+z) up as the others
    sea = np.array([24, 74, 96.]); shallow = np.array([84, 176, 176.])
    mc = np.where(h[..., None] > 0, col[..., :3], shallow+(sea-shallow)*np.clip(-h/22, 0, 1)[..., None])
    Image.fromarray(np.clip(mc*(.55+.45*nrm[..., 1:2]), 0, 255).astype('u1')).resize((1024, 1024), 3).save(d/'map.png')
    (d/'cove.prefab.json').write_text(json.dumps({'name': 'world.cove', 'classname': 'terrain.heightfield', 'mesh': 'cove.glb', 'params': {
        'heightmap': 'cove.height', 'map': 'map.png', 'outside_height': '-46.0', 'ocean': 'true', 'sea': '0.45', 'wind_deg': '150'}}, indent=2)+'\n')
    return len(prims)


# ---- props ------------------------------------------------------------------------------
WOOD, DARK, IRON, ROPE = (.42, .29, .17), (.27, .18, .11), (.10, .10, .11), (.62, .53, .36)
REDP, WHITE, KELP, KELP2 = (.62, .11, .07), (.80, .78, .72), (.16, .30, .12), (.25, .36, .13)


def prop(stem, mesh, classname='prop.static', **params):
    d = ROOT/'assets/prop'/stem; d.mkdir(parents=True, exist_ok=True)
    mesh.save(d/(stem+'.glb'))
    j = {'name': 'prop.'+stem, 'classname': classname, 'mesh': stem+'.glb'}
    if params: j['params'] = {k: str(v) for k, v in params.items()}
    (d/(stem+'.prefab.json')).write_text(json.dumps(j, indent=2)+'\n')


def boards(m, lo, hi, n, axis, a, b):
    for i in range(n):
        l, h = list(lo), list(hi); w = (hi[axis]-lo[axis])/n
        l[axis] = lo[axis]+w*i+.008; h[axis] = lo[axis]+w*(i+1)-.008
        m.box(a if i % 2 else b, tuple(l), tuple(h))


def rowboat():
    """a 4.6 m open boat, bow at +z. Its lid (the surface inside the gunwale) keeps the sea out."""
    m, lid = Mesh(), Mesh(); N = 14
    ring = []
    for i in range(N+1):
        t = i/N*2-1; z = t*2.3
        w = .86*(1-abs(t)**2.6*(.98 if t > 0 else .42)); top = .46+.20*t*t+(.10*t if t > 0 else 0); keel = -.24+.16*abs(t)**3
        ring.append([(-w, top, z), (-w*.92, .12+.1*t*t, z), (-w*.55, keel+.05, z), (0, keel, z), (w*.55, keel+.05, z), (w*.92, .12+.1*t*t, z), (w, top, z)])
    for a, b in zip(ring, ring[1:]):
        for k in range(6):
            col = WHITE if k in (0, 5) else WOOD
            m.quad(col, a[k], b[k], b[k+1], a[k+1])
            s = lambda p: (p[0]*.90, p[1]+(.03 if k not in (0, 5) or p[1] < .3 else 0), p[2]*.985)
            m.quad(DARK, s(a[k+1]), s(b[k+1]), s(b[k]), s(a[k]))
        m.quad(DARK, a[0], (a[0][0]*.9, a[0][1]+.02, a[0][2]), (b[0][0]*.9, b[0][1]+.02, b[0][2]), b[0])
        m.quad(DARK, b[6], (b[6][0]*.9, b[6][1]+.02, b[6][2]), (a[6][0]*.9, a[6][1]+.02, a[6][2]), a[6])
        lid.quad(WHITE, a[0], b[0], b[6], a[6])
    t = ring[0]; [m.tri(WOOD, t[0], t[k], t[k+1]) for k in range(1, 6)]
    for z, w in ((-1.25, .60), (0, .74), (1.1, .60)): m.box(WOOD, (-w, .26, z-.13), (w, .31, z+.13))
    return m, lid


def props():
    m = Mesh(); s = .5
    boards(m, (-s, -s, -s), (s, s, -s+.06), 5, 0, WOOD, DARK); boards(m, (-s, -s, s-.06), (s, s, s), 5, 0, WOOD, DARK)
    boards(m, (-s, -s, -s+.06), (-s+.06, s, s-.06), 5, 1, WOOD, DARK); boards(m, (s-.06, -s, -s+.06), (s, s, s-.06), 5, 1, WOOD, DARK)
    boards(m, (-s+.06, s-.06, -s+.06), (s-.06, s, s-.06), 5, 0, WOOD, DARK); boards(m, (-s+.06, -s, -s+.06), (s-.06, -s+.06, s-.06), 5, 0, WOOD, DARK)
    for y in (-s, s-.1):
        for z0, z1 in ((-s-.03, -s), (s, s+.03)): m.box(DARK, (-s-.03, y, z0), (s+.03, y+.1, z1))
        for x0, x1 in ((-s-.03, -s), (s, s+.03)): m.box(DARK, (x0, y, -s), (x1, y+.1, s))
    prop('crate', m, 'prop.floater', half_l=.5, half_w=.5, sink=-.12)
    m = Mesh(); R = [(-.48, .29), (-.3, .345), (0, .37), (.3, .345), (.48, .29)]
    m.tube(WOOD, (0, 0, 0), R, 16)
    for z in (-.40, -.20, .16, .36): r = .35-.11*(z/.48)**2*1; m.tube(IRON, (0, 0, z), [(0, r+.022), (.05, r+.022)], 16, inner=r-.04)
    prop('barrel', m, 'prop.floater', half_l=.45, half_w=.3, sink=-.06)
    m = Mesh()
    up = lambda col, rs, n=14: [m.quad(col, *(q(a), q(b), p2(b), p2(a))) for (y0, r0), (y1, r1) in zip(rs, rs[1:]) for a, b in [(i/n*2*math.pi, (i+1)/n*2*math.pi) for i in range(n)]
                                for q, p2 in [((lambda t, r=r0, y=y0: (r*math.sin(t), y, r*math.cos(t))), (lambda t, r=r1, y=y1: (r*math.sin(t), y, r*math.cos(t))))]]
    up(REDP, [(-.55, .0), (-.5, .55), (-.05, .85), (.35, .85), (.45, .7)]); up(WHITE, [(.45, .7), (.50, .30), (1.1, .22)]); up(REDP, [(1.1, .22), (1.9, .12), (1.9, 0)])
    up(IRON, [(1.9, .03), (2.25, .03), (2.25, 0)])
    prop('buoy', m, 'prop.floater', half_l=.9, half_w=.9, sink=-.05)
    m, lid = rowboat()
    prop('rowboat', m, 'prop.floater', half_l=2.0, half_w=.75, sink=-.02, lid='rowboat_lid.glb')
    lid.save(ROOT/'assets/prop/rowboat/rowboat_lid.glb')
    m = Mesh()
    for i in range(5):
        for x in (-1.1, 1.1):
            z = i*4.0; n = 10; r = .17+.02*((i*7+int(x)) % 3); top = 1.5+.25*((i*5+int(x*3)) % 3)
            p = lambda y, rr: [(x+rr*math.sin(-2*math.pi*k/n), y, z+rr*math.cos(-2*math.pi*k/n)) for k in range(n)]
            m.prism(DARK, p(-7, r), p(top, r*.94)); m.prism(ROPE, p(top-.5, r*1.12), p(top-.3, r*1.12))
    prop('piles', m)
    for v in range(2):
        m = Mesh(); q = np.random.default_rng(60+v)
        for b in range(13):
            a, r0, H = q.random()*6.28, q.random()*.45, 1.1+q.random()*1.7
            bx, bz, lean, w = r0*math.cos(a), r0*math.sin(a), q.random()*.5, .05+.05*q.random(); f = q.random()*3.14
            last = None
            for k in range(6):
                t = k/5; off = lean*t*t+.09*math.sin(t*7+a); ww = w*(1-t*.8)
                c = (bx+off*math.cos(a), H*t-.05, bz+off*math.sin(a)); cur = ((c[0]-ww*math.cos(f), c[1], c[2]-ww*math.sin(f)), (c[0]+ww*math.cos(f), c[1], c[2]+ww*math.sin(f)))
                if last: m.quad(KELP if b % 3 else KELP2, last[0], last[1], cur[1], cur[0])
                last = cur
        prop('kelp_%d' % (v+1), m)


# ---- the manifest -----------------------------------------------------------------------
def manifest():
    inst = []

    def put(prefab, x, z, yaw=0, scale=1.0, y=None, sink=0, name=None):
        y = float(height(np.float64(x), np.float64(z)))-sink if y is None else y
        inst.append({'id': name or '%s_%d' % (prefab.split('.')[-1], len(inst)), 'prefab': prefab, 'position': [round(x, 2), round(y, 3), round(z, 2)],
                     'rotation': [0, round(math.sin(yaw/2), 5), 0, round(math.cos(yaw/2), 5)], 'scale': round(scale, 2)})
    put('world.cove', 0, 0, y=0, name='terrain')
    put('spawn.player', -4, 2, y=None, name='spawn_player')
    put('item.ak47', 1.5, -2, yaw=1, name='gun_ak47')
    put('prop.piles', 20, 24, name='piles')
    put('prop.rowboat', -16, 38, yaw=.5, y=0); put('prop.rowboat', 30, 66, yaw=2.4, y=0)
    put('vehicle.boat', -3.0, 29.5, yaw=.35, y=0, name='boat_beach')  # swim out from the beach and hop in
    for x, z in ((4, 46), (6.2, 47.5), (-34, 74)): put('prop.crate', x, z, yaw=x, y=0)
    for x, z in ((-3, 40), (-4.4, 41), (26, 52)): put('prop.barrel', x, z, yaw=x*2, y=0)
    for x, z in ((-40, 120), (45, 130), (0, 210), (190, 60)): put('prop.buoy', x, z, y=0)
    q = np.random.default_rng(11); rocks = ['prop.rock_00101', 'prop.rock_00102', 'prop.rock_00104']
    want = dict(sea=46, cliff=26, tree=16, kelp=90); tries = 0
    while any(want.values()) and tries < 60000:
        tries += 1
        x, z = q.uniform(-180, 180, 2); h = float(height(x, z))
        if math.hypot(x, z-20) < 20 and h > -2: continue
        if want['sea'] and -16 < h < -1.0 and q.random() < .5: put(rocks[int(q.integers(3))], x, z, q.random()*6, q.uniform(.7, 3.4), sink=.3); want['sea'] -= 1
        elif want['cliff'] and -3 < h < 3 and z < -40: put(rocks[int(q.integers(3))], x, z, q.random()*6, q.uniform(1.6, 4.6), sink=.6); want['cliff'] -= 1
        elif want['tree'] and h > 5: put(['prop.tree_09_round_green', 'prop.tree_12_oak_green'][int(q.integers(2))], x, z, q.random()*6, q.uniform(.5, .8), sink=.1); want['tree'] -= 1
        elif want['kelp'] and -15 < h < -3.2: put('prop.kelp_%d' % (1+int(q.integers(2))), x, z, q.random()*6, q.uniform(.7, 1.5)); want['kelp'] -= 1
    (ROOT/'assets/world/cove/cove.world.json').write_text(json.dumps({'name': 'world.cove', 'instances': inst}, indent=2)+'\n')
    return len(inst)


if __name__ == '__main__':
    textures(); chunks = island(); props()
    print('cove: %d terrain chunks, %d objects' % (chunks, manifest()))
