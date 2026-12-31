// game/player/weapon — two-handed weapon carry.
//
// The weapon is placed first, relative to the right shoulder, and BOTH arms are solved onto
// it with the elbows down. (The old layer froze an authored arm pose and hung the gun off
// the wrist, so any chest motion the pose was not authored for dragged the arm across the
// body.) The chest is steered to a rifle stance and kept calm; the legs run underneath.
//
// A hold is data: where the weapon origin sits relative to the right shoulder, and which
// way the barrel points. Holds blend into each other, so there are no per-state arm clips.
package player

import rl "vendor:raylib"
import config "../../config"
import engine "../../engine"
import core "../../core"
import sim "../../sim"

Hold :: struct {
	pos:   rl.Vector3, // weapon origin from the right shoulder (x = left, y = up, z = forward)
	yaw:   f32,        // barrel: + = toward the character's left
	pitch: f32,        // + = up
	roll:  f32,        // + = top of the weapon leans left
	blade: f32,        // chest turned away: right shoulder back, support shoulder forward
	aim:   f32,        // how much of the look pitch it follows
	lean:  f32,        // chest forward lean
}

Hold_Id :: enum { Ready, Sprint, Hip, Shoulder, Sights, Prone }

HOLDS := [Hold_Id]Hold{
	.Ready    = {pos = {0.035, -0.32, 0.15}, yaw = 0.62, pitch = -0.42, roll = 0.10, blade = 0.40, aim = 0.15, lean = 0.05},
	.Sprint   = {pos = {0.020, -0.34, 0.15}, yaw = 0.95, pitch = 0.42, roll = 0.30, blade = 0.18, aim = 0.0, lean = 0.20},
	.Hip      = {pos = {0.045, -0.25, 0.20}, yaw = 0.0, pitch = 0.0, roll = 0.0, blade = 0.62, aim = 1.0, lean = 0.10},
	.Shoulder = {pos = {0.060, -0.17, 0.20}, yaw = 0.0, pitch = 0.0, roll = 0.0, blade = 0.66, aim = 1.0, lean = 0.12},
	.Sights   = {pos = {0.085, -0.12, 0.20}, yaw = 0.0, pitch = 0.0, roll = 0.0, blade = 0.68, aim = 1.0, lean = 0.12},
	.Prone    = {pos = {0.060, -0.13, 0.19}, yaw = 0.0, pitch = 0.0, roll = 0.0, blade = 0.10, aim = 0.6, lean = 0.0},
}

Weapon_State :: struct {
	weight:  f32, // 0 = empty hands, 1 = carrying
	hold:    Hold,
	raise:   f32, // 0..1 toward a firing hold
	prefab:  ^core.Prefab,
	support_free: f32, // the support hand is busy (reloading)
	valid:   bool,
}

// The two-handed item being carried, if it has both grip sockets.
weapon_held :: proc(p: ^Player) -> ^core.Object {
	if p.right_hand != nil && core.prefab_two_handed(p.right_hand.prefab) { return p.right_hand }
	return nil
}

// True when a shot would go where the player looks.
weapon_is_up :: proc(p: ^Player) -> bool { return p.weapon.raise > 0.7 }

@(private)
weapon_advance :: proc(p: ^Player, dt: f32) {
	w := &p.weapon
	o := weapon_held(p)
	if o != nil { w.prefab = o.prefab }
	want: f32 = 1 if o != nil && p.mantle.phase == .None else 0
	step := dt / config.GRIP_BLEND_TIME
	w.weight = clamp(w.weight + clamp(want - w.weight, -step, step), 0, 1)

	id := Hold_Id.Ready
	rate := config.WEAPON_LOWER_RATE
	switch {
	case p.stance == .Prone: id = .Prone; rate = 12
	case p.sights:           id = .Sights; rate = config.WEAPON_RAISE_RATE
	case p.aiming:           id = .Shoulder; rate = config.WEAPON_RAISE_RATE
	case p.raise_t > 0:      id = .Hip; rate = config.WEAPON_FIRE_RAISE_RATE
	case p.anim.speed > 5.2 && p.grounded: id = .Sprint; rate = 11
	}
	t := HOLDS[id]
	if !w.valid { w.hold = t; w.valid = true }
	k := 1 - engine.pow_f(2.7182818, -rate * dt)
	h := &w.hold
	h.pos += (t.pos - h.pos) * k
	h.yaw += (t.yaw - h.yaw) * k
	h.pitch += (t.pitch - h.pitch) * k
	h.roll += (t.roll - h.roll) * k
	h.blade += (t.blade - h.blade) * k
	h.aim += (t.aim - h.aim) * k
	h.lean += (t.lean - h.lean) * k
	w.raise = approach(w.raise, 1 if id == .Hip || id == .Shoulder || id == .Sights || id == .Prone else 0, rate, dt)
}

