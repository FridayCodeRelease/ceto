#!/usr/bin/env python3
"""build_plymouth.py — Plymouth Island: a 32 km² ocean map with a New-Jersey-shaped island.

  python3 tools/build_plymouth.py        (needs numpy + pillow; safe to run again)

The map is 32 km² (5657 m square) of open sea with one long island (~4.8 km, ~6 km²) whose
silhouette is New Jersey rotated 90° counter-clockwise: the northern tip points west, the
Atlantic coast runs along the top (north = -Z), Cape May points east, and the wiggly
Delaware-bay shore faces the bottom (+Z).

Writes:
  assets/world/plymouth/plymouth.{glb,height,prefab.json,map.png}   terrain (cove ocean system)
  assets/world/plymouth/plymouth.world.json                         terrain + spawn + kit-bashed
                                                                    buildings, palms, rocks, props
Then `blender -b --python tools/blender/build_plymouth_blend.py` makes the authoring .blend.
"""
import json, math, struct
from pathlib import Path
import numpy as np
from PIL import Image
import io

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / 'assets/world/plymouth'
SIZE = 5657.0            # metres per side -> 32.0 km²
CELLS = 896              # heightfield cells (6.3 m each)
L_HALF = 2400.0          # island half-length along X (4800 m, northern tip west)
W_HALF = 2100.0          # island half-width scale along Z
rng = np.random.default_rng(2007)
smooth = lambda a, b, x: (lambda t: t*t*(3-2*t))(np.clip((x-a)/(b-a), 0, 1))

# New Jersey rotated 90° CCW, in normalised (u along the island, v across):
#   left = north tip · top (v<0) = Atlantic coast · right = Cape May · bottom = Delaware shore
POLY = [
    (-1.00, 0.00), (-0.96, -0.15), (-0.86, -0.27), (-0.68, -0.36), (-0.45, -0.43),
    (-0.20, -0.46), (0.05, -0.45), (0.28, -0.42), (0.48, -0.40), (0.66, -0.36),
    (0.80, -0.33), (0.90, -0.27), (0.97, -0.17), (1.00, -0.02), (0.95, 0.09),
    (0.86, 0.13), (0.74, 0.17), (0.62, 0.15), (0.53, 0.07), (0.44, 0.14),
    (0.34, 0.20), (0.22, 0.22), (0.10, 0.24), (-0.03, 0.27), (-0.17, 0.32),
    (-0.30, 0.30), (-0.44, 0.34), (-0.58, 0.31), (-0.72, 0.30), (-0.85, 0.23),
    (-0.95, 0.12),
]
PX = np.array([p[0]*L_HALF for p in POLY])
PZ = np.array([p[1]*W_HALF for p in POLY])


# ---- noise ----------------------------------------------------------------------------
def vnoise(X, Z, freq, seed):
    tab = np.random.default_rng(seed).random((64, 64))
    gx, gz = X*freq, Z*freq
    ix, iz = np.floor(gx).astype(int), np.floor(gz).astype(int)
    fx, fz = gx-ix, gz-iz
    fx, fz = fx*fx*(3-2*fx), fz*fz*(3-2*fz)
    a, b = tab[ix % 64, iz % 64], tab[(ix+1) % 64, iz % 64]
    c, d = tab[ix % 64, (iz+1) % 64], tab[(ix+1) % 64, (iz+1) % 64]
    return (a*(1-fx)+b*fx)*(1-fz)+(c*(1-fx)+d*fx)*fz


def fbm2(X, Z, freq, seed, octaves=4):
    s, a, tot = 0.0, 1.0, 0.0
    for o in range(octaves):
        s = s+a*vnoise(X, Z, freq*(2**o), seed+o); tot += a; a *= 0.5
    return s/tot


