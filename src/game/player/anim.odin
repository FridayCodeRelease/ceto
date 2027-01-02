// game/player/anim — which motion plays.
//
// Every frame produces ONE bone-space pose from the kinematic state. When the *kind* of
// motion changes (start, stop, jump, land, mantle, new strafe direction) the switch is
// immediate and the visible difference is decayed by engine.Inertia: input is never held up
// by a cross-fade. Speed and direction inside one kind are continuous blends.
package player

import rl "vendor:raylib"
import config "../../config"
import engine "../../engine"
import core "../../core"
import sim "../../sim"

Clip_Id :: enum {
	Idle, Walk, Run,
	Walk_L, Walk_R, Run_L, Run_R,
	Crouch_Idle, Prone_Idle, Prone_Crawl,
	Jump, Run_Stop, Climb,
	Punch, Impact, Fire,
	Swim, Swim_Tread, Swim_Edge,
}

// `dist`: metres travelled per cycle, measured from the planted foot. Phase advances by
// distance / dist, so the feet cover exactly the ground the body covers.
Clip_Info :: struct {
	name: string,
	dur:  f32, // seconds (last key)
	dist: f32,
}

CLIP_INFO := [Clip_Id]Clip_Info{
	.Idle        = {"free_idle", 4.117, 0},
	.Walk        = {"free_walk", 0.533, 3.14 * 0.517},
	.Run         = {"free_run", 0.383, 8.26 * 0.367},
	.Walk_L      = {"strafe_walk_left", 0.533, 3.24 * 0.517},
	.Walk_R      = {"strafe_walk_right", 0.533, 3.24 * 0.517},
	.Run_L       = {"strafe_run_left", 0.350, 8.43 * 0.333},
	.Run_R       = {"strafe_run_right", 0.350, 8.44 * 0.333},
	.Crouch_Idle = {"free_crouch_idle", 2.0, 0},
	.Prone_Idle  = {"prone_idle", 2.0, 0},
	.Prone_Crawl = {"prone_crawl", 1.233, 0.314 * 1.233},
	.Jump        = {"free_jump", 1.1, 0},
	.Run_Stop    = {"run_stop", 0.9, 0},
	.Climb       = {"climb_ledge", 3.85, 0},
	.Punch       = {"punch", 0.867, 0},
	.Impact      = {"impact", 0.717, 0},
	.Fire        = {"fire", 0.15, 0},
	// Mixamo swim cycles: `dist` is a tuned stride (the mocap covers ~2 m per slow cycle;
	// we play it a little faster so a 2 m/s swimmer still looks like they are moving).
	.Swim        = {"swim", 4.517, 4.4},
	.Swim_Tread  = {"tread", 3.0, 0},
	.Swim_Edge   = {"swim_edge", 5.0, 2.8},
}

// The clips are authored with the model origin at the ground; lift them so the body sits in
// the surface (the player's anchor is SWIM_FLOAT below the waterline).
SWIM_FLOAT_OFFSET  :: f32(0.70)
TREAD_FLOAT_OFFSET :: f32(0.17)

// Water depth under the swimmer (water surface - sea/river bed), 0 on a dry level.
@(private)
swim_depth :: proc(p: ^Player) -> f32 {
	if p.water.height == nil { return 0 }
	return p.water.height(p.water.ctx, p.render_pos.x, p.render_pos.z) -
		core.terrain_height_at(p.terrain, p.render_pos.x, p.render_pos.z)
}

Motion :: enum {
	Ground,
	Stop,
	Air,
	Reach,
	Climb,
	Prone,
	Swim,  // flat in the water, going somewhere
	Tread, // upright, staying afloat
	Board, // hauling out of the water onto a boat
	Seat,  // sat in a vehicle
}

Heading :: enum { Forward, Back, Left, Right }

