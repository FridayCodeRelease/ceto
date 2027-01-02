// game/vehicle — driveable vehicles (classname "vehicle.base").
//
// A vehicle prefab carries its tuning (`max_speed`, `accel`, `turn_rate`, ...), its seat
// sockets (`socket.seat.driver`, `socket.seat.passenger1`, ...) and sound/clip names. The
// object steps its kinematics through the renderer-free `sim.vehicle_step` (shared shape with
// the rest of the sim so a server can step the same code later), carries one local rider on
// the seat socket, and drives its engine/ambient loops through engine.audio.
package vehicle

import rl "vendor:raylib"
import core "../../core"
import engine "../../engine"
import player "../player"
import sim "../../sim"
import water "../../water"

VEHICLE :: "vehicle.base"
MAX_SEATS :: 4

Seat :: struct {
	xf:   core.Transform,
	clip: string,
}

Vehicle :: struct {
	prefab:    ^core.Prefab,
	state:     sim.Vehicle_State,
	tune:      sim.Vehicle_Tune,
	seats:     [MAX_SEATS]Seat,
	seat_count: int,
	rider:     ^player.Player,
	seat_idx:  int,
	throttle:  f32,
	steer_in:  f32,
	boost:     bool,
	// sounds (empty = none)
	snd_idle, snd_engine, snd_ambient, snd_start, snd_horn: string,
	engine_key, ambient_key, idle_key: uintptr,
	started:   bool,
}

vehicle_register :: proc(reg: ^core.Registry) {
	core.registry_register(reg, VEHICLE, vehicle_spawn)
}

@(private)
vehicle_vtable := core.Object_VTable{
	update  = vehicle_update,
	draw    = vehicle_draw,
	interact = vehicle_interact,
	prompt  = vehicle_prompt,
	display_name = vehicle_name,
	destroy = vehicle_destroy,
}

@(private)
vehicle_spawn :: proc(prefab: ^core.Prefab, local: core.Transform) -> ^core.Object {
	v := new(Vehicle)
	v.prefab = prefab
	v.state = sim.Vehicle_State{
		pos  = sim.Vec3{local.position.x, local.position.y, local.position.z},
		yaw  = core.quat_yaw(local.rotation),
	}
	boat := core.prefab_param(prefab, "drive", "car") == "boat"
	v.tune = sim.Vehicle_Tune{
		max_speed = core.prefab_param_f32(prefab, "max_speed", 22),
		accel     = core.prefab_param_f32(prefab, "accel", 6),
		turn_rate = core.prefab_param_f32(prefab, "turn_rate", 1.3),
		reverse   = core.prefab_param_f32(prefab, "reverse", 0.35),
		drag      = core.prefab_param_f32(prefab, "drag", 1.2),
		boat      = boat,
		float_y   = core.prefab_param_f32(prefab, "float_y", 0),
	}
	clips := core.prefab_param(prefab, "seat_clips", "")
	for s in prefab.sockets {
		if len(s.name) < 11 || s.name[:11] != "socket.seat" { continue }
		if v.seat_count >= MAX_SEATS { break }
		v.seats[v.seat_count] = Seat{xf = s.transform, clip = nth_csv(clips, v.seat_count)}
		v.seat_count += 1
	}
	v.snd_idle    = core.prefab_param(prefab, "engine_idle", "")
	v.snd_engine  = core.prefab_param(prefab, "engine", "")
	v.snd_ambient = core.prefab_param(prefab, "ambient", "")
	v.snd_start   = core.prefab_param(prefab, "start", "")
	v.snd_horn    = core.prefab_param(prefab, "horn", "")

	o := new(core.Object)
	o^ = core.Object{
		classname = VEHICLE,
		prefab    = prefab,
		vtable    = &vehicle_vtable,
		payload   = v,
		transform = local,
		solid     = true, // bullets stop on the hull
	}
	key := uintptr(o)
	v.engine_key = key
	v.ambient_key = key ~ 0x10000
	v.idle_key = key ~ 0x20000
	return o
}

@(private)
vehicle_destroy :: proc(o: ^core.Object) {
	engine.audio_loop_stop(uintptr(o))
	engine.audio_loop_stop(uintptr(o) ~ 0x10000)
	engine.audio_loop_stop(uintptr(o) ~ 0x20000)
	free(o.payload)
}

