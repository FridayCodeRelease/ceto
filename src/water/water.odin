// water — the sea on screen, and the one place the game asks about water.
//
// sim/ocean says where the water is; this package runs it on a worker thread, uploads it and
// draws it. Gameplay uses only:
//   on()                 does this level have a sea
//   height(x, z)         where the surface is right now
//   disturb / splash     something touched it: ripples, foam, spray
//   set_clock, set_weather   from the server, so everyone sees the same waves
//
// A frame: begin_frame, then render(view, ...) and present(...). See docs/OCEAN.md.
package water

import rl "vendor:raylib"
import rlgl "vendor:raylib/rlgl"
import "core:c"
import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strings"
import "core:sync"
import "core:thread"
import "../config"
import "../engine"
import sim "../sim"

// Texture units. raylib's own drawing uses 0-4 and the shadow map sits on 8.
@(private)
Unit :: enum c.int { Scene_Depth = 3, Disp0 = 5, Disp1, Disp2, Grad0 = 9, Grad1, Grad2, Shore, Foam, Ripple, Scene_Color }
@(private)
UNIT_NAME := #partial #sparse [Unit]cstring{
	.Scene_Depth = "sceneDepth", .Scene_Color = "sceneColor", .Disp0 = "disp0", .Disp1 = "disp1", .Disp2 = "disp2",
	.Grad0 = "grad0", .Grad1 = "grad1", .Grad2 = "grad2", .Shore = "shoreMap", .Foam = "foamMap", .Ripple = "rippleMap",
}

CELLS     :: 24    // one patch is CELLS x CELLS quads (even). The knob for triangle count
LEAF      :: f32(8) // smallest patch (m): 33 cm triangles
LEVELS    :: 9      // patches double in size up to 2 km
LOD_RANGE :: f32(5) // a patch of size s is used out to s * LOD_RANGE
FAR       :: f32(6000)
NEAR      :: f32(0.08)
HAZE      :: f32(0.00040)
AMBIENT   :: f32(1.45) // open sky all round
HAZE_COLOR :: [3]f32{0.70, 0.84, 0.88} // the horizon of skyBase in common.glsl

@(private)
Pass :: struct {
	shader: rl.Shader,
	locs:   map[cstring]c.int,
}

// The world is drawn to one picture and the water to a second, because water needs to read
// what is behind it.
@(private)
Targets :: struct {
	w, h:         c.int,
	solid, final: rl.RenderTexture2D,
}

Stage :: enum { Solid, Lids, Fx }
Draw_Proc :: proc(data: rawptr, stage: Stage, view: rl.Camera3D)

@(private)
state: struct {
	on:       bool,
	back:     sim.Ocean, // the worker's
	front:    sim.Ocean, // what is drawn and what gameplay reads
	shore:    sim.Shore,
	// clock and weather
	ticks:    f64,
	level:    f32,
	goal:     f32,
	synced:   bool,
	// worker
	worker:   ^thread.Thread,
	go, done: sync.Sema,
	busy:     bool,
	quit:     bool,
	job_time: u32,
	job_level, job_dt: f32,
	// gpu
	tex:      #sparse [Unit]u32,
	mesh:     rl.Mesh,
	sky, water, composite, post, ripple, stamp: Pass,
	targets:  [2]Targets, // screen, scope
	showing:  int,
	patches:  [dynamic][3]f32,
	under:    f32,
}

// Nothing below may be called unless init succeeded, except these.
on :: proc() -> bool { return state.on }

// Height of the surface at a point, metres; far below everything when the level is dry.
height :: proc(x, z: f32) -> f32 { return sim.ocean_height(&state.front, x, z) if state.on else -1e6 }

// For sim code: nil ctx-free query, empty when dry.
query :: proc() -> sim.Water_Query { return sim.ocean_query(&state.front) if state.on else {} }