Anim :: struct {
	motion:      Motion,
	heading:     Heading,
	mirrored:    bool, // run_stop played for the other foot
	phase:       f32,  // locomotion cycle, 0 = right foot mid-stance, 0.5 = left
	speed:       f32,  // smoothed ground speed, for blend weights only
	last_hspd:   f32,
	last_vel:    rl.Vector3,
	moving:      bool,
	swim_pitch:  f32,
	hip_yaw:     f32,  // lower body turned toward the direction of travel
	crouch:      f32,  // 0..1
	idle_t:      f32,
	stop_t:      f32,
	stop_from:   f32,  // where in run_stop to enter (0..1)
	vy:          f32,  // last airborne vertical speed
	land_dip:    f32,
	land_vel:    f32,
	inertia:     engine.Inertia,
	shown:       engine.Local_Pose, // last frame's pose, before IK
	valid:       bool,
	action_w:    f32,
	action_clip: Clip_Id,
	action_ph:   f32,
	use_ext:     bool, // the action clip comes from p.act_clip (weapon operation retarget)
	ext_fire:    bool, // ... and it is a recoil clip applied additively over the carry pose
	ik_scale:    f32, // how much the ground may move the feet
	raw_toe:     [Hand]rl.Vector3, // feet of the target motion, ignoring any transition
	raw_height:  [Hand]f32,
}

Bones :: struct {
	hips, spine, spine1, spine2, neck, head: int,
	leg: [Hand]Leg_Bones,
	shoulder: [Hand]int,
}

Leg_Bones :: struct { up, knee, foot, toe: int }

@(private)
bones_find :: proc(p: ^Player) {
	f :: proc(p: ^Player, n: string) -> int { return engine.pose_find_bone(&p.pose, n) }
	p.bone = Bones{
		hips = f(p, "mixamorig:Hips"), spine = f(p, "mixamorig:Spine"), spine1 = f(p, "mixamorig:Spine1"),
		spine2 = f(p, "mixamorig:Spine2"), neck = f(p, "mixamorig:Neck"), head = f(p, "mixamorig:Head"),
	}
	p.bone.leg[.Left] = {f(p, "mixamorig:LeftUpLeg"), f(p, "mixamorig:LeftLeg"), f(p, "mixamorig:LeftFoot"), f(p, "mixamorig:LeftToeBase")}
	p.bone.leg[.Right] = {f(p, "mixamorig:RightUpLeg"), f(p, "mixamorig:RightLeg"), f(p, "mixamorig:RightFoot"), f(p, "mixamorig:RightToeBase")}
	p.bone.shoulder = {.Left = f(p, "mixamorig:LeftShoulder"), .Right = f(p, "mixamorig:RightShoulder")}
}

@(private)
anim_reset :: proc(p: ^Player) {
	p.anim = {}
	p.feet = {}
	p.pelvis = 0
	p.weapon = {}
}

@(private)
sample :: proc(p: ^Player, id: Clip_Id, phase: f32) -> engine.Local_Pose {
	return engine.clip_sample(p.clips[id], phase)
}

@(private)
sample_time :: proc(p: ^Player, id: Clip_Id, secs: f32) -> engine.Local_Pose {
	return engine.clip_sample(p.clips[id], secs / CLIP_INFO[id].dur)
}

@(private)
approach :: proc(x, target, rate, dt: f32) -> f32 {
	return x + (target - x) * (1 - engine.pow_f(2.7182818, -rate * dt))
}

// Horizontal velocity in body space: x = the character's left, y = forward.
@(private)
body_velocity :: proc(p: ^Player) -> [2]f32 {
	s, c := engine.sin_f(p.yaw), engine.cos_f(p.yaw)
	return {p.velocity.x * c - p.velocity.z * s, p.velocity.x * s + p.velocity.z * c}
}

// ---- actions --------------------------------------------------------------------
@(private)
action_length :: proc(p: ^Player, a: Action) -> f32 {
	switch a {
	case .None:   return 0
	case .Punch:  return CLIP_INFO[.Punch].dur / config.ACTION_PUNCH_RATE
	case .Impact: return CLIP_INFO[.Impact].dur / config.ACTION_IMPACT_RATE
	case .Fire:   return p.act_clip_dur if p.act_clip_valid && p.anim.use_ext else CLIP_INFO[.Fire].dur
	case .Reload: return p.act_clip_dur if p.act_clip_valid && p.anim.use_ext else config.WEAPON_RELOAD_TIME
	}
	return 0
}

