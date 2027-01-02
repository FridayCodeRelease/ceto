// game/test_hull — CETO_HULL=1: a rowboat under power, going round the bay.
//
// Not a vehicle yet: no seat, no controls, not replicated. It is the shortest complete example
// of a boat meeting this water: physics from sim.Hull, a lid that keeps the sea out of it, and a
// wake from water.disturb. Real boats run the same hull_step on the server.
package game

import rl "vendor:raylib"
import core "../core"
import engine "../engine"
import objects "objects"
import sim "../sim"
import water "../water"

Test_Hull :: struct {
	obj:   ^core.Object,
	hull:  sim.Hull,
	owed:  f32,
	trail: f32,
	on:    bool,
}

test_hull_init :: proc(t: ^Test_Hull, w: ^core.World, x, z: f32) {
	if !water.on() { return }
	t.obj = core.world_spawn(w, "prop.rowboat", core.transform_identity())
	if t.obj == nil { return }
	(^objects.Floater)(t.obj.payload).driven = true
	t.hull = sim.hull_box({1.7, 0.7, 4.6}, 380)
	t.hull.pos = {x, water.height(x, z) + 0.2, z}
	t.on = true
}

test_hull_update :: proc(t: ^Test_Hull, dt: f32) {
	if !t.on { return }
	h := &t.hull
	STEP :: f32(1.0 / 60)
	t.owed = min(t.owed + dt, 4 * STEP)
	for t.owed >= STEP {
		t.owed -= STEP
		// an engine at the stern, held a little to one side
		fwd := sim.rot_vec(h.rot, {0.10, 0, 1})
		stern := sim.rot_vec(h.rot, {0, -0.1, -2.0})
		if h.wet > 0.02 { sim.hull_push(h, {fwd.x * 620, 0, fwd.z * 620}, {h.pos.x + stern.x, h.pos.y + stern.y, h.pos.z + stern.z}) }
		sim.hull_step(h, water.query(), STEP)
	}
	t.obj.transform.position = {h.pos.x, h.pos.y, h.pos.z}
	t.obj.transform.rotation = h.rot

	// the wake: water pushed aside at the bow, churned white behind
	f := sim.rot_vec(h.rot, {0, 0, 1})
	yaw := engine.atan2_f(f.x, f.z)
	speed := engine.sqrt_f(h.vel.x * h.vel.x + h.vel.z * h.vel.z)
	at := rl.Vector3{h.pos.x, h.pos.y, h.pos.z}
	dir := rl.Vector3{engine.sin_f(yaw), 0, engine.cos_f(yaw)}
	k := min(speed / 5, 1.5)
	water.disturb(at + dir * 0.9, 0.75, 1.7, yaw, -0.012 * k, 0.02 * k)
	water.disturb(at - dir * 2.3, 0.42, 0.6, yaw, 0.006 * k, 0.16 * k)
	t.trail += speed * dt
	if t.trail > 0.9 && speed > 2 { t.trail = 0; p := at + dir * 2.2; water.splash(p.x, p.z, 0.10 * k) }
}
