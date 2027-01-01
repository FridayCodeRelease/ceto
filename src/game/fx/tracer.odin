// game/fx/tracer — bullet tracers + the shot raycast that drives decals/impact sounds.
//
// A `fx.tracer` is a child of the weapon (at socket.muzzle). On `fire` it traces the shot:
//   * local player: the ray is the active camera's centre line (third-person crosshair)
//   * other actors: the actor's eye + yaw/aim_pitch
//   * no actor: along the muzzle's own forward axis
// It raycasts the terrain heightfield (core.raycast_terrain), draws a short bright streak
// travelling from the muzzle to the hit point, and on a hit delivers a `Shot_Hit` to the
// weapon's fx subtree via core.object_impact_tree (decals, impact sounds, ...).
package fx

import rl "vendor:raylib"
import "core:strings"

import core "../../core"
import engine "../../engine"
import player "../player"

FX_TRACER :: "fx.tracer"

Tracer_Fx :: struct {
	start, end: rl.Vector3,
	age:        f32,
	active:     bool,
	drawn:      bool, // at least one frame's streak was rendered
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
}

@(private)
tracer_color :: proc(csv: string) -> rl.Color {
	parts := strings.split(csv, ",", context.temp_allocator)
	if len(parts) < 3 {
		return rl.Color{255, 226, 150, 255}
	}
	to8 :: proc(s: string) -> u8 {
		v := 0
		for ch in s {
			if ch >= '0' && ch <= '9' {
				v = v * 10 + int(ch - '0')
			}
		}
		return u8(clamp(v, 0, 255))
	}
	return rl.Color{to8(parts[0]), to8(parts[1]), to8(parts[2]), 255}
}

@(private)
fx_tracer_fire :: proc(o: ^core.Object, actor: ^core.Object) {
	f := (^Tracer_Fx)(o.payload)
	start := core.object_world_transform(o).position
	origin := start
	dir := rl.Vector3{0, 0, 1}
	terrain: core.Terrain_Query
	pl: ^player.Player = nil
	if actor != nil && actor.payload != nil {
		pl = (^player.Player)(actor.payload)
	}

	if pl != nil {
		terrain = pl.terrain
		if pl.is_local {
			cam := engine.camera_active()
			d := cam.target - cam.position
			if rl.Vector3Length(d) > 0.0001 {
				origin = cam.position
				dir = rl.Vector3Normalize(d)
			}
		} else {
			p := clamp(pl.aim_pitch, -1.2, 0.9)
			origin = pl.render_pos + rl.Vector3{0, 1.42, 0}
			dir = rl.Vector3{
				engine.sin_f(pl.yaw) * engine.cos_f(p),
				engine.sin_f(p),
				engine.cos_f(pl.yaw) * engine.cos_f(p),
			}
		}
	} else {
		wt := core.object_world_transform(o)
		dir = core.quat_rotate(wt.rotation, rl.Vector3{0, 0, 1})
	}

	max_range := core.object_param_f32(o, "max_range", 320)
	hit := core.raycast_terrain(terrain, origin, dir, max_range)
	end := origin + dir * max_range
	if hit.hit {
		end = hit.position
	}

	f.start = start
	f.end = end
	f.age = 0
	f.active = true
	f.drawn = false

	if hit.hit {
		core.object_impact_tree(o.parent, hit)
	}
}

@(private)
fx_tracer_update :: proc(o: ^core.Object, dt: f32) {
	f := (^Tracer_Fx)(o.payload)
	if !f.active {
		return
	}
	f.age += dt
	dist := rl.Vector3Distance(f.start, f.end)
	speed := max(1, core.object_param_f32(o, "speed", 420))
	length := core.object_param_f32(o, "length", 5)
	if speed*f.age - length >= dist && f.drawn {
		f.active = false
	}
}

@(private)
fx_tracer_draw :: proc(o: ^core.Object) {
	f := (^Tracer_Fx)(o.payload)
	if !f.active || engine.lighting_shadow_active() {
		return
	}
	dist := rl.Vector3Distance(f.start, f.end)
	if dist < 0.01 {
		return
	}
	speed := max(1, core.object_param_f32(o, "speed", 420))
	length := core.object_param_f32(o, "length", 5)
	radius := core.object_param_f32(o, "radius", 0.015)
	col := tracer_color(core.object_param(o, "color", "255,226,150"))

	travel := speed * f.age
	if !f.drawn {
		travel = min(travel, dist) // very low fps can step past the whole flight
	}
	head_t := clamp(travel, 0, dist)
	tail_t := clamp(travel - length, 0, dist)
	if head_t - tail_t < 0.002 {
		return
	}
	f.drawn = true
	head := f.start + (f.end - f.start) * (head_t / dist)
	tail := f.start + (f.end - f.start) * (tail_t / dist)
	rl.DrawCylinderEx(tail, head, radius, radius, 6, col)
}
