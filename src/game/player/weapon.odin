// game/player/weapon — two-handed weapon carry.
//
// The weapon is placed first, relative to the right shoulder, and BOTH arms are solved onto
// it with the elbows down. (The old layer froze an authored arm pose and hung the gun off
// the wrist, so any chest motion the pose was not authored for dragged the arm across the
// body.) The chest is steered to a rifle stance and kept calm; the legs run underneath.
//
// A hold is data. Carrying holds say where the grip hand is. Shouldered holds say how the gun
// meets the BODY: stock in the shoulder pocket, sight line at the eye. The position then
// follows from that gun's own stock and sight height, so every weapon and every optic seats
// correctly without per-gun numbers. The head comes down onto the stock to meet it.
package player

import rl "vendor:raylib"
import config "../../config"
import engine "../../engine"
import core "../../core"
import sim "../../sim"

Hold :: struct {
	grip:   rl.Vector3, // carried: grip-hand wrist from the right shoulder (x left, y up, z forward)
	yaw:    f32, // barrel: + = toward the character's left
	pitch:  f32, // + = up
	roll:   f32,
	blade:  f32, // chest turned away: right shoulder back, support shoulder forward
	aim:    f32, // how much of the look direction it follows
	lean:   f32, // chest forward lean
	mount:  f32, // 1 = shouldered: placed by stock and sight line instead of `grip`
	line:   f32, // sight line above the shoulder joint
	pocket: f32, // butt plate ahead of the shoulder joint
	inboard: f32, // gun this far toward the head
	cheek:  f32, // 0..1 head down onto the stock
}

Hold_Id :: enum { Ready, Sprint, Hip, Shoulder, Sights, Prone }

HOLDS := [Hold_Id]Hold{
	.Ready    = {grip = {-0.010, -0.237, 0.200}, yaw = 0.62, pitch = -0.42, roll = 0.10, blade = 0.40, aim = 0.15, lean = 0.06},
	.Sprint   = {grip = {-0.060, -0.267, 0.190}, yaw = 0.95, pitch = 0.42, roll = 0.30, blade = 0.18, lean = 0.20},
	.Hip      = {blade = 0.60, aim = 1, lean = 0.13, mount = 1, line = 0.085, pocket = -0.005, inboard = 0.060, cheek = 0.35},
	.Shoulder = {blade = 0.66, aim = 1, lean = 0.21, mount = 1, line = 0.150, pocket = -0.005, inboard = 0.085, cheek = 1},
	.Sights   = {blade = 0.68, aim = 1, lean = 0.21, mount = 1, line = 0.155, pocket = -0.005, inboard = 0.088, cheek = 1},
	.Prone    = {blade = 0.10, aim = 1, mount = 1, line = 0.115, pocket = 0.01, inboard = 0.070, cheek = 0.5},
}

// What the carry needs to know about the gun in hand; filled in by game/controls from the
// item (this package does not know about attachments).
Weapon_Fit :: struct {
	eye:       rl.Vector3, // shooter's eye, weapon space
	butt_z:    f32,
	sway:      rl.Vector2, // current sight wander, radians
	foregrip:  bool,
	reload_time: f32,
}