@(private)
euler :: proc(yaw, pitch, roll: f32) -> engine.Quat {
	return engine.quat_axis({0, 1, 0}, yaw) * engine.quat_axis({1, 0, 0}, -pitch) * engine.quat_axis({0, 0, 1}, roll)
}

// Steer the chest to an absolute facing, sharing the correction over the spine.
@(private)
chest_solve :: proc(p: ^Player, goal: engine.Quat, weight: f32) {
	bones := [3]int{p.bone.spine, p.bone.spine1, p.bone.spine2}
	for b, k in bones {
		cur := engine.pose_facing(&p.pose, p.bone.spine2)
		fix := engine.quat_unit(engine.quat_mix(cur, goal, weight) * conj(cur))
		share := 1 / f32(3 - k)
		if k == 2 && weight < 1 { break } // partial weights already converge over two bones
		engine.pose_turn_branch(&p.pose, b, engine.quat_mix(engine.Quat(1), fix, share))
	}
}

// Head and neck look along the aim, whatever the chest does.
@(private)
look_solve :: proc(p: ^Player, weight: f32) {
	if p.anim.motion == .Climb || p.anim.motion == .Reach || p.stance == .Prone { return }
	w := weight * 0.8 * (1 - 0.8 * p.anim.action_w)
	goal := euler(0, clamp(p.aim_pitch, -0.9, 0.7) * 0.7, 0)
	for b, k in ([2]int{p.bone.neck, p.bone.head}) {
		cur := engine.pose_facing(&p.pose, b)
		q := engine.quat_unit(engine.quat_mix(cur, goal, w * (0.5 if k == 0 else 1)) * conj(cur))
		engine.pose_turn_branch(&p.pose, b, q)
	}
}

@(private)
head_collapse :: proc(p: ^Player) {
	at := p.pose.joints[p.bone.head].translation
	for i in 0 ..< len(p.pose.joints) {
		if engine.pose_descends_from(&p.pose, i, p.bone.head) {
			p.pose.joints[i].translation = at
			p.pose.joints[i].scale = {0.001, 0.001, 0.001}
		}
	}
}

@(private)
weapon_solve :: proc(p: ^Player) {
	w := &p.weapon
	if w.weight <= 0 || w.prefab == nil { look_solve(p, 1); return }
	h := w.hold
	ease := engine.smoothstep(0, 1, w.weight)
	pitch := clamp(p.aim_pitch, -1.1, 1.0) * h.aim
	prone := p.stance == .Prone

	// an additive recoil (ext_fire) rides the carry pose: keep the aim solve fully engaged
	act_atten := f32(0)
	if !p.anim.ext_fire { act_atten = 0.75 * p.anim.action_w }
	if !prone {
		goal := euler(-h.blade, pitch * 0.55 - h.lean, 0)
		chest_solve(p, goal, ease * (1 - act_atten))
	}
	look_solve(p, ease)

	// ---- place the weapon ----
	arm := p.arm
	j := p.pose.joints
	shoulder := j[arm[.Right].upper].translation
	frame := engine.quat_axis({1, 0, 0}, -pitch)
	kick := p.recoil
	rot := engine.quat_unit(frame * euler(h.yaw, h.pitch + kick * 0.9, h.roll))
	pos := shoulder + engine.quat_rot(frame, h.pos) - engine.quat_rot(rot, {0, 0, kick * 0.5})
	reload := reload_curve(p)
	if reload > 0 { // tip the magazine well up and in toward the support hand
		rot = engine.quat_unit(rot * euler(0.12 * reload, 0.30 * reload, -0.45 * reload))
		pos += {0.02 * reload, -0.05 * reload, 0}
	}
	gun := core.Transform{position = pos, rotation = rot, scale = 1}

	// ---- both hands onto it, elbows down ----
	for hand in ([2]Hand{.Right, .Left}) {
		sock := core.prefab_grip_socket(w.prefab, hand == .Left)
		if sock == nil { continue }
		goal := core.transform_compose(gun, sock.transform)
		if hand == .Left && reload > 0 { goal = reload_hand(p, gun, goal) }
		side: f32 = 1 if hand == .Left else -1
		pole := rl.Vector3{side * 0.35, -1, -0.15}
		if hand == .Left { pole = {0.30, -1, 0.15} }
		if prone { pole = {side * 0.9, -0.5, 0} }
		hand_solve(p, hand, goal, pole, ease * (1 - 0.0 * p.anim.action_w))
	}
}

