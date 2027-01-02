// sim/buoyancy — things that float. Pure, so a boat can be simulated on the server.
//
// Two tools:
//   float_pose  where a small, unpowered object sits. Depends only on the clock, so crates and
//               buoys need no network traffic at all.
//   Hull        a rigid body held up by float points, for boats: it has weight, momentum, drag and
//               rolls. Push it with hull_push (sail, oars, rudder, a cannon ball).
package sim

import "core:math"

WATER_DENSITY :: f32(1025)

// What a floating thing needs to know about the sea. Any water can answer, not just the ocean.
Water_Query :: struct {
	ctx:    rawptr,
	height: proc(ctx: rawptr, x, z: f32) -> f32,
}

ocean_query :: proc(o: ^Ocean) -> Water_Query {
	return {ctx = o, height = proc(ctx: rawptr, x, z: f32) -> f32 { return ocean_height((^Ocean)(ctx), x, z) }}
}

Rot :: quaternion128

@(private)
cross3 :: proc(a, b: Vec3) -> Vec3 { return {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x} }
@(private)
dot3 :: proc(a, b: Vec3) -> f32 { return a.x * b.x + a.y * b.y + a.z * b.z }
@(private)
add3 :: proc(a, b: Vec3, k: f32 = 1) -> Vec3 { return {a.x + b.x * k, a.y + b.y * k, a.z + b.z * k} }

rot_vec :: proc(q: Rot, v: Vec3) -> Vec3 {
	u := Vec3{q.x, q.y, q.z}
	t := cross3(u, v)
	t = {t.x * 2, t.y * 2, t.z * 2}
	return add3(add3(v, t, q.w), cross3(u, t))
}

@(private)
rot_unit :: proc(q: Rot) -> Rot {
	l := sqrt_f(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w)
	return quaternion(w = q.w / l, x = q.x / l, y = q.y / l, z = q.z / l)
}

// The rotation that faces `yaw` and stands on a surface with this upward direction.
rot_on :: proc(up: Vec3, yaw: f32) -> Rot {
	// shortest arc from +Y to up, after the yaw
	c := Vec3{up.z, 0, -up.x}
	tilt := rot_unit(quaternion(w = 1 + up.y, x = c.x, y = c.y, z = c.z))
	s, co := sin_f(yaw * 0.5), cos_f(yaw * 0.5)
	return rot_unit(tilt * quaternion(w = co, x = f32(0), y = s, z = f32(0)))
}

// float_pose: rest an object of this half-length and half-width on the waves around (x, z).
float_pose :: proc(w: Water_Query, x, z, yaw, half_l, half_w: f32) -> (y: f32, rot: Rot) {
	fx, fz := sin_f(yaw), cos_f(yaw)
	bow := w.height(w.ctx, x + fx * half_l, z + fz * half_l)
	stern := w.height(w.ctx, x - fx * half_l, z - fz * half_l)
	port := w.height(w.ctx, x + fz * half_w, z - fx * half_w)
	star := w.height(w.ctx, x - fz * half_w, z + fx * half_w)
	y = (bow + stern + port + star) * 0.25
	along, across := (bow - stern) / (2 * half_l), (port - star) / (2 * half_w)
	up := Vec3{-along * fx - across * fz, 1, -along * fz + across * fx}
	l := sqrt_f(dot3(up, up))
	return y, rot_on({up.x / l, up.y / l, up.z / l}, yaw)
}

// ---- boats -----------------------------------------------------------------------------

Float_Point :: struct {
	at:     Vec3, // hull space: +z bow, +x port, +y up, from the centre of mass
	volume: f32,  // m^3 this point pushes aside when fully under
	depth:  f32,  // metres from dry to fully under
}

Hull :: struct {
	pos, vel: Vec3,
	rot:      Rot,
	spin:     Vec3, // rad/s, world
	mass:     f32,
	size:     Vec3, // full width, height, length: for the inertia of a box
	floats:   []Float_Point,
	drag:     Vec3, // per second at 1 m/s: sideways, vertical, lengthways. Sideways high = a keel
	force, torque: Vec3, // gathered by hull_push, used up by hull_step
	wet:      f32, // 0..1 how much of it is under
}