@(private)
actions_advance :: proc(p: ^Player, dt: f32) {
	a := &p.anim
	if p.action != .None {
		p.action_t += dt
		if p.action_t >= action_length(p, p.action) { p.action = .None }
	}
	want: f32 = 0
	rise: f32 = 15
	switch p.action {
	case .Punch, .Impact:
		a.action_clip = .Punch if p.action == .Punch else .Impact
		a.action_ph = p.action_t / action_length(p, p.action)
		if a.action_ph < 0.72 { want = 1 } // start returning before the clip ends
	case .Fire:
		// the firing-rig recoil clip plays over the carry pose; snap in, ease back out
		a.action_clip = .Fire
		a.action_ph = clamp(p.action_t / action_length(p, p.action), 0, 1)
		if a.action_ph < 0.72 { want = 1 }
		rise = 40
	case .Reload:
		if p.anim.use_ext {
			a.action_ph = clamp(p.action_t / action_length(p, p.action), 0, 1)
			want = 1
		} else {
			a.action_ph = min(1, a.action_ph + dt * 1.2)
		}
	case .None:
		a.action_ph = min(1, a.action_ph + dt * 1.2)
	}
	a.action_w = approach(a.action_w, want, rise if want > 0 else 11, dt)
	if a.action_w < 0.002 { a.action_w = 0 }
	p.raise_t = max(0, p.raise_t - dt)
	// recoil: stiff critically damped spring
	y := f32(26)
	e := engine.pow_f(2.7182818, -y * dt)
	j := p.recoil_vel + p.recoil * y
	p.recoil, p.recoil_vel = (p.recoil + j * dt) * e, (p.recoil_vel - j * y * dt) * e
}

// ---- locomotion -------------------------------------------------------------------
@(private)
pick_heading :: proc(cur: Heading, ang: f32) -> Heading {
	d := abs(ang) * engine.RAD2DEG
	fwd_limit: f32 = 70 if cur == .Forward else 55
	back_limit: f32 = 110 if cur == .Back else 125
	if d < fwd_limit { return .Forward }
	if d > back_limit { return .Back }
	return .Left if ang > 0 else .Right
}

@(private)
HEADING_YAW := [Heading]f32{.Forward = 0, .Back = engine.PI, .Left = engine.PI / 2, .Right = -engine.PI / 2}

// Ball-of-foot positions of a pose, body space, without evaluating the whole skeleton.
@(private)
toes_of :: proc(p: ^Player, l: ^engine.Local_Pose) -> (toe: [Hand]rl.Vector3, height: [Hand]f32) {
	for h in HANDS {
		b := p.bone.leg[h]
		q := l.rot[p.bone.hips]
		at := l.root
		for i in ([4]int{b.up, b.knee, b.foot, b.toe}) {
			at += engine.quat_rot(q, p.pose.offset[i])
			q = q * l.rot[i]
			if i == b.foot { height[h] = at.y - config.ANKLE_HEIGHT }
		}
		toe[h] = at
		height[h] = min(height[h], at.y)
	}
	return
}

// Where the feet are on screen right now, body space.
@(private)
toes_shown :: proc(p: ^Player) -> (toe: [Hand]rl.Vector3) {
	for h in HANDS { toe[h] = p.pose.joints[p.bone.leg[h].toe].translation }
	return
}

@(private)
toe_cost :: proc(a, b: [Hand]rl.Vector3) -> f32 {
	return rl.Vector3LengthSqr(a[.Left] - b[.Left]) + rl.Vector3LengthSqr(a[.Right] - b[.Right])
}

// Pick the moment of the stride whose feet are closest to where they already are.
@(private)
match_phase :: proc(p: ^Player, heading: Heading, yaw: f32) -> f32 {
	now := toes_shown(p)
	q := engine.quat_axis({0, 1, 0}, yaw)
	best, best_cost: f32 = p.anim.phase, 1e9
	w := engine.smoothstep(config.ANIM_RUN_BLEND_LO, config.ANIM_RUN_BLEND_HI, p.anim.last_hspd)
	for i in 0 ..< 24 {
		ph := f32(i) / 24
		pose := gait_pose(p, heading, ph, w)
		toe, _ := toes_of(p, &pose)
		for h in HANDS { toe[h] = engine.quat_rot(q, toe[h]) }
		c := toe_cost(toe, now)
		if c < best_cost { best_cost = c; best = ph }
	}
	return best
}

