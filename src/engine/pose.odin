// engine/pose — skeleton poses.
//
// Two representations:
//   Local_Pose     parent-local bone rotations + the hips position. Everything that BLENDS
//                  (cross-fades, layers, transitions) happens here, because blending
//                  model-space joint positions shortens limbs.
//   Skeleton_Pose  model-space joints. IK and attachments work here, after blending.
//
// raylib flattens each keyframe to model space on load; `clip_load` converts it back once.
// Raylib remains responsible for bind-pose correction and skinning.
package engine

import rl "vendor:raylib"

Quat :: rl.Quaternion

MAX_BONES :: 80

Local_Pose :: struct {
	rot:  [MAX_BONES]Quat,
	root: rl.Vector3, // hips position in model space
}

Clip :: struct {
	frames: []Local_Pose,
}

Skeleton_Pose :: struct {
	bones:  [^]rl.BoneInfo, // borrowed from model
	joints: []rl.Transform, // owned mutable pose; no per-frame allocation
	offset: [MAX_BONES]rl.Vector3, // bone position in its parent's frame (never animated)
	bind:   [MAX_BONES]Quat,       // model-space bind rotation
	mirror: [MAX_BONES]int,        // left <-> right partner
}

// ---- quaternion helpers -------------------------------------------------------
quat_rot :: proc(q: Quat, v: rl.Vector3) -> rl.Vector3 { return rl.Vector3RotateByQuaternion(v, q) }

quat_axis :: proc(axis: rl.Vector3, angle: f32) -> Quat { return rl.QuaternionFromAxisAngle(axis, angle) }

quat_dot :: proc(a, b: Quat) -> f32 { return a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w }

// Normalized lerp along the short arc: what every pose blend uses.
quat_mix :: proc(a, b: Quat, t: f32) -> Quat {
	k := t if quat_dot(a, b) >= 0 else -t
	s := 1 - t
	q: Quat
	q.x = a.x * s + b.x * k
	q.y = a.y * s + b.y * k
	q.z = a.z * s + b.z * k
	q.w = a.w * s + b.w * k
	return quat_unit(q)
}

quat_unit :: proc(q: Quat) -> Quat {
	l := sqrt_f(quat_dot(q, q))
	if l < 0.000001 { return Quat(1) }
	r: Quat
	r.x, r.y, r.z, r.w = q.x / l, q.y / l, q.z / l, q.w / l
	return r
}

// Rotation whose local Y points along `y`, with local Z as close to `z` as possible.
quat_basis :: proc(y, z: rl.Vector3) -> Quat {
	yy := rl.Vector3Normalize(y)
	xx := rl.Vector3Normalize(rl.Vector3CrossProduct(yy, z))
	zz := rl.Vector3CrossProduct(xx, yy)
	q := rl.QuaternionFromVector3ToVector3({0, 1, 0}, yy)
	z0 := quat_rot(q, {0, 0, 1})
	ang := atan2_f(rl.Vector3DotProduct(rl.Vector3CrossProduct(z0, zz), yy), rl.Vector3DotProduct(z0, zz))
	return quat_unit(quat_axis(yy, ang) * q)
}

// ---- setup --------------------------------------------------------------------
pose_init :: proc(p: ^Skeleton_Pose, model: rl.Model) {
	n := int(model.skeleton.boneCount)
	assert(n <= MAX_BONES, "raise engine.MAX_BONES")
	p.bones = model.skeleton.bones
	p.joints = make([]rl.Transform, n)
	for i in 0 ..< n {
		b := model.skeleton.bindPose[i]
		p.joints[i] = b
		p.bind[i] = quat_unit(b.rotation)
		par := int(p.bones[i].parent)
		if par >= 0 {
			pb := model.skeleton.bindPose[par]
			p.offset[i] = quat_rot(conj(quat_unit(pb.rotation)), b.translation - pb.translation)
		}
		p.mirror[i] = i
	}
	for i in 0 ..< n {
		name := pose_bone_name(p, i)
		for k in 0 ..< n {
			other := pose_bone_name(p, k)
			if mirrored_name(name, other) || mirrored_name(other, name) { p.mirror[i] = k }
		}
	}
}

@(private)
mirrored_name :: proc(l, r: string) -> bool {
	i := 0
	for i < len(l) && i < len(r) && l[i] == r[i] { i += 1 }
	return len(l) >= i + 4 && len(r) >= i + 5 && l[i:i + 4] == "Left" && r[i:i + 5] == "Right" && l[i + 4:] == r[i + 5:]
}

pose_destroy :: proc(p: ^Skeleton_Pose) {
	delete(p.joints)
	p^ = {}
}

pose_bone_name :: proc(p: ^Skeleton_Pose, i: int) -> string {
	return string(cstring(raw_data(p.bones[i].name[:])))
}