# ---- island shape ---------------------------------------------------------------------
def poly_sdf(X, Z):
    """signed distance to the island outline: positive inside, metres"""
    n = len(PX)
    inside = np.zeros(X.shape, dtype=bool)
    dist = np.full(X.shape, 1e18)
    for i in range(n):
        ax, az = PX[i], PZ[i]
        bx, bz = PX[(i+1) % n], PZ[(i+1) % n]
        cond = ((az > Z) != (bz > Z)) & (X < (bx-ax)*(Z-az)/(bz-az+1e-12)+ax)
        inside ^= cond
        ex, ez = bx-ax, bz-az
        t = np.clip(((X-ax)*ex+(Z-az)*ez)/(ex*ex+ez*ez+1e-12), 0, 1)
        dx, dz = X-(ax+t*ex), Z-(az+t*ez)
        np.minimum(dist, dx*dx+dz*dz, out=dist)
    s = np.sqrt(dist)
    return np.where(inside, s, -s)


def island_dist(X, Z):
    """outline distance with an organic, noisy coastline"""
    d = poly_sdf(X, Z)
    d = d + (fbm2(X, Z, 1/1500, 21, 3)-0.5)*320 + (fbm2(X, Z, 1/380, 22, 3)-0.5)*70
    return d


def height(X, Z):
    """metres above sea level; works on arrays"""
    dd = island_dist(X, Z)
    # land
    beach = 2.3*smooth(0, 130, dd)
    inland = smooth(80, 520, dd)
    hills = np.clip((fbm2(X, Z, 1/1000, 31, 4)-0.40)*2.4, -0.2, 1.8)
    ridge = np.exp(-((Z+260)**2)/(2*430**2))*(0.35+0.65*fbm2(X, Z, 1/1300, 33, 2))
    up = beach + inland*(7.0 + 12.0*hills + 15.0*ridge*smooth(180, 780, dd))
    # sea floor
    s = np.maximum(-dd, 0)
    shelf = np.minimum(s/18, 3.4)
    lumps = np.sin(X*.021+np.sin(Z*.017)*2)*np.cos(Z*.019+np.sin(X*.013)*2)
    down = shelf + np.maximum(s-90, 0)*.085 + smooth(110, 300, s)*11 + smooth(260, 650, s)*22
    down = down - lumps*1.3*smooth(30, 120, s)
    return np.where(dd < 0, -np.minimum(down, 46), up)


# ---- glb writer (same shape as build_cove.py) -----------------------------------------
def write_glb(path, prims, image=None):
    doc = {'asset': {'version': '2.0', 'generator': 'ceto build_plymouth.py'}, 'scene': 0, 'scenes': [{'nodes': [0]}], 'nodes': [{'mesh': 0, 'name': path.stem}],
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
            'POSITION': acc(p.astype('<f4'), 5126, 'VEC3', min=p.min(0).tolist(), max=p.max(0).tolist()),
            'NORMAL': acc(n.astype('<f4'), 5126, 'VEC3'),
            'COLOR_0': acc(c.astype('u1'), 5121, 'VEC4', normalized=True),
            'TEXCOORD_0': acc(uv.astype('<f4'), 5126, 'VEC2')}})
    if image:
        doc['images'] = [{'bufferView': view(image), 'mimeType': 'image/png'}]; doc['samplers'] = [{}]
        doc['textures'] = [{'source': 0, 'sampler': 0}]; doc['materials'][0]['pbrMetallicRoughness']['baseColorTexture'] = {'index': 0}
    while len(blob) % 4: blob.append(0)
    doc['buffers'] = [{'byteLength': len(blob)}]
    j = json.dumps(doc).encode(); j += b' '*(-len(j) % 4)
    path.write_bytes(struct.pack('<4sII', b'glTF', 2, 28+len(j)+len(blob))+struct.pack('<II', len(j), 0x4e4f534a)+j+struct.pack('<II', len(blob), 0x004e4942)+bytes(blob))


