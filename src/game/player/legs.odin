// game/player/legs — feet meet the ground and stay where they were put.
//
// A foot that the animation plants is pinned to that spot in the WORLD until the animation
// lifts it. Standing still, a foot left behind by a turn is lifted and re-placed, one at a
// time, instead of swivelling. The pelvis drops as needed for slopes, crouching and landing.
package player

import rl "vendor:raylib"
import config "../../config"
import engine "../../engine"
import core "../../core"

Foot :: struct {
	locked:   bool,
	at:       rl.Vector3, // world position of the ball of the foot while locked
	yaw:      f32,        // world yaw of the BODY when it was locked
	offset:   rl.Vector3, // leftover correction after release, decaying
	turn:     f32,        // same for yaw
	last_raw: rl.Vector3, // where the target motion had it last frame (world)
	last_src: rl.Vector3, // where the visible animation has it (world)
	clear:    f32,        // extra height while swinging
	swing:    f32,        // > 0: left behind and stepping over; may not touch down yet
	stepping: f32,        // > 0: seconds into a corrective step
	step_from: rl.Vector3,
	step_turn: f32,
	valid:    bool,
}

STEP_TIME :: f32(0.18)
STEP_LIFT :: f32(0.055)

@(private)
to_world :: proc(p: ^Player, v: rl.Vector3) -> rl.Vector3 {
	return p.render_pos + engine.quat_rot(core.quat_from_yaw(p.yaw), v)
}

@(private)
to_model :: proc(p: ^Player, v: rl.Vector3) -> rl.Vector3 {
	return engine.quat_rot(core.quat_from_yaw(-p.yaw), v - p.render_pos)
}

@(private)
flat :: proc(v: rl.Vector3) -> rl.Vector3 { return {v.x, 0, v.z} }

