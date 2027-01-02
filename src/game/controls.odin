// game/controls — what the player's inputs mean, once per rendered frame.
//
// Shared by the game and the animation test bed, so the bed tests the real thing.
//   right mouse   hold = shoulder aim, tap = down the sights (tap again to leave)
//   left mouse    fire; automatics keep going while it is held
//   shift in the sights = hold breath · B fire mode · Page Up/Down sight distance
package game

import rl "vendor:raylib"
import engine "../engine"
import core "../core"
import config "../config"
import player "player"
import objects "objects"
import inventory "inventory"
import vehicle "vehicle"

Controls :: struct {
	swim_slot: player.Slot, // in hand when the water got too deep
	settings:   Settings,
	aim_held:   f32, // how long the aim button has been down
	want_sights: bool, // survives a reload or a weapon swap
	reloading:  bool,
	gun:        ^core.Object, // the weapon the state below belongs to
	fire_cool:  f32, // seconds until the next shot; negative = time owed
	burst_left: int,
	// recoil
	kick:       rl.Vector2, // view kick still to be delivered (yaw, pitch), radians
	settle:     f32,        // share that will spring back
	shots:      f32,        // in this spray
	since_shot: f32,
	side_bias:  f32,
	rng:        engine.Rng,
	// sights
	sway_t:     f32,
	breath:     f32, // seconds of held breath used
	holding:    bool,
	winded:     bool,
	hold_zoom:  f32,
}

controls_init :: proc(ct: ^Controls) {
	ct.settings = settings_load()
	engine.rng_seed(&ct.rng, 0x1F2E3D4C5B6A7988)
}

// controls_fit tells the animation how the gun in this player's hands is built. Remote
// players need it too, so it is separate from the local input handling.
controls_fit :: proc(p: ^player.Player) {
	w := &p.weapon.fit
	g := objects.item_of(p.right_hand)
	if g == nil || g.kind != .Weapon { return }
	w.butt_z = core.prefab_param_f32(g.prefab, "butt_z", -0.27)
	w.reload_time = g.stats.reload_time
	w.foregrip = false
	if f := g.fitted[.Grip]; f != nil { w.foregrip = objects.item_of(f).prefab.name != "item.grip_angled" }
	w.eye = {
		core.prefab_param_f32(g.prefab, "sight_x", 0), core.prefab_param_f32(g.prefab, "sight_y", 0.12),
		core.prefab_param_f32(g.prefab, "sight_z", -0.2),
	}
	if s := g.fitted[.Sight]; s != nil {
		if e := core.prefab_socket(s.prefab, "socket.eye"); e != nil {
			w.eye = core.transform_point(s.transform, e.transform.position)
		}
	}
	p.ads_rate = g.stats.ads_rate
	// the magazine is in the other hand for the middle of a reload
	out := false
	if p.action == .Reload {
		u := p.action_t / max(g.stats.reload_time, 0.1)
		out = u > 0.25 && u < 0.60
	}
	core.object_tag_set(p.right_hand, "magout", out)
}