@(private)
nth_csv :: proc(csv: string, idx: int) -> string {
	start, n := 0, 0
	for i in 0 ..= len(csv) {
		if i == len(csv) || csv[i] == ',' {
			if n == idx { return trim(csv[start:i]) }
			n += 1
			start = i + 1
		}
	}
	return ""
}

@(private)
trim :: proc(s: string) -> string {
	a, b := 0, len(s)
	for a < b && (s[a] == ' ' || s[a] == '\t') { a += 1 }
	for b > a && (s[b - 1] == ' ' || s[b - 1] == '\t' || s[b - 1] == '\r' || s[b - 1] == '\n') { b -= 1 }
	return s[a:b]
}

@(private)
vehicle_name :: proc(o: ^core.Object) -> string {
	v := (^Vehicle)(o.payload)
	return core.prefab_param(v.prefab, "item_name", v.prefab.name)
}

// ---- rendering ----------------------------------------------------------------
@(private)
vehicle_draw :: proc(o: ^core.Object) {
	v := (^Vehicle)(o.payload)
	if v.prefab == nil || !v.prefab.loaded { return }
	core.draw_model(v.prefab.model, core.object_world_transform(o), rl.WHITE)
}

// ---- interaction --------------------------------------------------------------
@(private)
vehicle_free_seat :: proc(v: ^Vehicle) -> int {
	if v.rider == nil { return 0 }
	return -1
}

@(private)
vehicle_prompt :: proc(o: ^core.Object, actor: ^core.Object) -> core.Interact_Prompt {
	v := (^Vehicle)(o.payload)
	if actor == nil || actor.payload == nil { return {} }
	pl := (^player.Player)(actor.payload)
	range := core.object_param_f32(o, "interact_range", 3.2)
	if pl.vehicle_obj == o {
		return core.Interact_Prompt{verb = "EXIT", range = range, offset = 1.2, ok = true}
	}
	if pl.vehicle_obj != nil { return {} }
	if vehicle_free_seat(v) < 0 { return {} }
	verb := "DRIVE" if v.rider == nil else "RIDE"
	return core.Interact_Prompt{verb = verb, range = range, offset = core.object_param_f32(o, "prompt_height", 1.4), ok = true}
}

@(private)
vehicle_interact :: proc(o: ^core.Object, actor: ^core.Object) -> bool {
	if actor == nil || actor.payload == nil { return false }
	pl := (^player.Player)(actor.payload)
	if pl.vehicle_obj == o {
		vehicle_exit(o, pl)
		return true
	}
	if pl.vehicle_obj != nil { return false }
	return vehicle_enter(o, pl)
}

// vehicle_enter seats a player on the first free seat (driver first).
vehicle_enter :: proc(o: ^core.Object, pl: ^player.Player) -> bool {
	v := (^Vehicle)(o.payload)
	if v == nil || pl == nil || pl.vehicle_obj != nil { return false }
	idx := vehicle_free_seat(v)
	if idx < 0 { return false }
	v.rider = pl
	v.seat_idx = idx
	pl.vehicle_obj = o
	pl.vehicle_seat = idx
	pl.vehicle_driver = idx == 0
	pl.ride_clip = v.seats[idx].clip
	pl.action = .None
	pl.action_t = 0
	pl.sights = false
	pl.aiming = false
	pl.mantle = {}
	pl.velocity = {}
	vehicle_place_rider(o, v)
	if !v.started && len(v.snd_start) > 0 {
		engine.audio_play(v.snd_start, 0.55, 1)
		v.started = true
	}
	return true
}