def terrain():
    OUT.mkdir(parents=True, exist_ok=True)
    n = CELLS+1
    t = np.linspace(-SIZE/2, SIZE/2, n)
    x, z = np.meshgrid(t, t)
    h = height(x, z).astype('<f4')
    (OUT/'plymouth.height').write_bytes(b'CETH'+struct.pack('<If', n, SIZE)+h.tobytes())
    gz, gx = np.gradient(h, t, t)
    nrm = np.dstack([-gx, np.ones_like(h), -gz]); nrm /= np.linalg.norm(nrm, axis=2, keepdims=True)
    # paint: sand shore, green interior with forest patches, rock on steep faces, pale sea floor
    big = fbm2(x, z, 1/260, 40, 4)
    forest = smooth(0.52, 0.68, fbm2(x, z, 1/420, 44, 3))
    sand, pale = np.array([214, 197, 152.]), np.array([200, 190, 156.])
    grass, dark, rock, weed = np.array([96, 122, 62.]), np.array([58, 82, 46.]), np.array([118, 112, 104.]), np.array([62, 88, 62.])
    mix = lambda a, b, w: a*(1-w[..., None])+b*w[..., None]
    c = np.where(h[..., None] > 0, sand, pale)*(.93+.14*big[..., None])
    c = mix(c, grass*(.78+.5*big[..., None]), smooth(1.7, 3.2, h+2*(big-.5)))
    c = mix(c, dark*(.72+.5*big[..., None]), forest*smooth(3.5, 8.0, h))
    c = mix(c, weed*(.7+.6*big[..., None]), smooth(.56, .68, big)*smooth(-3, -5, h)*.85)
    c = mix(c, rock*(.82+.36*big[..., None]), smooth(.86, .70, nrm[..., 1]))
    col = np.dstack([np.clip(c, 0, 255), np.full(h.shape, 255.)])
    # shared detail tile (grain + wind ripples) multiplied over the paint
    m = 512; yy, xx = np.mgrid[0:m, 0:m]/m
    rip = .5+.5*np.sin(2*np.pi*(yy*14+1.1*fbm2(xx, yy, 4, 50, 2)+.5*np.sin(2*np.pi*xx*2)))
    grain = .85+.08*rip*vnoise(xx, yy, 4, 51)+.12*(fbm2(xx, yy, 24, 52, 4)-.5)+.04*(np.random.default_rng(5).random((m, m))-.5)
    b = io.BytesIO(); Image.fromarray((np.clip(grain, 0, 1)*255).astype('u1')).convert('RGB').save(b, 'PNG')
    prims, K = [], 64
    for j in range(0, CELLS, K):
        for i in range(0, CELLS, K):
            s = np.s_[j:j+K+1, i:i+K+1]
            if h[s].max() < -44: continue
            a = (np.arange(K)[:, None]*(K+1)+np.arange(K)).ravel()
            idx = np.stack([a, a+K+1, a+1, a+1, a+K+1, a+K+2], 1).ravel()
            P = np.dstack([x[s], h[s], z[s]]).reshape(-1, 3)
            prims.append((P, nrm[s].reshape(-1, 3), col[s].reshape(-1, 4), P[:, [0, 2]]/3.2, idx))
    write_glb(OUT/'plymouth.glb', prims, b.getvalue())
    sea = np.array([24, 74, 96.]); shallow = np.array([84, 176, 176.])
    mc = np.where(h[..., None] > 0, col[..., :3], shallow+(sea-shallow)*np.clip(-h/22, 0, 1)[..., None])
    Image.fromarray(np.clip(mc*(.55+.45*nrm[..., 1:2]), 0, 255).astype('u1')).resize((1024, 1024), 3).save(OUT/'map.png')
    (OUT/'plymouth.prefab.json').write_text(json.dumps({'name': 'world.plymouth', 'classname': 'terrain.heightfield', 'mesh': 'plymouth.glb', 'params': {
        'heightmap': 'plymouth.height', 'map': 'map.png', 'outside_height': '-46.0', 'ocean': 'true', 'sea': '0.35', 'wind_deg': '150'}}, indent=2)+'\n')
    return x, z, h, nrm, len(prims)


