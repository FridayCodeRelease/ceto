#!/usr/bin/env python3
"""build_items.py — everything you can carry, as data.

  python3 tools/build_items.py      (stdlib only; safe to run again)

1. Models + sidecars for attachments, magazines, ammo and gear. All of it is original,
   low-poly and generated here; replace any .glb with real art and keep the sidecar.
2. Balance + fit data merged into every weapon sidecar: the WEAPONS and CLASSES tables below
   are the one place to balance guns. Nothing in the game code names a gun.

Weapon space: +Z out of the muzzle, +Y up, origin near the trigger. Metres.
"""
import json, math, struct
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ITEMS = ROOT / 'assets/item'

# ---- balance ------------------------------------------------------------------------
# up/side: view kick per shot in degrees. grow: shots until the kick is at full strength (the
# first ones are softer). settle: share of each kick that springs back by itself.
# hip/aim: shot spread in degrees from the hip / at the shoulder (sights: 1/8 of aim).
CLASSES = {
    'ar':     dict(up=1.45, side=.30, grow=6, settle=.17, hip=3.0, aim=1.4, sway=.30, ads=20, slots='muzzle,mag,sight,grip,stock'),
    'dmr':    dict(up=2.60, side=.45, grow=3, settle=.30, hip=4.5, aim=1.8, sway=.38, ads=16, slots='muzzle,mag,sight,stock'),
    'sr':     dict(up=4.60, side=.40, grow=1, settle=.55, hip=6.5, aim=2.4, sway=.45, ads=14, slots='muzzle,mag,sight,stock'),
    'smg':    dict(up=.95,  side=.34, grow=7, settle=.15, hip=2.3, aim=1.1, sway=.24, ads=26, slots='muzzle,mag,sight,grip'),
    'lmg':    dict(up=1.35, side=.48, grow=9, settle=.12, hip=4.0, aim=1.9, sway=.42, ads=12, slots='sight'),
    'shotgun':dict(up=5.20, side=.60, grow=1, settle=.60, hip=3.2, aim=2.6, sway=.32, ads=18, slots='muzzle'),
}
# rail = (y, z) where a sight mounts; mag / grip = attach points; iron = sight line height;
# irons='add' fits our own flip-up pair to guns whose model has none (or only a front post).
WEAPONS = {
    'ak47':  dict(cls='ar', cal='762', dmg=47, vel=715, mag=30, big=40, rail=(.122,.09), magp=(.055,.145), iron=.128, up=2.0, side=.38, slots='muzzle,mag,sight'),
    'm16':   dict(cls='ar', cal='556', dmg=43, vel=900, mag=30, big=40, rail=(.121,.08), magp=(.030,.147), grip=(.065,.36), iron=.158, irons='rear', up=1.30, slots='muzzle,mag,sight,stock'),
    'hk416': dict(cls='ar', cal='556', dmg=40, vel=880, mag=30, big=40, rail=(.134,.08), magp=(.020,.157), grip=(.066,.34), iron=.170, irons='add', up=1.35),
    'scar_l':dict(cls='ar', cal='556', dmg=40, vel=870, mag=30, big=40, rail=(.135,.09), magp=(.024,.152), grip=(.063,.30), iron=.174, up=1.25, slots='muzzle,mag,sight,grip'),
    'groza': dict(cls='ar', cal='762', dmg=47, vel=715, mag=30, big=40, rail=(.158,.15), magp=(.050,-.055), iron=.166, irons='add', ironz=(.085,.215), up=1.55, slots='muzzle,mag,sight'),
    'm249':  dict(cls='lmg', cal='556', dmg=40, vel=915, mag=100, big=100, rail=(.151,.11), iron=.172),
    'awm':   dict(cls='sr', cal='300', dmg=105, vel=945, mag=5, big=7, rail=(.114,.18), magp=(.045,.155), iron=.150, irons='add', up=5.2),
    'kar98k':dict(cls='sr', cal='762', dmg=79, vel=760, mag=5, big=5, rail=(.082,.15), iron=.097, slots='muzzle,sight,stock'),
    'm24':   dict(cls='sr', cal='762', dmg=75, vel=790, mag=5, big=7, rail=(.074,.19), magp=(.022,.200), iron=.108, irons='add', up=4.4),
    'mk14':  dict(cls='dmr', cal='762', dmg=61, vel=853, mag=10, big=20, rail=(.106,.29), magp=(.035,.170), iron=.110, up=3.0),
    'mini14':dict(cls='dmr', cal='556', dmg=46, vel=990, mag=20, big=30, rail=(.096,.28), magp=(.032,.165), iron=.106, up=1.9, slots='muzzle,mag,sight'),
    'sks':   dict(cls='dmr', cal='762', dmg=53, vel=800, mag=10, big=20, rail=(.136,.08), magp=(.042,.150), grip=(.048,.35), iron=.146, up=2.7, slots='muzzle,mag,sight,grip,stock'),
    'vector':dict(cls='smg', cal='45', dmg=31, vel=300, mag=19, big=33, rail=(.083,.08), magp=(-.060,.187), grip=(.020,.29), iron=.119, irons='add', up=.80, slots='muzzle,mag,sight,grip,stock'),
    'ump':   dict(cls='smg', cal='45', dmg=41, vel=360, mag=25, big=35, rail=(.130,.09), magp=(.046,.170), grip=(.046,.27), iron=.146, up=.85),
    'uzi':   dict(cls='smg', cal='9', dmg=26, vel=350, mag=25, big=35, rail=(.104,.05), magp=(-.040,.035), iron=.109, up=.80, slots='muzzle,mag,stock'),
    'thompson':dict(cls='smg', cal='45', dmg=40, vel=280, mag=30, big=50, rail=(.100,.06), magp=(.072,.150), grip=(.072,.26), iron=.118, up=1.0),
    'm1897': dict(cls='shotgun', cal='12g', dmg=26, pellets=9, vel=360, mag=5, big=5, rail=(.075,.15), iron=.076),
    'saiga12':dict(cls='shotgun', cal='12g', dmg=24, pellets=9, vel=360, mag=5, big=8, rail=(.123,.09), magp=(.026,.148), iron=.126, up=4.0, slots='muzzle,mag,sight'),
    'beretta686':dict(cls='shotgun', cal='12g', dmg=26, pellets=9, vel=370, mag=2, big=2, rail=(.075,.15), iron=.076, up=5.6),
}
CAL_NAME = {'762': '7.62mm', '556': '5.56mm', '9': '9mm', '45': '.45 ACP', '300': '.300 Magnum', '12g': '12 Gauge'}
LABEL = {'ar': 'AR', 'dmr': 'DMR', 'sr': 'SR', 'smg': 'SMG', 'lmg': 'LMG', 'shotgun': 'Shotgun'}

