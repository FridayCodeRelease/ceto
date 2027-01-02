// water/ripples — the water answering to what touches it.
//
// A 97 m square of water around the camera is simulated on the GPU as a thin sheet: push it
// and rings run out; foam put on it spreads and fades. Cosmetic and local: nothing here is
// sent over the network, because everyone already knows where the players and boats are.
package water

import rl "vendor:raylib"
import rlgl "vendor:raylib/rlgl"
import "core:c"
import "../engine"

@(private)
RIPPLE_RES  :: 512
@(private)
RIPPLE_CELL :: f32(0.19)
@(private)
RIPPLE_SIZE :: RIPPLE_RES * RIPPLE_CELL
@(private)
STEP        :: f32(1.0 / 60)

@(private)
Stamp :: struct {
	at:         rl.Vector3,
	half:       [2]f32, // across, along
	yaw:        f32,
	push, foam: f32,
}

@(private)
Drop :: struct { pos, vel: rl.Vector3, age, life, size: f32 }

@(private)
rip: struct {
	rt:     [2]rl.RenderTexture2D,
	now:    int,
	corner: [2]c.int, // in cells
	owed:   f32,
	focus:  rl.Vector3,
	stamps: [dynamic]Stamp,
	drops:  [320]Drop,
	next:   int,
	dot:    rl.Texture2D,
	rng:    engine.Rng,
}

// Where the ripple window should sit; follow the camera's subject, not the camera.
focus :: proc(p: rl.Vector3) { rip.focus = p }

// disturb: an oval of water (half sizes across and along `yaw`) pushed by `push` metres this
// moment (negative = down) and whitened by `foam` 0..1. Call it every frame for a moving hull.
disturb :: proc(at: rl.Vector3, half_w, half_l, yaw, push, foam: f32) {
	if !state.on || len(rip.stamps) >= 64 { return }
	append(&rip.stamps, Stamp{at, {half_w, half_l}, yaw, push, foam})
}

// splash: something fell in or a bullet hit. strength 0.1 (bullet) .. 1 (a person) .. 4 (a cannon ball)
splash :: proc(x, z, strength: f32) {
	if !state.on { return }
	at := rl.Vector3{x, height(x, z), z}
	r := 0.28 + 0.42 * strength
	disturb(at, r, r, 0, -0.05 - 0.10 * min(strength, 2), min(1, 0.25 + 0.6 * strength))
	n := int(clamp(12 + 34 * strength, 12, 110))
	up := 1.0 + 3.6 * engine.sqrt_f(strength)
	for _ in 0 ..< n {
		a, k := engine.rng_f32(&rip.rng) * 2 * engine.PI, engine.rng_f32(&rip.rng)
		out := (0.25 + 0.9 * k) * (0.5 + 0.8 * strength)
		d := &rip.drops[rip.next]
		rip.next = (rip.next + 1) % len(rip.drops)
		d^ = {
			pos = at + {engine.cos_f(a) * r * (0.3 + 0.7 * k), 0, engine.sin_f(a) * r * (0.3 + 0.7 * k)},
			vel = {engine.cos_f(a) * out, up * (0.35 + 0.65 * engine.rng_f32(&rip.rng)) * (1.1 - 0.5 * k), engine.sin_f(a) * out},
			life = 0.55 + 0.5 * engine.rng_f32(&rip.rng), size = (0.018 + 0.045 * engine.rng_f32(&rip.rng) * engine.rng_f32(&rip.rng)) * (0.7 + 0.5 * min(strength, 2)),
		}
	}
}

@(private)
ripples_init :: proc() {
	for &r in rip.rt {
		r = target_make(RIPPLE_RES, RIPPLE_RES, .UNCOMPRESSED_R16G16B16A16, false)
		rl.BeginTextureMode(r)
		rl.ClearBackground({0, 0, 0, 0})
		rl.EndTextureMode()
	}
}

@(private)
ripples_free :: proc() {
	for r in rip.rt { rlgl.UnloadTexture(r.texture.id); rlgl.UnloadFramebuffer(r.id) }
	rl.UnloadTexture(rip.dot)
	delete(rip.stamps)
}

@(private)
ripple_texture :: proc() -> u32 { return u32(rip.rt[rip.now].texture.id) }

