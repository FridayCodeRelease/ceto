// world/island — the concrete island prefab object (classname "terrain.island").
//
// Binds assets/world/island/ to the "terrain.island" object: it draws the exported mesh
// and answers ground-height queries from the sidecar collision heightmap. This module is
// the code half of the asset/code mirror for world.island.
package island

import rl "vendor:raylib"
import "core:fmt"
import "core:os"

import core "../../core"

CLASSNAME :: "terrain.island"

@(private)
island_vtable := core.Object_VTable{
	update   = nil,
	draw     = island_draw,
	interact = nil,
	destroy  = island_destroy,
}

Island :: struct {
	obj:        core.Object,
	prefab:     ^core.Prefab,
	hm_res:     int,
	hm_size:    f32,
	hm_outside: f32,
	heights:    []f32,
}

island_register :: proc(reg: ^core.Registry) {
	core.registry_register(reg, CLASSNAME, island_spawn)
	// generic alias: any heightfield terrain prefab (e.g. the testbed) can use this object
	core.registry_register(reg, "terrain.heightfield", island_spawn)
}

island_spawn :: proc(prefab: ^core.Prefab, local: core.Transform) -> ^core.Object {
	isl := new(Island)
	isl.prefab = prefab
	isl.obj = core.Object{
		classname = CLASSNAME,
		prefab    = prefab,
		vtable    = &island_vtable,
		payload   = isl,
		transform = local,
	}
	isl.hm_outside = core.prefab_param_f32(prefab, "outside_height", -18.0)

	if hm_name := core.prefab_param(prefab, "heightmap", ""); len(hm_name) > 0 {
		path := fmt.tprintf("%s/%s", prefab.dir, hm_name)
		data, err := os.read_entire_file(path, context.allocator)
		if err != nil {
			fmt.eprintfln("island: cannot read heightmap '%s'", path)
		} else {
			defer delete(data)
			island_parse_heightmap(isl, data)
		}
	}
	return &isl.obj
}

// ---- heightmap (see docs/MANIFEST.md, <name>.height) -----------------------
@(private)
le_u32 :: proc(b: []u8) -> u32 {
	return u32(b[0]) | (u32(b[1]) << 8) | (u32(b[2]) << 16) | (u32(b[3]) << 24)
}

@(private)
le_f32 :: proc(b: []u8) -> f32 {
	return transmute(f32)le_u32(b)
}

@(private)
island_parse_heightmap :: proc(isl: ^Island, data: []u8) {
	if len(data) < 12 || !(data[0] == 'C' && data[1] == 'E' && data[2] == 'T' && data[3] == 'H') {
		fmt.eprintln("island: bad heightmap header")
		return
	}
	res := int(le_u32(data[4:8]))
	size := le_f32(data[8:12])
	count := res * res
	if res < 2 || len(data) < 12 + count * 4 {
		fmt.eprintln("island: malformed heightmap")
		return
	}
	isl.hm_res = res
	isl.hm_size = size
	isl.heights = make([]f32, count)
	off := 12
	for i in 0 ..< count {
		isl.heights[i] = le_f32(data[off:off + 4])
		off += 4
	}
}

@(private)
island_height_proc :: proc(ctx: rawptr, x, z: f32) -> f32 {
	isl := (^Island)(ctx)
	if isl.hm_res < 2 || isl.heights == nil {
		return isl.hm_outside
	}
	half := isl.hm_size * 0.5
	if x <= -half || x >= half || z <= -half || z >= half {
		return isl.hm_outside
	}
	n := isl.hm_res
	f := f32(n - 1)
	fx := (x + half) / isl.hm_size * f
	fz := (z + half) / isl.hm_size * f
	i := int(fx)
	j := int(fz)
	if i < 0 { i = 0 }
	if j < 0 { j = 0 }
	if i >= n - 1 { i = n - 2 }
	if j >= n - 1 { j = n - 2 }
	tx := fx - f32(i)
	tz := fz - f32(j)

	h00 := isl.heights[j * n + i]
	h10 := isl.heights[j * n + i + 1]
	h01 := isl.heights[(j + 1) * n + i]
	h11 := isl.heights[(j + 1) * n + i + 1]
	top := h00 + (h10 - h00) * tx
	bot := h01 + (h11 - h01) * tx
	return top + (bot - top) * tz
}

@(private)
island_normal_proc :: proc(ctx: rawptr, x, z: f32) -> rl.Vector3 {
	e: f32 = 1.5
	hl := island_height_proc(ctx, x - e, z)
	hr := island_height_proc(ctx, x + e, z)
	hd := island_height_proc(ctx, x, z - e)
	hu := island_height_proc(ctx, x, z + e)
	return rl.Vector3Normalize(rl.Vector3{hl - hr, 2 * e, hd - hu})
}

// island_terrain_query exposes the ground contract gameplay asks for.
island_terrain_query :: proc(isl: ^Island) -> core.Terrain_Query {
	return core.Terrain_Query{
		ctx       = isl,
		height_at = island_height_proc,
		normal_at = island_normal_proc,
	}
}

// ---- object vtable ---------------------------------------------------------
@(private)
island_draw :: proc(o: ^core.Object) {
	isl := (^Island)(o.payload)
	if isl.prefab != nil && isl.prefab.loaded {
		core.draw_model(isl.prefab.model, core.object_world_transform(o), rl.WHITE)
	}
}

@(private)
island_destroy :: proc(o: ^core.Object) {
	isl := (^Island)(o.payload)
	if isl.heights != nil {
		delete(isl.heights)
		isl.heights = nil
	}
	free(isl)
}
