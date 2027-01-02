// game/fx/tracer — bullets, and the streak of light each one draws.
//
// A `fx.tracer` is a child of the weapon at socket.muzzle. `fire` launches real projectiles:
// they leave the muzzle at the weapon's own velocity, drop with gravity, and hit whatever is
// in the way when they get there (core.hit_segment). The mark and the sound therefore happen
// on arrival, not when the trigger is pulled, and every round in a burst has its own streak.
//
// The line of fire comes from the shooter (player.shot): the barrel is turned toward the
// point under the crosshair and raised for the distance the sights are zeroed to.
package fx

import rl "vendor:raylib"
import rlgl "vendor:raylib/rlgl"
import "core:strings"

import config "../../config"
import core "../../core"
import water "../../water"
import engine "../../engine"
import player "../player"

FX_TRACER :: "fx.tracer"

@(private)
BULLETS :: 96 // per weapon: 1100 rpm for a 2 s flight, or several shotgun shells

Bullet :: struct {
	pos, vel:  rl.Vector3,
	from:      rl.Vector3, // tail may not reach behind this
	tail:      rl.Vector3,
	age:       f32,
	state:     enum { Free, Flying, Landed }, // Landed: draw the last stretch once, then free
	glow:      f32,
}

Tracer_Fx :: struct {
	items:   [BULLETS]Bullet,
	next:    int,
	rng:     engine.Rng,
	shooter: rawptr,
}

@(private)
tracer_vtable := core.Object_VTable{
	update  = fx_tracer_update,
	draw    = fx_tracer_draw,
	destroy = fx_tracer_destroy,
	fire    = fx_tracer_fire,
}

@(private)
fx_tracer_spawn :: proc(prefab: ^core.Prefab, local: core.Transform) -> ^core.Object {
	f := new(Tracer_Fx)
	engine.rng_seed(&f.rng, u64(uintptr(f)) ~ 0x2545F4914F6CDD1D)
	o := new(core.Object)
	o^ = core.Object{
		classname = FX_TRACER,
		prefab    = prefab,
		vtable    = &tracer_vtable,
		payload   = f,
		transform = local,
	}
	return o
}

@(private)
fx_tracer_destroy :: proc(o: ^core.Object) {
	free(o.payload)
	free(o)
}

@(private)
tracer_color :: proc(csv: string) -> rl.Color {
	rest := csv
	rgb := [3]int{255, 190, 90}
	i := 0
	for part in strings.split_iterator(&rest, ",") {
		if i >= 3 { break }
		v := 0
		for ch in part { if ch >= '0' && ch <= '9' { v = v * 10 + int(ch - '0') } }
		rgb[i] = clamp(v, 0, 255)
		i += 1
	}
	return rl.Color{u8(rgb[0]), u8(rgb[1]), u8(rgb[2]), 255}
}

// Direction that puts a bullet leaving `from` on the line of sight to `target` at the zero.
aim_direction :: proc(from, target: rl.Vector3, velocity, zero: f32) -> rl.Vector3 {
	d := target - from
	dist := rl.Vector3Length(d)
	if dist < 0.01 { return {0, 0, 1} }
	dir := d / dist
	t := zero / velocity
	// over the zero distance gravity takes 1/2 g t^2; start that much higher
	return rl.Vector3Normalize(dir + {0, 0.5 * config.BULLET_GRAVITY * t * t / zero, 0})
}

@(private)
fx_tracer_fire :: proc(o: ^core.Object, actor: ^core.Object) {
	f := (^Tracer_Fx)(o.payload)
	gun := o.parent
	muzzle := core.object_world_transform(o)
	start := muzzle.position
	target := start + core.quat_rotate(muzzle.rotation, {0, 0, 1}) * 300
	spread, zero, pattern: f32 = 0, 100, 1.6
	f.shooter = nil
	if actor != nil && actor.payload != nil {
		pl := (^player.Player)(actor.payload)
		f.shooter = pl
		target, spread, zero, pattern = pl.shot.target, pl.shot.spread, pl.shot.zero, pl.shot.pattern
		// something between the chest and the muzzle: the bullet must not start beyond it
		chest := pl.render_pos + {0, 1.3 if pl.stance != .Prone else 0.3, 0}
		if h := core.hit_segment(chest, start, pl); h.hit { start = h.position + h.normal * 0.02 }
	}
	velocity := max(50, core.object_param_f32(gun, "velocity", 800))
	pellets := int(core.object_param_f32(gun, "pellets", 1))
	dir := aim_direction(start, target, velocity, max(zero, 25))
	dir = scatter(&f.rng, dir, spread)
	for _ in 0 ..< max(pellets, 1) {
		d := scatter(&f.rng, dir, pattern) if pellets > 1 else dir
		b := &f.items[f.next]
		f.next = (f.next + 1) % BULLETS
		b^ = Bullet{pos = start, tail = start, from = start, vel = d * velocity, state = .Flying}
		b.glow = (0.45 if core.object_tag(gun, "suppressed") else 1) * (0.35 if pellets > 1 else 1)
	}
}

