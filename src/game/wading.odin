// game/wading — players meeting the water: splashes going in, rings and foam while moving.
package game

import rl "vendor:raylib"
import engine "../engine"
import player "player"
import water "../water"

@(private)
Wader :: struct { p: ^player.Player, deep: f32, stroke: f32 }
@(private)
waders: [dynamic]Wader

wading_update :: proc(players: []^player.Player, dt: f32) {
	if !water.on() || dt <= 0 { return }
	for i := len(waders) - 1; i >= 0; i -= 1 {
		gone := true
		for p in players { if p == waders[i].p { gone = false } }
		if gone { unordered_remove(&waders, i) }
	}
	for p in players {
		w: ^Wader
		for &q in waders { if q.p == p { w = &q } }
		if w == nil { append(&waders, Wader{p = p}); w = &waders[len(waders) - 1]; w.deep = water.height(p.render_pos.x, p.render_pos.z) - p.render_pos.y }
		at := p.render_pos
		deep := water.height(at.x, at.z) - at.y
		speed := rl.Vector3Length({p.velocity.x, 0, p.velocity.z})
		fell := (deep - w.deep) / dt
		if w.deep < 0.1 && deep >= 0.1 && fell > 3 { water.splash(at.x, at.z, clamp(fell / 9, 0.3, 1.6)) }
		w.deep = deep
		swim := player.player_locomotion(p) == .Swim
		top := 1.0 if swim else 1.75 // body height that can break the surface
		if deep < 0.04 || deep > f32(top) + 0.55 { continue }
		if speed > 0.5 {
			r := f32(0.30) if !swim else 0.42
			k := min(speed / 4.5, 1.2)
			water.disturb(at, r * 0.8, r * (1 + 0.5 * k), engine.atan2_f(p.velocity.x, p.velocity.z), -0.008 * k, 0.030 * k)
			// a kick of spray each stride
			w.stroke += speed * dt
			if w.stroke > (1.25 if !swim else 2.1) { w.stroke = 0; water.splash(at.x + p.velocity.x * 0.05, at.z + p.velocity.z * 0.05, 0.10 + 0.13 * k) }
		} else if swim {
			w.stroke += dt
			water.disturb(at, 0.35, 0.35, 0, -0.003 * engine.sin_f(w.stroke * 5), 0.006)
		}
	}
}
