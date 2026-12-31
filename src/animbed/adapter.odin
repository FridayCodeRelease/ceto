// Feeds one scripted segment through the game's own controls + sim + pose path.
package main

import rl "vendor:raylib"
import engine "../engine"
import core "../core"
import game "../game"
import player "../game/player"
import sim "../sim"

controls: game.Controls

bed_pos :: proc(p: ^player.Player) -> rl.Vector3 { return p.render_pos }
bed_climbing :: proc(p: ^player.Player) -> bool { return p.mantle.phase != .None || player.player_armed(p) && p.weapon.weight < 1 }
bed_support_free :: proc(p: ^player.Player) -> bool { return p.action == .Reload }

bed_step :: proc(p, other: ^player.Player, cam: ^engine.ThirdPersonCamera, terrain: core.Terrain_Query, held: ^core.Object, s: Seg, first: bool) {
	cam.yaw += s.turn * DT
	cam.pitch += s.tilt * DT
	inp := engine.Input{
		move = {s.move.x, s.move.y},
		run = s.gait == .Sprint,
		walk = s.gait == .Walk,
		jump_pressed = first && s.jump,
		crouch_pressed = first && s.crouch,
		prone_pressed = first && s.prone,
		primary_pressed = first && (s.punch || s.fire),
		reload_pressed = first && s.reload,
		impact_pressed = first && s.impact,
		secondary_down = s.aim,
		secondary_pressed = first && s.aim,
	}
	game.controls_update(&controls, p, cam, inp, DT)
	if s.ads && player.player_armed(p) { p.sights = true; p.aiming = true } else if !s.aim { p.sights = false; p.aiming = false }
	bodies: [1]sim.Body
	n := 0
	if other != nil { bodies[0] = player.player_body(other); n = 1 }
	player.player_update(p, cam, terrain, bodies[:n], inp, DT)
	player.player_interpolate(p, 1)
}

bed_camera_step :: proc(p: ^player.Player, cam: ^engine.ThirdPersonCamera) {
	game.controls_camera(p, cam, DT)
	if !game_view { p.hide_head = false }
}