# ---- tiny mesh kit --------------------------------------------------------------------
BLACK, STEEL, GLASS = (.045, .047, .052), (.16, .165, .17), (.01, .02, .035)
TAN, OLIVE, BRASS, RED = (.36, .30, .20), (.20, .22, .14), (.62, .46, .18), (.45, .07, .05)


class Mesh:
    def __init__(s): s.parts = {}

    def tri(s, col, a, b, c):
        u, v = [b[i]-a[i] for i in range(3)], [c[i]-a[i] for i in range(3)]
        n = [u[1]*v[2]-u[2]*v[1], u[2]*v[0]-u[0]*v[2], u[0]*v[1]-u[1]*v[0]]
        l = math.sqrt(sum(x*x for x in n)) or 1
        P = s.parts.setdefault(col, ([], []))
        P[0].extend([a, b, c]); P[1].extend([[x/l for x in n]]*3)

    def quad(s, col, a, b, c, d): s.tri(col, a, b, c); s.tri(col, a, c, d)

    def prism(s, col, lo, hi):
        """lo, hi: matching loops of points, outward when counter-clockwise from hi's side"""
        n = len(lo)
        for i in range(n):
            k = (i+1) % n
            s.quad(col, lo[i], lo[k], hi[k], hi[i])
        for i in range(1, n-1):
            s.tri(col, hi[0], hi[i], hi[i+1]); s.tri(col, lo[0], lo[i+1], lo[i])

    def box(s, col, lo, hi, taper=0, lean=0):
        (x0, y0, z0), (x1, y1, z1) = lo, hi
        t = taper
        s.prism(col, [(x0+t, y0, z1-t+lean), (x1-t, y0, z1-t+lean), (x1-t, y0, z0+t+lean), (x0+t, y0, z0+t+lean)],
                [(x0, y1, z1), (x1, y1, z1), (x1, y1, z0), (x0, y1, z0)])

    def tube(s, col, c, rs, n=20, inner=None, squash=1):
        """lathe along Z: rs = [(z, r)...] increasing z. inner radius makes it hollow"""
        ring = lambda z, r: [(c[0]+r*math.cos(2*math.pi*i/n), c[1]+r*squash*math.sin(2*math.pi*i/n), c[2]+z) for i in range(n)]
        R = [ring(z, r) for z, r in rs]
        for a, b in zip(R, R[1:]):
            for i in range(n):
                k = (i+1) % n
                s.quad(col, a[i], a[k], b[k], b[i])
        for end, loop, z in ((0, R[0], rs[0][0]), (1, R[-1], rs[-1][0])):
            if inner:
                q = ring(z, inner)
                for i in range(n):
                    k = (i+1) % n
                    s.quad(col, loop[i], loop[k], q[k], q[i]) if end else s.quad(col, loop[k], loop[i], q[i], q[k])
            else:
                for i in range(1, n-1):
                    s.tri(col, loop[0], loop[i], loop[i+1]) if end else s.tri(col, loop[0], loop[i+1], loop[i])
        if inner:
            a, b = ring(rs[0][0], inner), ring(rs[-1][0], inner)
            for i in range(n):
                k = (i+1) % n
                s.quad(col, a[k], a[i], b[i], b[k])

    def disc(s, col, c, r, n=20):
        p = [(c[0]+r*math.cos(2*math.pi*i/n), c[1]+r*math.sin(2*math.pi*i/n), c[2]) for i in range(n)]
        for i in range(1, n-1): s.tri(col, p[0], p[i+1], p[i])

    def save(s, path):
        doc = {'asset': {'version': '2.0', 'generator': 'ceto build_items.py'}, 'scene': 0, 'scenes': [{'nodes': [0]}],
               'nodes': [{'mesh': 0, 'name': path.stem}], 'meshes': [{'name': path.stem, 'primitives': []}],
               'materials': [], 'accessors': [], 'bufferViews': [], 'buffers': []}
        blob = bytearray()

        def acc(rows, fmt, comp, kind, mm=False):
            while len(blob) % 4: blob.append(0)
            o = len(blob)
            for r in rows: blob.extend(struct.pack('<'+fmt, *r))
            doc['bufferViews'].append({'buffer': 0, 'byteOffset': o, 'byteLength': len(blob)-o})
            a = {'bufferView': len(doc['bufferViews'])-1, 'componentType': comp, 'count': len(rows), 'type': kind}
            if mm: a.update(min=[min(r[i] for r in rows) for i in range(3)], max=[max(r[i] for r in rows) for i in range(3)])
            doc['accessors'].append(a)
            return len(doc['accessors'])-1
        for col, (p, nrm) in s.parts.items():
            doc['materials'].append({'name': 'm%d' % len(doc['materials']), 'pbrMetallicRoughness': {'baseColorFactor': [*col, 1], 'metallicFactor': 0, 'roughnessFactor': .7}})
            doc['meshes'][0]['primitives'].append({'attributes': {'POSITION': acc(p, '3f', 5126, 'VEC3', True), 'NORMAL': acc(nrm, '3f', 5126, 'VEC3')},
                'indices': acc([(i,) for i in range(len(p))], 'H', 5123, 'SCALAR'), 'material': len(doc['materials'])-1})
        while len(blob) % 4: blob.append(0)
        doc['buffers'] = [{'byteLength': len(blob)}]
        j = json.dumps(doc, separators=(',', ':')).encode(); j += b' ' * (-len(j) % 4)
        path.write_bytes(struct.pack('<4sII', b'glTF', 2, 28+len(j)+len(blob)) + struct.pack('<II', len(j), 0x4e4f534a) + j
                         + struct.pack('<II', len(blob), 0x004e4942) + bytes(blob))


