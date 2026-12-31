# build_island.py — author the ceto island landmass and export it as a prefab.
#
# Follows docs/CONVENTIONS.md + docs/MANIFEST.md:
#   assets/world/island/island.glb          visual mesh (Y-up, origin at ground center)
#   assets/world/island/island.prefab.json  prefab sidecar (classname terrain.island)
#   assets/world/island/island.height       collision heightmap (CETH binary, see MANIFEST.md)
#
# The island is a procedural heightfield (same shaping as the old PoC terrain, ported to
# Python so it is reproducible and editable). Run headless:
#   blender -b --python tools/blender/build_island.py
#
# Coordinates: we reason in glTF space (X right, Y up, Z toward viewer). Blender is Z-up
# and the exporter maps (bx,by,bz)->(bx,bz,-by), so we place vertices at (X, -Z, height)
# to land them at glTF (X, height, Z).

import bpy, math, os, struct, sys

# ---- tunables (edit here to reshape the island) ----------------------------
# SCALE STANDARD (docs/CONVENTIONS.md): 1 unit = 1 metre.
#   knight ~1.73 units (6 ft) · trees ~12 units (25-50 ft) · island ~8000 units (8 km)
SIZE          = 8000.0    # world extent per side, centered on origin (8 km island)
MESH_RES      = 240       # grid cells per side (241^2 = 58081 verts, still u16 indices)
HEIGHTMAP_RES = 257       # samples per side for collision
# Relief scales with the island so the shape is preserved (reference design was a
# 360-unit island with IH=20 / seabed=18). SCALE_F scales horizontal and vertical together.
SCALE_F       = SIZE / 360.0
ISLAND_HEIGHT = 20.0 * SCALE_F   # ~444 m peak
SEABED_DEPTH  = 18.0 * SCALE_F   # 400 m
SEED          = 2007
OUT_DIR       = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "assets", "world", "island")

SUN = (0.45, 0.82, 0.35)

# palette (matches the engine's "2007 cartridge" palette)
C_SEABED    = (54, 84, 84)
C_SAND      = (210, 193, 142)
C_GRASS     = (92, 112, 66)
C_GRASS_DRY = (120, 124, 86)
C_ROCK      = (116, 112, 104)
C_ROCK_HIGH = (150, 148, 142)
WATER_LEVEL = 0.0

MASK = 0xFFFFFFFF


def _u32(v):
    return v & MASK


def hash2(ix, iy, seed):
    h = _u32(_u32(ix) * 374761393 + _u32(iy) * 668265263 + _u32(seed) * 2246822519)
    h = _u32((h ^ (h >> 13)) * 1274126177)
    h = _u32(h ^ (h >> 16))
    return (h & 0x00FFFFFF) / float(0x01000000)


def value_noise(x, y, seed):
    xi = math.floor(x)
    yi = math.floor(y)
    fx = x - xi
    fy = y - yi
    u = fx * fx * (3.0 - 2.0 * fx)
    v = fy * fy * (3.0 - 2.0 * fy)
    a = hash2(xi, yi, seed)
    b = hash2(xi + 1, yi, seed)
    c = hash2(xi, yi + 1, seed)
    d = hash2(xi + 1, yi + 1, seed)
    ab = a + (b - a) * u
    cd = c + (d - c) * u
    return ab + (cd - ab) * v


def fbm(x, y, seed, octaves):
    s = 0.0
    norm = 0.0
    amp = 0.5
    freq = 1.0
    for i in range(octaves):
        s += amp * value_noise(x * freq, y * freq, seed + i * 97)
        norm += amp
        amp *= 0.5
        freq *= 2.0
    return s / norm


def smoothstep(a, b, x):
    t = (x - a) / (b - a)
    t = 0.0 if t < 0.0 else (1.0 if t > 1.0 else t)
    return t * t * (3.0 - 2.0 * t)