Weapon_State :: struct {
	weight:  f32, // 0 = empty hands, 1 = carrying
	hold:    Hold,
	raise:   f32, // 0..1 toward a firing hold
	prefab:  ^core.Prefab,
	fit:     Weapon_Fit,
	clip:    f32, // 0..1 a reload clip is driving the arms; the gun rides the right wrist meanwhile
	rest:    core.Transform, // the gun without recoil, model space: where the eye looks from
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
	want: f32 = 1 if o != nil && p.mantle.phase == .None && player_locomotion(p) == .Foot else 0
	if player_swapping(p) && p.active != p.select { want = 0 } // going away
	step := dt / (config.WEAPON_SWAP_TIME * 0.5 if player_swapping(p) else config.GRIP_BLEND_TIME)
	w.weight = clamp(w.weight + clamp(want - w.weight, -step, step), 0, 1)

	// hand the arms over to the clip and take them back, never in one frame
	clip := reload_clip(p) && p.action_t < action_length(p, .Reload) - 0.20
	w.clip = approach(w.clip, 1 if clip else 0, 13, dt)
	if w.clip < 0.004 { w.clip = 0 }

	id := Hold_Id.Ready
	rate := config.WEAPON_LOWER_RATE
	switch {
	case p.stance == .Prone: id = .Prone; rate = 12
	case p.sights:           id = .Sights; rate = p.ads_rate
	case p.aiming:           id = .Shoulder; rate = p.ads_rate
	case p.raise_t > 0:      id = .Hip; rate = config.WEAPON_FIRE_RAISE_RATE
	case p.anim.speed > 5.2 && p.grounded: id = .Sprint; rate = 11
	}
	t := HOLDS[id]
	if !w.valid { w.hold = t; w.valid = true }
	k := 1 - engine.pow_f(2.7182818, -rate * dt)
	h := &w.hold
	h.grip += (t.grip - h.grip) * k
	a := transmute(^[size_of(Hold) / 4 - 3]f32)(rawptr(&h.yaw)) // every scalar after `grip`
	b := transmute(^[size_of(Hold) / 4 - 3]f32)(rawptr(&t.yaw))
	for i in 0 ..< len(a) { a[i] += (b[i] - a[i]) * k }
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
	cheek := p.weapon.hold.cheek * engine.smoothstep(0, 1, p.weapon.weight)
	look := clamp(p.aim_pitch, -0.9, 0.7)
	// onto the stock: the neck drops forward and to the gun side, the head stays on target
	neck := euler(-0.10 * cheek, look * 0.6 - 0.42 * cheek, 0.34 * cheek)
	head := euler(-0.04 * cheek, look * (0.7 + 0.3 * cheek) - 0.06 * cheek, 0.30 * cheek)
	goals := [2]engine.Quat{neck, head}
	for b, k in ([2]int{p.bone.neck, p.bone.head}) {
		cur := engine.pose_facing(&p.pose, b)
		part := w * (0.5 + 0.5 * cheek if k == 0 else 1)
		q := engine.quat_unit(engine.quat_mix(cur, goals[k], part) * conj(cur))
		engine.pose_turn_branch(&p.pose, b, q)
	}
}

// Some reload clips (bolt-action rifles) hold the weapon in the support hand while the
// dominant hand feeds rounds / works the bolt. Those prefabs set `reload_hand: "left"`;
// the gun then rides the left wrist anchor for the reload instead of the right.
@(private)
reload_ride :: proc(p: ^Player) {
	gun := p.right_hand
	if gun == nil { return }
	left := reload_clip(p) && core.object_param(gun, "reload_hand", "right") == "left"
	if left {
		if gun.parent == &p.hand_anchor[.Left] { return }
		if ls := core.prefab_grip_socket(gun.prefab, true); ls != nil {
			gun.parent = &p.hand_anchor[.Left]
			gun.transform = core.transform_inverse(ls.transform)
		}
	} else if gun.parent == &p.hand_anchor[.Left] {
		gun.parent = &p.hand_anchor[.Right]
		gun.transform = core.object_net_hold(gun)
	}
}