controls_update :: proc(ct: ^Controls, p: ^player.Player, cam: ^engine.ThirdPersonCamera, inp: engine.Input, dt: f32) {
	gun := objects.item_of(p.right_hand)
	armed := player.player_armed(p) && objects.pickup_is_firearm(p.right_hand)
	zoom := gun.stats.zoom if armed else 1
	engine.camera_set_free_look(cam, inp.free_look && !p.aiming)
	cam.sens = settings_sens(ct.settings, p.aiming, p.sights, zoom)
	cam.vert = ct.settings.vertical
	if p.sights && zoom > 1 { cam.sens *= 1 / (zoom * hold_zoom_or_one(ct)) }
	engine.camera_orbit(cam, inp.mouse_delta)
	mode := player.player_locomotion(p)
	caps := player.player_caps(p)
	// ---- riding a vehicle: the inputs drive it instead of the body ----
	if mode == .Vehicle {
		// scroll wheel pulls the chase camera back a little (1x .. 2x)
		cam.dist_scale = clamp(cam.dist_scale - f32(inp.wheel) * 0.12, 1.0, 2.0)
		if p.vehicle_driver {
			vehicle.vehicle_drive_input(p.vehicle_obj, inp.move.y, inp.move.x, inp.run)
		} else {
			vehicle.vehicle_drive_input(p.vehicle_obj, 0, 0, false)
		}
		p.sights = false
		p.aiming = false
		if p.action != .None { p.action = .None }
		return
	}
	cam.dist_scale = 1 // on foot: default chase distance
	player.player_select_stance(p, inp)
	if caps.slots { slots_update(p, inp) }
	// both hands are busy swimming: put the weapon away, and take it out again on the beach
	if mode == .Swim && p.select != .None {
		was := p.select
		player.player_select(p, .None)
		ct.swim_slot = was
	} else if mode != .Swim && ct.swim_slot != .None && p.grounded {
		player.player_select(p, ct.swim_slot)
		ct.swim_slot = .None
	}
	if p.right_hand != ct.gun { // a different weapon: nothing carries over
		ct.gun = p.right_hand
		ct.fire_cool, ct.burst_left, ct.shots = 0, 0, 0
		ct.reloading = false
	}
	busy := !caps.fire || p.action == .Reload || p.mantle.phase != .None || player.player_swapping(p)

	// ---- aim ----
	if caps.aim {
		if inp.secondary_down {
			if inp.secondary_pressed { ct.aim_held = 0 }
			ct.aim_held += dt
		} else if ct.aim_held > 0 {
			if ct.aim_held < config.AIM_TAP_TIME && armed { ct.want_sights = !ct.want_sights }
			ct.aim_held = 0
		}
		holding_aim := inp.secondary_down && ct.aim_held > config.AIM_TAP_TIME
		moving := inp.move != {}
		if !armed || holding_aim || (inp.run && moving && !p.sights) || p.mantle.phase != .None { ct.want_sights = false }
		p.sights = ct.want_sights && !busy
		p.aiming = armed && !busy && (inp.secondary_down || p.sights)
	} else {
		ct.aim_held = 0
		ct.want_sights = false
		p.sights = false
		p.aiming = false
	}

	// ---- peek ----
	p.lean_wish = inp.peek if caps.peek && p.stance != .Prone && p.mantle.phase == .None && p.gait != .Sprint else 0
	lean_update(p, dt)

	// ---- gait ----
	p.gait = .Run
	if inp.walk { p.gait = .Walk } else if inp.run && !p.aiming && p.raise_t <= 0 && caps.sprint && (!busy || !caps.fire) { p.gait = .Sprint }

	// ---- fire ----
	ct.since_shot += dt
	if ct.since_shot > config.RECOIL_RESET { ct.shots = 0; ct.side_bias = 0 }
	ct.fire_cool -= dt
	if caps.fire && armed && inp.fire_mode_pressed && core.object_param(p.right_hand, "fire_mode", "semi") == "auto" { gun.semi = !gun.semi }
	if caps.fire && armed && inp.zero != 0 { gun.zero = clamp(gun.zero + f32(inp.zero) * config.ZERO_STEP, 100, config.ZERO_MAX) }
	if caps.fire && armed && !busy {
		mode := core.object_param(p.right_hand, "fire_mode", "semi")
		want := inp.primary_pressed
		switch {
		case mode == "auto" && !gun.semi: want = inp.primary_down || inp.primary_pressed
		case mode == "burst":
			if inp.primary_pressed && ct.burst_left == 0 { ct.burst_left = int(core.object_param_f32(p.right_hand, "burst", 3)) }
			want = ct.burst_left > 0
		}
		interval := 60 / max(gun.stats.rpm, 1)
		if want {
			// Time owed from the last frame counts, so the rate is exact at any frame rate.
			ct.fire_cool = max(ct.fire_cool, -dt)
			for ct.fire_cool <= 0 {
				if gun.ammo < 1 {
					ct.burst_left = 0
					ct.fire_cool = 0.25
					if inp.primary_pressed { start_reload(ct, p, gun) }
					break
				}
				fire_one(ct, p, cam, gun)
				ct.fire_cool += interval
				if mode == "burst" { ct.burst_left -= 1; if ct.burst_left <= 0 { ct.fire_cool += interval * 2; break } }
				if mode != "auto" || gun.semi { break }
			}
		}
	} else {
		ct.burst_left = 0
		if caps.fire && !armed && p.right_hand == nil && inp.primary_pressed && !busy { player.player_action(p, .Punch) }
	}
	if caps.reload && inp.reload_pressed && armed && !busy { start_reload(ct, p, gun) }
	if caps.impact && inp.impact_pressed { player.player_action(p, .Impact) }

	// rounds go in when the reload finishes; being hit or swapping guns cancels it
	if ct.reloading && p.action != .Reload {
		if p.action == .None && armed {
			have := max(int) if inventory.rules.infinite_ammo else inventory.reserve_ammo(p, gun.caliber)
			n := objects.pickup_reload(p.right_hand, have)
			if !inventory.rules.infinite_ammo { inventory.use_ammo(p, gun.caliber, n) }
		}
		ct.reloading = false
	}

	// ---- the view: recoil, then sway ----
	recoil_update(ct, cam, inp, dt)
	sway_update(ct, p, cam, gun if armed else nil, inp, dt)
	if !cam.free_look {
		p.aim_pitch = -(cam.pitch + cam.sway.y)
		look := engine.camera_look(cam)
		p.view_yaw = engine.angle_delta(p.yaw, engine.atan2_f(look.x, look.z))
	}
}