# ---- placement ------------------------------------------------------------------------
class Field:
    def __init__(self, x, z, h, nrm):
        self.t = x[0]; self.h = h; self.nx = nrm[..., 1]
        self.n = len(self.t)

    def sample(self, a, fn):
        """bilinear sample of a grid at world (X,Z)"""
        f = (a+SIZE/2)/(SIZE/(self.n-1))
        i = int(np.clip(math.floor(f), 0, self.n-2)); u = f-i
        return fn(i, u)

    def h_at(self, X, Z):
        fz = (Z+SIZE/2)/(SIZE/(self.n-1)); fx = (X+SIZE/2)/(SIZE/(self.n-1))
        iz = int(np.clip(math.floor(fz), 0, self.n-2)); ix = int(np.clip(math.floor(fx), 0, self.n-2))
        uz, ux = fz-iz, fx-ix
        h = self.h
        return float((h[iz, ix]*(1-ux)+h[iz, ix+1]*ux)*(1-uz)+(h[iz+1, ix]*(1-ux)+h[iz+1, ix+1]*ux)*uz)

    def ny_at(self, X, Z):
        fz = (Z+SIZE/2)/(SIZE/(self.n-1)); fx = (X+SIZE/2)/(SIZE/(self.n-1))
        iz = int(np.clip(math.floor(fz), 0, self.n-2)); ix = int(np.clip(math.floor(fx), 0, self.n-2))
        return float(self.nx[iz, ix])


def quat_yaw(yaw):
    return [0.0, math.sin(yaw*0.5), 0.0, math.cos(yaw*0.5)]


class Placer:
    def __init__(self, field):
        self.f = field
        self.instances = []
        self.used = []          # (x, z, radius) footprints kept clear

    def free(self, X, Z, r):
        for ux, uz, ur in self.used:
            if (X-ux)**2 + (Z-uz)**2 < (r+ur)**2:
                return False
        return True

    def add(self, ident, prefab, X, Z, yaw=0.0, scale=1.0, dy=0.0, roll=0.0, pitch=0.0, radius=0.0, check=True):
        if check and radius > 0 and not self.free(X, Z, radius):
            return False
        y = self.f.h_at(X, Z) + dy
        # yaw about Y, then roll/pitch small tilts
        q = qyaw = quat_yaw(yaw)
        if roll or pitch:
            # compose yaw * pitch(X) * roll(Z)
            cr, sr = math.cos(roll*.5), math.sin(roll*.5)
            cp, sp = math.cos(pitch*.5), math.sin(pitch*.5)
            # quaternion multiply: q = qy * qp * qr  (engine is Y-up)
            def qmul(a, b):
                ax, ay, az, aw = a; bx, by, bz, bw = b
                return [aw*bx+ax*bw+ay*bz-az*by, aw*by-ax*bz+ay*bw+az*bx,
                        aw*bz+ax*by-ay*bx+az*bw, aw*bw-ax*bx-ay*by-az*bz]
            q = qmul(qyaw, qmul([sp, 0, 0, cp], [0, 0, sr, cr]))
        self.instances.append({'id': ident, 'prefab': prefab,
                               'position': [round(X, 3), round(y, 3), round(Z, 3)],
                               'rotation': [round(v, 5) for v in q], 'scale': round(scale, 3)})
        if radius > 0:
            self.used.append((X, Z, radius))
        return True