// Same for run_stop: which foot leads, and how far in to start.
@(private)
match_stop :: proc(p: ^Player) -> (from: f32, mirrored: bool) {
	now := toes_shown(p)
	best: f32 = 1e9
	for i in 0 ..= 12 {
		u := f32(i) / 12 * 0.36 // the plant is over by then
		pose := sample(p, .Run_Stop, u)
		for m in ([2]bool{false, true}) {
			l := engine.local_mirror(&p.pose, &pose) if m else pose
			toe, _ := toes_of(p, &l)
			if c := toe_cost(toe, now); c < best { best = c; from = u; mirrored = m }
		}
	}
	return
}

@(private)
gait_clips :: proc(h: Heading) -> (walk, run: Clip_Id) {
	#partial switch h {
	case .Left:  return .Walk_L, .Run_L
	case .Right: return .Walk_R, .Run_R
	}
	return .Walk, .Run
}

@(private)
gait_pose :: proc(p: ^Player, heading: Heading, phase, run_w: f32) -> engine.Local_Pose {
	walk_id, run_id := gait_clips(heading)
	w := sample(p, walk_id, phase)
	r := sample(p, run_id, phase)
	return engine.local_blend(&w, &r, run_w)
}

@(private)
locomotion :: proc(p: ^Player, hspd, dt: f32) -> engine.Local_Pose {
	a := &p.anim
	run_w := engine.smoothstep(config.ANIM_RUN_BLEND_LO, config.ANIM_RUN_BLEND_HI, a.speed)
	walk_id, run_id := gait_clips(a.heading)
	stride := CLIP_INFO[walk_id].dist + (CLIP_INFO[run_id].dist - CLIP_INFO[walk_id].dist) * run_w
	if a.crouch > 0 { stride *= 1 - 0.25 * a.crouch } // shorter, quicker steps when low
	step := hspd * dt / stride
	a.phase = engine.fmod_f(a.phase + (-step if a.heading == .Back else step), 1)
	move := gait_pose(p, a.heading, a.phase, run_w)
	if walk_id != .Walk {
		// the strafe clips carry sword-and-shield arms; borrow the neutral ones
		wf := sample(p, .Walk, a.phase)
		rf := sample(p, .Run, a.phase)
		arms := engine.local_blend(&wf, &rf, run_w)
		copy_arms(p, &move, &arms)
	}

	// idle <-> moving
	a.idle_t = engine.fmod_f(a.idle_t + dt, CLIP_INFO[.Idle].dur)
	idle := sample_time(p, .Idle, a.idle_t)
	if a.crouch > 0 {
		ci := sample_time(p, .Crouch_Idle, engine.fmod_f(a.idle_t, 2))
		idle = engine.local_blend(&idle, &ci, a.crouch)
	}
	return engine.local_blend(&idle, &move, engine.smoothstep(0.1, 0.9, a.speed))
}

@(private)
copy_arms :: proc(p: ^Player, dst, src: ^engine.Local_Pose) {
	for h in HANDS {
		for i in 0 ..< len(p.pose.joints) {
			if engine.pose_descends_from(&p.pose, i, p.bone.shoulder[h]) { dst.rot[i] = src.rot[i] }
		}
	}
}

// ---- jump ---------------------------------------------------------------------------
// The clip is matched to the arc, not to time: rising plays push-off -> apex from vertical
// speed, falling plays apex -> touchdown from the time left until the ground. The clip's
// legs are therefore straight and its feet down exactly when the sim lands.
JUMP_OFF  :: f32(22.0 / 60)
JUMP_TOP  :: f32(31.0 / 60)
JUMP_DOWN :: f32(39.5 / 60)