def island_height(x, z):
    half = SIZE * 0.5
    nx = x / half
    nz = z / half
    d = math.sqrt(nx * nx + nz * nz)
    mask = smoothstep(1.02, 0.34, d)  # 1 inside land, 0 past shore
    rolling = fbm(nx * 2.2 + 5.3, nz * 2.2 + 1.7, SEED, 5)
    ridge = 1.0 - abs(2.0 * fbm(nx * 3.1 - 2.0, nz * 3.1 + 4.0, SEED + 13, 4) - 1.0)
    detail = fbm(nx * 7.0, nz * 7.0, SEED + 31, 3)
    land = (2.5 * SCALE_F
            + rolling * ISLAND_HEIGHT * 0.42
            + ridge * ridge * ISLAND_HEIGHT * 0.55
            + detail * 1.6 * SCALE_F)
    return mask * land - (1.0 - mask) * SEABED_DEPTH


# ---- colour baking ---------------------------------------------------------
def lerp3(a, b, t):
    t = 0.0 if t < 0.0 else (1.0 if t > 1.0 else t)
    return (a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t)


def scale3(a, s):
    return tuple(min(255.0, max(0.0, c * s)) for c in a)


def terrain_color(h, nrm, x, z):
    # Albedo only — real lighting (sun + ambient + fog) is applied by assets/shaders/lit.fs,
    # so do NOT bake shading in here. Keep the palette grassy/earthy; rock only on steep
    # slopes (not a blanket grey dome over the peak).
    slope = 1.0 - nrm[1]
    if h < WATER_LEVEL + 0.3:
        return C_SEABED
    if h < WATER_LEVEL + 6.0:
        return C_SAND
    if slope > 0.62:
        return C_ROCK
    # large-scale grass / dry-grass patches (frequency scaled for the 8 km island)
    variation = fbm(x * 0.004, z * 0.004, SEED + 7, 3)
    return C_GRASS if variation < 0.55 else C_GRASS_DRY


def normal_at(x, z, e=1.5):
    hl = island_height(x - e, z)
    hr = island_height(x + e, z)
    hd = island_height(x, z - e)
    hu = island_height(x, z + e)
    nx, ny, nz = hl - hr, 2.0 * e, hd - hu
    ln = math.sqrt(nx * nx + ny * ny + nz * nz)
    return (nx / ln, ny / ln, nz / ln) if ln > 0 else (0.0, 1.0, 0.0)


# ---- top-down map image (for the UI minimap / full map) --------------------
def _write_png(path, w, h, rows):
    import zlib
    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
    raw = b"".join(b"\x00" + row for row in rows)
    ihdr = struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")
    open(path, "wb").write(png)


def _map_pixel(x, z):
    h = island_height(x, z)
    if h <= WATER_LEVEL:
        t = min(1.0, max(0.0, -h / (SEABED_DEPTH * 0.6)))
        return lerp3((58, 134, 150), (22, 66, 96), t)
    nrm = normal_at(x, z)
    base = terrain_color(h, nrm, x, z)
    shade = 0.55 + 0.45 * max(0.0, nrm[0] * SUN[0] + nrm[1] * SUN[1] + nrm[2] * SUN[2])
    return scale3(base, shade)


def write_map(path, res=512):
    half_s = SIZE * 0.5
    rows = []
    for r in range(res):
        z = -half_s + (r + 0.5) / res * SIZE
        row = bytearray()
        for c in range(res):
            x = -half_s + (c + 0.5) / res * SIZE
            col = _map_pixel(x, z)
            row.extend((int(max(0, min(255, col[0]))), int(max(0, min(255, col[1]))), int(max(0, min(255, col[2])))))
        rows.append(bytes(row))
    _write_png(path, res, res, rows)