// vehicle_exit puts the rider down beside the vehicle.
vehicle_exit :: proc(o: ^core.Object, pl: ^player.Player) {
	v := (^Vehicle)(o.payload)
	if v == nil || v.rider != pl { return }
	wt := core.object_world_transform(o)
	// side offset: character's left is +X at yaw 0
	side := core.quat_rotate(wt.rotation, rl.Vector3{1.6, 0, 0})
	px := v.state.pos.x + side.x
	pz := v.state.pos.z + side.z
	gh := core.terrain_height_at(pl.terrain, px, pz)
	pl.position = {px, gh, pz}
	pl.render_pos = pl.position
	pl.last_pos = pl.position
	pl.velocity = {}
	pl.yaw = v.state.yaw
	pl.grounded = true
	pl.land_t = 1
	pl.vehicle_obj = nil
	pl.vehicle_seat = 0
	pl.vehicle_driver = false
	pl.ride_clip = ""
	v.rider = nil
	v.seat_idx = 0
	v.state.speed = 0
	v.throttle = 0
	v.steer_in = 0
	engine.audio_loop_stop(v.engine_key)
	engine.audio_loop_stop(v.ambient_key)
	engine.audio_loop_stop(v.idle_key)
}

// vehicle_drive_input is the driver's intent for this frame (-1..1 throttle / steer).
vehicle_drive_input :: proc(o: ^core.Object, throttle, steer: f32, boost := false) {
	v := (^Vehicle)(o.payload)
	if v != nil {
		v.throttle = clamp(throttle, -1, 1)
		v.steer_in = clamp(steer, -1, 1)
		v.boost = boost
	}
}

@(private)
vehicle_place_rider :: proc(o: ^core.Object, v: ^Vehicle) {
	pl := v.rider
	if pl == nil { return }
	wt := core.object_world_transform(o)
	seat := v.seats[v.seat_idx].xf
	pos := core.transform_point(wt, seat.position)
	pl.position = pos
	pl.render_pos = pos
	pl.last_pos = pos
	pl.yaw = v.state.yaw + core.quat_yaw(seat.rotation)
	pl.grounded = true
	pl.land_t = 1
	pl.velocity = {engine.sin_f(pl.yaw) * v.state.speed, 0, engine.cos_f(pl.yaw) * v.state.speed}
}

// ---- per-frame update (object transform, rider follow, engine audio) -----------
@(private)
vehicle_update :: proc(o: ^core.Object, dt: f32) {
	v := (^Vehicle)(o.payload)
	st := &v.state
	// pose the hull (yaw + slope tilt; boats stay flat)
	rot := core.quat_from_yaw(st.yaw) * engine.quat_axis({1, 0, 0}, st.pitch) * engine.quat_axis({0, 0, 1}, st.roll)
	o.transform = core.Transform{position = {st.pos.x, st.pos.y, st.pos.z}, rotation = rot, scale = 1}
	if v.rider != nil {
		vehicle_place_rider(o, v)
		// engine: revs come from the throttle first, then speed; holding W sounds busy even
		// while standing still, and Shift (boost) pushes it higher. Idle only when coasting.
		speed_n := clamp(abs(st.speed) / max(v.tune.max_speed, 0.1), 0, 1)
		thr := abs(v.throttle)
		rev := clamp(thr * 0.60 + speed_n * 0.55 + (0.28 if v.boost && thr > 0.05 else 0), 0, 1.4)
		if len(v.snd_engine) > 0 {
			engine.audio_loop(v.engine_key, v.snd_engine, 0.14 + 0.46 * min(rev, 1.2), 0.68 + 1.55 * rev)
		}
		if len(v.snd_idle) > 0 {
			engine.audio_loop(v.idle_key, v.snd_idle, 0.45 * clamp(1 - rev * 1.7, 0, 1), 0.95 + 0.12 * rev)
		}
		if len(v.snd_ambient) > 0 {
			engine.audio_loop(v.ambient_key, v.snd_ambient, 0.14 + 0.38 * speed_n + 0.08 * min(rev, 1), 0.9 + 0.35 * speed_n)
		}
	}
	// wake: push the water aside at the bow and churn white behind (boats only)
	if v.tune.boat && water.on() && abs(st.speed) > 0.6 {
		fx, fz := engine.sin_f(st.yaw), engine.cos_f(st.yaw)
		at := rl.Vector3{st.pos.x, st.pos.y, st.pos.z}
		dir := rl.Vector3{fx, 0, fz}
		k := min(abs(st.speed) / 6, 1.5)
		water.disturb(at + dir * 2.0, 0.9, 1.9, st.yaw, -0.012 * k, 0.02 * k)
		water.disturb(at - dir * 3.5, 0.5, 0.7, st.yaw, 0.006 * k, 0.16 * k)
	}
}

