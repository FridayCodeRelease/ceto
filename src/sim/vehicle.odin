// sim/vehicle — renderer-free vehicle kinematics (shared by client gameplay and, later, the
// server). One kinematic body: throttle/steer -> speed, heading and position. Cars follow the
// terrain height; boats float at `float_y` (until the water sim drives that plane).
package sim

// Steepest slope (rise / run) a car can climb (~37 degrees); steeper ground is a wall.
VEHICLE_MAX_SLOPE :: f32(0.75)

Vehicle_Tune :: struct {
	max_speed: f32,
	accel:     f32, // m/s^2
	turn_rate: f32, // rad/s at full steer & speed factor
	reverse:   f32, // share of max speed going backwards
	drag:      f32, // 1/s coast-down
	boat:      bool,
	float_y:   f32, // boat waterline height
}

Vehicle_State :: struct {
	pos:   Vec3,
	yaw:   f32,
	speed: f32, // signed m/s along yaw
	steer: f32, // -1..1 smoothed
	pitch: f32, // visual tilt on slopes
	roll:  f32,
}

// vehicle_step advances one fixed step. `throttle` (+1 forward, -1 back) and `steer`
// (-1 left, +1 right, matching the camera-relative input axes) are the driver's intent.
vehicle_step :: proc(st: ^Vehicle_State, tune: Vehicle_Tune, procs: Terrain_Procs, throttle, steer: f32, dt: f32) {
	// smooth the wheel
	k := clamp_f(6.0 * dt, 0, 1)
	st.steer += (clamp_f(steer, -1, 1) - st.steer) * k

	// throttle / brake / coast. Holding the opposite direction brakes first.
	max_fwd := tune.max_speed
	max_rev := tune.max_speed * tune.reverse
	if throttle > 0.05 {
		if st.speed < 0 { st.speed += tune.accel * 2.0 * dt } else { st.speed += tune.accel * throttle * dt }
	} else if throttle < -0.05 {
		if st.speed > 0 { st.speed -= tune.accel * 2.0 * dt } else { st.speed += tune.accel * throttle * dt }
	} else {
		// coast down toward zero
		d := tune.drag * dt
		if abs(st.speed) <= d { st.speed = 0 } else { st.speed -= sign_f(st.speed) * (abs(st.speed) * tune.drag + 0.4) * dt }
	}
	st.speed = clamp_f(st.speed, -max_rev, max_fwd)

	// steering bites with speed, reverses when backing up
	speed_n := clamp_f(abs(st.speed) / tune.max_speed, 0, 1)
	turn_scale := min_f(1, speed_n * 3.0)
	st.yaw -= st.steer * tune.turn_rate * turn_scale * sign_f(st.speed) * dt

	// integrate along the heading (+Z at yaw 0, like the player)
	fwd_x, fwd_z := sin_f(st.yaw), cos_f(st.yaw)
	prev_x, prev_z := st.pos.x, st.pos.z
	st.pos.x += fwd_x * st.speed * dt
	st.pos.z += fwd_z * st.speed * dt

	if tune.boat {
		st.pos.y = tune.float_y
		st.pitch = 0
		st.roll = 0
	} else if procs.height_at != nil {
		h := procs.height_at(procs.ctx, st.pos.x, st.pos.z)
		// slope limit: a car cannot climb a wall/cliff. Measure the climb over this step
		// (independent of step size, so it cannot creep up a steep face).
		step_len := sqrt_f((st.pos.x - prev_x)*(st.pos.x - prev_x) + (st.pos.z - prev_z)*(st.pos.z - prev_z))
		if step_len > 1e-5 {
			hp := procs.height_at(procs.ctx, prev_x, prev_z)
			if (h - hp) / step_len > VEHICLE_MAX_SLOPE {
				st.pos.x, st.pos.z = prev_x, prev_z
				st.speed = 0
				h = hp
			}
		}
		st.pos.y = h
		// body tilt from the ground under the front/rear and left/right
		L := f32(1.4)
		half := f32(0.75)
		hf := procs.height_at(procs.ctx, st.pos.x + fwd_x*L, st.pos.z + fwd_z*L)
		hr := procs.height_at(procs.ctx, st.pos.x - fwd_x*L, st.pos.z - fwd_z*L)
		right_x, right_z := cos_f(st.yaw), -sin_f(st.yaw)
		hl := procs.height_at(procs.ctx, st.pos.x + right_x*half, st.pos.z + right_z*half)
		hrr := procs.height_at(procs.ctx, st.pos.x - right_x*half, st.pos.z - right_z*half)
		st.pitch += (atan2_f(hr - hf, 2*L) - st.pitch) * clamp_f(8*dt, 0, 1)
		st.roll += (atan2_f(hl - hrr, 2*half) - st.roll) * clamp_f(8*dt, 0, 1)
	}
}

@(private)
sign_f :: proc(x: f32) -> f32 {
	if x > 0 { return 1 }
	if x < 0 { return -1 }
	return 0
}

@(private)
min_f :: proc(a, b: f32) -> f32 { return a if a < b else b }
