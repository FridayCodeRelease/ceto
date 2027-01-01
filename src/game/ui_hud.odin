// game/ui_hud — what is always on screen: compass, ammunition, stance, crosshair.
package game

import rl "vendor:raylib"
import "core:fmt"
import core "../core"
import engine "../engine"
import config "../config"
import player "player"
import objects "objects"
import inventory "inventory"

@(private)
INK   :: rl.Color{238, 240, 238, 235}
@(private)
FAINT :: rl.Color{238, 240, 238, 120}
@(private)
PLATE :: rl.Color{10, 12, 14, 130}
@(private)
GREEN :: rl.Color{96, 220, 96, 235}

hud_draw :: proc(ct: ^Controls, p: ^player.Player, cam: ^engine.ThirdPersonCamera) {
	w, h := f32(rl.GetScreenWidth()), f32(rl.GetScreenHeight())
	s := h / 720
	compass(cam, w, s)
	crosshair(p, cam, w, h, s)

	// ---- ammunition and condition bar ----
	bw := 275 * s
	x, y := (w - bw) * 0.5, h - 62 * s
	rl.DrawRectangleRec({x, y, bw, 30 * s}, PLATE)
	gun := objects.item_of(p.right_hand)
	if gun != nil && objects.pickup_is_firearm(p.right_hand) {
		low := gun.ammo < 1
		engine.ui_label(fmt.ctprintf("%d", int(gun.ammo)), w * 0.5 + 2 * s, y - 2 * s, 28 * s, {230, 60, 50, 255} if low else INK, .Right, .Medium)
		if inventory.rules.infinite_ammo {
			infinity({w * 0.5 + 20 * s, y + 16 * s}, 5 * s, FAINT)
		} else {
			engine.ui_label(fmt.ctprintf("%d", inventory.reserve_ammo(p, gun.caliber)), w * 0.5 + 10 * s, y + 5 * s, 18 * s, FAINT)
		}
		mode := core.object_param(p.right_hand, "fire_mode", "semi")
		label := cstring("SINGLE")
		if mode == "auto" && !gun.semi { label = "AUTO" }
		if mode == "burst" { label = "BURST" }
		engine.ui_label(label, x + 10 * s, y + 6 * s, 14 * s, FAINT)
		engine.ui_label(fmt.ctprintf("%d m", int(gun.zero)), x + bw - 10 * s, y + 6 * s, 14 * s, FAINT, .Right)
		if p.sights {
			engine.ui_label(fmt.ctprintf("Hold Breath  [%s]", engine.action_label(.Run)), w - 24 * s, h * 0.615, 15 * s, INK if !ct.winded else FAINT, .Right)
		}
		if ct.breath > 0.05 { rl.DrawRectangleRec({x, y - 5 * s, bw * clamp(1 - ct.breath / config.BREATH_TIME, 0, 1), 2 * s}, {150, 200, 240, 200}) }
	} else {
		engine.ui_label("UNARMED" if p.right_hand == nil else fmt.ctprintf("%s", core.object_display_name(p.right_hand)), w * 0.5, y + 4 * s, 17 * s, FAINT, .Center)
	}
	rl.DrawRectangleRec({x, y + 32 * s, bw, 12 * s}, PLATE)
	rl.DrawRectangleRec({x + s, y + 33 * s, bw - 2 * s, 10 * s}, {236, 238, 236, 225})
	stance(p, {x - 24 * s, y + 21 * s}, s)
	// worn gear
	gx := x
	for slot in ([3]player.Slot{.Helmet, .Vest, .Backpack}) {
		if p.gear[slot] != nil { thumb_draw(p.gear[slot].prefab, {gx, y - 30 * s, 24 * s, 24 * s}, {255, 255, 255, 190}); gx += 28 * s }
	}
}

@(private)
infinity :: proc(c: rl.Vector2, r: f32, col: rl.Color) {
	rl.DrawRing(c - {r, 0}, r * 0.66, r, 0, 360, 20, col)
	rl.DrawRing(c + {r, 0}, r * 0.66, r, 0, 360, 20, col)
}

@(private)
stance :: proc(p: ^player.Player, at: rl.Vector2, s: f32) {
	col := INK
	switch p.stance {
	case .Standing:
		rl.DrawCircleV(at + {0, -14 * s}, 3.2 * s, col)
		rl.DrawLineEx(at + {0, -10 * s}, at + {0, 2 * s}, 4.5 * s, col)
		rl.DrawLineEx(at + {-1 * s, 1 * s}, at + {-4 * s, 14 * s}, 2.6 * s, col)
		rl.DrawLineEx(at + {1 * s, 1 * s}, at + {4 * s, 14 * s}, 2.6 * s, col)
	case .Crouch:
		rl.DrawCircleV(at + {1 * s, -6 * s}, 3.2 * s, col)
		rl.DrawLineEx(at + {0, -2 * s}, at + {-3 * s, 6 * s}, 4.5 * s, col)
		rl.DrawLineEx(at + {-3 * s, 6 * s}, at + {5 * s, 7 * s}, 2.6 * s, col)
		rl.DrawLineEx(at + {5 * s, 7 * s}, at + {4 * s, 14 * s}, 2.6 * s, col)
	case .Prone:
		rl.DrawCircleV(at + {10 * s, 8 * s}, 3.2 * s, col)
		rl.DrawLineEx(at + {6 * s, 10 * s}, at + {-11 * s, 12 * s}, 4 * s, col)
	}
}