init :: proc(height_at: proc(ctx: rawptr, x, z: f32) -> f32, ctx: rawptr, size, wind_deg, level: f32) -> bool {
	s := &state
	if !(pass_load(&s.sky, "", "sky.fs") && pass_load(&s.water, "water.vs", "water.fs") && pass_load(&s.composite, "", "composite.fs") &&
	     pass_load(&s.post, "", "post.fs") && pass_load(&s.ripple, "", "ripple.fs") && pass_load(&s.stamp, "", "stamp.fs")) { return false }
	wind := math.to_radians(wind_deg)
	sim.shore_build(&s.shore, height_at, ctx, size)
	sim.ocean_init(&s.back, wind)
	s.back.shore = &s.shore
	// the front copy only needs the fields; the spectrum stays with the worker
	s.front = {wind_dir = wind, shore = &s.shore}
	N :: sim.OCEAN_N
	for &cs, i in s.front.cascades {
		cs.size = sim.OCEAN_SIZE[i]
		cs.disp, cs.grad = make([][4]f32, N * N), make([][4]f32, N * N)
		for u in ([2]Unit{Unit(int(Unit.Disp0) + i), Unit(int(Unit.Grad0) + i)}) { s.tex[u] = float_texture(N, raw_data(cs.disp), wrap = true) }
	}
	s.tex[.Shore] = float_texture(c.int(s.shore.res), raw_data(s.shore.data), wrap = false)
	foam := rl.LoadTexture("assets/ocean/foam.png")
	if foam.id == 0 { return false }
	rl.GenTextureMipmaps(&foam)
	rl.SetTextureFilter(foam, .ANISOTROPIC_8X)
	rl.SetTextureWrap(foam, .REPEAT)
	s.tex[.Foam] = u32(foam.id)
	mesh_build()
	ripples_init()
	spray_init()
	s.level, s.goal = level, level
	s.on = true
	rlgl.SetClipPlanes(f64(NEAR), f64(FAR))
	engine.lighting_set_sea(0.16 + 0.25 * level, HAZE_COLOR, HAZE, AMBIENT)
	// three seconds of sea before the first frame, so foam is already there
	for i in 0 ..< 45 { sim.ocean_step(&s.back, u32(i * 4 * sim.OCEAN_SUB), level, true, 4.0 / 60) }
	s.ticks = 180
	s.worker = thread.create_and_start(worker_main)
	kick(0)
	return true
}

shutdown :: proc() {
	s := &state
	if !s.on { return }
	wait()
	s.quit = true
	sync.sema_post(&s.go)
	thread.join(s.worker)
	thread.destroy(s.worker)
	for t in s.tex { if t != 0 { rlgl.UnloadTexture(c.uint(t)) } }
	for &t in s.targets { target_free(&t) }
	for p in ([6]^Pass{&s.sky, &s.water, &s.composite, &s.post, &s.ripple, &s.stamp}) { rl.UnloadShader(p.shader); delete(p.locs) }
	ripples_free()
	rl.UnloadMesh(s.mesh)
	sim.ocean_destroy(&s.back)
	for &cs in s.front.cascades { delete(cs.disp); delete(cs.grad) }
	sim.shore_destroy(&s.shore)
	delete(s.patches)
	s.on = false
}

// ---- clock and weather -----------------------------------------------------------------

// The server's tick. Small differences are eased out; you never see the sea jump.
set_clock :: proc(tick: u32) {
	LOOP :: f64(sim.OCEAN_LOOP_TICKS)
	d := math.mod(f64(tick) - state.ticks, LOOP)
	if d > LOOP / 2 { d -= LOOP }
	if d < -LOOP / 2 { d += LOOP }
	if !state.synced || abs(d) > 45 { state.ticks += d; state.synced = true } else { state.ticks += d * 0.04 }
}

set_weather :: proc(level: f32) { state.goal = clamp(level, 0, 1) }
weather :: proc() -> f32 { return state.goal }
clock_ticks :: proc() -> f64 { return state.ticks }

