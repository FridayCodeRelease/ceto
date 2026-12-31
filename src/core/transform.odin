// core/transform — local transforms and parent/child composition.
//
// Objects store only a LOCAL transform (relative to their parent). World transforms are
// composed on demand from the parent chain. Uniform scale is assumed, which is what the
// asset conventions guarantee.
package core

import rl "vendor:raylib"
import engine "../engine"

Transform :: struct {
	position: rl.Vector3,
	rotation: rl.Quaternion, // x, y, z, w
	scale:    f32,
}

transform_identity :: proc() -> Transform {
	return Transform{
		position = {0, 0, 0},
		rotation = quat_identity(),
		scale    = 1.0,
	}
}

// rl.Quaternion is the builtin quaternion128; construct via field assignment.
quat_make :: proc(x, y, z, w: f32) -> rl.Quaternion {
	q: rl.Quaternion
	q.x = x
	q.y = y
	q.z = z
	q.w = w
	return q
}

quat_identity :: proc() -> rl.Quaternion {
	return rl.Quaternion(1)
}

quat_from_yaw :: proc(yaw: f32) -> rl.Quaternion {
	h := yaw * 0.5
	return quat_make(0, engine.sin_f(h), 0, engine.cos_f(h))
}

// quat_yaw extracts the yaw (rotation about +Y, radians) from an orientation that is
// (near-)pure yaw — e.g. a placed spawn marker. Inverse of quat_from_yaw.
quat_yaw :: proc(q: rl.Quaternion) -> f32 {
	return 2 * engine.atan2_f(q.y, q.w)
}

transform_from_yaw :: proc(pos: rl.Vector3, yaw: f32, scale: f32 = 1.0) -> Transform {
	return Transform{position = pos, rotation = quat_from_yaw(yaw), scale = scale}
}

@(private)
quat_mul :: proc(a, b: rl.Quaternion) -> rl.Quaternion {
	return quat_make(
		a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
		a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
		a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
		a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
	)
}

@(private)
cross :: proc(a, b: rl.Vector3) -> rl.Vector3 {
	return rl.Vector3{a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x}
}

quat_rotate :: proc(q: rl.Quaternion, v: rl.Vector3) -> rl.Vector3 {
	q_xyz := rl.Vector3{q.x, q.y, q.z}
	t := cross(q_xyz, v) * 2
	return v + t * q.w + cross(q_xyz, t)
}

// transform_compose returns parent ∘ local (uniform scale).
transform_compose :: proc(parent, local: Transform) -> Transform {
	return Transform{
		position = parent.position + quat_rotate(parent.rotation, local.position * parent.scale),
		rotation = quat_mul(parent.rotation, local.rotation),
		scale    = parent.scale * local.scale,
	}
}

// Inverse of a uniform-scale transform, used to make a socket coincide with a hand.
transform_inverse :: proc(t: Transform) -> Transform {
	r := rl.QuaternionInvert(t.rotation)
	s := 1.0 / t.scale
	return Transform{position = quat_rotate(r, -t.position*s), rotation = r, scale = s}
}

transform_point :: proc(t: Transform, p: rl.Vector3) -> rl.Vector3 {
	return t.position + quat_rotate(t.rotation, p * t.scale)
}

// quat_to_axis_angle converts an orientation to the axis + angle (degrees) that
// rl.DrawModelEx wants.
quat_to_axis_angle :: proc(q: rl.Quaternion) -> (axis: rl.Vector3, angle_deg: f32) {
	mag := engine.sqrt_f(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w)
	if mag <= 0.00001 {
		return {0, 1, 0}, 0
	}
	w := q.w / mag
	if w > 1 { w = 1 }
	if w < -1 { w = -1 }
	s := engine.sqrt_f(1 - w * w)
	if s < 0.00001 {
		return {0, 1, 0}, 0
	}
	angle := 2 * engine.acos_f(w)
	return rl.Vector3{(q.x / mag) / s, (q.y / mag) / s, (q.z / mag) / s}, angle * engine.RAD2DEG
}