def item(stem, name, mesh, sockets=(), **params):
    d = ITEMS / stem
    d.mkdir(parents=True, exist_ok=True)
    mesh.save(d / (stem + '.glb'))
    p = {'item_name': name, 'replicated': 'false' if params.get('kind') == 'part' else 'true', 'interact_verb': 'PICK UP', 'interact_range': '2.5', 'prompt_height': '0.35'}
    p.update({k: str(v) for k, v in params.items()})
    (d / (stem + '.prefab.json')).write_text(json.dumps({'name': 'item.' + stem, 'classname': 'item.pickup', 'mesh': stem + '.glb',
        'params': p, 'sockets': [{'name': n, 'position': list(q), 'rotation': [0, 0, 0, 1], 'scale': 1} for n, q in sockets]}, indent=2) + '\n')


# ---- sights: origin on the rail, sight axis at height h ----------------------------------
def dot_sight(holo):
    m = Mesh(); h = .036
    m.box(BLACK, (-.016, 0, -.030), (.016, .012, .030))
    m.box(STEEL, (-.019, .002, -.012), (-.016, .010, .004)); m.box(STEEL, (.016, .002, -.012), (.019, .010, .004))
    if holo:
        for x in (-1, 1): m.box(BLACK, tuple(sorted((x*.0200, x*.0235))[:1]) + (.010, -.004), tuple(sorted((x*.0200, x*.0235))[1:]) + (h+.018, .022))
        m.box(BLACK, (-.0235, h+.0165, -.004), (.0235, h+.0200, .022)); m.box(BLACK, (-.0235, .010, -.030), (.0235, h-.0165, .022))
    else:
        m.tube(BLACK, (0, h, 0), [(-.002, .0195), (.014, .0195)], 28, inner=.0178)
        m.box(BLACK, (-.011, .010, -.028), (.011, h-.0175, .016), taper=-.002)
    return m, h