// begin_frame advances the sea. Call once per frame before gameplay reads it.
begin_frame :: proc(dt: f32) {
	s := &state
	if !s.on { return }
	wait()
	for &f, i in s.front.cascades {
		b := &s.back.cascades[i]
		f.disp, b.disp = b.disp, f.disp
		f.grad, b.grad = b.grad, f.grad
		f.slope_var = b.slope_var
	}
	s.front.time, s.front.level, s.front.chop = s.back.time, s.back.level, s.back.chop
	N :: c.int(sim.OCEAN_N)
	F32x4 :: c.int(rlgl.PixelFormat.UNCOMPRESSED_R32G32B32A32)
	for &f, i in s.front.cascades {
		for data, k in ([2]rawptr{raw_data(f.disp), raw_data(f.grad)}) {
			id := c.uint(s.tex[Unit(int(Unit.Disp0 if k == 0 else Unit.Grad0) + i)])
			rlgl.UpdateTexture(id, 0, 0, N, N, F32x4, data)
			mips: c.int
			rlgl.GenTextureMipmaps(id, N, N, F32x4, &mips)
		}
	}
	s.level += clamp(s.goal - s.level, -dt * 0.12, dt * 0.12)
	s.ticks += f64(dt) * 60
	LOOP :: f64(sim.OCEAN_LOOP_TICKS)
	if s.ticks >= LOOP { s.ticks -= LOOP }
	engine.lighting_set_sea(0.16 + 0.25 * s.level, HAZE_COLOR, HAZE, AMBIENT)
	kick(dt)
	ripples_step(dt, s.under)
	spray_step(dt)
}

@(private)
kick :: proc(dt: f32) {
	s := &state
	// aim at the moment the result will be on screen
	s.job_time = u32((s.ticks + f64(dt) * 60) * sim.OCEAN_SUB) % (sim.OCEAN_LOOP_TICKS * sim.OCEAN_SUB)
	s.job_level, s.job_dt = s.level, clamp(dt, 0, 0.1)
	s.busy = true
	sync.sema_post(&s.go)
}

@(private)
wait :: proc() { if state.busy { sync.sema_wait(&state.done); state.busy = false } }

@(private)
worker_main :: proc() {
	s := &state
	for {
		sync.sema_wait(&s.go)
		if s.quit { return }
		sim.ocean_step(&s.back, s.job_time, s.job_level, true, s.job_dt)
		sync.sema_post(&s.done)
	}
}

// ---- gpu objects -----------------------------------------------------------------------

@(private)
pass_load :: proc(p: ^Pass, vs, fs: string) -> bool {
	DIR :: "assets/shaders/ocean/"
	source :: proc(file, common: string) -> cstring {
		data, err := os.read_entire_file(strings.concatenate({DIR, file}, context.temp_allocator), context.temp_allocator)
		if err != nil { return nil }
		return strings.clone_to_cstring(strings.concatenate({"#version 330\n", common, "\n#line 1\n", string(data)}, context.temp_allocator), context.temp_allocator)
	}
	shared, err := os.read_entire_file(DIR + "common.glsl", context.temp_allocator)
	if err != nil { fmt.eprintln("water: cannot read", DIR + "common.glsl"); return false }
	v: cstring
	if vs != "" { v = source(vs, string(shared)) }
	p.shader = rl.LoadShaderFromMemory(v, source(fs, string(shared)))
	if p.shader.id == 0 || p.shader.id == rlgl.GetShaderIdDefault() { fmt.eprintln("water: shader failed:", fs); return false }
	for u in Unit {
		if UNIT_NAME[u] == nil { continue }
		slot := c.int(u)
		rl.SetShaderValue(p.shader, rl.GetShaderLocation(p.shader, UNIT_NAME[u]), &slot, .INT)
	}
	return true
}