pose_find_bone :: proc(p: ^Skeleton_Pose, name: string) -> int {
	for i in 0 ..< len(p.joints) {
		if pose_bone_name(p, i) == name { return i }
	}
	return -1
}

pose_descends_from :: proc(p: ^Skeleton_Pose, bone, root: int) -> bool {
	for i := bone; i >= 0; i = int(p.bones[i].parent) {
		if i == root { return true }
	}
	return false
}

// ---- clips --------------------------------------------------------------------
clip_load :: proc(p: ^Skeleton_Pose, a: rl.ModelAnimation) -> Clip {
	c := Clip{frames = make([]Local_Pose, int(a.keyframeCount))}
	for f in 0 ..< len(c.frames) {
		src := a.keyframePoses[f]
		for i in 0 ..< len(p.joints) {
			par := int(p.bones[i].parent)
			q := quat_unit(src[i].rotation)
			if par >= 0 {
				q = quat_unit(conj(quat_unit(src[par].rotation)) * q)
			} else {
				c.frames[f].root = src[i].translation
			}
			c.frames[f].rot[i] = q
		}
	}
	return c
}

clip_unload :: proc(c: ^Clip) { delete(c.frames); c.frames = nil }

clip_sample :: proc(c: Clip, phase: f32) -> Local_Pose {
	n := len(c.frames)
	if n == 0 { return {} }
	x := clamp(phase, 0, 1) * f32(n - 1)
	k := min(int(x), n - 1)
	return local_blend(&c.frames[k], &c.frames[min(k + 1, n - 1)], x - f32(k))
}

local_blend :: proc(a, b: ^Local_Pose, t: f32) -> (r: Local_Pose) {
	if t <= 0 { return a^ }
	if t >= 1 { return b^ }
	for i in 0 ..< MAX_BONES { r.rot[i] = quat_mix(a.rot[i], b.rot[i], t) }
	r.root = a.root + (b.root - a.root) * t
	return
}

// Reflect a pose left <-> right. Valid because the rig's rest pose is symmetric.
local_mirror :: proc(p: ^Skeleton_Pose, a: ^Local_Pose) -> (r: Local_Pose) {
	r = a^
	for i in 0 ..< len(p.joints) {
		q := a.rot[p.mirror[i]]
		q.y, q.z = -q.y, -q.z
		r.rot[i] = q
	}
	r.root.x = -a.root.x
	return
}

pose_from_local :: proc(p: ^Skeleton_Pose, l: ^Local_Pose) {
	for i in 0 ..< len(p.joints) { // raylib orders parents before children
		par := int(p.bones[i].parent)
		t := rl.Transform{translation = l.root, rotation = l.rot[i], scale = {1, 1, 1}}
		if par >= 0 {
			pj := p.joints[par]
			t.rotation = quat_unit(pj.rotation * l.rot[i])
			t.translation = pj.translation + quat_rot(pj.rotation, p.offset[i])
		}
		p.joints[i] = t
	}
}

// ---- transitions ----------------------------------------------------------------
// Inertialization (Bollo, GDC 2018): switch the source pose immediately and decay the
// difference. The new motion starts responding on frame one, transitions can interrupt
// each other freely, and only one clip is ever evaluated.
Inertia :: struct {
	rot:       [MAX_BONES]rl.Vector3, // remaining offset, scaled axis
	vel:       [MAX_BONES]rl.Vector3,
	root:      rl.Vector3,
	root_vel:  rl.Vector3,
	half_life: f32,
	active:    bool,
}

quat_to_vec :: proc(q0: Quat) -> rl.Vector3 {
	q := q0 if q0.w >= 0 else -q0
	v := rl.Vector3{q.x, q.y, q.z}
	l := rl.Vector3Length(v)
	if l < 0.000001 { return v * 2 }
	return v * (2 * atan2_f(l, q.w) / l)
}

quat_from_vec :: proc(v: rl.Vector3) -> Quat {
	l := rl.Vector3Length(v)
	if l < 0.000001 { return Quat(1) }
	return quat_axis(v / l, l)
}

inertia_begin :: proc(n: ^Inertia, shown, target: ^Local_Pose, half_life: f32, bones: int) {
	n.half_life = half_life
	n.active = true
	for i in 0 ..< bones {
		n.rot[i] = quat_to_vec(quat_unit(shown.rot[i] * conj(target.rot[i])))
		n.vel[i] = {}
	}
	n.root = shown.root - target.root
	n.root_vel = {}
}

inertia_apply :: proc(n: ^Inertia, l: ^Local_Pose, dt: f32, bones: int) {
	if !n.active { return }
	y := 0.6931472 * 2 / max(n.half_life, 0.001)
	e := pow_f(2.7182818, -y * dt)
	decay :: proc(x, v: ^rl.Vector3, y, e, dt: f32) { // critically damped spring to zero
		j := v^ + x^ * y
		x^ = (x^ + j * dt) * e
		v^ = (v^ - j * y * dt) * e
	}
	left: f32
	for i in 0 ..< bones {
		decay(&n.rot[i], &n.vel[i], y, e, dt)
		left = max(left, rl.Vector3LengthSqr(n.rot[i]))
		l.rot[i] = quat_unit(quat_from_vec(n.rot[i]) * l.rot[i])
	}
	decay(&n.root, &n.root_vel, y, e, dt)
	l.root += n.root
	if left < 0.000001 && rl.Vector3Length(n.root) < 0.0005 { n.active = false }
}