// Shoulder girdle first (it only slides a few cm), then the two-bone arm, then the wrist.
@(private)
hand_solve :: proc(p: ^Player, hand: Hand, goal: core.Transform, pole: rl.Vector3, weight: f32) {
	b := p.arm[hand]
	clav := p.bone.shoulder[hand]
	upper := p.pose.joints[b.upper].translation
	to := goal.position - upper
	reach := rl.Vector3Length(p.pose.offset[b.lower]) + rl.Vector3Length(p.pose.offset[b.wrist])
	short := rl.Vector3Length(to) - reach * 0.93
	if short > 0 && clav >= 0 {
		give := min(short, config.CLAVICLE_GIVE)
		engine.pose_aim_joint(&p.pose, clav, b.upper, upper + rl.Vector3Normalize(to) * give, weight)
	}
	wrist_rot := p.pose.joints[b.wrist].rotation
	engine.pose_limb_ik(&p.pose, b.upper, b.lower, b.wrist, goal.position, pole, weight)
	engine.pose_rotate_branch(&p.pose, b.wrist, engine.quat_mix(wrist_rot, goal.rotation, weight))
}

// Mantling: hands go up as you leave the ground, take hold of the lip, and stay on it until
// the body is over.
@(private)
lip_solve :: proc(p: ^Player, dt: f32) {
	m := p.mantle
	want: f32 = 0
	if m.phase == .Reach && m.lip.y - p.render_pos.y < sim.MANTLE_HANDS + 0.15 { want = 1 }
	if m.phase == .Climb && climb_u(p) < 0.48 { want = 1 }
	if m.phase == .Reach { want *= engine.smoothstep(0, sim.MANTLE_MIN_REACH, m.t) }
	p.lip_hold = approach(p.lip_hold, want, 25 if want > 0 else 12, dt)
	if p.lip_hold < 0.01 || m.phase == .None { if m.phase == .None { p.lip_hold = 0 }; return }
	left := rl.Vector3{engine.cos_f(m.yaw), 0, -engine.sin_f(m.yaw)}
	fwd := rl.Vector3{engine.sin_f(m.yaw), 0, engine.cos_f(m.yaw)}
	for hand in HANDS {
		side: f32 = 1 if hand == .Left else -1
		b := p.arm[hand]
		at := rl.Vector3{m.lip.x, m.lip.y + 0.03, m.lip.z} + left * (0.25 * side) - fwd * 0.03
		goal := core.Transform{position = to_model(p, at), rotation = p.pose.joints[b.wrist].rotation, scale = 1}
		hand_solve(p, hand, goal, {side * 0.8, -0.5, -0.4}, p.lip_hold)
	}
}

// ---- reload: the support hand goes magazine -> belt -> magazine -> handguard ----
@(private)
reload_curve :: proc(p: ^Player) -> f32 {
	if p.action != .Reload { return 0 }
	u := p.action_t / config.WEAPON_RELOAD_TIME
	return engine.smoothstep(0, 0.12, u) * (1 - engine.smoothstep(0.84, 1, u))
}

@(private)
reload_hand :: proc(p: ^Player, gun, grip: core.Transform) -> core.Transform {
	u := p.action_t / config.WEAPON_RELOAD_TIME
	mag := core.transform_compose(gun, core.Transform{position = {0.045, 0.03, 0.14}, rotation = engine.Quat(1), scale = 1}).position
	belt := p.pose.joints[p.bone.hips].translation + {0.20, 0.10, 0.10}
	keys := [6]rl.Vector3{grip.position, mag, belt, belt, mag, grip.position}
	at := [6]f32{0, 0.20, 0.42, 0.50, 0.72, 1}
	g := grip
	for i in 0 ..< 5 {
		if u >= at[i] && u <= at[i + 1] {
			t := engine.smoothstep(at[i], at[i + 1], u)
			g.position = keys[i] + (keys[i + 1] - keys[i]) * t
		}
	}
	return g
}

// World position/orientation of the sight line, for the aim-down-sights camera.
weapon_sight :: proc(p: ^Player) -> (pos: rl.Vector3, ok: bool) {
	o := weapon_held(p)
	if o == nil { return }
	t := core.object_world_transform(o)
	// eye point in weapon space; per-prefab (params sight_x/y/z) or config fallback
	sx := core.prefab_param_f32(o.prefab, "sight_x", config.WEAPON_SIGHT[0])
	sy := core.prefab_param_f32(o.prefab, "sight_y", config.WEAPON_SIGHT[1])
	sz := core.prefab_param_f32(o.prefab, "sight_z", config.WEAPON_SIGHT[2])
	return core.transform_point(t, rl.Vector3{sx, sy, sz}), true
}
