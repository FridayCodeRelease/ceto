// game/ui_reticle — the aim-down-sights overlay.
//
// When the player is fully down the sights the screen becomes the reticle of the equipped
// weapon's sight. The sight is data: weapon prefab param `sight` = iron | dot | holo | scope
// (iron = the 3D iron sights themselves, no overlay). Drawn in screen space, faded by the
// sight blend so it appears as the camera reaches the eye point.
package game

import rl "vendor:raylib"
import core "../core"
import engine "../engine"
import player "player"

@(private)
fade :: proc(c: rl.Color, a: f32) -> rl.Color {
	return rl.Color{c.r, c.g, c.b, u8(f32(c.a) * clamp(a, 0, 1))}
}

@(private)
reticle_kind :: proc(p: ^player.Player) -> string {
	if p.right_hand != nil && p.right_hand.prefab != nil {
		return core.prefab_param(p.right_hand.prefab, "sight", "iron")
	}
	return "iron"
}

// reticle_is_optic reports whether the equipped sight is an optic (its overlay replaces the
// view, so the world weapon/player model is hidden at full ADS; iron sights keep the gun).
reticle_is_optic :: proc(p: ^player.Player) -> bool {
	return reticle_kind(p) != "iron"
}

draw_sight_reticle :: proc(p: ^player.Player, cam: ^engine.ThirdPersonCamera) {
	if !p.sights || cam.sights < 0.55 {
		return
	}
	a := engine.smoothstep(0.55, 1.0, cam.sights)
	cx := f32(rl.GetScreenWidth()) * 0.5
	cy := f32(rl.GetScreenHeight()) * 0.5
	center := rl.Vector2{cx, cy}

	switch reticle_kind(p) {
	case "dot", "aimpoint":
		// red dot: soft glow + core
		rl.DrawCircleV(center, 9, fade(rl.Color{255, 40, 40, 70}, a))
		rl.DrawCircleV(center, 2.5, fade(rl.Color{255, 70, 70, 255}, a))

	case "holo":
		// holo: ring + center dot + four ticks
		rl.DrawRing(center, 24, 27, 0, 360, 40, fade(rl.Color{255, 60, 60, 230}, a))
		rl.DrawCircleV(center, 3, fade(rl.Color{255, 70, 70, 255}, a))
		for d in ([4]rl.Vector2{{1, 0}, {-1, 0}, {0, 1}, {0, -1}}) {
			rl.DrawLineEx(center + d * f32(32), center + d * f32(42), 2.5, fade(rl.Color{255, 60, 60, 230}, a))
		}

	case "scope", "acog", "cqbss":
		// magnified optic: circular mask/vignette + crosshair with mil dots
		R := min(f32(rl.GetScreenWidth()), f32(rl.GetScreenHeight())) * f32(0.40)
		// darken everything outside the scope circle
		rl.DrawRing(center, R, R * 4, 0, 360, 64, fade(rl.Color{0, 0, 0, 235}, a))
		rl.DrawRing(center, R - 3, R, 0, 360, 64, fade(rl.Color{6, 6, 6, 255}, a))
		// crosshair: thin lines with a center gap
		ink := fade(rl.Color{10, 12, 10, 230}, a)
		gap: f32 = 10.0
		reach := R * f32(0.92)
		for d in ([4]rl.Vector2{{1, 0}, {-1, 0}, {0, 1}, {0, -1}}) {
			rl.DrawLineEx(center + d * gap, center + d * reach, 1.6, ink)
		}
		// mil dots down the lower stadia + a small center dot
		for k in 1 ..= 4 {
			rl.DrawCircleV(center + {0, gap + f32(k) * R * f32(0.16)}, 2.2, ink)
			rl.DrawCircleV(center + {gap + f32(k) * R * f32(0.16), 0}, 2.2, ink)
			rl.DrawCircleV(center - {gap + f32(k) * R * f32(0.16), 0}, 2.2, ink)
		}
		rl.DrawCircleV(center, 1.8, ink)
		// faint red center for the illuminated reticle feel
		rl.DrawCircleV(center, 1.2, fade(rl.Color{255, 50, 50, 200}, a))

	case:
		// "iron": the 3D iron sights are the reticle; no overlay
	}
}
