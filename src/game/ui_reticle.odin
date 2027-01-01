// game/ui_reticle — what you see through the sight.
//
// The gun, the sight's housing and your arms are all really there; only the glass is special:
//   * no magnification: the reticle is painted in the window where the gun actually points,
//     at infinity, so it jumps with the recoil and is cut off by the edge of the glass;
//   * magnified: the world is rendered a second time through the scope (main does that into
//     `scope_target`) and shown inside the eyepiece, with the normal view around it.
package game

import rl "vendor:raylib"
import rlgl "vendor:raylib/rlgl"
import core "../core"
import engine "../engine"
import config "../config"
import player "player"
import objects "objects"

Lens :: struct {
	center:  rl.Vector2, // screen
	radius:  f32,        // pixels
	aim:     rl.Vector2, // where the gun points, screen
	zoom:    f32,
	reticle: string,
	ok:      bool,
}

SCOPE_PX :: 1024

@(private)
scope_rt: rl.RenderTexture2D

lens_of :: proc(p: ^player.Player, cam: ^engine.ThirdPersonCamera) -> (l: Lens) {
	gun := objects.item_of(p.right_hand)
	if gun == nil || cam.sights < 0.6 { return }
	sight := objects.item_of(gun.fitted[.Sight])
	if sight == nil { return }
	t := core.object_world_transform(gun.fitted[.Sight])
	eye := core.prefab_socket(sight.prefab, "socket.eye")
	if eye == nil { return }
	glass := rl.Vector3{0, eye.transform.position.y, core.prefab_param_f32(sight.prefab, "lens_z", 0)}
	at := core.transform_point(t, glass)
	fwd := core.quat_rotate(t.rotation, {0, 0, 1})
	l.center = rl.GetWorldToScreen(at, cam.cam)
	l.aim = rl.GetWorldToScreen(cam.cam.position + fwd * 500, cam.cam)
	d := max(0.02, rl.Vector3DotProduct(at - cam.cam.position, engine.camera_look(cam)))
	l.radius = core.prefab_param_f32(sight.prefab, "lens_r", 0.018) / d / engine.tan_f(cam.cam.fovy * 0.5 * engine.DEG2RAD) * f32(rl.GetScreenHeight()) * 0.5
	l.zoom = core.prefab_param_f32(sight.prefab, "zoom", 1)
	l.reticle = core.prefab_param(sight.prefab, "reticle", "dot")
	l.ok = true
	return
}

// The camera that looks through a magnified scope: its picture exactly fills the eyepiece.
scope_camera :: proc(l: Lens, ct: ^Controls, cam: ^engine.ThirdPersonCamera) -> rl.Camera3D {
	c := cam.cam
	full := engine.tan_f(config.CAM_FOV * 0.5 * engine.DEG2RAD) / (l.zoom * hold_zoom_or_one(ct)) // N times the normal view
	c.fovy = 2 * engine.atan2_f(full * l.radius / (f32(rl.GetScreenHeight()) * 0.5), 1) * engine.RAD2DEG
	return c
}

scope_target :: proc() -> rl.RenderTexture2D {
	if scope_rt.id == 0 {
		scope_rt = rl.LoadRenderTexture(SCOPE_PX, SCOPE_PX)
		rl.SetTextureFilter(scope_rt.texture, .BILINEAR)
	}
	return scope_rt
}

reticle_unload :: proc() { if scope_rt.id != 0 { rl.UnloadRenderTexture(scope_rt) } }