def scope(length, tube, bell, eye_r, h, turret=True):
    m = Mesh(); a = -length*.45; b = a+length
    m.tube(BLACK, (0, h, 0), [(a, eye_r+.003), (a+.030, eye_r+.003), (a+.042, tube), (b-.055, tube), (b-.030, bell), (b, bell)], 28, inner=eye_r)
    m.disc(GLASS, (0, h, a+.004), eye_r*1.01, 28)
    for z in (a+.055, b-.068): m.box(STEEL, (-.013, 0, z-.008), (.013, h-tube*.6, z+.008)); m.tube(STEEL, (0, h, z), [(-.007, tube+.003), (.007, tube+.003)], 20)
    if turret:
        m.box(BLACK, (-.008, h+tube*.7, -.008), (.008, h+tube+.012, .008)); m.box(BLACK, (-tube-.012, h-.008, -.008), (-tube*.7, h+.008, .008))
    return m, h, a+.004


ALL_GUNS = 'ar,dmr,sr,smg,lmg,shotgun'
def sight(stem, name, zoom, reticle, made, r, eye, fits, **kw):
    m, h = made[0], made[1]; lens = made[2] if len(made) > 2 else 0
    item(stem, name, m, [('socket.eye', (0, h, lens-eye))], kind='attachment', attach='sight', fits=fits, category='SIGHT', size=10,
         zoom=zoom, reticle=reticle, lens_r=r, lens_z=lens, **kw)


sight('sight_dot', 'Red Dot Sight', 1, 'dot', dot_sight(False), .0178, .27, ALL_GUNS)
sight('sight_holo', 'Holographic Sight', 1, 'holo', dot_sight(True), .0200, .27, ALL_GUNS)
sight('sight_2x', '2x Aimpoint Scope', 2, 'dot', scope(.085, .017, .019, .0165, .038, False), .0165, .100, ALL_GUNS)
sight('sight_3x', '3x Scope', 3, 'chevron', scope(.105, .016, .020, .0170, .040), .0170, .085, ALL_GUNS)
sight('sight_4x', '4x ACOG Scope', 4, 'chevron', scope(.130, .016, .022, .0180, .042), .0180, .078, 'ar,dmr,sr,smg,lmg')
sight('sight_6x', '6x Scope', 6, 'mildot', scope(.170, .0145, .024, .0190, .044), .0190, .074, 'ar,dmr,sr,lmg')
sight('sight_8x', '8x CQBSS Scope', 8, 'mildot', scope(.200, .016, .026, .0200, .046), .0200, .070, 'dmr,sr')
sight('sight_15x', '15x PM II Scope', 15, 'mildot', scope(.240, .016, .029, .0210, .048), .0210, .068, 'dmr,sr')