# ---- mesh + export ---------------------------------------------------------
def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    bpy.ops.wm.read_factory_settings(use_empty=True)

    n = MESH_RES
    cell = SIZE / n
    half = SIZE * 0.5
    nside = n + 1

    verts = []
    colors = []  # per-vertex RGBA-able RGB
    for j in range(nside):
        z = -half + j * cell
        for i in range(nside):
            x = -half + i * cell
            h = island_height(x, z)
            verts.append((x, -z, h))  # Blender (X, -Z, height) -> glTF (X, height, Z)
            colors.append(terrain_color(h, normal_at(x, z), x, z))

    faces = []
    for j in range(n):
        for i in range(n):
            a = j * nside + i
            b = j * nside + i + 1
            c = (j + 1) * nside + i + 1
            d = (j + 1) * nside + i
            faces.append((a, c, b))
            faces.append((a, d, c))

    mesh = bpy.data.meshes.new("mesh.island")
    mesh.from_pydata(verts, [], faces)
    mesh.update()

    # per-vertex baked biome colour as a linear FLOAT_COLOR attribute -> glTF COLOR_0
    attr = mesh.color_attributes.new(name="Col", type='FLOAT_COLOR', domain='POINT')
    flat = []
    for r, g, b in colors:
        flat.extend((r / 255.0, g / 255.0, b / 255.0, 1.0))
    attr.data.foreach_set("color", flat)
    mesh.color_attributes.active_color = attr

    mat = bpy.data.materials.new("mat.island")
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    if bsdf:
        bsdf.inputs["Base Color"].default_value = (1.0, 1.0, 1.0, 1.0)
    mesh.materials.append(mat)

    obj = bpy.data.objects.new("mesh.island", mesh)
    bpy.context.scene.collection.objects.link(obj)

    bpy.context.view_layer.objects.active = obj
    obj.select_set(True)
    # Smooth (shared) vertices keep the vertex count under 65536 so the exporter emits
    # u16 indices (raylib's index buffer is u16). Lighting is baked into vertex colour,
    # so normals are not used for shading; this just preserves shared topology.
    bpy.ops.object.shade_smooth()

    glb_path = os.path.join(OUT_DIR, "island.glb")
    bpy.ops.export_scene.gltf(
        filepath=glb_path,
        export_format='GLB',
        export_yup=True,
        export_apply=True,
        export_normals=True,
        export_animations=False,
        export_materials='EXPORT',
        export_vertex_color='ACTIVE',
        export_all_vertex_colors=False,
        use_selection=False,
    )

    # ---- collision heightmap (CETH) ----------------------------------------
    hr = HEIGHTMAP_RES
    hcell = SIZE / (hr - 1)
    heights = []
    for j in range(hr):
        z = -half + j * hcell
        for i in range(hr):
            x = -half + i * hcell
            heights.append(island_height(x, z))
    hm_path = os.path.join(OUT_DIR, "island.height")
    with open(hm_path, "wb") as f:
        f.write(struct.pack("<4sIf", b"CETH", hr, SIZE))
        f.write(struct.pack("<%df" % len(heights), *heights))

    # ---- prefab sidecar -----------------------------------------------------
    spawn_y = island_height(0.0, 0.0)
    import json
    manifest = {
        "name": "world.island",
        "classname": "terrain.island",
        "mesh": "island.glb",
        "sockets": [
            {
                "name": "socket.spawn.01",
                "position": [0.0, round(spawn_y, 3), 0.0],
                "rotation": [0, 0, 0, 1],
                "scale": 1.0,
            }
        ],
        "children": [],
        "params": {
            "heightmap": "island.height",
            "map": "map.png",
            "outside_height": "%.3f" % (-SEABED_DEPTH),
        },
    }
    with open(os.path.join(OUT_DIR, "island.prefab.json"), "w") as f:
        json.dump(manifest, f, indent=2)
        f.write("\n")

    hs = heights
    write_map(os.path.join(OUT_DIR, "map.png"))
    print("ISLAND built: verts=%d tris=%d height=[%.2f, %.2f] -> %s" % (
        len(verts), len(faces), min(hs), max(hs), os.path.abspath(OUT_DIR)))


main()