@(private)
set :: proc(p: ^Pass, name: cstring, value: $T) {
	loc, known := p.locs[name]
	if !known { loc = rl.GetShaderLocation(p.shader, name); p.locs[name] = loc }
	if loc < 0 { return }
	v := value
	when T == rl.Matrix { rl.SetShaderValueMatrix(p.shader, loc, v) }
	else when T == f32 { rl.SetShaderValue(p.shader, loc, &v, .FLOAT) }
	else when T == [2]f32 { rl.SetShaderValue(p.shader, loc, &v, .VEC2) }
	else when T == [3]f32 { rl.SetShaderValue(p.shader, loc, &v, .VEC3) }
	else when T == [4]f32 { rl.SetShaderValue(p.shader, loc, &v, .VEC4) }
	else when T == [2]c.int { rl.SetShaderValue(p.shader, loc, &v, .IVEC2) }
	else { #panic("water.set: type") }
}

@(private)
bind :: proc(u: Unit, id: u32) {
	rlgl.ActiveTextureSlot(c.int(u))
	rlgl.EnableTexture(c.uint(id))
	rlgl.ActiveTextureSlot(0)
}

@(private)
float_texture :: proc(n: c.int, data: rawptr, wrap: bool) -> u32 {
	F32x4 :: c.int(rlgl.PixelFormat.UNCOMPRESSED_R32G32B32A32)
	t := rl.Texture2D{id = rlgl.LoadTexture(data, n, n, F32x4, 1), width = n, height = n, mipmaps = 1, format = .UNCOMPRESSED_R32G32B32A32}
	if wrap {
		rl.GenTextureMipmaps(&t)
		rl.SetTextureFilter(t, .TRILINEAR)
		rl.SetTextureFilter(t, .ANISOTROPIC_8X)
		rl.SetTextureWrap(t, .REPEAT)
	} else {
		rl.SetTextureFilter(t, .BILINEAR)
		rl.SetTextureWrap(t, .CLAMP)
	}
	return u32(t.id)
}

@(private)
target_make :: proc(w, h: c.int, format: rl.PixelFormat, depth: bool) -> (rt: rl.RenderTexture2D) {
	rt.id = rlgl.LoadFramebuffer()
	rt.texture = {id = rlgl.LoadTexture(nil, w, h, c.int(format), 1), width = w, height = h, mipmaps = 1, format = format}
	rl.SetTextureFilter(rt.texture, .BILINEAR)
	rl.SetTextureWrap(rt.texture, .CLAMP)
	rlgl.FramebufferAttach(rt.id, rt.texture.id, c.int(rlgl.FramebufferAttachType.COLOR_CHANNEL0), c.int(rlgl.FramebufferAttachTextureType.TEXTURE2D), 0)
	if depth {
		rt.depth = {id = rlgl.LoadTextureDepth(w, h, false), width = w, height = h, mipmaps = 1}
		rlgl.FramebufferAttach(rt.id, rt.depth.id, c.int(rlgl.FramebufferAttachType.DEPTH), c.int(rlgl.FramebufferAttachTextureType.TEXTURE2D), 0)
	}
	if !rlgl.FramebufferComplete(rt.id) { fmt.eprintln("water: incomplete render target") }
	return
}

@(private)
target_free :: proc(t: ^Targets) {
	if t.w == 0 { return }
	for rt in ([2]rl.RenderTexture2D{t.solid, t.final}) {
		rlgl.UnloadTexture(rt.texture.id)
		rlgl.UnloadTexture(rt.depth.id)
		rlgl.UnloadFramebuffer(rt.id)
	}
	t^ = {}
}

@(private)
mesh_build :: proc() {
	m := &state.mesh
	side := CELLS + 1
	m.vertexCount, m.triangleCount = c.int(side * side), c.int(CELLS * CELLS * 2)
	m.vertices = ([^]f32)(rl.MemAlloc(c.uint(side * side * 3 * size_of(f32))))
	m.indices = ([^]u16)(rl.MemAlloc(c.uint(CELLS * CELLS * 6 * size_of(u16))))
	for j in 0 ..< side { for i in 0 ..< side {
		v := (j * side + i) * 3
		m.vertices[v], m.vertices[v + 1], m.vertices[v + 2] = f32(i) / CELLS, 0, f32(j) / CELLS
	} }
	n := 0
	for j in 0 ..< CELLS { for i in 0 ..< CELLS {
		a := u16(j * side + i)
		for k in ([6]u16{a, a + u16(side), a + 1, a + 1, a + u16(side), a + u16(side) + 1}) { m.indices[n] = k; n += 1 }
	} }
	rl.UploadMesh(m, false)
}

// ---- which patches ---------------------------------------------------------------------

@(private)
Frustum :: [5][4]f32

// Planes of a view-projection matrix (the far one is not worth testing).
@(private)
frustum_of :: proc(vp: rl.Matrix) -> (f: Frustum) {
	row :: proc(m: rl.Matrix, i: int) -> [4]f32 { return {m[i, 0], m[i, 1], m[i, 2], m[i, 3]} }
	w := row(vp, 3)
	f = {w + row(vp, 0), w - row(vp, 0), w + row(vp, 1), w - row(vp, 1), w + row(vp, 2)}
	return
}

@(private)
patch_select :: proc(x, z, size: f32, level: int, cam: rl.Vector3, f: ^Frustum, tall: f32) {
	// outside the view?
	lo, hi := [3]f32{x - tall, -tall, z - tall}, [3]f32{x + size + tall, tall, z + size + tall}
	for p in f {
		far := [3]f32{hi.x if p.x > 0 else lo.x, hi.y if p.y > 0 else lo.y, hi.z if p.z > 0 else lo.z}
		if p.x * far.x + p.y * far.y + p.z * far.z + p.w < 0 { return }
	}
	if level > 0 {
		dx, dz := max(x - cam.x, 0, cam.x - x - size), max(z - cam.z, 0, cam.z - z - size)
		if engine.sqrt_f(dx * dx + dz * dz + cam.y * cam.y) < size * 0.5 * LOD_RANGE {
			h := size * 0.5
			for q in ([4][2]f32{{0, 0}, {h, 0}, {0, h}, {h, h}}) { patch_select(x + q.x, z + q.y, h, level - 1, cam, f, tall) }
			return
		}
	}
	append(&state.patches, [3]f32{x, z, size})
}

// ---- drawing ---------------------------------------------------------------------------

@(private)
common_uniforms :: proc(p: ^Pass, view: rl.Camera3D, inv: rl.Matrix, w, h: c.int) {
	s := &state
	sun := rl.Vector3Normalize({config.SUN_DIR[0], config.SUN_DIR[1], config.SUN_DIR[2]})
	set(p, "camPos", ([3]f32)(view.position))
	set(p, "sunDir", ([3]f32)(sun))
	set(p, "shoreSize", s.shore.size)
	set(p, "seaLevel", s.front.level)
	set(p, "rollPhase", sim.shore_clock(s.front.time))
	set(p, "clock", f32(s.front.time) / (60 * sim.OCEAN_SUB))
	set(p, "ripple", ripple_window())
	set(p, "invViewProj", inv)
	set(p, "clip", [4]f32{NEAR, FAR, 1 / f32(w), 1 / f32(h)})
	set(p, "cameraUnder", s.under)
}

@(private)
fill :: proc(p: ^Pass, w, h: c.int) {
	rl.BeginShaderMode(p.shader)
	rl.DrawRectangle(0, 0, w, h, rl.WHITE)
	rl.EndShaderMode()
}

// render draws one view of the world into picture `slot` (0 the screen, 1 a scope).
// `draw` is called for the solid world, then for water lids (shapes the sea may not enter, like
// the inside of a boat), then for effects that belong in front of the water.
render :: proc(slot: int, view: rl.Camera3D, w, h: c.int, draw: Draw_Proc, data: rawptr) {
	s := &state
	t := &s.targets[slot]
	if t.w != w || t.h != h {
		target_free(t)
		t^ = {w = w, h = h, solid = target_make(w, h, .UNCOMPRESSED_R8G8B8A8, true), final = target_make(w, h, .UNCOMPRESSED_R8G8B8A8, true)}
	}
	s.showing = slot
	gap := height(view.position.x, view.position.z) - view.position.y
	s.under = 1 if gap > 0.4 else (0 if gap < -0.4 else 0.5)

	for u in Unit { if s.tex[u] != 0 { bind(u, s.tex[u]) } }
	bind(.Ripple, ripple_texture())

	rl.BeginTextureMode(t.solid)
	rl.BeginMode3D(view)
	vp := rlgl.GetMatrixProjection() * rlgl.GetMatrixModelview()
	rl.EndMode3D()
	inv := rl.Matrix(linalg.inverse(linalg.Matrix4f64(vp)))
	for p in ([4]^Pass{&s.sky, &s.water, &s.composite, &s.post}) { common_uniforms(p, view, inv, w, h) }
	rl.ClearBackground(rl.BLACK)
	fill(&s.sky, w, h)
	rl.BeginMode3D(view)
	draw(data, .Solid, view)
	rl.EndMode3D()
	rl.EndTextureMode()

	bind(.Scene_Color, u32(t.solid.texture.id))
	bind(.Scene_Depth, u32(t.solid.depth.id))
	rl.BeginTextureMode(t.final)
	rl.ClearBackground(rl.BLACK)
	rlgl.EnableDepthTest() // the copy writes depth as well
	fill(&s.composite, w, h)
	rlgl.DisableDepthTest()
	rl.BeginMode3D(view)
	// lids: depth only
	rlgl.SetBlendFactors(0, 1, 0x8006) // GL_ZERO, GL_ONE, GL_FUNC_ADD
	rl.BeginBlendMode(.CUSTOM)
	draw(data, .Lids, view)
	rl.EndBlendMode()
	surface_draw(view, vp)
	spray_draw(view)
	draw(data, .Fx, view)
	rl.EndMode3D()
	rl.EndTextureMode()
}

@(private)
surface_draw :: proc(view: rl.Camera3D, vp: rl.Matrix) {
	s := &state
	tall := 1 + sim.SEA_STATES[2].height * 1.3 * max(0.15, s.front.level)
	clear(&s.patches)
	f := frustum_of(vp)
	top := LEAF * f32(int(1) << uint(LEVELS - 1))
	cx, cz := engine.floor_f(view.position.x / top + 0.5) * top, engine.floor_f(view.position.z / top + 0.5) * top
	reach := int(engine.floor_f(FAR / top)) + 0
	for j in -reach ..< reach { for i in -reach ..< reach { patch_select(cx + f32(i) * top, cz + f32(j) * top, top, LEVELS - 1, view.position, &f, tall) } }

	p := &s.water
	v: [3]f32
	for cs, i in s.front.cascades { v[i] = cs.slope_var }
	set(p, "slopeVar", v)
	set(p, "fogParams", [3]f32{HAZE, 0, 0})
	set(p, "crest", 0.15 + 0.6 * sea_height())
	set(p, "lodRange", LOD_RANGE)
	set(p, "cells", f32(CELLS))
	rlgl.DrawRenderBatchActive()
	rlgl.EnableShader(p.shader.id)
	rlgl.SetUniformMatrix(p.shader.locs[rl.ShaderLocationIndex.MATRIX_MVP], vp)
	rlgl.EnableVertexArray(s.mesh.vaoId)
	loc := rl.GetShaderLocation(p.shader, "patchAt")
	for &q in s.patches {
		rlgl.SetUniform(loc, &q, c.int(rl.ShaderUniformDataType.VEC3), 1)
		rlgl.DrawVertexArrayElements(0, s.mesh.triangleCount * 3, nil)
	}
	rlgl.DisableVertexArray()
	rlgl.DisableShader()
}

// Significant wave height of the weather right now (m).
sea_height :: proc() -> f32 {
	l := state.front.level * 2
	st := sim.SEA_STATES
	return st[0].height + (st[1].height - st[0].height) * l if l < 1 else st[1].height + (st[2].height - st[1].height) * (l - 1)
}

// present puts the last rendered view on whatever is being drawn to now.
present :: proc() {
	s := &state
	t := &s.targets[s.showing]
	bind(.Scene_Color, u32(t.final.texture.id))
	bind(.Scene_Depth, u32(t.final.depth.id))
	fill(&s.post, t.w, t.h)
}

triangle_count :: proc() -> int { return len(state.patches) * CELLS * CELLS * 2 }
camera_under :: proc() -> bool { return state.on && state.under > 0.5 }