# ---- muzzles: origin at the muzzle -------------------------------------------------------
for stem, name, fits in (('ar', 'AR, DMR', 'ar,dmr'), ('smg', 'SMG', 'smg'), ('sr', 'SR', 'sr')):
    k = {'ar': 1, 'smg': .85, 'sr': 1.15}[stem]
    m = Mesh(); m.tube(BLACK, (0, 0, -.012), [(0, .0125*k), (.060*k, .0125*k)], 16, inner=.005)
    for z in (.022, .036): m.box(STEEL, (-.0140*k, .003, z*k), (.0140*k, .0128*k, (z+.007)*k))
    item('muzzle_comp_'+stem, 'Compensator (%s)' % name, m, kind='attachment', attach='muzzle', fits=fits, category='MUZZLE', size=10, mul_up=.85, mul_side=.85, mul_hip=.90)
    m = Mesh(); m.tube(BLACK, (0, 0, -.012), [(0, .011*k), (.024*k, .0095*k), (.050*k, .0135*k)], 16, inner=.005)
    item('muzzle_flash_'+stem, 'Flash Hider (%s)' % name, m, kind='attachment', attach='muzzle', fits=fits, category='MUZZLE', size=10, mul_up=.90, mul_side=.90, tag='noflash')
    m = Mesh(); L = {'ar': .165, 'smg': .125, 'sr': .200}[stem]
    m.tube(BLACK, (0, 0, -.014), [(0, .0150*k), (.006, .0185*k), (L-.006, .0185*k), (L, .0160*k)], 20, inner=.005)
    item('muzzle_supp_'+stem, 'Suppressor (%s)' % name, m, [('socket.muzzle', (0, 0, L-.012))], kind='attachment', attach='muzzle', fits=fits, category='MUZZLE', size=20, tag='suppressed')
m = Mesh(); m.tube(BLACK, (0, 0, -.015), [(0, .0145), (.050, .0135)], 16, inner=.009)
item('muzzle_choke', 'Choke (Shotgun)', m, kind='attachment', attach='muzzle', fits='shotgun', category='MUZZLE', size=10, mul_pellet=.72)

# ---- grips: origin under the handguard ------------------------------------------------------
def grip(kind):
    m = Mesh(); m.box(BLACK, (-.014, -.010, -.028), (.014, .002, .028))
    if kind == 'vertical': m.box(BLACK, (-.0135, -.092, -.015), (.0135, -.008, .015), taper=.001)
    if kind == 'angled': m.prism(BLACK, [(-.012, -.040, -.030), (.012, -.040, -.030), (.012, -.012, .060), (-.012, -.012, .060)][::-1], [(-.012, -.008, -.034), (.012, -.008, -.034), (.012, -.006, .062), (-.012, -.006, .062)][::-1])
    if kind == 'half': m.box(BLACK, (-.015, -.050, -.018), (.015, -.008, .018), taper=.002)
    if kind == 'light': m.box(STEEL, (-.0105, -.080, -.010), (.0105, -.008, .010))
    if kind == 'thumb': m.box(BLACK, (-.018, -.030, -.014), (.018, -.008, .014), taper=.003)
    return m
for k, name, mods in (('vertical', 'Vertical Foregrip', dict(mul_up=.85)), ('angled', 'Angled Foregrip', dict(mul_side=.75, mul_ads=1.10)),
                      ('half', 'Half Grip', dict(mul_up=.92, mul_side=.92, mul_sway=1.1)), ('light', 'Lightweight Grip', dict(mul_first=.70, mul_sway=.85)),
                      ('thumb', 'Thumb Grip', dict(mul_up=.92, mul_ads=1.20, mul_sway=.80))):
    item('grip_'+k, name, grip(k), kind='attachment', attach='grip', fits='ar,dmr,smg', category='FOREGRIP', size=10, **mods)

# ---- stocks --------------------------------------------------------------------------------
m = Mesh(); m.box(BLACK, (-.019, -.062, -.050), (.019, .004, .070)); m.box(STEEL, (-.017, -.070, -.058), (.017, .006, -.050))
item('stock_tactical', 'Tactical Stock', m, kind='attachment', attach='stock', fits='ar,smg', category='STOCK', size=15, mul_up=.92, mul_sway=.80)
m = Mesh(); m.box(OLIVE, (-.022, -.006, -.060), (.022, .016, .060), taper=-.002)
item('stock_cheekpad', 'Cheek Pad', m, kind='attachment', attach='stock', fits='dmr,sr', category='STOCK', size=15, mul_up=.85, mul_sway=.75)
m = Mesh(); m.box(OLIVE, (-.023, -.052, -.055), (.023, .003, .055))
for i in range(5): m.tube(BRASS, (.027, -.024, -.044+i*.022), [(-.006, .006), (.006, .006)], 10)
item('stock_loops', 'Bullet Loops', m, kind='attachment', attach='stock', fits='sr,shotgun', category='STOCK', size=10, mul_reload=.70)