@(private)
ripple_window :: proc() -> [4]f32 {
	return {f32(rip.corner.x) * RIPPLE_CELL, f32(rip.corner.y) * RIPPLE_CELL, 1 / RIPPLE_SIZE, 1.0 / RIPPLE_RES}
}

@(private)
ripples_step :: proc(dt, under: f32) {
	rip.owed = min(rip.owed + dt, 3 * STEP)
	for rip.owed >= STEP {
		rip.owed -= STEP
		want := [2]c.int{c.int(engine.floor_f(rip.focus.x / RIPPLE_CELL)) - RIPPLE_RES / 2, c.int(engine.floor_f(rip.focus.z / RIPPLE_CELL)) - RIPPLE_RES / 2}
		shift := want - rip.corner
		rip.corner = want
		p := &state.ripple
		set(p, "shift", shift)
		set(p, "rate", [2]f32{0.9945, 0.990})
		bind(.Ripple, ripple_texture())
		lastloc := c.int(Unit.Ripple)
		rl.SetShaderValue(p.shader, rl.GetShaderLocation(p.shader, "last"), &lastloc, .INT)
		into := 1 - rip.now
		rl.BeginTextureMode(rip.rt[into])
		rlgl.DisableColorBlend()
		fill(p, RIPPLE_RES, RIPPLE_RES)
		rlgl.EnableColorBlend()
		// stamps are added once, on the first step after they were asked for
		if len(rip.stamps) > 0 {
			q := &state.stamp
			rl.BeginBlendMode(.ADDITIVE)
			for st in rip.stamps {
				x := st.at.x / RIPPLE_CELL - f32(want.x)
				y := RIPPLE_RES - (st.at.z / RIPPLE_CELL - f32(want.y))
				set(q, "strength", [2]f32{st.push, st.foam})
				rl.BeginShaderMode(q.shader)
				s, c := engine.sin_f(st.yaw), engine.cos_f(st.yaw)
				hw, hl := max(st.half.x / RIPPLE_CELL, 1.2), max(st.half.y / RIPPLE_CELL, 1.2)
				rlgl.Begin(rlgl.QUADS)
				rlgl.Color4ub(255, 255, 255, 255)
				for v in ([4][2]f32{{-1, -1}, {-1, 1}, {1, 1}, {1, -1}}) {
					ox, oz := v.x * hw * c + v.y * hl * s, -v.x * hw * s + v.y * hl * c
					rlgl.TexCoord2f(v.x * 0.5 + 0.5, v.y * 0.5 + 0.5)
					rlgl.Vertex2f(x + ox, y - oz)
				}
				rlgl.End()
				rl.EndShaderMode()
			}
			rl.EndBlendMode()
			clear(&rip.stamps)
		}
		rl.EndTextureMode()
		rip.now = into
	}
}

// ---- spray -------------------------------------------------------------------------------

@(private)
spray_init :: proc() {
	img := rl.GenImageGradientRadial(32, 32, 0.1, rl.WHITE, {255, 255, 255, 0})
	rip.dot = rl.LoadTextureFromImage(img)
	rl.UnloadImage(img)
	engine.rng_seed(&rip.rng, 77)
}

@(private)
spray_step :: proc(dt: f32) {
	for &d in rip.drops {
		if d.life <= 0 { continue }
		d.age += dt
		d.vel.y -= 9.8 * dt
		d.vel *= 1 - 0.8 * dt
		d.pos += d.vel * dt
		if d.age >= d.life || (d.vel.y < 0 && d.pos.y < height(d.pos.x, d.pos.z)) { d.life = 0 }
	}
}

@(private)
spray_draw :: proc(view: rl.Camera3D) {
	rlgl.DisableDepthMask()
	for d in rip.drops {
		if d.life <= 0 { continue }
		k := d.age / d.life
		// stretched along its flight, fading as it breaks up
		size := d.size * (0.8 + 1.4 * k)
		rl.DrawBillboardPro(view, rip.dot, {0, 0, 32, 32}, d.pos, {0, 1, 0}, {size, size * (1 + 0.16 * abs(d.vel.y))}, {size, size} * 0.5, 0, {236, 246, 248, u8(225 * (1 - k * k))})
	}
	rlgl.DrawRenderBatchActive()
	rlgl.EnableDepthMask()
}