@(private)
airborne :: proc(p: ^Player, hspd, dt: f32) -> engine.Local_Pose {
	a := &p.anim
	g := config.PLAYER_GRAVITY
	vy := p.velocity.y
	t: f32
	if vy > 0 {
		t = JUMP_OFF + (JUMP_TOP - JUMP_OFF) * (1 - clamp(vy / config.PLAYER_JUMP_SPEED, 0, 1))
	} else {
		h := max(0, p.render_pos.y - core.terrain_height_at(p.terrain, p.render_pos.x, p.render_pos.z))
		left := (vy + engine.sqrt_f(vy * vy + 2 * g * h)) / g
		half := config.PLAYER_JUMP_SPEED / g
		t = JUMP_DOWN - (JUMP_DOWN - JUMP_TOP) * clamp(left / half, 0, 1)
	}
	pose := sample_time(p, .Jump, t)
	// The clip lifts the hips itself; the sim already does that.
	pose.root = {0, 0.86 + 0.07 * engine.smoothstep(JUMP_OFF, JUMP_DOWN, t), 0}
	// Moving jumps keep a running split in the legs; standing ones tuck less than the mocap.
	run := engine.smoothstep(1.5, 5, hspd)
	still := sample_time(p, .Idle, a.idle_t)
	stride := sample(p, .Run, engine.fmod_f(a.phase, 1))
	a.phase = engine.fmod_f(a.phase + hspd * dt / CLIP_INFO[.Run].dist * 0.45, 1)
	settle := engine.smoothstep(JUMP_TOP, JUMP_DOWN, t) // legs must be the clip's by touchdown
	tuck := 0.40 * (1 - 0.6 * settle)
	for h in HANDS {
		leg := p.bone.leg[h]
		for i in ([3]int{leg.up, leg.knee, leg.foot}) {
			q := engine.quat_mix(pose.rot[i], still.rot[i], tuck)
			pose.rot[i] = engine.quat_mix(q, stride.rot[i], 0.6 * run)
		}
	}
	arms := sample(p, .Run, a.phase)
	arm_mix := engine.local_blend(&pose, &arms, 0.45 + 0.25 * run)
	copy_arms(p, &pose, &arm_mix)
	return pose
}

// ---- ledge ----------------------------------------------------------------------------
// climb_ledge had its root motion removed as a straight line on export. Measured from its
// planted hands and feet, that line was CLIMB_RISE up and CLIMB_RUN forward, with the lip
// CLIMB_LIP above the clip's origin; adding it back puts the body where the mocap had it.
CLIMB_RISE  :: f32(1.64)
CLIMB_RUN   :: f32(0.39)
CLIMB_LIP   :: f32(2.35)
CLIMB_EDGE  :: f32(0.08)
CLIMB_START :: f32(95.0 / 60) // hanging, first foot up
CLIMB_LOW   :: f32(118.0 / 60) // enter later for a low ledge
CLIMB_END   :: f32(214.0 / 60)

@(private)
climb_u :: proc(p: ^Player) -> f32 {
	return clamp(p.mantle.t / sim.mantle_climb_time(p.mantle), 0, 1)
}

// Hips position relative to the lip (y up, z past the edge) at clip time t.
@(private)
climb_hips :: proc(pose: ^engine.Local_Pose, t: f32) -> rl.Vector3 {
	k := t / CLIP_INFO[.Climb].dur
	return {pose.root.x, pose.root.y + CLIMB_RISE * k - CLIMB_LIP, pose.root.z + CLIMB_RUN * k - CLIMB_EDGE}
}

@(private)
climbing :: proc(p: ^Player) -> engine.Local_Pose {
	m := p.mantle
	u := climb_u(p)
	low := 1 - clamp((m.lip.y - m.from.y - 1.0) / 0.9, 0, 1)
	start := CLIMB_START + (CLIMB_LOW - CLIMB_START) * low
	t := start + (CLIMB_END - start) * u
	pose := sample_time(p, .Climb, t)
	rel := climb_hips(&pose, t)
	fx, fz := engine.sin_f(m.yaw), engine.cos_f(m.yaw)
	along := (p.render_pos.x - m.lip.x) * fx + (p.render_pos.z - m.lip.z) * fz
	// absolute placement around the lip; the sim root only has to end in the right spot
	pose.root = {rel.x, m.lip.y + rel.y - p.render_pos.y, rel.z - along}
	// the mocap ends in a squat; stand up as the sim root settles on top
	end := engine.smoothstep(0.7, 1, u)
	if end > 0 {
		idle := sample_time(p, .Idle, 0)
		pose = engine.local_blend(&pose, &idle, end * 0.6)
	}
	return pose
}