// ---- fixed step ----------------------------------------------------------------
// vehicles_step advances every vehicle one fixed sim step. `terrain` is the level's ground.
vehicles_step :: proc(ents: ^core.Entities, terrain: core.Terrain_Query, dt: f32) {
	height_at :: proc(ctx: rawptr, x, z: f32) -> f32 { return core.terrain_height_at((^core.Terrain_Query)(ctx)^, x, z) }
	normal_y :: proc(ctx: rawptr, x, z: f32) -> f32 { return core.terrain_normal_at((^core.Terrain_Query)(ctx)^, x, z).y }
	tq := terrain
	procs := sim.Terrain_Procs{ctx = &tq, height_at = height_at, normal_y = normal_y}
	for o in ents.items {
		if o == nil || o.classname != VEHICLE { continue }
		v := (^Vehicle)(o.payload)
		throttle, steer: f32 = 0, 0
		if v.rider != nil && v.rider.vehicle_driver {
			throttle, steer = v.throttle, v.steer_in
		}
		tune := v.tune
		if v.boost && throttle > 0.05 {
			tune.max_speed *= 1.35 // Shift: a little extra top end and push
			tune.accel *= 1.35
		}
		if throttle != 0 || v.state.speed != 0 || v.state.steer != 0 || (v.tune.boat && water.on()) {
			prev := v.state.pos
			sim.vehicle_step(&v.state, tune, procs, throttle, steer, dt)
			// ---- collision: the hull sweeps from where it was to where it wants to be ----
			if v.state.pos.x != prev.x || v.state.pos.z != prev.z {
				blocked := false
				if !v.tune.boat && water.on() {
					// cars do not swim: deep water stops them
					bed := procs.height_at(procs.ctx, v.state.pos.x, v.state.pos.z)
					if water.height(v.state.pos.x, v.state.pos.z) - bed > 0.85 { blocked = true }
				}
				if !blocked {
					HULL_H := f32(0.7)
					a := rl.Vector3{prev.x, prev.y + HULL_H, prev.z}
					b := rl.Vector3{v.state.pos.x, v.state.pos.y + HULL_H, v.state.pos.z}
					seg := rl.Vector3Distance(a, b)
					h := core.hit_segment(a, b, nil, o)
					if h.hit && h.distance < seg {
						// stop short of whatever we ran into (terrain cliff, rock, prop, car)
						t := clamp((h.distance - 0.35) / max(seg, 0.001), 0, 1)
						v.state.pos.x = prev.x + (v.state.pos.x - prev.x) * t
						v.state.pos.z = prev.z + (v.state.pos.z - prev.z) * t
						blocked = true
					}
				}
				if blocked {
					v.state.speed = -v.state.speed * 0.12 // a small bump back
					if abs(v.state.speed) < 0.3 { v.state.speed = 0 }
				}
			}
		}
		// boats ride the real sea surface: height + slope tilt from the waves
		if v.tune.boat && water.on() {
			st := &v.state
			fx, fz := engine.sin_f(st.yaw), engine.cos_f(st.yaw)
			rx, rz := fz, -fx
			h0 := water.height(st.pos.x, st.pos.z)
			hf := water.height(st.pos.x + fx * 2.2, st.pos.z + fz * 2.2)
			hb := water.height(st.pos.x - fx * 2.2, st.pos.z - fz * 2.2)
			hl := water.height(st.pos.x + rx * 0.9, st.pos.z + rz * 0.9)
			hr := water.height(st.pos.x - rx * 0.9, st.pos.z - rz * 0.9)
			k := clamp(6 * dt, 0, 1)
			st.pos.y += (h0 - st.pos.y) * k
			st.pitch += (engine.atan2_f(hb - hf, 4.4) - st.pitch) * k
			st.roll += (engine.atan2_f(hl - hr, 1.8) - st.roll) * k
		}
	}
}

// vehicles_sync_riders keeps seated players glued to their seats after the fixed steps.
vehicles_sync_riders :: proc(ents: ^core.Entities) {
	for o in ents.items {
		if o == nil || o.classname != VEHICLE { continue }
		v := (^Vehicle)(o.payload)
		if v.rider != nil { vehicle_place_rider(o, v) }
	}
}

