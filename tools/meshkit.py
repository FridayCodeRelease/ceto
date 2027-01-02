"""meshkit — tiny flat-shaded mesh builder that writes .glb (stdlib only)."""
import json, math, struct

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