// ---- the graph ------------------------------------------------------------------------
@(private)
anim_evaluate :: proc(p: ^Player, dt: f32) -> engine.Local_Pose {
	a := &p.anim
	bones := len(p.pose.joints)
	hspd := rl.Vector3Length({p.velocity.x, 0, p.velocity.z})
	bv := body_velocity(p)
	drop := (a.last_hspd - hspd) / dt // m/s^2 of slowing down
	was := a.last_hspd
	// slowing along the line of travel, as opposed to dipping while the velocity turns
	dv := flat(p.velocity - a.last_vel)
	straight := was > 0.1 && abs(rl.Vector3CrossProduct(dv, a.last_vel).y) < 0.35 * rl.Vector3Length(dv) * rl.Vector3Length(a.last_vel)
	a.last_vel = flat(p.velocity)
	a.last_hspd = hspd
	a.speed = approach(a.speed, hspd, 30 if hspd > a.speed else 22, dt)
	a.crouch = approach(a.crouch, 1 if p.stance == .Crouch && p.mantle.phase == .None else 0, 14, dt)
	if a.crouch < 0.002 { a.crouch = 0 }

	// ---- choose the motion ----
	motion := Motion.Ground
	heading := a.heading
	half_life := config.ANIM_HALF_LIFE
	rematch := false // look for the best-fitting point in the stride
	switch player_locomotion(p) {
	case .Vehicle:   motion = .Seat;  half_life = 0.09
	case .Swim_Edge: motion = .Board; half_life = 0.12
	case .Swim: // locomotion changes: tread in place, swim when going somewhere
		fast := hspd + (abs(p.velocity.y) if hspd > 0.35 else 0) // bobbing and sinking are not swimming
		motion = .Swim if fast > (0.45 if a.motion == .Swim else 0.8) else .Tread
		half_life = 0.16
	case .Foot:
		switch {
		case p.mantle.phase == .Climb: motion = .Climb; half_life = 0.07
		case p.mantle.phase == .Reach: motion = .Reach; half_life = 0.035
		case p.stance == .Prone:       motion = .Prone; half_life = 0.09
		case !p.grounded:              motion = .Air;   half_life = 0.04
		}
	}
	if a.motion == .Prone && motion == .Ground { half_life = 0.09 }
	if motion == .Air { a.vy = p.velocity.y }

	if motion == .Ground {
		if hspd > 0.3 {
			heading = pick_heading(a.heading, engine.atan2_f(bv.x, bv.y))
			if !a.moving { a.moving = true; rematch = true }
		} else if a.speed < 0.3 {
			a.moving = false
		}
		// Let go of the keys at speed: brake with the run_stop clip. A collision also stops
		// you, but within one step, and that goes straight to a ready stance instead.
		braking := straight && drop > 12 && drop < 70
		if a.motion == .Ground && braking && was > 3.0 && a.heading == .Forward && p.stance == .Standing && a.crouch < 0.1 {
			motion = .Stop
			a.stop_t = 0
			a.stop_from, a.mirrored = match_stop(p)
			half_life = 0.045
		} else if a.motion == .Stop {
			pushing := drop < 1 && hspd > 0.4 && a.stop_t > 0.03
			if a.stop_t < config.ANIM_STOP_TIME * (1 - a.stop_from) && !pushing && p.stance == .Standing {
				motion = .Stop
			} else if !pushing {
				half_life = 0.08
			}
		}
	}

	changed := motion != a.motion || (motion == .Ground && heading != a.heading)
	if a.motion == .Air && motion != .Air && p.grounded { // touchdown: knees take the speed
		a.land_vel -= clamp(-a.vy, 0, 14) * 0.24
	}
	if a.motion == .Reach || a.motion == .Climb {
		if motion == .Ground { a.moving = hspd > 0.3; half_life = 0.08; a.speed = hspd }
	}
	want_yaw: f32 // lower body toward the direction of travel, relative to the clip's own
	if motion == .Ground && hspd > 0.4 {
		ang := engine.atan2_f(bv.x, bv.y)
		want_yaw = engine.angle_delta(HEADING_YAW[heading], ang) * engine.smoothstep(0.4, 1.5, hspd)
	}
	if motion == .Ground && hspd > 0.3 && a.valid && (changed || rematch) {
		a.phase = match_phase(p, heading, want_yaw)
		changed = true
	}
	a.motion = motion
	a.heading = heading

	// ---- sample it ----
	pose: engine.Local_Pose
	a.ik_scale = 1
	switch motion {
	case .Ground:
		pose = locomotion(p, hspd, dt)
	case .Stop:
		a.stop_t += dt
		// quick to the plant, then settle at mocap speed
		u := a.stop_from + a.stop_t / config.ANIM_STOP_TIME
		s := CLIP_INFO[.Run_Stop].dur * (1 - (1 - u) * (1 - u) / (1 - a.stop_from))
		clip := sample_time(p, .Run_Stop, s)
		if a.mirrored { clip = engine.local_mirror(&p.pose, &clip) }
		idle := sample_time(p, .Idle, 0)
		// The mocap is a deep lunge. Take some of it: legs brace, the head stays up.
		pose = engine.local_blend(&idle, &clip, config.ANIM_STOP_AMOUNT)
		for i in ([5]int{p.bone.spine, p.bone.spine1, p.bone.spine2, p.bone.neck, p.bone.head}) {
			pose.rot[i] = engine.quat_mix(idle.rot[i], clip.rot[i], config.ANIM_STOP_AMOUNT * 0.35)
		}
		copy_arms(p, &pose, &idle)
	case .Air:
		pose = airborne(p, hspd, dt)
		a.ik_scale = 0
	case .Reach:
		pose = sample_time(p, .Climb, 1.0 / 60) // dead hang: both arms straight up
		legs := sample_time(p, .Jump, JUMP_TOP)
		still := sample_time(p, .Idle, 0)
		for h in HANDS {
			leg := p.bone.leg[h]
			for i in ([3]int{leg.up, leg.knee, leg.foot}) { pose.rot[i] = engine.quat_mix(still.rot[i], legs.rot[i], 0.35) }
		}
		pose.root = {0, 0.93, 0}
		a.ik_scale = 0
	case .Climb:
		pose = climbing(p)
		a.ik_scale = engine.smoothstep(0.72, 1, climb_u(p))
	case .Swim:
		// forward stroke (mixamo crawl), played by distance
		pace := rl.Vector3Length(p.velocity)
		a.phase = engine.fmod_f(a.phase + pace * dt / max(CLIP_INFO[.Swim].dist, 0.5), 1)
		pose = sample(p, .Swim, a.phase)
		pose.root.y += SWIM_FLOAT_OFFSET
		// diving and surfacing tilt the body along the look direction
		a.swim_pitch = approach(a.swim_pitch, clamp(engine.atan2_f(p.velocity.y, max(hspd, 0.3)), -1.2, 1.2) if abs(p.velocity.y) > 0.5 else 0.0, 6, dt)
		tilt := engine.quat_axis({1, 0, 0}, -a.swim_pitch)
		pose.rot[p.bone.hips] = engine.quat_unit(tilt * pose.rot[p.bone.hips])
	case .Board:
		// swim up to the gunwale and haul out (one-shot; the vehicle seats us when it ends)
		u := clamp(p.board_t / max(p.board_dur, 0.1), 0, 1)
		pose = sample(p, .Swim_Edge, u)
		a.ik_scale = 0
	case .Tread:
		a.phase = engine.fmod_f(a.phase + dt / CLIP_INFO[.Swim_Tread].dur, 1)
		pose = sample(p, .Swim_Tread, a.phase)
		pose.root.y += TREAD_FLOAT_OFFSET
	case .Prone:
		step := hspd * dt / CLIP_INFO[.Prone_Crawl].dist
		a.phase = engine.fmod_f(a.phase + (-step if bv.y < -0.05 else step), 1)
		a.idle_t = engine.fmod_f(a.idle_t + dt, 2)
		still := sample_time(p, .Prone_Idle, a.idle_t)
		crawl := sample(p, .Prone_Crawl, a.phase)
		pose = engine.local_blend(&still, &crawl, engine.smoothstep(0.02, 0.3, a.speed))
		a.ik_scale = 0
	case .Seat:
		// a seated clip (vehicle driver/passenger) held at its first frame
		if c, ok := p.weapon_clips[p.ride_clip]; ok {
			pose = engine.clip_sample(c, 0)
		} else {
			pose = sample_time(p, .Idle, 0)
		}
		a.ik_scale = 0
	}
	if motion == .Swim || motion == .Tread || motion == .Board { a.ik_scale = 0 }

	// ---- turn the lower body ----
	if changed && motion == .Ground {
		a.hip_yaw = want_yaw // the inertia below hides the switch
	} else {
		a.hip_yaw = approach(a.hip_yaw, want_yaw, 16, dt)
	}
	if abs(a.hip_yaw) > 0.001 {
		turn_hips(p, &pose, a.hip_yaw)
	}

	a.raw_toe, a.raw_height = toes_of(p, &pose)

	// ---- transition ----
	if changed && a.valid {
		engine.inertia_begin(&a.inertia, &a.shown, &pose, half_life, bones)
	}
	if a.valid { engine.inertia_apply(&a.inertia, &pose, dt, bones) }
	a.shown = pose
	a.valid = true

	if a.action_w > 0 { action_layer(p, &pose, hspd) }
	return pose
}

