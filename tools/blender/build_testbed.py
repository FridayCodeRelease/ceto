# build_testbed.py — generate the "testbed" level: a flat test floor with ramps of
# different inclines, a stairway, a raised platform (ledge), and the flag pickup in the
# middle. Reproducible (headless). Writes the terrain prefab, the collision heightmap, and
# the level's world manifest.
#
#   blender -b --python tools/blender/build_testbed.py
#
# Output:
#   assets/world/testbed/testbed.glb            floor + ramps + stairs + platform (Y-up)
#   assets/world/testbed/testbed.prefab.json    classname terrain.heightfield
#   assets/world/testbed/testbed.height         CETH collision heightmap
#   assets/world/testbed/testbed.world.json     level: terrain + spawn + flag + props

import bpy, os, json, struct, math

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
OUT_DIR = os.path.join(ROOT, "assets", "world", "testbed")
os.makedirs(OUT_DIR, exist_ok=True)

SIZE = 120.0
MESH_RES = 240
HEIGHTMAP_RES = 241

# ---- layout (metres, engine X/Z). Ramps rise along +Z from z0 with increasing incline ---
RAMPS = [
    # xc, angle_deg, length, width, z0
    (-20.0, 20.0, 5.0, 4.0, 6.0),
    (-10.0, 30.0, 5.0, 4.0, 6.0),
    (  0.0, 40.0, 5.0, 4.0, 6.0),
    ( 10.0, 50.0, 5.0, 4.0, 6.0),
    ( 20.0, 60.0, 5.0, 4.0, 6.0),
]
STAIR = dict(xc=30.0, z0=6.0, width=4.0, run=0.5, rise=0.18, steps=12)
# raised platform: too steep to walk up (slope limit) -> ledge-grab test target
PLATFORM = dict(x0=-5.0, x1=5.0, z0=17.0, z1=25.0, h=2.0)

FLOOR = (132, 140, 132)
GRID = (96, 104, 98)
STAIR_C = (150, 140, 104)
PLATFORM_C = (168, 138, 116)


def lerp3(a, b, t):
    return (a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t)


def ramp_color(ang):
    t = (ang - 20.0) / 40.0
    t = 0.0 if t < 0 else (1.0 if t > 1 else t)
    return lerp3((90, 150, 100), (185, 90, 70), t)


def feature(x, z):
    for (xc, ang, length, width, z0) in RAMPS:
        if abs(x - xc) <= width * 0.5:
            along = z - z0
            if 0.0 <= along <= length + 2.0:
                slope = math.tan(math.radians(ang))
                h = slope * along if along <= length else slope * length
                return h, ramp_color(ang)
    s = STAIR
    if abs(x - s["xc"]) <= s["width"] * 0.5:
        along = z - s["z0"]
        total = s["steps"] * s["run"]
        if 0.0 <= along <= total + 2.0:
            if along <= total:
                step = int(along / s["run"])
                if step >= s["steps"]:
                    step = s["steps"] - 1
                h = (step + 1) * s["rise"]
            else:
                h = s["steps"] * s["rise"]
            return h, STAIR_C
    p = PLATFORM
    if p["x0"] <= x <= p["x1"] and p["z0"] <= z <= p["z1"]:
        return p["h"], PLATFORM_C
    return None


def sample(x, z):
    f = feature(x, z)
    if f is not None:
        return f
    dx = min(x % 2.0, 2.0 - (x % 2.0))
    dz = min(z % 2.0, 2.0 - (z % 2.0))
    if min(dx, dz) < 0.15:
        return 0.0, GRID
    return 0.0, FLOOR


# ---- mesh ------------------------------------------------------------------
bpy.ops.wm.read_factory_settings(use_empty=True)
n = MESH_RES
cell = SIZE / n
half = SIZE * 0.5
nside = n + 1

verts, colors = [], []
for j in range(nside):
    z = -half + j * cell
    for i in range(nside):
        x = -half + i * cell
        h, col = sample(x, z)
        verts.append((x, -z, h))  # Blender (X,-Z,height) -> glTF (X,height,Z)
        colors.append(col)

faces = []
for j in range(n):
    for i in range(n):
        a = j * nside + i
        b = j * nside + i + 1
        c = (j + 1) * nside + i + 1
        d = (j + 1) * nside + i
        faces.append((a, c, b))
        faces.append((a, d, c))

mesh = bpy.data.meshes.new("mesh.testbed")
mesh.from_pydata(verts, [], faces)
mesh.update()

attr = mesh.color_attributes.new(name="Col", type='FLOAT_COLOR', domain='POINT')
flat = []
for r, g, b in colors:
    flat.extend((r / 255.0, g / 255.0, b / 255.0, 1.0))
attr.data.foreach_set("color", flat)
mesh.color_attributes.active_color = attr

mat = bpy.data.materials.new("mat.testbed")
mat.use_nodes = True
bsdf = mat.node_tree.nodes.get("Principled BSDF")
if bsdf:
    bsdf.inputs["Base Color"].default_value = (1.0, 1.0, 1.0, 1.0)