@(private)
hold_zoom_or_one :: proc(ct: ^Controls) -> f32 { return max(ct.hold_zoom, 1) }

@(private)
start_reload :: proc(ct: ^Controls, p: ^player.Player, gun: ^objects.Pickup) {
	if !objects.pickup_can_reload(p.right_hand) { return }
	if !inventory.rules.infinite_ammo && inventory.reserve_ammo(p, gun.caliber) == 0 { return }
	if player.player_action(p, .Reload) { ct.reloading = true }
}

@(private)
slots_update :: proc(p: ^player.Player, inp: engine.Input) {
	if p.mantle.phase != .None { return }
	order := [5]player.Slot{.Primary1, .Primary2, .Sidearm, .Melee, .Throwable}
	if inp.slot > 0 { player.player_select(p, order[inp.slot - 1]) }
	if inp.wheel != 0 && !p.sights {
		at := 0
		for s, i in order { if s == p.select { at = i } }
		for k in 1 ..= len(order) {
			s := order[(at + (len(order) - k if inp.wheel > 0 else k)) % len(order)]
			if p.gear[s] != nil { player.player_select(p, s); break }
		}
	}
	if inp.holster_pressed {
		if p.select != .None {
			was := p.select
			player.player_select(p, .None)
			p.holstered = was
		} else {
			player.player_select(p, p.holstered)
		}
	}
}

// Lean is shared state: the same easing runs for remote players.
lean_update :: proc(p: ^player.Player, dt: f32) {
	p.lean += (p.lean_wish - p.lean) * (1 - engine.pow_f(2.7182818, -13 * dt))
	if abs(p.lean) < 0.002 && p.lean_wish == 0 { p.lean = 0 }
}

@(private)
fire_one :: proc(ct: ^Controls, p: ^player.Player, cam: ^engine.ThirdPersonCamera, gun: ^objects.Pickup) {
	s := gun.stats
	// ---- where it goes: whatever is under the middle of the screen ----
	eye := cam.cam.position
	look := engine.camera_look(cam)
	// skip what is between the camera and the shooter (a wall behind you, your own head)
	skip := max(0, rl.Vector3DotProduct(p.render_pos + {0, 1.2, 0} - eye, look)) if !p.sights else 0
	from := eye + look * skip
	target := eye + look * 800
	if h := core.hit_segment(from, target, p); h.hit { target = h.position }
	if rl.Vector3Distance(target, from) < 2 { target = from + look * 2 }
	spread := s.hip
	if p.aiming { spread = s.aim }
	if p.sights { spread = s.aim * config.SPREAD_SIGHTS }
	spread *= 1 + config.SPREAD_MOVE * rl.Vector3Length({p.velocity.x, 0, p.velocity.z}) * (0.3 if p.sights else 1)
	if !p.grounded { spread *= config.SPREAD_AIR }
	if p.stance != .Standing { spread *= 0.75 }
	p.shot = {target = target, spread = spread, zero = gun.zero, pattern = s.pellet}
	if !objects.pickup_try_fire(p.right_hand, &p.anchor) { return }
	player.player_action(p, .Fire)

	// ---- recoil: soft first shots, full strength once the spray is going ----
	ramp := clamp(ct.shots / max(s.grow, 1), 0, 1) if s.grow > 1 else 1
	k := config.RECOIL_FIRST + (1 - config.RECOIL_FIRST) * ramp
	if ct.shots == 0 { k *= s.first }
	#partial switch p.stance {
	case .Crouch: k *= config.RECOIL_CROUCH
	case .Prone:  k *= config.RECOIL_PRONE
	}
	up := s.up * engine.DEG2RAD * k * engine.rng_range(&ct.rng, 0.92, 1.08)
	// sideways wanders rather than jitters, so a spray snakes a little
	ct.side_bias = clamp(ct.side_bias * 0.7 + engine.rng_range(&ct.rng, -1, 1) * 0.8, -1, 1)
	ct.kick += {ct.side_bias * s.side * engine.DEG2RAD * k, -up}
	ct.settle += up * s.settle
	ct.shots += 1
	ct.since_shot = 0
}

@(private)
recoil_update :: proc(ct: ^Controls, cam: ^engine.ThirdPersonCamera, inp: engine.Input, dt: f32) {
	part := ct.kick * (1 - engine.pow_f(2.7182818, -config.RECOIL_SNAP * dt))
	ct.kick -= part
	cam.yaw += part.x
	// pulling down against the kick uses up the part that would have settled by itself
	if inp.mouse_delta.y > 0 {
		ct.settle = max(0, ct.settle - inp.mouse_delta.y * config.CAM_SENSITIVITY * cam.sens * cam.cam.fovy / config.CAM_FOV)
	}
	back := ct.settle * (1 - engine.pow_f(2.7182818, -config.RECOIL_SETTLE * dt))
	ct.settle -= back
	cam.pitch = clamp(cam.pitch + part.y + back, config.CAM_PITCH_MIN, config.CAM_PITCH_MAX)
}