def stock_top(path, doc, z):
    """Height of the gun's upper surface at distance z, so add-on stock parts sit on it."""
    raw = path.read_bytes(); n = struct.unpack('<I', raw[12:16])[0]; blob = raw[28+n:]; top = -1
    def read(i, fmt, k):
        a = doc['accessors'][i]; v = doc['bufferViews'][a['bufferView']]; size = struct.calcsize(fmt)
        o = v.get('byteOffset', 0)+a.get('byteOffset', 0); step = v.get('byteStride', size*k)
        return [struct.unpack_from('<%d%s' % (k, fmt), blob, o+step*q) for q in range(a['count'])]
    for m in doc['meshes']:
        for q in m['primitives']:
            P = read(q['attributes']['POSITION'], 'f', 3); I = [x[0] for x in read(q['indices'], {5121: 'B', 5123: 'H', 5125: 'I'}[doc['accessors'][q['indices']]['componentType']], 1)]
            for t in range(0, len(I), 3):
                for a, b in ((0, 1), (1, 2), (2, 0)):
                    u, v = P[I[t+a]], P[I[t+b]]
                    if (u[2]-z)*(v[2]-z) < 0: top = max(top, u[1]+(v[1]-u[1])*(z-u[2])/(v[2]-u[2]))
    return top

# ---- magazines: origin at the magazine well, hanging down ----------------------------------------
def mag(cal, long, quick):
    w, d, n = {'762': (.0125, .030, 1), '556': (.0115, .030, 1), '9': (.0115, .019, 1), '45': (.0130, .022, 1), '300': (.0150, .042, .5), '12g': (.0160, .030, .7)}[cal]
    L = .165 * n * (1.32 if long else 1); m = Mesh(); seg = 6
    curve = {'762': .055, '556': .022, '300': 0, '12g': .010}.get(cal, 0) * (1.5 if long else 1)
    ring = lambda t: [(x, .030 - L*t, z + curve*t*t) for x, z in ((-w, d), (w, d), (w, -d), (-w, -d))]
    for i in range(seg): m.prism(BLACK if cal != '762' else (.11, .075, .05), ring((i+1)/seg), ring(i/seg))
    e = ring(1)
    if quick: m.box(STEEL, (-w-.003, .030-L-.012, e[2][2]-.002), (w+.003, .030-L+.010, e[0][2]+.002))
    return m
for cal in ('762', '556', '9', '45', '300', '12g'):
    item('mag_std_'+cal, CAL_NAME[cal]+' Magazine', mag(cal, 0, 0), kind='part')
for grp, name, fits, cal in (('ar', 'AR, DMR', 'ar,dmr,shotgun', '556'), ('smg', 'SMG', 'smg', '9'), ('sr', 'SR', 'sr', '300')):
    for k, label, mods in (('ext', 'Extended Mag', dict(big=1)), ('qd', 'QuickDraw Mag', dict(mul_reload=.70)), ('extqd', 'Ext. QuickDraw Mag', dict(big=1, mul_reload=.70))):
        item('mag_%s_%s' % (k, grp), '%s (%s)' % (label, name), mag(cal, 'ext' in k, 'qd' in k), kind='attachment', attach='mag', fits=fits, category='MAGAZINE', size=12, **mods)
# the fitted magazine keeps the gun's own calibre shape
for cal in ('762', '9', '45', '300', '12g', '556'):
    item('mag_big_'+cal, CAL_NAME[cal]+' Extended Magazine', mag(cal, 1, 0), kind='part')

# ---- backup irons (part of some guns) ---------------------------------------------------------------
m = Mesh(); m.box(BLACK, (-.012, 0, -.008), (.012, .010, .008))
# a slim stalk carrying an open aperture (hole centre .036 up, on the aim line): hides as little as possible
for x in (-1, 1): m.box(BLACK, (min(x*.0078, x*.0058), .0282, -.0015), (max(x*.0078, x*.0058), .0438, .0015))
m.box(BLACK, (-.0078, .0418, -.0015), (.0078, .0438, .0015)); m.box(BLACK, (-.0078, .0282, -.0015), (.0078, .0302, .0015))
m.box(BLACK, (-.0035, .008, -.0015), (.0035, .0284, .0015)); item('iron_rear', 'Rear Sight', m, kind='part')
m = Mesh(); m.box(BLACK, (-.012, 0, -.008), (.012, .010, .008)); m.box(BLACK, (-.0012, .008, -.0015), (.0012, .036, .0015))
for x in (-1, 1): m.box(BLACK, (min(x*.0115, x*.0095), .008, -.0015), (max(x*.0115, x*.0095), .040, .0015))
item('iron_front', 'Front Sight', m, kind='part')