// hull_box covers a boat-shaped box with float points, stern to bow, narrower at the ends. The centre
// of mass is low, as in a ballasted hull: that is what makes it roll back upright.
hull_box :: proc(size: Vec3, mass: f32, allocator := context.allocator) -> Hull {
	fl := make([]Float_Point, 10, allocator)
	total: f32
	for i in 0 ..< 5 {
		t := f32(i) / 4 * 2 - 1
		beam := 1 - 0.55 * t * t
		for side in 0 ..< 2 {
			fl[i * 2 + side] = {at = {size.x * 0.36 * beam * (1 if side == 0 else -1), -size.y * 0.12, t * size.z * 0.42}, volume = beam, depth = size.y}
			total += beam
		}
	}
	for &f in fl { f.volume *= size.x * size.y * size.z * 0.62 / total }
	return {rot = 1, mass = mass, size = size, floats = fl, drag = {1.5, 1.6, 0.10}}
}

// hull_push applies a force (N) at a world position, until the next step.
hull_push :: proc(h: ^Hull, force, at: Vec3) {
	h.force = add3(h.force, force)
	h.torque = add3(h.torque, cross3(add3(at, h.pos, -1), force))
}

hull_step :: proc(h: ^Hull, w: Water_Query, dt: f32) {
	force := add3(h.force, {0, -h.mass * OCEAN_G, 0})
	torque := h.torque
	h.force, h.torque = {}, {}
	h.wet = 0
	total: f32
	for f in h.floats { total += f.volume }
	side, up, fwd := rot_vec(h.rot, {1, 0, 0}), rot_vec(h.rot, {0, 1, 0}), rot_vec(h.rot, {0, 0, 1})
	for f in h.floats {
		arm := rot_vec(h.rot, f.at)
		p := add3(h.pos, arm)
		level := w.height(w.ctx, p.x, p.z)
		under := clamp_f((level - p.y) / f.depth, 0, 1)
		if under <= 0 { continue }
		share := f.volume / total
		h.wet += under * share
		// buoyancy pushes square to the surface, so a wave also shoves the boat downhill
		e: f32 = 0.6
		sx := (w.height(w.ctx, p.x + e, p.z) - level) / e
		sz := (w.height(w.ctx, p.x, p.z + e) - level) / e
		lift := WATER_DENSITY * OCEAN_G * f.volume * under
		push := Vec3{-sx * lift * 0.5, lift, -sz * lift * 0.5}
		// drag at the same point, so rolling and turning are damped by the water too
		v := add3(h.vel, cross3(h.spin, arm))
		for axis, i in ([3]Vec3{side, up, fwd}) {
			s := dot3(v, axis)
			c := h.drag.x if i == 0 else (h.drag.y if i == 1 else h.drag.z)
			push = add3(push, axis, -s * (1 + 0.35 * abs(s)) * c * h.mass * share * min(1, under * 2))
		}
		force = add3(force, push)
		torque = add3(torque, cross3(arm, push))
	}
	h.vel = add3(h.vel, force, dt / h.mass)
	// torque and inertia in hull space
	I := Vec3{h.mass / 12 * (h.size.y * h.size.y + h.size.z * h.size.z), h.mass / 12 * (h.size.x * h.size.x + h.size.z * h.size.z), h.mass / 12 * (h.size.x * h.size.x + h.size.y * h.size.y)}
	h.spin = add3(h.spin, side, dot3(torque, side) / I.x * dt)
	h.spin = add3(h.spin, up, dot3(torque, up) / I.y * dt)
	h.spin = add3(h.spin, fwd, dot3(torque, fwd) / I.z * dt)
	h.pos = add3(h.pos, h.vel, dt)
	l := sqrt_f(dot3(h.spin, h.spin))
	if l > 1e-6 {
		a := min(l * dt, 0.5)
		s := sin_f(a * 0.5) / l
		h.rot = rot_unit(quaternion(w = cos_f(a * 0.5), x = h.spin.x * s, y = h.spin.y * s, z = h.spin.z * s) * h.rot)
	}
	_ = math.PI
}