@(private)
sway_update :: proc(ct: ^Controls, p: ^player.Player, cam: ^engine.ThirdPersonCamera, gun: ^objects.Pickup, inp: engine.Input, dt: f32) {
	// ---- breath: Shift while standing still in the sights ----
	ct.holding = gun != nil && p.sights && inp.run && !ct.winded
	if ct.holding { ct.breath += dt } else { ct.breath = max(0, ct.breath - dt * 0.8) }
	if ct.breath > config.BREATH_TIME { ct.winded = true }
	if ct.winded && ct.breath <= config.BREATH_TIME * 0.5 { ct.winded = false }
	zoom_to: f32 = config.BREATH_ZOOM if ct.holding else 1
	if ct.hold_zoom == 0 { ct.hold_zoom = 1 }
	ct.hold_zoom += (zoom_to - ct.hold_zoom) * (1 - engine.pow_f(2.7182818, -9 * dt))

	amount: f32
	if gun != nil && p.aiming {
		amount = gun.stats.sway * engine.DEG2RAD
		amount *= 1 + config.SWAY_MOVE * rl.Vector3Length({p.velocity.x, 0, p.velocity.z})
		#partial switch p.stance {
		case .Crouch: amount *= 0.65
		case .Prone:  amount *= 0.25
		}
		if ct.holding { amount *= config.BREATH_SWAY }
		if ct.winded { amount *= 1.8 }
	}
	ct.sway_t += dt
	t := ct.sway_t
	want := rl.Vector2{
		engine.sin_f(t * 0.9) * 0.6 + engine.sin_f(t * 2.1 + 1.3) * 0.4,
		engine.sin_f(t * 1.3 + 0.7) * 0.6 + engine.sin_f(t * 2.7) * 0.4,
	} * amount
	cam.sway += (want - cam.sway) * (1 - engine.pow_f(2.7182818, -8 * dt))
}

// controls_camera moves the camera between hip, shoulder and sights, then places it.
controls_camera :: proc(ct: ^Controls, p: ^player.Player, cam: ^engine.ThirdPersonCamera, dt: f32) {
	k := 1 - engine.pow_f(2.7182818, -config.CAM_AIM_RATE * dt)
	ks := 1 - engine.pow_f(2.7182818, -max(p.ads_rate, 6) * 0.9 * dt)
	cam.aim += ((1 if p.aiming else 0) - cam.aim) * k
	cam.sights += ((1 if p.sights else 0) - cam.sights) * ks
	if cam.sights > 0.99 && p.sights { cam.sights = 1 }
	if cam.sights < 0.01 { cam.sights = 0 }
	p.first_person = cam.sights > 0.55
	cam.lean = p.lean
	z := hold_zoom_or_one(ct)
	cam.fov = 2 * engine.atan2_f(engine.tan_f(config.CAM_SIGHTS_FOV * 0.5 * engine.DEG2RAD) / z, 1) * engine.RAD2DEG
	eye, ok := player.weapon_eye(p)
	height :: proc(ctx: rawptr, x, z: f32) -> f32 {
		q := (^player.Player)(ctx)
		return q.terrain.height_at(q.terrain.ctx, x, z)
	}
	engine.camera_follow(cam, p.render_pos, player.player_camera_height(p), dt, {p, height}, eye, ok)
}

// controls_remote_shot works out the line of fire of someone else's shot from where they look.
controls_remote_shot :: proc(p: ^player.Player) {
	pitch := clamp(p.aim_pitch, -1.25, 1.1)
	eye := p.render_pos + {0, 1.5 if p.stance == .Standing else (1.05 if p.stance == .Crouch else 0.4), 0}
	dir := rl.Vector3{engine.sin_f(p.yaw) * engine.cos_f(pitch), engine.sin_f(pitch), engine.cos_f(p.yaw) * engine.cos_f(pitch)}
	p.shot = {target = eye + dir * 800, spread = 0.1, zero = 100, pattern = 1.6}
	if h := core.hit_segment(eye, p.shot.target, p); h.hit { p.shot.target = h.position }
}

// controls_bodies refreshes who bullets can hit.
controls_bodies :: proc(players: []^player.Player) {
	clear(&core.hit_scene.bodies)
	for p in players {
		h: f32 = 1.74
		switch p.stance {
		case .Standing:
		case .Crouch: h = 1.25
		case .Prone:  h = 0.70
		}
		append(&core.hit_scene.bodies, core.Hit_Body{id = p, pos = p.render_pos, height = h})
	}
}