# ---- ammo ------------------------------------------------------------------------------------------
for cal, col, size, n in (('556', OLIVE, .5, 30), ('762', TAN, .7, 30), ('9', BLACK, .375, 30), ('45', RED, .4, 30), ('300', STEEL, 1, 5), ('12g', RED, 1.25, 5)):
    m = Mesh(); m.box(col, (-.055, 0, -.035), (.055, .065, .035)); m.box(BRASS, (-.045, .065, -.024), (.045, .072, .024))
    item('ammo_'+cal, CAL_NAME[cal], m, kind='ammo', category='AMMO', caliber=cal, size=size, count=n, max_stack=999)

# ---- gear ---------------------------------------------------------------------------------------------
for lv, col in ((1, TAN), (2, OLIVE), (3, BLACK)):
    m = Mesh(); m.tube(col, (0, .01, 0), [(-.125, .03), (-.11, .075), (-.06, .115), (.02, .125), (.09, .105), (.125, .04)], 20, squash=.85); m.box(STEEL, (-.10, -.06, -.06), (.10, -.045, .09))
    item('helmet_%d' % lv, 'Helmet (Lv. %d)' % lv, m, kind='helmet', category='HELMET', level=lv, size=40, armor={1: .30, 2: .40, 3: .55}[lv], durability={1: 80, 2: 150, 3: 230}[lv])
    m = Mesh(); m.box(col, (-.19, -.24, -.045), (.19, .20, .045), taper=.01); m.box(col, (-.15, .20, -.035), (-.07, .27, .035)); m.box(col, (.07, .20, -.035), (.15, .27, .035))
    for i in range(3): m.box(BLACK, (-.15+i*.105, -.20, .045), (-.06+i*.105, -.04, .075))
    item('vest_%d' % lv, 'Police Vest (Lv. 1)' if lv == 1 else 'Vest (Lv. %d)' % lv, m, kind='vest', category='ARMOR', level=lv, size=80, armor={1: .30, 2: .40, 3: .55}[lv], durability={1: 200, 2: 220, 3: 250}[lv], capacity=50)
    s = {1: .8, 2: .92, 3: 1.05}[lv]; m = Mesh()
    m.box(col, (-.15*s, -.24*s, -.10*s), (.15*s, .20*s, .08*s), taper=.006); m.box(col, (-.11*s, -.20*s, -.16*s), (.11*s, .02*s, -.10*s)); m.tube(OLIVE, (0, .235*s, -.02), [(-.045, .001), (-.045, .045*s), (.045, .045*s), (.045, .001)], 12)
    item('backpack_%d' % lv, 'Backpack (Lv. %d)' % lv, m, kind='backpack', category='BACKPACK', level=lv, size=0, capacity={1: 150, 2: 200, 3: 250}[lv])