@(private)
legs_solve :: proc(p: ^Player, dt: f32) {
	a := &p.anim
	up := rl.Vector3{0, 1, 0}
	planted := a.motion == .Ground || a.motion == .Stop
	hspd := a.last_hspd
	hold := f32(0.30) if hspd > 0.5 else 0.6 // let go of a pin this far from its foot
	if a.motion == .Stop { hold = 0.5 }
	settled := f32(1) if a.motion == .Ground else 2.5 // no shuffling in the middle of a stop
	idle := hspd < 0.15 && a.speed < 0.6 && a.motion != .Air

	// ---- landing dip: a damped spring kicked by the fall speed ----
	{
		y := f32(15)
		e := engine.pow_f(2.7182818, -y * dt)
		j := a.land_vel + a.land_dip * y
		a.land_dip, a.land_vel = (a.land_dip + j * dt) * e, (a.land_vel - j * y * dt) * e
	}

	target: [Hand]rl.Vector3 // ankle, model space
	toe_goal: [Hand]rl.Vector3
	turn: [Hand]f32
	ground: [Hand]f32
	for h in HANDS {
		f := &p.feet[h]
		leg := p.bone.leg[h]
		ankle, toe := p.pose.joints[leg.foot].translation, p.pose.joints[leg.toe].translation
		src := to_world(p, toe)
		raw := to_world(p, a.raw_toe[h])
		speed: f32 = 99
		if f.valid { speed = rl.Vector3Length(flat(raw - f.last_raw)) / dt }
		f.last_raw = raw
		f.last_src = src
		f.valid = true

		// Contact is decided by the motion being played, not by a transition's leftovers, so
		// a foot that comes down during a blend is pinned right away.
		height := min(toe.y, ankle.y - config.ANKLE_HEIGHT)
		contact := planted && a.raw_height[h] < (0.05 if f.locked else 0.03) &&
			(f.locked || (speed < 1.6 + 0.12 * hspd && height < 0.06))
		if idle && planted { contact = true }
		f.swing = max(0, f.swing - dt)
		if f.swing > 0 && !f.locked { contact = false }

		if f.stepping > 0 {
			f.stepping += dt
			if !idle || !planted { // moving off mid-step: hand over to the gait
				f.offset = flat(step_pos(f, src) - src)
				f.turn = f.step_turn * (1 - f.stepping / STEP_TIME)
				f.stepping = 0
			} else if f.stepping >= STEP_TIME {
				f.stepping = 0
				f.locked = true
				f.at = src
				f.yaw = p.yaw
			}
		} else if f.locked {
			err := flat(f.at - src)
			off_yaw := engine.angle_delta(p.yaw, f.yaw)
			hop := !p.feet[other_hand(h)].locked // keep one foot down
			if !contact || rl.Vector3Length(err) > (hold * 1.5 if hop else hold) {
				if contact { f.swing = config.FOOT_CATCH_UP } // step over instead of dragging
				f.locked = false
				f.offset = err
				f.turn = off_yaw
			} else if idle {
				other := &p.feet[other_hand(h)]
				if other.stepping == 0 && (rl.Vector3Length(err) > config.FOOT_STEP_DIST * settled || abs(off_yaw) > config.FOOT_STEP_YAW) {
					f.locked = false
					f.stepping = 0.0001
					f.step_from = f.at
					f.step_turn = off_yaw
				}
			}
		} else if contact {
			f.locked = true
			f.at = src + f.offset
			f.yaw = p.yaw + f.turn
		}

		pos := src
		lift: f32 = 0
		if f.stepping > 0 {
			u := f.stepping / STEP_TIME
			pos = step_pos(f, src)
			lift = STEP_LIFT * engine.sin_f(engine.PI * clamp(u, 0, 1))
			turn[h] = f.step_turn * (1 - engine.smoothstep(0, 1, u))
		} else if f.locked {
			pos = {f.at.x, src.y, f.at.z}
			turn[h] = engine.angle_delta(p.yaw, f.yaw)
		} else {
			k := engine.pow_f(2.7182818, -config.FOOT_RELEASE_RATE * dt)
			f.offset *= k
			f.turn *= k
			pos = src + f.offset
			turn[h] = f.turn
		}

		// ground under the ball and under the heel, relative to the body's root
		g_toe := clamp(core.terrain_height_at(p.terrain, pos.x, pos.z) - p.render_pos.y, -0.45, 0.45)
		arm := engine.quat_rot(engine.quat_axis(up, turn[h]), ankle - toe)
		aw := pos + engine.quat_rot(core.quat_from_yaw(p.yaw), arm)
		g_ankle := clamp(core.terrain_height_at(p.terrain, aw.x, aw.z) - p.render_pos.y, -0.45, 0.45)
		g_ankle = clamp(g_ankle, g_toe - 0.10, g_toe + 0.10)
		ik := a.ik_scale
		toe_m := to_model(p, pos)
		swinging := planted && !f.locked && f.stepping == 0 && hspd > 0.4
		lift_to: f32 = 0
		if swinging { lift_to = config.FOOT_CLEARANCE }
		if f.swing > 0 && planted { lift_to = config.FOOT_CLEARANCE * 1.8 }
		f.clear = approach(f.clear, lift_to, 30, dt)
		toe_goal[h] = {toe_m.x, (max(toe.y, lift) if planted else toe.y) + g_toe * ik, toe_m.z}
		target[h] = {toe_m.x + arm.x, (max(ankle.y, config.ANKLE_HEIGHT + lift) if lift > 0 else ankle.y) + g_ankle * ik, toe_m.z + arm.z}
		ground[h] = min(g_toe, g_ankle) * ik
		if a.motion == .Air && g_toe < 0.3 { // never through the floor (a wall ahead is not floor)
			toe_goal[h].y = max(toe_goal[h].y, g_toe)
			target[h].y = max(target[h].y, g_ankle + config.ANKLE_HEIGHT)
		} else if planted {
			toe_goal[h].y = max(toe_goal[h].y, g_toe - 0.004 + f.clear)
			target[h].y = max(target[h].y, g_ankle + config.ANKLE_HEIGHT - 0.012 + f.clear)
		}
	}
	if a.motion == .Prone || a.motion == .Reach || (a.motion == .Climb && a.ik_scale <= 0) {
		for &f in p.feet { f = {} }
		p.pelvis = approach(p.pelvis, 0, 18, dt)
		return
	}

	// ---- pelvis ----
	low := min(ground[.Left], ground[.Right], 0)
	p.pelvis = approach(p.pelvis, low, 18, dt)
	drop := p.pelvis + clamp(a.land_dip, -0.20, 0)
	if a.motion == .Ground {
		// crouched movement reuses the upright gait, lowered: the feet keep their targets
		drop -= config.CROUCH_DROP * a.crouch * engine.smoothstep(0.1, 0.9, a.speed)
	}
	if a.motion == .Air { drop = 0 }
	// A leg at full stretch rolls over the ball of the foot: the heel comes up so the toe can
	// stay where it was planted. Only if that is not enough do the hips come down.
	extra: f32 = 0
	for h in HANDS {
		leg := p.bone.leg[h]
		size := rl.Vector3Length(p.pose.offset[leg.toe])
		// the ankle sits exactly one foot-length from the ball, so solving it places the ball
		target[h] = toe_goal[h] + rl.Vector3Normalize(target[h] - toe_goal[h]) * size
		if !(p.feet[h].locked || p.feet[h].stepping > 0) { continue }
		hip := p.pose.joints[leg.up].translation + {0, drop - p.pelvis_reach, 0}
		reach := (rl.Vector3Length(p.pose.offset[leg.knee]) + rl.Vector3Length(p.pose.offset[leg.foot])) * 0.995
		if rl.Vector3Distance(hip, target[h]) > reach {
			for _ in 0 ..< 16 {
				k := hip + rl.Vector3Normalize(target[h] - hip) * reach
				target[h] = toe_goal[h] + rl.Vector3Normalize(k - toe_goal[h]) * size
			}
		}
		short := rl.Vector3Distance(hip, toe_goal[h]) - (reach + size * 0.85)
		extra = max(extra, short * 1.3)
	}
	p.pelvis_reach = approach(p.pelvis_reach, clamp(p.pelvis_reach + extra, 0, 0.22) if extra > 0 else 0, 30 if extra > 0 else 8, dt)
	drop -= p.pelvis_reach
	engine.pose_translate(&p.pose, {0, drop, 0})
	if a.crouch > 0 && a.motion == .Ground {
		lean := config.CROUCH_LEAN * a.crouch * engine.smoothstep(0.1, 0.9, a.speed)
		engine.pose_turn_branch(&p.pose, p.bone.spine, engine.quat_axis({1, 0, 0}, lean))
	}

	// ---- legs ----
	for h in HANDS {
		leg := p.bone.leg[h]
		j := p.pose.joints
		foot_rot := j[leg.foot].rotation
		toe_rot := j[leg.toe].rotation
		// knees keep the animation's bend plane, nudged forward so straight legs are stable
		q := engine.quat_axis(up, turn[h] * 0.5)
		line := (j[leg.up].translation + j[leg.foot].translation) * 0.5
		toes := engine.quat_rot(q, flat(j[leg.toe].translation - j[leg.foot].translation))
		pole := engine.quat_rot(q, j[leg.knee].translation - line) + toes * 0.6
		engine.pose_limb_ik(&p.pose, leg.up, leg.knee, leg.foot, target[h], pole)
		spin := engine.quat_axis(up, turn[h])
		engine.pose_rotate_branch(&p.pose, leg.foot, engine.quat_unit(spin * foot_rot))
		// put the ball of the foot at exactly its height; the foot's length decides the rest
		at := p.pose.joints[leg.foot].translation
		size := rl.Vector3Length(p.pose.offset[leg.toe])
		down := clamp(toe_goal[h].y - at.y, -size * 0.98, size * 0.98)
		ahead := flat(toe_goal[h] - target[h])
		if rl.Vector3Length(ahead) > 0.001 {
			dir := rl.Vector3Normalize(ahead) * engine.sqrt_f(size * size - down * down)
			engine.pose_aim_joint(&p.pose, leg.foot, leg.toe, at + {dir.x, down, dir.z})
		}
		if a.ik_scale > 0 { engine.pose_rotate_branch(&p.pose, leg.toe, engine.quat_unit(spin * toe_rot)) }
	}
}

@(private)
step_pos :: proc(f: ^Foot, goal: rl.Vector3) -> rl.Vector3 {
	u := engine.smoothstep(0, 1, f.stepping / STEP_TIME)
	r := f.step_from + (goal - f.step_from) * u
	r.y = goal.y
	return r
}
