// sim/move — the kinematic player step, shared by client (prediction) and server (authority).
//
// Pure (no raylib) so the headless server links it standalone. The canonical movement tuning
// lives here; `config` aliases these numbers for the client so there is one source of truth.
package sim

// ---- movement tuning (metres, seconds) ------------------------------------
MOVE_WALK_SPEED    :: f32(2.2)
MOVE_RUN_SPEED     :: f32(6.6)
MOVE_ACCEL         :: f32(12.0)
MOVE_TURN_RATE     :: f32(6.0)
MOVE_GRAVITY       :: f32(24.0)
MOVE_JUMP_SPEED    :: f32(7.0)
MOVE_GROUND_SNAP   :: f32(0.5)
MOVE_MAX_SLOPE_DEG :: f32(40.0)

// Terrain contract the sim needs (height + walkable-normal-y).
Terrain_Procs :: struct {
	ctx:       rawptr,
	height_at: proc(ctx: rawptr, x, z: f32) -> f32,
	normal_y:  proc(ctx: rawptr, x, z: f32) -> f32,
}

Move_State :: struct {
	pos:      Vec3,
	vel:      Vec3,
	yaw:      f32,
	grounded: bool,
}

// move_step advances one fixed step: accelerate toward `wish` (world XZ direction), gravity/
// jump, walkable-slope-limited horizontal move, ground snap, and facing-from-velocity.
move_step :: proc(m: ^Move_State, terrain: Terrain_Procs, wish_x, wish_z: f32, run, jump: bool, dt: f32) {
	speed := MOVE_RUN_SPEED if run else MOVE_WALK_SPEED
	wx := wish_x
	wz := wish_z
	wl := sqrt_f(wx * wx + wz * wz)
	if wl > 1.0 {
		wx /= wl
		wz /= wl
	}
	dx := wx * speed
	dz := wz * speed
	t := clamp_f(MOVE_ACCEL * dt, 0, 1)
	m.vel.x = lerp_f(m.vel.x, dx, t)
	m.vel.z = lerp_f(m.vel.z, dz, t)

	if m.grounded && jump {
		m.vel.y = MOVE_JUMP_SPEED
		m.grounded = false
	}
	m.vel.y -= MOVE_GRAVITY * dt

	// ---- horizontal integrate with a walkable-slope limit ----
	nx := m.pos.x + m.vel.x * dt
	nz := m.pos.z + m.vel.z * dt
	cur_gh := terrain.height_at(terrain.ctx, m.pos.x, m.pos.z)
	new_gh := terrain.height_at(terrain.ctx, nx, nz)
	max_cos := cos_f(MOVE_MAX_SLOPE_DEG * DEG2RAD)
	if new_gh > cur_gh + 0.001 {
		if terrain.normal_y(terrain.ctx, nx, nz) < max_cos {
			m.vel.x = 0
			m.vel.z = 0
			nx = m.pos.x
			nz = m.pos.z
		}
	}
	m.pos.x = nx
	m.pos.z = nz

	// ---- vertical integrate ----
	m.pos.y += m.vel.y * dt

	// ---- ground collision ----
	gh := terrain.height_at(terrain.ctx, m.pos.x, m.pos.z)
	on_ground := false
	if m.pos.y <= gh {
		m.pos.y = gh
		on_ground = true
	} else if m.vel.y <= 0 && m.pos.y - gh <= MOVE_GROUND_SNAP {
		m.pos.y = gh
		on_ground = true
	}
	if on_ground {
		if m.vel.y < 0 {
			m.vel.y = 0
		}
		m.grounded = true
	} else {
		m.grounded = false
	}

	// ---- face the direction of travel ----
	hspd := sqrt_f(m.vel.x * m.vel.x + m.vel.z * m.vel.z)
	if hspd > 0.8 {
		target := atan2_f(m.vel.x, m.vel.z)
		m.yaw = angle_lerp(m.yaw, target, clamp_f(MOVE_TURN_RATE * dt, 0, 1))
	}
}