# ---- weapons: merge balance + fit into the existing sidecars ------------------------------------------------
for stem, w in WEAPONS.items():
    f = ITEMS / stem / (stem + '.prefab.json')
    if not f.exists(): print('skip', stem); continue
    d = json.loads(f.read_text()); c = {**CLASSES[w['cls']], **w}; p = d['params']
    glb = f.with_suffix('').with_suffix('.glb').read_bytes(); n = struct.unpack_from('<I', glb, 12)[0]; doc = json.loads(glb[20:20+n])
    lo = [min(doc['accessors'][q['attributes']['POSITION']]['min'][i] for m in doc['meshes'] for q in m['primitives']) for i in range(3)]
    slots = c['slots'].split(',')
    if 'mag' in slots and 'magp' not in c: slots.remove('mag')
    p.update({k: str(v) for k, v in dict(kind='weapon', category=LABEL[w['cls']], weapon_class=w['cls'], attach=','.join(slots), caliber=c['cal'], caliber_name=CAL_NAME[c['cal']],
        damage=c['dmg'], pellets=c.get('pellets', 1), velocity=c['vel'], ammo=c['mag'], ammo_max=c['mag'], ammo_big=c['big'], recoil_up=c['up'], recoil_side=c['side'],
        recoil_grow=c['grow'], recoil_settle=c['settle'], spread_hip=c['hip'], spread_aim=c['aim'], sway=c['sway'], ads_rate=c['ads'],
        sight_x=0, sight_y=c['iron'], sight_z=round(max(-.20, lo[2]+.07), 3), butt_z=round(lo[2], 3)).items()})
    p.pop('sight', None)
    keep = [s for s in d['sockets'] if not s['name'].startswith('socket.attach.') and not s['name'].startswith('socket.iron')]
    muzzle = next(s for s in keep if s['name'] == 'socket.muzzle')
    sock = lambda name, pos: keep.append({'name': name, 'position': [round(float(x), 4) for x in pos], 'rotation': [0, 0, 0, 1], 'scale': 1})
    sock('socket.attach.sight', (0, *c['rail'])); sock('socket.attach.muzzle', muzzle['position'])
    if 'magp' in c: sock('socket.attach.mag', (0, *c['magp']))
    if 'grip' in c: sock('socket.attach.grip', (0, *c['grip']))
    sock('socket.attach.stock', (0, round(stock_top(f.parent/(stem+'.glb'), doc, lo[2]+.10), 4), lo[2]+.10))
    kids = [k for k in d['children'] if k['prefab'] not in ('item.iron_rear', 'item.iron_front') and not k['prefab'].startswith('item.mag_')]
    rear, front = c.get('ironz', (c['rail'][1]-.06, c['rail'][1]+.20))
    if c.get('irons'):
        y = c['iron']-.036
        sock('socket.iron.rear', (0, y, rear)); kids.append({'socket': 'socket.iron.rear', 'prefab': 'item.iron_rear', 'params': {'part': 'iron'}})
        if c['irons'] == 'add': sock('socket.iron.front', (0, y, front)); kids.append({'socket': 'socket.iron.front', 'prefab': 'item.iron_front', 'params': {'part': 'iron'}})
    if 'magp' in c:
        kids += [{'socket': 'socket.attach.mag', 'prefab': 'item.mag_std_'+c['cal'], 'params': {'part': 'mag'}}, {'socket': 'socket.attach.mag', 'prefab': 'item.mag_big_'+c['cal'], 'params': {'part': 'mag_big'}}]
    kids = [k for k in kids if k['prefab'] != 'fx.casing']
    keep = [q for q in keep if q['name'] != 'socket.eject']; sock('socket.eject', (-.022, c['iron']-.045, .07 if stem != 'groza' else -.06))
    kids.append({'socket': 'socket.eject', 'prefab': 'fx.casing', 'params': {'size': {'300': '1.6', '12g': '1.5', '762': '1.1', '556': '1.0'}.get(c['cal'], '.7')}})
    for k in kids:
        if k['prefab'] == 'fx.tracer': k['params'] = {}
    d['sockets'], d['children'] = keep, kids
    f.write_text(json.dumps(d, indent=1) + '\n')

# the original suppressor pickup becomes an ordinary muzzle attachment; the flag a long-gun-slot item
f = ITEMS / 'suppressor/suppressor.prefab.json'; d = json.loads(f.read_text())
d['params'] = {'item_name': 'Suppressor (AR, DMR)', 'replicated': 'true', 'interact_verb': 'PICK UP', 'interact_range': '2.5', 'prompt_height': '0.35', 'kind': 'attachment', 'attach': 'muzzle', 'fits': 'ar,dmr', 'size': '20', 'tag': 'suppressed'}  # not in the spawn menu: muzzle_supp_ar is
f.write_text(json.dumps(d, indent=2) + '\n')
f = ITEMS / 'flag/flag.prefab.json'; d = json.loads(f.read_text()); d['params'].update(kind='weapon', category='ETC', weapon_class='flag', attach='', size='0'); f.write_text(json.dumps(d, indent=2) + '\n')
(ROOT/'assets/fx/casing').mkdir(exist_ok=True); (ROOT/'assets/fx/casing/casing.prefab.json').write_text(json.dumps({'name': 'fx.casing', 'classname': 'fx.casing', 'params': {}}, indent=2)+'\n')
print('items:', len(list(ITEMS.glob('*/*.prefab.json'))))