def place_all(x, z, h, nrm, terrain_prims):
    fld = Field(x, z, h, nrm)
    P = Placer(fld)
    r = np.random.default_rng(77)
    P.instances.append({'id': 'terrain', 'prefab': 'world.plymouth', 'position': [0, 0, 0],
                        'rotation': [0, 0, 0, 1], 'scale': 1})

    # ---- spawn: a beach on the Atlantic (upper / -Z) coast, left-of-centre ------------
    spawn = None
    for X in np.arange(-900, -400, 10):
        for Z in np.arange(-1200, 200, 4):
            if fld.h_at(X, Z) > 1.6 and fld.h_at(X, Z+8) > 2.2:
                spawn = (float(X), float(Z)); break
        if spawn: break
    sx, sz = spawn
    P.instances.append({'id': 'spawn_player', 'prefab': 'spawn.player',
                        'position': [round(sx, 3), round(fld.h_at(sx, sz)+0.1, 3), round(sz, 3)],
                        'rotation': quat_yaw(0.0), 'scale': 1})
    print('spawn at', sx, sz, 'h=%.2f' % fld.h_at(sx, sz))

    # ---- helper: scatter over a boolean grid mask ---------------------------------------
    def pick(mask, count, rmin, rmax_scale=(1.0, 1.0), clear=0.0, sink=0.0, pool=None):
        ys, xs = np.nonzero(mask)
        if len(ys) == 0:
            return []
        order = r.integers(0, len(ys), size=min(len(ys), count*40))
        got = []
        for k in order:
            if len(got) >= count:
                break
            X, Z = float(x[0, xs[k]]), float(z[ys[k], 0])
            if not P.free(X, Z, clear):
                continue
            got.append((X, Z))
            P.used.append((X, Z, clear))
        return got

    # ---- palms along the beaches + a few inland ----------------------------------------
    palm_mask = (h > 0.8) & (h < 5.5) & (nrm[..., 1] > 0.985)
    n_p = 0
    for X, Z in pick(palm_mask, 120, 0, clear=11.0):
        stem = 'ti_palm_' + 'abcd'[int(r.integers(0, 4))]
        if P.add('palm_%03d' % n_p, 'prop.' + stem, X, Z, yaw=float(r.random()*6.28),
                 scale=float(r.uniform(0.75, 1.25)), dy=-0.15, radius=4.0, check=False):
            n_p += 1
    print('palms', n_p)

    # ---- rock kit: shore rocks, shallows and inland outcrops ---------------------------
    n_r = 0
    shore_mask = (h > -2.0) & (h < 4.5)
    for X, Z in pick(shore_mask, 90, 0, clear=7.0):
        s = float(r.uniform(0.9, 4.2))
        if P.add('rock_%03d' % n_r, 'prop.rock_kit', X, Z, yaw=float(r.random()*6.28),
                 scale=s, dy=-0.35*s, radius=s*1.6, check=False):
            n_r += 1
    inland_mask = (h > 4.0) & (h < 40.0) & (nrm[..., 1] < 0.992)
    for X, Z in pick(inland_mask, 80, 0, clear=9.0):
        s = float(r.uniform(1.6, 6.5))
        if P.add('rock_%03d' % n_r, 'prop.rock_kit', X, Z, yaw=float(r.random()*6.28),
                 scale=s, dy=-0.35*s, radius=s*1.7, check=False):
            n_r += 1
    print('rocks', n_r)

    # ---- villages -----------------------------------------------------------------------
    houses = ['bldg_house_a', 'bldg_house_b', 'bldg_house_c', 'bldg_house_d', 'bldg_house_e',
              'bldg_house_f', 'bldg_house_g', 'bldg_house_h', 'bldg_house_i', 'bldg_house_j',
              'bldg_house_k', 'bldg_cabin_a', 'bldg_cabin_b']
    small = ['ti_shack_a', 'ti_shack_b', 'ti_crate_a', 'ti_crate_c', 'ti_crate_h', 'ti_barrel_a',
             'ti_barrel_b', 'ti_barrel_c', 'ti_barrel_d', 'ti_table_a', 'ti_table_b', 'ti_chair_a',
             'ti_bag_a', 'ti_bag_b', 'ti_bag_c', 'ti_basket_a', 'ti_bucket_a', 'ti_bucket_b',
             'ti_shelf_a', 'ti_chest_a', 'ti_lantern_a', 'ti_lantern_b', 'ti_fence_a', 'ti_fence_b',
             'ti_fence_c', 'ti_torch_a', 'ti_bench_a', 'ti_sign_a', 'ti_sign_b', 'ti_sign_c',
             'ti_sign_d', 'ti_dovecote_a', 'ti_rum_a', 'ti_mug_a', 'ti_coffin_a']

    def near_shore(X, Z, lo=0.8, hi=8.0):
        return lo < fld.h_at(X, Z) < hi

    # candidate village centres: gentle interior ground, spread out
    centres = [(sx+60, sz+95)]
    tries = 0
    while len(centres) < 7 and tries < 4000:
        tries += 1
        X = float(r.uniform(-2100, 2100)); Z = float(r.uniform(-900, 850))
        hh = fld.h_at(X, Z)
        if not (3.0 < hh < 17.0 and fld.ny_at(X, Z) > 0.985):
            continue
        if island_dist(np.array([X]), np.array([Z]))[0] < 160:
            continue
        if any((X-cx)**2+(Z-cz)**2 < 700**2 for cx, cz in centres):
            continue
        centres.append((X, Z))

    bi = 0; pi = 0
    for vi, (cx, cz) in enumerate(centres):
        big = vi in (0, 2)
        # anchor: tower / belltower / warehouse in the bigger villages
        if big:
            P.add('bldg_%03d' % bi, 'prop.bldg_belltower', cx, cz, yaw=float(r.random()*6.28), dy=-0.3, radius=6.0); bi += 1
        if vi == 1:
            P.add('bldg_%03d' % bi, 'prop.bldg_warehouse', cx+16, cz-8, yaw=float(r.random()*6.28), dy=-0.4, radius=9.0); bi += 1
        n_house = int(r.integers(4, 9)) + (2 if big else 0)
        placed = 0; guard = 0
        while placed < n_house and guard < 120:
            guard += 1
            a = float(r.random()*6.28); rad = float(r.uniform(12, 70))
            X, Z = cx+rad*math.cos(a), cz+rad*math.sin(a)
            if not (2.0 < fld.h_at(X, Z) < 20.0 and fld.ny_at(X, Z) > 0.965):
                continue
            if not P.free(X, Z, 10.0):
                continue
            stem = houses[int(r.integers(0, len(houses)))]
            if P.add('bldg_%03d' % bi, 'prop.'+stem, X, Z, yaw=float(r.random()*6.28), dy=-0.4, radius=8.5):
                bi += 1; placed += 1
                # dress around the house
                for _ in range(int(r.integers(2, 5))):
                    a2 = float(r.random()*6.28); d2 = float(r.uniform(5, 12))
                    px, pz = X+d2*math.cos(a2), Z+d2*math.sin(a2)
                    if abs(fld.h_at(px, pz)-fld.h_at(X, Z)) > 2.5:
                        continue
                    s2 = small[int(r.integers(0, len(small)))]
                    P.add('prop_%03d' % pi, 'prop.'+s2, px, pz, yaw=float(r.random()*6.28),
                          scale=float(r.uniform(0.9, 1.1)), dy=-0.05, radius=1.0)
                    pi += 1
        # a few beach-side extras near coastal villages
        if near_shore(cx, cz, 1, 30):
            for _ in range(3):
                a = float(r.random()*6.28); d = float(r.uniform(70, 110))
                X, Z = cx+d*math.cos(a), cz+d*math.sin(a)
                if 0.8 < fld.h_at(X, Z) < 4.0:
                    P.add('prop_%03d' % pi, 'prop.ti_cannon_a', X, Z, yaw=float(r.random()*6.28), dy=-0.1, radius=2.0); pi += 1
    print('villages', len(centres), 'buildings', bi, 'props', pi)

    # ---- hill landmarks: a tower on the high spine & a couple elsewhere ----------------
    hi_cells = np.argsort(h.ravel())[::-1]
    k = 0; tw = 0
    for idx in hi_cells:
        iy, ix = divmod(int(idx), h.shape[1])
        X, Z = float(x[0, ix]), float(z[iy, 0])
        if tw >= 3:
            break
        if not P.free(X, Z, 12.0):
            continue
        stem = 'bldg_tower_b' if tw == 0 else 'bldg_tower_a'
        P.add('tower_%02d' % tw, 'prop.'+stem, X, Z, yaw=float(r.random()*6.28), dy=-0.4, radius=8.0)
        tw += 1
    print('hill towers', tw)

    # ---- the beached galleon (centre-right Atlantic shore) -----------------------------
    ship = None
    for X in np.arange(500, 1500, 15):
        for Z in np.arange(-1200, 400, 5):
            hh = fld.h_at(X, Z)
            if -1.2 < hh < 0.2 and fld.h_at(X, Z+40) > 0.8:
                ship = (float(X), float(Z)); break
        if ship: break
    if ship:
        X, Z = ship
        P.add('shipwreck', 'prop.ship_hull', X, Z, yaw=math.radians(78), scale=1.0, dy=-3.2,
              roll=math.radians(-13), pitch=math.radians(4), radius=30.0, check=False)
        # salvage camp on the beach next to it
        for j in range(14):
            a = float(r.random()*6.28); d = float(r.uniform(18, 46))
            px, pz = X+18+d*math.cos(a), Z+52+d*math.sin(a)
            if not (-0.5 < fld.h_at(px, pz) < 5.0):
                continue
            P.add('wreck_%02d' % j, 'prop.'+small[int(r.integers(0, len(small)))], px, pz,
                  yaw=float(r.random()*6.28), dy=-0.05, radius=1.0)
        P.add('wreck_boat', 'prop.ti_boat_a', X+34, Z+58, yaw=0.7, dy=-0.05, radius=2.5)
        print('shipwreck at', X, Z)

    # ---- spawn camp & beach dressing near the player spawn -----------------------------
    camp = [('prop.ti_shack_a', 9, 6), ('prop.ti_crate_c', -5, 4), ('prop.ti_crate_h', -7, 6),
            ('prop.ti_barrel_a', 5, 9), ('prop.ti_barrel_c', 3, 7), ('prop.ti_lantern_a', 1, 5),
            ('prop.ti_fence_a', -2, 12), ('prop.ti_sign_b', 3, 3), ('prop.ti_torch_b', -4, 2),
            ('prop.ti_table_a', 7, 5), ('prop.ti_chest_a', 11, 7), ('prop.ti_dovecote_a', -11, 10)]
    for j, (prefab, dx, dz) in enumerate(camp):
        P.add('camp_%02d' % j, prefab, sx+dx, sz+dz, yaw=float(r.random()*6.28), dy=-0.05, radius=1.5, check=False)
    # a couple of extra palms framing the spawn beach
    for j in range(8):
        a = float(r.random()*6.28); d = float(r.uniform(12, 42))
        px, pz = sx+d*math.cos(a), sz+d*math.sin(a)
        P.add('spawn_palm_%d' % j, 'prop.ti_palm_' + 'abcd'[int(r.integers(0, 4))], px, pz,
              yaw=float(r.random()*6.28), scale=float(r.uniform(0.9, 1.2)), dy=-0.15, radius=2.0, check=False)
    # moored boats + hammocks + cannons around the coast
    nb = 0
    for X, Z in pick((h > 0.3) & (h < 1.8) & (nrm[..., 1] > 0.99), 5, 0, clear=14.0):
        P.add('boat_%02d' % nb, 'prop.ti_boat_a', X, Z, yaw=float(r.random()*6.28),
              scale=1.3, dy=-0.05, radius=3.0, check=False); nb += 1
    nh = 0
    for X, Z in pick(palm_mask & (h < 4.0), 5, 0, clear=12.0):
        P.add('hammock_%02d' % nh, 'prop.ti_hammock_a', X, Z, yaw=float(r.random()*6.28), dy=0.3, radius=2.5, check=False); nh += 1
    nc = 0
    for X, Z in pick((h > 1.0) & (h < 6.0), 8, 0, clear=16.0):
        P.add('cannon_%02d' % nc, 'prop.ti_cannon_a', X, Z, yaw=float(r.random()*6.28), dy=-0.1, radius=1.6, check=False); nc += 1

    print('instances', len(P.instances))
    return P.instances


def main():
    x, z, h, nrm, prims = terrain()
    print('terrain: %d chunks, island land area %.2f km²' % (prims, float((h > 0).sum())*(SIZE/CELLS)**2/1e6))
    instances = place_all(x, z, h, nrm, prims)
    doc = {'name': 'world.plymouth', 'instances': instances}
    (OUT/'plymouth.world.json').write_text(json.dumps(doc, indent=1)+'\n')
    print('wrote', OUT/'plymouth.world.json')


if __name__ == '__main__':
    main()