@(private)
compass :: proc(cam: ^engine.ThirdPersonCamera, w, s: f32) {
	look := engine.camera_look(cam)
	// north is +Z; bearings run clockwise seen from above (east = -X here)
	deg := engine.fmod_f(engine.atan2_f(-look.x, look.z) * engine.RAD2DEG + 360, 360)
	names := [8]cstring{"N", "NE", "E", "SE", "S", "SW", "W", "NW"}
	span, px: f32 = 82, 2.95 * s
	first := int(engine.floor_f((deg - span) / 15)) * 15
	for b := first; f32(b) <= deg + span; b += 15 {
		d := f32(b) - deg
		if abs(d) > span { continue }
		x := w * 0.5 + d * px
		a := u8(230 * (1 - engine.smoothstep(0.65, 1, abs(d) / span)))
		at := ((b % 360) + 360) % 360
		major := at % 45 == 0
		col := rl.Color{236, 196, 60, a} if at == 0 else rl.Color{238, 240, 238, a}
		rl.DrawLineEx({x, 30 * s}, {x, (37 if major else 34) * s}, 1.4 * s, col)
		if abs(d) < 6 { continue } // the exact bearing is printed there
		if major { engine.ui_label(names[at / 45], x, 37 * s, 15 * s, col, .Center, .Medium) } else { engine.ui_label(fmt.ctprintf("%d", at), x, 38 * s, 11 * s, col, .Center) }
	}
	rl.DrawTriangle({w * 0.5 - 4 * s, 17 * s}, {w * 0.5, 25 * s}, {w * 0.5 + 4 * s, 17 * s}, INK)
	engine.ui_label(fmt.ctprintf("%d", int(deg + 0.5) % 360), w * 0.5, 36 * s, 16 * s, INK, .Center, .Medium)
}

@(private)
crosshair :: proc(p: ^player.Player, cam: ^engine.ThirdPersonCamera, w, h, s: f32) {
	if cam.sights > 0.25 || cam.free_look { return }
	c := rl.Vector2{w, h} * 0.5
	gun := objects.item_of(p.right_hand)
	if gun == nil || !objects.pickup_is_firearm(p.right_hand) {
		rl.DrawCircleV(c, 1.8 * s, INK)
		return
	}
	// The gap is the real spread: shots land inside the ticks.
	spread := gun.stats.aim if p.aiming else gun.stats.hip
	spread *= 1 + config.SPREAD_MOVE * rl.Vector3Length({p.velocity.x, 0, p.velocity.z})
	if !p.grounded { spread *= config.SPREAD_AIR }
	px := engine.tan_f(spread * 0.5 * engine.DEG2RAD) / engine.tan_f(cam.cam.fovy * 0.5 * engine.DEG2RAD) * h * 0.5
	gap := max(px, 5 * s) + p.recoil * 60 * s
	rl.DrawCircleV(c, 1.3 * s, GREEN)
	for d in ([4]rl.Vector2{{1, 0}, {-1, 0}, {0, 1}, {0, -1}}) {
		a := c + d * gap
		rl.DrawLineEx(a, a + d * 9 * s, 3 * s, {0, 0, 0, 90})
		rl.DrawLineEx(a, a + d * 9 * s, 1.5 * s, GREEN)
	}
	// the muzzle cannot reach what the crosshair is on: say where it will really hit
	if !p.aiming { return }
	look := engine.camera_look(cam)
	eye := cam.cam.position
	from := eye + look * max(0, rl.Vector3DotProduct(p.render_pos + {0, 1.2, 0} - eye, look))
	aimed := core.hit_segment(from, eye + look * 120, p)
	if !aimed.hit { return }
	muzzle := p.render_pos + {0, 1.42 if p.stance == .Standing else (0.95 if p.stance == .Crouch else 0.3), 0}
	if b := core.hit_segment(muzzle, aimed.position - look * 0.05, p); b.hit && rl.Vector3Distance(b.position, aimed.position) > 0.4 {
		q := rl.GetWorldToScreen(b.position, cam.cam)
		rl.DrawLineEx(q - {5, 5} * s, q + {5, 5} * s, 2 * s, {230, 70, 60, 230})
		rl.DrawLineEx(q - {5, -5} * s, q + {5, -5} * s, 2 * s, {230, 70, 60, 230})
	}
}