// A random direction within `degrees` of dir, denser toward the middle.
@(private)
scatter :: proc(r: ^engine.Rng, dir: rl.Vector3, degrees: f32) -> rl.Vector3 {
	if degrees <= 0 { return dir }
	side := rl.Vector3Normalize(rl.Vector3CrossProduct(dir, {0, 1, 0} if abs(dir.y) < 0.95 else rl.Vector3{1, 0, 0}))
	up := rl.Vector3CrossProduct(side, dir)
	a := engine.rng_range(r, 0, 6.2831853)
	q := engine.rng_f32(r) * degrees * engine.DEG2RAD * 0.5
	return rl.Vector3Normalize(dir + side * (engine.cos_f(a) * q) + up * (engine.sin_f(a) * q))
}

@(private)
fx_tracer_update :: proc(o: ^core.Object, dt: f32) {
	f := (^Tracer_Fx)(o.payload)
	max_range := core.object_param_f32(o, "max_range", 1200)
	for &b in f.items {
		if b.state == .Landed { b.state = .Free } // it has been drawn arriving
		if b.state != .Flying { continue }
		// The world is only asked about the stretch covered this frame.
		vel := b.vel - {0, config.BULLET_GRAVITY * dt, 0}
		next := b.pos + (b.vel + vel) * 0.5 * dt
		b.age += dt
		b.tail = b.pos
		if h := core.hit_segment(b.pos, next, f.shooter); h.hit {
			b.pos = h.position
			b.state = .Landed
			core.object_impact_tree(o.parent, h)
			continue
		}
		if next.y < 12 && water.on() { // no wave is taller
			if y := water.height(next.x, next.z); next.y < y {
				k := clamp((b.pos.y - y) / max(b.pos.y - next.y, 0.01), 0, 1)
				b.pos += (next - b.pos) * k
				b.state = .Landed
				if k > 0 { water.splash(b.pos.x, b.pos.z, 0.14) }
				continue
			}
		}
		b.pos, b.vel = next, vel
		if rl.Vector3Distance(b.from, b.pos) > max_range || b.age > 4 { b.state = .Free }
	}
}

// Each streak is a strip that always faces the camera: an orange body and a thin hot core. It keeps a minimum width on screen, so a round is
// still a bright speck when it is 400 m out, and it covers what the bullet flew since the
// last frame, so there are no gaps between frames at any frame rate.
@(private)
fx_tracer_draw :: proc(o: ^core.Object) {
	f := (^Tracer_Fx)(o.payload)
	if engine.lighting_shadow_active() { return }
	any := false
	for b in f.items { if b.state != .Free { any = true; break } }
	if !any { return }
	cam := engine.camera_active()
	col := tracer_color(core.object_param(o, "color", "255,190,90"))
	radius := core.object_param_f32(o, "radius", 0.012)
	length := core.object_param_f32(o, "length", 9)
	pixel := 2 * engine.sin_f(cam.fovy * 0.5 * engine.DEG2RAD) / f32(max(rl.GetScreenHeight(), 1)) // world size of a pixel at 1 m

	rlgl.DrawRenderBatchActive()
	rlgl.DisableDepthMask()
	for pass in 0 ..< 2 {
	// the body is laid over the picture so it stays orange against a bright sky; the core adds light
	rl.BeginBlendMode(.ALPHA if pass == 0 else .ADDITIVE)
	for &b in f.items {
		if b.state == .Free { continue }
		dir := rl.Vector3Normalize(b.vel)
		tail := b.pos - dir * max(length, rl.Vector3Distance(b.pos, b.tail))
		if rl.Vector3DotProduct(tail - b.from, dir) < 0 { tail = b.from }
		if pass == 0 {
			strip(cam.position, tail, b.pos, radius * 2.8, pixel * 2.9, {col.r, col.g, col.b, u8(190 * b.glow)})
		} else {
			strip(cam.position, tail, b.pos, radius * 2.6, pixel * 2.4, {col.r, col.g, col.b, u8(70 * b.glow)})
			strip(cam.position, tail, b.pos, radius * 0.9, pixel * 1.0, {255, 236, 190, u8(235 * b.glow)})
		}
	}
	rl.EndBlendMode()
	}
	rlgl.EnableDepthMask()
}

