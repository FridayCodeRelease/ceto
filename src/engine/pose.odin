// engine/pose — one mutable model-space skeleton pose, built from raylib 6 keyframes.
// Raylib's GLTF loader flattens each skeletal keyframe into model space (not skin
// matrices). Sample/blend those transforms, edit branches, then submit one transient
// one-frame animation. Raylib remains responsible for bind-pose correction and skinning.
package engine

import rl "vendor:raylib"
import "core:c"

Skeleton_Pose :: struct {
	bones: [^]rl.BoneInfo, // borrowed from model
	joints: []rl.Transform, // owned mutable pose; no per-frame allocation
}

pose_init :: proc(p: ^Skeleton_Pose, model: rl.Model) {
	p.bones = model.skeleton.bones
	p.joints = make([]rl.Transform, int(model.skeleton.boneCount))
	for i in 0 ..< len(p.joints) { p.joints[i] = model.skeleton.bindPose[i] }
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

@(private)
pose_sample_joint :: proc(a: rl.ModelAnimation, frame: f32, i: int) -> rl.Transform {
	f := rl.Clamp(frame, 0.0, f32(a.keyframeCount - 1))
	k := int(f)
	n := min(k + 1, int(a.keyframeCount) - 1)
	t := f - f32(k)
	x, y := a.keyframePoses[k][i], a.keyframePoses[n][i]
	return pose_blend_joint(x, y, t)
}

@(private)
pose_blend_joint :: proc(a, b: rl.Transform, t: f32) -> rl.Transform {
	return rl.Transform{
		translation = a.translation + (b.translation-a.translation)*t,
		rotation = rl.QuaternionSlerp(a.rotation, b.rotation, t),
		scale = a.scale + (b.scale-a.scale)*t,
	}
}

pose_sample :: proc(p: ^Skeleton_Pose, a: rl.ModelAnimation, frame: f32) {
	for i in 0 ..< len(p.joints) { p.joints[i] = pose_sample_joint(a, frame, i) }
}

pose_sample_blend :: proc(p: ^Skeleton_Pose, a: rl.ModelAnimation, fa: f32, b: rl.ModelAnimation, fb, weight: f32) {
	for i in 0 ..< len(p.joints) {
		pa := pose_sample_joint(a, fa, i)
		pb := pose_sample_joint(b, fb, i)
		p.joints[i] = pose_blend_joint(pa, pb, weight)
	}
}

pose_descends_from :: proc(p: ^Skeleton_Pose, bone, root: int) -> bool {
	for i := bone; i >= 0; i = int(p.bones[i].parent) {
		if i == root { return true }
	}
	return false
}

// Rotate this joint about its own pivot, carrying every descendant with it.
// The stored model-space pose remains coherent, including the fingers.
pose_rotate_branch :: proc(p: ^Skeleton_Pose, joint: int, rotation: rl.Quaternion) {
	if joint < 0 { return }
	old := p.joints[joint]
	delta := rl.QuaternionMultiply(rotation, rl.QuaternionInvert(old.rotation))
	for i in 0 ..< len(p.joints) {
		if i == joint || !pose_descends_from(p, i, joint) { continue }
		t := &p.joints[i]
		t.translation = old.translation + rl.Vector3RotateByQuaternion(t.translation-old.translation, delta)
		t.rotation = rl.QuaternionMultiply(delta, t.rotation)
	}
	p.joints[joint].rotation = rotation
}

// Authoring poses contain parent-local bone rotations. Convert each to the
// current parent's frame, so the animated chest/hips remain the base of the layer.
pose_set_local_rotation :: proc(p: ^Skeleton_Pose, joint: int, rotation: rl.Quaternion, weight: f32) {
	parent := int(p.bones[joint].parent)
	q := rotation
	if parent >= 0 { q = rl.QuaternionMultiply(p.joints[parent].rotation, q) }
	pose_rotate_branch(p, joint, rl.QuaternionSlerp(p.joints[joint].rotation, q, weight))
}

@(private)
pose_aim_joint :: proc(p: ^Skeleton_Pose, joint, child: int, target: rl.Vector3, weight: f32) {
	a := p.joints[child].translation - p.joints[joint].translation
	b := target - p.joints[joint].translation
	if rl.Vector3Length(a) < 0.0001 || rl.Vector3Length(b) < 0.0001 { return }
	delta := rl.QuaternionFromVector3ToVector3(rl.Vector3Normalize(a), rl.Vector3Normalize(b))
	q := rl.QuaternionMultiply(delta, p.joints[joint].rotation)
	pose_rotate_branch(p, joint, rl.QuaternionSlerp(p.joints[joint].rotation, q, weight))
}

// Classic analytic two-bone arm IK. Clamp unreachable targets instead of stretching
// bones. The elbow plane comes from the authored/current arm; it is not arbitrary.
// The wrist gets the socket orientation after the shoulder/elbow solve.
pose_arm_ik :: proc(p: ^Skeleton_Pose, upper, lower, hand: int, target: rl.Vector3, rotation: rl.Quaternion, weight: f32) {
	if upper < 0 || lower < 0 || hand < 0 || weight <= 0 { return }
	a := p.joints[upper].translation
	b := p.joints[lower].translation
	cpos := p.joints[hand].translation
	l1, l2 := rl.Vector3Distance(a, b), rl.Vector3Distance(b, cpos)
	delta := target - a
	d := rl.Vector3Length(delta)
	if min(l1, l2) < 0.0001 || d < 0.0001 { return }
	axis := delta / d
	d = rl.Clamp(d, abs(l1-l2)+0.0001, l1+l2-0.0001)
	along := (l1*l1-l2*l2+d*d)/(2*d)
	pole := b-a
	perp := pole - axis*rl.Vector3DotProduct(pole, axis)
	if rl.Vector3Length(perp) < 0.0001 {
		perp = rl.Vector3CrossProduct(axis, {0, 0, 1})
		if rl.Vector3Length(perp) < 0.0001 { perp = rl.Vector3CrossProduct(axis, {0, 1, 0}) }
	}
	elbow := a + axis*along + rl.Vector3Normalize(perp)*sqrt_f(max(0.0,l1*l1-along*along))
	pose_aim_joint(p, upper, lower, elbow, weight)
	pose_aim_joint(p, lower, hand, a+axis*d, weight)
	pose_rotate_branch(p, hand, rl.QuaternionSlerp(p.joints[hand].rotation, rotation, weight))
}

// The one-frame animation borrows the scratch pose for this synchronous call only.
// Never call UnloadModelAnimations on it; the player owns its scratch allocation.
pose_submit :: proc(p: ^Skeleton_Pose, model: rl.Model) {
	if len(p.joints) == 0 { return }
	frames := [1][^]rl.Transform{raw_data(p.joints)}
	a := rl.ModelAnimation{
		boneCount = c.int(len(p.joints)),
		keyframeCount = 1,
		keyframePoses = raw_data(frames[:]),
	}
	rl.UpdateModelAnimation(model, a, 0)
}
