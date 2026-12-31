// game/controls — what the player's inputs mean, once per rendered frame.
//
// Shared by the game and the animation test bed, so the bed tests the real thing.
//   right mouse: hold = shoulder aim, tap = down the sights (tap again to leave)
package game

import engine "../engine"
import core "../core"
import config "../config"
import player "player"
import objects "objects"

Controls :: struct {
	aim_held:   f32, // how long the aim button has been down
	reloading:  bool,
	fire_cool:  f32, // seconds until the next shot (weapon fire_rate)
	burst_left: int, // rounds still owed by a burst
}

controls_update :: proc(ct: ^Controls, p: ^player.Player, cam: ^engine.ThirdPersonCamera, inp: engine.Input, dt: f32) {
	engine.camera_set_free_look(cam, inp.free_look && !p.aiming)
	engine.camera_orbit(cam, inp.mouse_delta)
	player.player_select_stance(p, inp)
	armed := player.player_armed(p)
	busy := p.action == .Reload || p.mantle.phase != .None

	// ---- aim ----
	if inp.secondary_down {
		if inp.secondary_pressed { ct.aim_held = 0 }
		ct.aim_held += dt
	} else if ct.aim_held > 0 {
		if ct.aim_held < config.AIM_TAP_TIME && armed && !busy { p.sights = !p.sights }
		ct.aim_held = 0
	}
	if !armed || busy || inp.run { p.sights = false }
	if p.sights && inp.secondary_down && ct.aim_held > config.AIM_TAP_TIME { p.sights = false }
	p.aiming = armed && !busy && (inp.secondary_down || p.sights)

	// ---- gait ----
	p.gait = .Run
	if inp.walk { p.gait = .Walk } else if inp.run && !p.aiming && p.raise_t <= 0 && !busy { p.gait = .Sprint }
	if !cam.free_look { p.aim_pitch = -cam.pitch }

	// ---- use: fire (chain/semi/burst per weapon) or punch ----
	if ct.fire_cool > 0 { ct.fire_cool = max(0, ct.fire_cool - dt) }
	if !armed || busy { ct.burst_left = 0 }
	if armed && !busy {
		mode := core.object_param(p.right_hand, "fire_mode", "semi")
		burst := int(core.object_param_f32(p.right_hand, "burst", 3))
		want := false
		switch mode {
		case "auto":  want = inp.primary_down || inp.primary_pressed // hold chains shots
		case "burst":
			if inp.primary_pressed { ct.burst_left = burst }
			want = ct.burst_left > 0
		case:         want = inp.primary_pressed // semi: one shot per click
		}
		if want && ct.fire_cool <= 0 && (p.action == .None || p.action == .Fire) {
			if objects.pickup_try_fire(p.right_hand, &p.anchor) {
				player.player_action(p, .Fire)
				cam.pitch = max(config.CAM_PITCH_MIN, cam.pitch - config.WEAPON_CAM_KICK)
				rpm := core.object_param_f32(p.right_hand, "fire_rate", 600)
				ct.fire_cool = 60.0 / max(rpm, 1)
				if mode == "burst" { ct.burst_left -= 1 }
			} else { // empty click: wait a beat
				ct.burst_left = 0
				ct.fire_cool = 0.25
			}
		}
	} else if !armed && inp.primary_pressed && !busy {
		player.player_action(p, .Punch)
	}
	if inp.reload_pressed && armed && !busy && objects.pickup_can_reload(p.right_hand) {
		if player.player_action(p, .Reload) { ct.reloading = true }
	}
	if inp.impact_pressed { player.player_action(p, .Impact) }

	// rounds go in when the reload finishes; being hit or dropping the gun cancels it
	if ct.reloading && p.action != .Reload {
		if p.action == .None && armed { objects.pickup_reload(p.right_hand) }
		ct.reloading = false
	}
}

// controls_camera moves the camera between hip, shoulder and sights, then places it.
controls_camera :: proc(p: ^player.Player, cam: ^engine.ThirdPersonCamera, dt: f32) {
	k := 1 - engine.pow_f(2.7182818, -config.CAM_AIM_RATE * dt)
	cam.aim += ((1 if p.aiming else 0) - cam.aim) * k
	cam.sights += ((1 if p.sights else 0) - cam.sights) * k
	if cam.sights > 0.995 && p.sights { cam.sights = 1 }
	if cam.sights < 0.005 { cam.sights = 0 }
	p.hide_head = cam.sights > 0.5
	sight, ok := player.weapon_sight(p)
	height :: proc(ctx: rawptr, x, z: f32) -> f32 {
		q := (^player.Player)(ctx)
		return q.terrain.height_at(q.terrain.ctx, x, z)
	}
	engine.camera_follow(cam, p.render_pos, player.player_camera_height(p), dt, {p, height}, sight, ok)
}