// ---- model-space edits ----------------------------------------------------------
// Rotate this joint about its own pivot, carrying every descendant with it.
pose_rotate_branch :: proc(p: ^Skeleton_Pose, joint: int, rotation: Quat) {
	if joint < 0 { return }
	old := p.joints[joint]
	delta := quat_unit(rotation * conj(old.rotation))
	for i in joint + 1 ..< len(p.joints) {
		if !pose_descends_from(p, i, joint) { continue }
		t := &p.joints[i]
		t.translation = old.translation + quat_rot(delta, t.translation - old.translation)
		t.rotation = quat_unit(delta * t.rotation)
	}
	p.joints[joint].rotation = rotation
}

// Pre-rotate a joint (and everything below it) by a model-space rotation.
pose_turn_branch :: proc(p: ^Skeleton_Pose, joint: int, by: Quat) {
	pose_rotate_branch(p, joint, quat_unit(by * p.joints[joint].rotation))
}

pose_translate :: proc(p: ^Skeleton_Pose, by: rl.Vector3) {
	for &j in p.joints { j.translation += by }
}

// How far a joint has turned from the bind pose, in model space: its "facing".
pose_facing :: proc(p: ^Skeleton_Pose, joint: int) -> Quat {
	return quat_unit(p.joints[joint].rotation * conj(p.bind[joint]))
}

pose_set_local_rotation :: proc(p: ^Skeleton_Pose, joint: int, rotation: Quat, weight: f32) {
	parent := int(p.bones[joint].parent)
	q := rotation
	if parent >= 0 { q = p.joints[parent].rotation * q }
	pose_rotate_branch(p, joint, quat_mix(p.joints[joint].rotation, quat_unit(q), weight))
}

pose_aim_joint :: proc(p: ^Skeleton_Pose, joint, child: int, target: rl.Vector3, weight: f32 = 1) {
	a := p.joints[child].translation - p.joints[joint].translation
	b := target - p.joints[joint].translation
	if rl.Vector3Length(a) < 0.0001 || rl.Vector3Length(b) < 0.0001 { return }
	delta := rl.QuaternionFromVector3ToVector3(rl.Vector3Normalize(a), rl.Vector3Normalize(b))
	q := quat_unit(delta * p.joints[joint].rotation)
	pose_rotate_branch(p, joint, quat_mix(p.joints[joint].rotation, q, weight))
}

// Analytic two-bone IK. Unreachable targets are clamped; bones never stretch. `pole` is the
// direction the elbow/knee should point toward.
pose_limb_ik :: proc(p: ^Skeleton_Pose, upper, lower, tip: int, target, pole: rl.Vector3, weight: f32 = 1) {
	if upper < 0 || lower < 0 || tip < 0 || weight <= 0 { return }
	a := p.joints[upper].translation
	b := p.joints[lower].translation
	t := p.joints[tip].translation
	goal := t + (target - t) * weight
	l1, l2 := rl.Vector3Distance(a, b), rl.Vector3Distance(b, t)
	delta := goal - a
	d := rl.Vector3Length(delta)
	if min(l1, l2) < 0.0001 || d < 0.0001 { return }
	axis := delta / d
	d = clamp(d, abs(l1 - l2) + 0.0005, (l1 + l2) * 0.9995)
	along := (l1 * l1 - l2 * l2 + d * d) / (2 * d)
	perp := pole - axis * rl.Vector3DotProduct(pole, axis)
	if rl.Vector3Length(perp) < 0.0001 { perp = rl.Vector3CrossProduct(axis, {1, 0, 0}) }
	mid := a + axis * along + rl.Vector3Normalize(perp) * sqrt_f(max(0, l1 * l1 - along * along))
	pose_aim_joint(p, upper, lower, mid)
	pose_aim_joint(p, lower, tip, a + axis * d)
}

// The one-frame animation borrows the scratch pose for this synchronous call only.
// Never call UnloadModelAnimations on it; the player owns its scratch allocation.
pose_submit :: proc(p: ^Skeleton_Pose, model: rl.Model) {
	if len(p.joints) == 0 { return }
	frames := [1][^]rl.Transform{raw_data(p.joints)}
	a := rl.ModelAnimation{
		// i32 or u32 depending on the raylib binding version
		boneCount = auto_cast len(p.joints),
		keyframeCount = 1,
		keyframePoses = raw_data(frames[:]),
	}
	rl.UpdateModelAnimation(model, a, 0)
}