@(private)
disc :: proc(tex: rl.Texture2D, c: rl.Vector2, r: f32) {
	N :: 72
	rlgl.SetTexture(tex.id)
	rlgl.Begin(rlgl.QUADS)
	rlgl.Color4ub(255, 255, 255, 255)
	p :: proc(c: rl.Vector2, r, a: f32) {
		x, y := engine.cos_f(a), engine.sin_f(a)
		rlgl.TexCoord2f(0.5 + 0.5 * x, 0.5 - 0.5 * y)
		rlgl.Vertex2f(c.x + r * x, c.y + r * y)
	}
	for i in 0 ..< N / 2 {
		a, b, d := f32(i) / (N / 2) * 2 * engine.PI, (f32(i) + 0.5) / (N / 2) * 2 * engine.PI, (f32(i) + 1) / (N / 2) * 2 * engine.PI
		rlgl.TexCoord2f(0.5, 0.5); rlgl.Vertex2f(c.x, c.y)
		p(c, r, d); p(c, r, b); p(c, r, a)
	}
	rlgl.End()
	rlgl.SetTexture(0)
}

draw_sight_reticle :: proc(l: Lens, cam: ^engine.ThirdPersonCamera) {
	if !l.ok { return }
	a := engine.smoothstep(0.75, 1, cam.sights)
	red := rl.Color{255, 52, 40, u8(255 * a)}
	px := f32(rl.GetScreenHeight()) / 720
	if l.zoom > 1 {
		disc(scope_target().texture, l.center, l.radius)
		rl.DrawRing(l.center, l.radius * 0.80, l.radius * 1.015, 0, 360, 72, {0, 0, 0, 70}) // the edge of the eye box
		rl.DrawRing(l.center, l.radius * 0.93, l.radius * 1.015, 0, 360, 72, {0, 0, 0, 170})
		scope_reticle(l, px, a)
		return
	}
	// inside the window only
	if rl.Vector2Distance(l.aim, l.center) > l.radius * 0.94 { return }
	switch l.reticle {
	case "holo":
		rl.DrawRing(l.aim, 17 * px, 18.6 * px, 0, 360, 40, red)
		for d in ([4]rl.Vector2{{1, 0}, {-1, 0}, {0, 1}, {0, -1}}) { rl.DrawLineEx(l.aim + d * 18 * px, l.aim + d * 23 * px, 1.6 * px, red) }
		rl.DrawCircleV(l.aim, 1.5 * px, red)
	case:
		rl.DrawCircleV(l.aim, 4.2 * px, {255, 40, 30, u8(60 * a)})
		rl.DrawCircleV(l.aim, 1.9 * px, red)
	}
}

@(private)
scope_reticle :: proc(l: Lens, px, a: f32) {
	ink := rl.Color{8, 9, 8, u8(235 * a)}
	red := rl.Color{255, 46, 36, u8(255 * a)}
	c, r := l.center, l.radius * 0.93
	switch l.reticle {
	case "dot":
		rl.DrawCircleV(c, 5 * px, {255, 40, 30, u8(60 * a)})
		rl.DrawCircleV(c, 2.2 * px, red)
	case "chevron":
		rl.DrawLineEx(c, c + {-7, 11} * px, 2.2 * px, red)
		rl.DrawLineEx(c, c + {7, 11} * px, 2.2 * px, red)
		for k in 1 ..= 4 { // holdover marks
			y := (20 + 15 * f32(k)) * px
			half := (11 - 1.8 * f32(k)) * px
			rl.DrawLineEx(c + {-half, y}, c + {half, y}, 1.3 * px, ink)
		}
		rl.DrawLineEx(c + {0, 14 * px}, c + {0, r}, 1.3 * px, ink)
		rl.DrawLineEx(c + {-r, 0}, c + {-r * 0.35, 0}, 1.3 * px, ink)
		rl.DrawLineEx(c + {r * 0.35, 0}, c + {r, 0}, 1.3 * px, ink)
	case:
		for d in ([4]rl.Vector2{{1, 0}, {-1, 0}, {0, 1}, {0, -1}}) {
			rl.DrawLineEx(c + d * 5 * px, c + d * r, 1.1 * px, ink)
			rl.DrawLineEx(c + d * r * 0.55, c + d * r, 3.2 * px, ink)
			for k in 1 ..= 5 { rl.DrawCircleV(c + d * r * 0.095 * f32(k), 1.7 * px, ink) }
		}
		rl.DrawCircleV(c, 1.3 * px, red)
	}
}