mesh.materials.append(mat)

obj = bpy.data.objects.new("mesh.testbed", mesh)
bpy.context.scene.collection.objects.link(obj)
bpy.context.view_layer.objects.active = obj
obj.select_set(True)
bpy.ops.object.shade_smooth()

glb = os.path.join(OUT_DIR, "testbed.glb")
bpy.ops.export_scene.gltf(
    filepath=glb,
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

# ---- collision heightmap (CETH) -------------------------------------------
hr = HEIGHTMAP_RES
hcell = SIZE / (hr - 1)
heights = []
for j in range(hr):
    z = -half + j * hcell
    for i in range(hr):
        x = -half + i * hcell
        heights.append(sample(x, z)[0])
with open(os.path.join(OUT_DIR, "testbed.height"), "wb") as f:
    f.write(struct.pack("<4sIf", b"CETH", hr, SIZE))
    f.write(struct.pack("<%df" % len(heights), *heights))

# ---- prefab sidecar --------------------------------------------------------
prefab = {
    "name": "world.testbed",
    "classname": "terrain.heightfield",
    "mesh": "testbed.glb",
    "params": {"heightmap": "testbed.height", "outside_height": "0.0", "map": "map.png"},
}
with open(os.path.join(OUT_DIR, "testbed.prefab.json"), "w") as f:
    json.dump(prefab, f, indent=2)
    f.write("\n")

# ---- world manifest (level) ------------------------------------------------
ARSENAL = ["ak47", "m16", "hk416", "scar_l", "groza", "m249", "awm", "kar98k", "m24",
           "mk14", "mini14", "sks", "vector", "ump", "uzi", "thompson", "m1897",
           "saiga12", "beretta686"]


def inst(id, prefab, pos, rot=(0, 0, 0, 1), scale=1.0):
    return {"id": id, "prefab": prefab, "position": [pos[0], pos[1], pos[2]], "rotation": list(rot), "scale": scale}

world = {
    "name": "world.testbed",
    "instances": [
        inst("terrain", "world.testbed", [0, 0, 0]),
        inst("spawn_player", "spawn.player", [0, 0, -2.5]),
        inst("flag", "item.flag", [0, 0, 0]),
        *[inst("gun_" + st, "item." + st, [-18.0 + i * 2.0, 0.0, 0.3])
          for i, st in enumerate(ARSENAL)],
        inst("suppressor_a", "item.suppressor", [0.55, 0.0, -1.9]),
        inst("suppressor_b", "item.suppressor", [-0.9, 0.0, 0.8]),
        inst("veh_boat", "vehicle.boat", [8.0, 0.0, 6.0]),
        inst("veh_dacia", "vehicle.dacia", [-8.0, 0.0, 6.0]),
        inst("veh_uaz", "vehicle.uaz", [-8.0, 0.0, 12.0]),
        inst("veh_buggy", "vehicle.buggy", [8.0, 0.0, 12.0]),
        inst("ref_tree", "prop.tree_09_round_green", [-6.5, 0, 2.0]),
        inst("ref_rock", "prop.rock_00101", [6.5, 0, 2.0]),
    ],
}
with open(os.path.join(OUT_DIR, "testbed.world.json"), "w") as f:
    json.dump(world, f, indent=2)
    f.write("\n")

# ---- top-down map image (for the UI minimap / full map) --------------------
SUN = (0.45, 0.82, 0.35)


def _write_png(path, w, h, rows):
    import zlib
    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
    raw = b"".join(b"\x00" + row for row in rows)
    ihdr = struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")
    open(path, "wb").write(png)


def _tb_h(x, z):
    return sample(x, z)[0]


def _tb_normal(x, z, e=0.6):
    hl, hr = _tb_h(x - e, z), _tb_h(x + e, z)
    hd, hu = _tb_h(x, z - e), _tb_h(x, z + e)
    nx, ny, nz = hl - hr, 2.0 * e, hd - hu
    ln = math.sqrt(nx * nx + ny * ny + nz * nz)
    return (nx / ln, ny / ln, nz / ln) if ln > 0 else (0.0, 1.0, 0.0)


def write_map(path, res=512):
    half_s = SIZE * 0.5
    rows = []
    for r in range(res):
        z = -half_s + (r + 0.5) / res * SIZE
        row = bytearray()
        for c in range(res):
            x = -half_s + (c + 0.5) / res * SIZE
            base = sample(x, z)[1]
            nrm = _tb_normal(x, z)
            shade = 0.5 + 0.5 * max(0.0, nrm[0] * SUN[0] + nrm[1] * SUN[1] + nrm[2] * SUN[2])
            col = (base[0] * shade, base[1] * shade, base[2] * shade)
            row.extend((int(max(0, min(255, col[0]))), int(max(0, min(255, col[1]))), int(max(0, min(255, col[2])))))
        rows.append(bytes(row))
    _write_png(path, res, res, rows)


write_map(os.path.join(OUT_DIR, "map.png"))

print("TESTBED built -> %s" % OUT_DIR)