@(private)
weapon_solve :: proc(p: ^Player) {
	w := &p.weapon
	if w.weight <= 0 || w.prefab == nil { look_solve(p, 1); return }
	reload_ride(p)
	h := w.hold
	ease := engine.smoothstep(0, 1, w.weight)
	pitch := p.aim_pitch * h.aim
	yaw := p.view_yaw * h.aim
	prone := p.stance == .Prone

	// an additive recoil (ext_fire) rides the carry pose: keep the aim solve fully engaged
	act_atten := f32(0)
	if !p.anim.ext_fire { act_atten = 0.75 * p.anim.action_w }
	act_atten = max(act_atten * (1 - w.clip), w.clip)
	if !prone {
		goal := euler(-h.blade + yaw, clamp(pitch, -1.0, 0.9) * 0.55 - h.lean, 0.28 * p.lean)
		chest_solve(p, goal, ease * (1 - act_atten))
	}
	look_solve(p, ease)

	// ---- place the weapon ----
	arm := p.arm
	j := p.pose.joints
	shoulder := j[arm[.Right].upper].translation
	frame := engine.quat_unit(engine.quat_axis({0, 1, 0}, yaw) * engine.quat_axis({1, 0, 0}, -pitch))
	kick := p.recoil
	grip: rl.Vector3
	if s := core.prefab_grip_socket(w.prefab, false); s != nil { grip = s.transform.position }
	aim_rot := engine.quat_unit(frame * euler(h.yaw, h.pitch, h.roll))
	carried := shoulder + engine.quat_rot(frame, h.grip) - engine.quat_rot(aim_rot, grip)
	seated := shoulder + engine.quat_rot(frame, {h.inboard, h.line - w.fit.eye.y, h.pocket - w.fit.butt_z})
	pos := carried + (seated - carried) * clamp(h.mount, 0, 1)
	w.rest = core.Transform{position = pos, rotation = aim_rot, scale = 1}
	// the kick: straight back into the shoulder with a little muzzle rise
	rot := engine.quat_unit(aim_rot * euler(0, kick * config.WEAPON_KICK_RISE, 0))
	// (braced harder in the sights, or the optic would punch into your eye)
	pos -= engine.quat_rot(rot, {0, 0, kick * config.WEAPON_KICK_BACK * (0.25 if p.sights else 1)})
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
		if hand == .Left {
			if w.fit.foregrip { // around the foregrip instead of under the handguard
				if g := core.prefab_socket(w.prefab, "socket.attach.grip"); g != nil {
					goal.position = core.transform_point(gun, g.transform.position + {0.030, -0.045, -0.050})
				}
			}
			goal.position = within_reach(p, goal.position, engine.quat_rot(rot, {0, 0, 1}))
		}
		if hand == .Left && reload > 0 { goal = reload_hand(p, gun, goal) }
		side: f32 = 1 if hand == .Left else -1
		pole := rl.Vector3{side * 0.35, -1, -0.15}
		if hand == .Left { pole = {0.30, -1, 0.15} }
		if prone { pole = {side * 0.9, -0.5, 0} }
		if w.clip < 1 { hand_solve(p, hand, goal, pole, ease * (1 - engine.smoothstep(0, 1, w.clip))) }
	}
}

// Short arms, long guns: the support hand slides back along the handguard until it reaches.
@(private)
within_reach :: proc(p: ^Player, goal, barrel: rl.Vector3) -> rl.Vector3 {
	b := p.arm[.Left]
	from := p.pose.joints[b.upper].translation
	reach := (rl.Vector3Length(p.pose.offset[b.lower]) + rl.Vector3Length(p.pose.offset[b.wrist])) * 0.97 + config.CLAVICLE_GIVE * 0.8
	d := goal - from
	if rl.Vector3Length(d) <= reach { return goal }
	// closest earlier point on the barrel line that is exactly at arm's length
	m := rl.Vector3DotProduct(d, barrel)
	disc := m * m - (rl.Vector3LengthSqr(d) - reach * reach)
	if disc < 0 { return goal - barrel * m } // abreast of the shoulder
	return goal - barrel * clamp(m - engine.sqrt_f(disc), 0, 0.35)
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
reload_clip :: proc(p: ^Player) -> bool { return p.action == .Reload && p.act_clip_valid && p.anim.use_ext }

@(private)
reload_curve :: proc(p: ^Player) -> f32 {
	if p.action != .Reload || reload_clip(p) { return 0 }
	u := p.action_t / action_length(p, .Reload)
	return engine.smoothstep(0, 0.12, u) * (1 - engine.smoothstep(0.84, 1, u))
}

@(private)
reload_hand :: proc(p: ^Player, gun, grip: core.Transform) -> core.Transform {
	u := p.action_t / action_length(p, .Reload)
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

// Where the eye goes when looking down the sights. Taken from the gun WITHOUT its recoil, so
// the kick is something you see the gun do, not something that shakes your head.
weapon_eye :: proc(p: ^Player) -> (pos: rl.Vector3, ok: bool) {
	if weapon_held(p) == nil { return }
	return to_world(p, core.transform_point(p.weapon.rest, p.weapon.fit.eye)), true
}