// Yaw the hips and take it back out over the spine, so the chest keeps facing the aim.
@(private)
turn_hips :: proc(p: ^Player, l: ^engine.Local_Pose, yaw: f32) {
	up := rl.Vector3{0, 1, 0}
	hips := p.bone.hips
	l.rot[hips] = engine.quat_unit(engine.quat_axis(up, yaw) * l.rot[hips])
	// each spine bone's parent frame is close to upright, so a local yaw is a body yaw
	for i in ([3]int{p.bone.spine, p.bone.spine1, p.bone.spine2}) {
		l.rot[i] = engine.quat_unit(engine.quat_axis(up, -yaw / 3) * l.rot[i])
	}
}

// Punches and hit reactions play over whatever the legs are doing. Standing still the whole
// body joins in; on the move only the torso and arms do, and the run underneath never stops.
@(private)
action_layer :: proc(p: ^Player, base: ^engine.Local_Pose, hspd: f32) {
	a := &p.anim
	if a.ext_fire && p.act_clip_valid {
		// firing recoil: apply the clip's delta from its own frame 0 (hipfire base) to the
		// torso only, additively. The clip is authored as an aim-stance recoil cycle, so
		// taking the relative rotation keeps our carry pose and just kicks the chest/head.
		act0 := engine.clip_sample(p.act_clip, 0)
		act := engine.clip_sample(p.act_clip, a.action_ph)
		w := a.action_w
		for b in ([5]int{p.bone.spine, p.bone.spine1, p.bone.spine2, p.bone.neck, p.bone.head}) {
			rel := engine.quat_unit(conj(act0.rot[b]) * act.rot[b])
			base.rot[b] = engine.quat_unit(base.rot[b] * engine.quat_mix(engine.Quat(1), rel, w))
		}
		return
	}
	act: engine.Local_Pose
	if a.use_ext {
		act = engine.clip_sample(p.act_clip, a.action_ph)
	} else {
		act = engine.clip_sample(p.clips[a.action_clip], a.action_ph)
	}
	still: f32 = 0
	if a.motion == .Ground && a.crouch < 0.05 { still = 1 - engine.smoothstep(0.2, 1.5, max(hspd, a.speed)) }
	full := a.action_w * still

	// chest orientation comes across in model space: the clip's hips are bladed and ours
	// may be mid-stride, so copying local spine rotations would punch off to the side
	model_rot :: proc(p: ^Player, l: ^engine.Local_Pose, bone: int) -> engine.Quat {
		q := l.rot[bone]
		for i := int(p.pose.bones[bone].parent); i >= 0; i = int(p.pose.bones[i].parent) { q = l.rot[i] * q }
		return engine.quat_unit(q)
	}
	spine := [3]int{p.bone.spine, p.bone.spine1, p.bone.spine2}
	goal: [3]engine.Quat
	for b, k in spine { goal[k] = model_rot(p, &act, b) }
	for i in 0 ..< len(p.pose.joints) {
		w := full
		if engine.pose_descends_from(&p.pose, i, p.bone.shoulder[.Left]) || engine.pose_descends_from(&p.pose, i, p.bone.shoulder[.Right]) { w = a.action_w }
		if i == p.bone.neck || i == p.bone.head { w = max(full, 0.5 * a.action_w) }
		base.rot[i] = engine.quat_mix(base.rot[i], act.rot[i], w)
	}
	base.root += (act.root - base.root) * full
	mask := [3]f32{0.35, 0.7, 1}
	for b, k in spine {
		parent := model_rot(p, base, int(p.pose.bones[b].parent))
		cur := engine.quat_unit(parent * base.rot[b])
		w := max(full, mask[k] * a.action_w)
		base.rot[b] = engine.quat_unit(conj(parent) * engine.quat_mix(cur, goal[k], w))
	}
}