@(private)
strip :: proc(eye, a, b: rl.Vector3, radius, min_width: f32, col: rl.Color) {
	side :: proc(eye, at, along: rl.Vector3, radius, min_width: f32) -> rl.Vector3 {
		to := at - eye
		s := rl.Vector3CrossProduct(along, to)
		if rl.Vector3Length(s) < 0.0001 { s = rl.Vector3CrossProduct(along, {0, 1, 0}) }
		return rl.Vector3Normalize(s) * max(radius, min_width * rl.Vector3Length(to))
	}
	along := b - a
	if rl.Vector3Length(along) < 0.001 { return }
	// seen end-on (your own shots down the sights) a strip has no area: show the round itself
	sa, sb := side(eye, a, along, radius, min_width), side(eye, b, along, radius, min_width)
	rlgl.Begin(rlgl.QUADS)
	rlgl.Color4ub(col.r, col.g, col.b, 0) // tail fades out
	rlgl.Vertex3f(a.x - sa.x, a.y - sa.y, a.z - sa.z)
	rlgl.Vertex3f(a.x + sa.x, a.y + sa.y, a.z + sa.z)
	rlgl.Color4ub(col.r, col.g, col.b, col.a)
	rlgl.Vertex3f(b.x + sb.x, b.y + sb.y, b.z + sb.z)
	rlgl.Vertex3f(b.x - sb.x, b.y - sb.y, b.z - sb.z)
	up := rl.Vector3Normalize(rl.Vector3CrossProduct(sb, b - eye)) * rl.Vector3Length(sb)
	rlgl.Vertex3f(b.x - sb.x, b.y - sb.y, b.z - sb.z)
	rlgl.Vertex3f(b.x - up.x, b.y - up.y, b.z - up.z)
	rlgl.Vertex3f(b.x + sb.x, b.y + sb.y, b.z + sb.z)
	rlgl.Vertex3f(b.x + up.x, b.y + up.y, b.z + up.z)
	rlgl.End()
}

// ---- spent casings ------------------------------------------------------------------------
FX_CASING :: "fx.casing"

@(private)
CASINGS :: 24

Casing_Fx :: struct {
	items: [CASINGS]struct { pos, vel: rl.Vector3, spin, angle, age, floor: f32, live: bool },
	next:  int,
	rng:   engine.Rng,
}

@(private)
casing_vtable := core.Object_VTable{
	fire = fx_casing_fire,
	update = fx_casing_update,
	draw = fx_casing_draw,
	destroy = fx_tracer_destroy,
}

@(private)
fx_casing_spawn :: proc(prefab: ^core.Prefab, local: core.Transform) -> ^core.Object {
	f := new(Casing_Fx)
	engine.rng_seed(&f.rng, u64(uintptr(f)) ~ 0x94D049BB133111EB)
	o := new(core.Object)
	o^ = core.Object{classname = FX_CASING, prefab = prefab, vtable = &casing_vtable, payload = f, transform = local}
	return o
}

@(private)
fx_casing_fire :: proc(o: ^core.Object, actor: ^core.Object) {
	f := (^Casing_Fx)(o.payload)
	t := core.object_world_transform(o)
	c := &f.items[f.next]
	f.next = (f.next + 1) % CASINGS
	r := &f.rng
	v := rl.Vector3{-engine.rng_range(r, 2.0, 3.0), engine.rng_range(r, 1.0, 1.9), engine.rng_range(r, -0.5, 0.5)}
	c^ = {pos = t.position, vel = core.quat_rotate(t.rotation, v), spin = engine.rng_range(r, 15, 35), live = true}
	c.floor = core.terrain_height_at(core.hit_scene.terrain, t.position.x, t.position.z) + 0.006
	if actor != nil && actor.payload != nil { c.vel += (^player.Player)(actor.payload).velocity }
}

@(private)
fx_casing_update :: proc(o: ^core.Object, dt: f32) {
	f := (^Casing_Fx)(o.payload)
	for &c in f.items {
		if !c.live { continue }
		c.age += dt
		if c.age > 6 { c.live = false; continue }
		c.vel.y -= 9.81 * dt
		c.pos += c.vel * dt
		c.angle += c.spin * dt
		if c.pos.y < c.floor {
			c.pos.y = c.floor
			c.vel = {c.vel.x * 0.4, -c.vel.y * 0.3, c.vel.z * 0.4}
			c.spin *= 0.35
			if abs(c.vel.y) < 0.3 { c.vel = {}; c.spin = 0 }
		}
	}
}

@(private)
fx_casing_draw :: proc(o: ^core.Object) {
	f := (^Casing_Fx)(o.payload)
	k := core.object_param_f32(o, "size", 1) * 0.75
	for c in f.items {
		if !c.live { continue }
		d := rl.Vector3{engine.cos_f(c.angle), engine.sin_f(c.angle) if c.spin != 0 else 0, 0.4} * (0.014 * k)
		rl.DrawCylinderEx(c.pos - d, c.pos + d, 0.0048 * k, 0.0042 * k, 6, {158, 122, 58, 255})
	}
}
