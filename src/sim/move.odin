// sim/move — the kinematic player step, shared by client (prediction) and server (authority).
//
// Pure (no raylib) so the headless server links it standalone. The canonical movement tuning
// lives here; `config` aliases these numbers for the client so there is one source of truth.
//
// Speeds are the published in-game measurements for PUBG (jog is the default gait, sprint is
// forward-only). PUBG's acceleration curves are not public, so those are tuned here: constant
// acceleration rather than an exponential ease, which has no slow "ice" tail when stopping.
package sim

// ---- movement tuning (metres, seconds) ------------------------------------
MOVE_SPRINT_SPEED        :: f32(6.3)
MOVE_RUN_SPEED           :: f32(4.7) // default gait
MOVE_WALK_SPEED          :: f32(1.7)
MOVE_CROUCH_SPRINT_SPEED :: f32(4.8)
MOVE_CROUCH_SPEED        :: f32(3.4)
MOVE_CROUCH_WALK_SPEED   :: f32(1.3)
MOVE_PRONE_SPEED         :: f32(0.8)   // PUBG: 1.2; the crawl clip cannot cover that without sliding
MOVE_AIM_SPEED           :: f32(2.6)
MOVE_ARMED_SCALE         :: f32(0.954) // rifle in hand: 6.01 / 6.3
MOVE_BACK_SCALE          :: f32(0.85)

MOVE_ACCEL         :: f32(32.0) // m/s^2 on the ground: jog speed in 0.15 s
MOVE_DECEL         :: f32(36.0) // releasing the keys, and reversing
MOVE_AIR_ACCEL     :: f32(5.0)  // a jump commits you
MOVE_GRAVITY       :: f32(24.0)
MOVE_JUMP_SPEED    :: f32(7.0)
MOVE_JUMP_REST     :: f32(0.12) // ground time before the next jump
MOVE_GROUND_SNAP   :: f32(0.35) // only sticks a player who was already walking on the ground
MOVE_MAX_SLOPE_DEG :: f32(40.0)

// ---- water -----------------------------------------------------------------
SWIM_DEPTH    :: f32(1.73) // deeper than the player is tall: the floor is out of reach -> tread
SWIM_STAND    :: f32(1.55) // and this much lets you stand again (hysteresis)
SWIM_FLOAT    :: f32(1.42) // feet hang this far below the surface: eyes and mouth out
SWIM_SPEED    :: f32(2.0)
SWIM_SPRINT   :: f32(3.1)
SWIM_ACCEL    :: f32(7.0)
SWIM_RISE     :: f32(1.9)  // Space / crouch: straight up and down
SWIM_MAX_DOWN :: f32(0.35) // looking down at least this steeply (rad) while swimming forward dives
SWIM_BAND     :: f32(0.22) // camera aim this close to level neither dives nor rises
WADE_SLOW     :: f32(0.55) // speed left when the water is nearly at swimming depth

BODY_RADIUS :: f32(0.34)
BODY_HEIGHT :: f32(1.75)

// ---- mantling --------------------------------------------------------------
MANTLE_MIN       :: f32(0.85) // ledge height above the feet
MANTLE_MAX       :: f32(2.75)
MANTLE_HANDS     :: f32(1.96) // feet-to-ledge distance at which raised hands reach the lip
MANTLE_PROBE     :: f32(1.05) // how far ahead a ledge is looked for
MANTLE_HANG_BACK :: f32(0.36) // body stands this far behind the lip while hanging
MANTLE_FORWARD   :: f32(0.36) // and ends this far past it
MANTLE_MIN_REACH :: f32(0.16) // the arms need this long to go up, even at a low ledge

// Terrain contract the sim needs (height + walkable-normal-y).
Terrain_Procs :: struct {
	ctx:       rawptr,
	height_at: proc(ctx: rawptr, x, z: f32) -> f32,
	normal_y:  proc(ctx: rawptr, x, z: f32) -> f32,
	water:     Water_Query, // zero value = a dry level
}

// Replicated gameplay stance, independent of the renderer and animation clips.
Stance :: enum u8 {
	Standing,
	Crouch,
	Prone,
}

Gait :: enum u8 {
	Run, // default
	Walk,
	Sprint,
}

Mantle_Phase :: enum u8 {
	None,
	Reach, // off the ground, hands going up to the lip
	Climb, // hands on the lip, body going over
}

Mantle :: struct {
	phase: Mantle_Phase,
	t:     f32,  // seconds in this phase
	from:  Vec3, // feet position at the start of the phase
	lip:   Vec3, // the edge, straight ahead; y is the height of the top
	yaw:   f32,  // facing the wall
}

Move_State :: struct {
	pos:      Vec3,
	vel:      Vec3,
	yaw:      f32,
	grounded: bool,
	stance:   Stance,
	land_t:   f32, // time since touchdown
	mantle:   Mantle,
	swim:     bool,
}

// One step of intent. Absolute (not edges) except `jump`, so repeating a packet is harmless.
Move_Input :: struct {
	wish_x, wish_z: f32,
	yaw:    f32, // facing; the character always faces where the player looks
	stance: Stance,
	gait:   Gait,
	jump:   bool,
	aiming: bool,
	armed:  bool,
	pitch:  f32, // look direction, + = up; swimming follows it
}

// Another player's body: a vertical cylinder.
Body :: struct {
	pos: Vec3,
}

move_target_speed :: proc(m: ^Move_State, inp: Move_Input) -> f32 {
	fx, fz := sin_f(m.yaw), cos_f(m.yaw)
	ahead := inp.wish_x * fx + inp.wish_z * fz
	wl := sqrt_f(inp.wish_x * inp.wish_x + inp.wish_z * inp.wish_z)
	forward := wl > 0.01 && ahead / wl > 0.6
	gait := inp.gait
	if gait == .Sprint && (!forward || inp.aiming) { gait = .Run }
	speed: f32
	switch m.stance {
	case .Standing:
		switch gait {
		case .Run:    speed = MOVE_RUN_SPEED
		case .Walk:   speed = MOVE_WALK_SPEED
		case .Sprint: speed = MOVE_SPRINT_SPEED
		}
	case .Crouch:
		switch gait {
		case .Run:    speed = MOVE_CROUCH_SPEED
		case .Walk:   speed = MOVE_CROUCH_WALK_SPEED
		case .Sprint: speed = MOVE_CROUCH_SPRINT_SPEED
		}
	case .Prone:
		speed = MOVE_PRONE_SPEED
	}
	if inp.aiming { speed = min(speed, MOVE_AIM_SPEED) }
	if inp.armed && m.stance != .Prone { speed *= MOVE_ARMED_SCALE }
	if wl > 0.01 && ahead / wl < -0.3 { speed *= MOVE_BACK_SCALE }
	return speed
}

// move_step advances one fixed step.
move_step :: proc(m: ^Move_State, terrain: Terrain_Procs, bodies: []Body, inp: Move_Input, dt: f32) {
	if m.mantle.phase != .None {
		mantle_step(m, terrain, inp, dt)
		return
	}
	m.yaw = inp.yaw
	water := terrain.water.height(terrain.water.ctx, m.pos.x, m.pos.z) if terrain.water.height != nil else -1e9
	if m.swim || water - m.pos.y > SWIM_DEPTH {
		if swim_step(m, terrain, bodies, inp, water, dt) { return }
	}
	was_grounded := m.grounded
	if m.grounded {
		m.land_t += dt
		m.stance = inp.stance
	}

	wx, wz := inp.wish_x, inp.wish_z
	wl := sqrt_f(wx * wx + wz * wz)
	if wl > 1.0 {
		wx /= wl
		wz /= wl
	}

	// ---- ledges: jump at one, or catch one in the air while pushing toward it ----
	wants_ledge := m.grounded && inp.jump && m.stance != .Prone
	if !m.grounded && wx * sin_f(m.yaw) + wz * cos_f(m.yaw) > 0.4 { wants_ledge = true }
	if wants_ledge {
		if lip, yaw, ok := find_ledge(m.pos, m.yaw, terrain, MANTLE_PROBE if m.grounded else 0.6); ok {
			if m.grounded || m.pos.y >= lip.y - MANTLE_HANDS {
				mantle_begin(m, lip, yaw)
				return
			}
		}
	}

	// ---- accelerate toward the wished velocity at a constant rate ----
	speed := move_target_speed(m, inp)
	// wading: from the knees up every step costs more
	speed *= lerp_f(1, WADE_SLOW, clamp_f((water - m.pos.y - 0.25) / (SWIM_DEPTH - 0.25), 0, 1))
	dvx := wx * speed - m.vel.x
	dvz := wz * speed - m.vel.z
	rate := MOVE_AIR_ACCEL
	if m.grounded {
		braking := wl < 0.01 || dvx * m.vel.x + dvz * m.vel.z < 0
		rate = MOVE_DECEL if braking else MOVE_ACCEL
	} else if wl < 0.01 {
		rate = 0 // no input in the air: keep the momentum
	}
	dl := sqrt_f(dvx * dvx + dvz * dvz)
	k := f32(1) if dl <= rate * dt else rate * dt / dl
	m.vel.x += dvx * k
	m.vel.z += dvz * k

	jumped := false
	if m.grounded && inp.jump && m.stance == .Standing && m.land_t >= MOVE_JUMP_REST {
		m.vel.y = MOVE_JUMP_SPEED
		m.grounded = false
		jumped = true
	}
	m.vel.y -= MOVE_GRAVITY * dt

	// ---- horizontal: slopes too steep to walk block; try to slide along them ----
	nx := m.pos.x + m.vel.x * dt
	nz := m.pos.z + m.vel.z * dt
	if !can_enter(m, terrain, nx, nz) {
		if can_enter(m, terrain, nx, m.pos.z) {
			nz = m.pos.z
			m.vel.z = 0
		} else if can_enter(m, terrain, m.pos.x, nz) {
			nx = m.pos.x
			m.vel.x = 0
		} else {
			nx, nz = m.pos.x, m.pos.z
			m.vel.x, m.vel.z = 0, 0
		}
	}
	m.pos.x = nx
	m.pos.z = nz
	collide_bodies(m, terrain, bodies, wx, wz)

	// ---- vertical ----
	fall := m.vel.y
	m.pos.y += m.vel.y * dt
	gh := terrain.height_at(terrain.ctx, m.pos.x, m.pos.z)
	on_ground := false
	if m.pos.y <= gh {
		on_ground = true
	} else if was_grounded && !jumped && m.pos.y - gh <= MOVE_GROUND_SNAP {
		on_ground = true // walking down a slope
	}
	if on_ground {
		m.pos.y = gh
		if m.vel.y < 0 { m.vel.y = 0 }
		if !was_grounded && fall < 0 { m.land_t = 0 }
	}
	m.grounded = on_ground
}

// swim_step moves a swimmer; false when there is ground to stand on again.
@(private)
swim_step :: proc(m: ^Move_State, terrain: Terrain_Procs, bodies: []Body, inp: Move_Input, water, dt: f32) -> bool {
	bed := terrain.height_at(terrain.ctx, m.pos.x, m.pos.z)
	if water - bed < SWIM_STAND && m.pos.y < bed + 0.25 {
		m.swim = false
		m.pos.y = max(m.pos.y, bed)
		return false
	}
	if !m.swim {
		m.swim = true
		m.stance = .Standing
		m.vel.y *= 0.45 // the water takes most of a fall
	}
	m.grounded = false

	fx, fz := sin_f(m.yaw), cos_f(m.yaw)
	wx, wz := inp.wish_x, inp.wish_z
	wl := sqrt_f(wx * wx + wz * wz)
	if wl > 1 { wx /= wl; wz /= wl }
	ahead := wx * fx + wz * fz
	speed := SWIM_SPRINT if inp.gait == .Sprint && ahead > 0.6 else SWIM_SPEED
	// the camera looks along the swim direction; looking down dives, looking up rises
	sink := water - SWIM_FLOAT - m.pos.y // + = deeper than floating
	at_top := sink < 0.45
	pitch := inp.pitch
	if at_top && pitch > -SWIM_MAX_DOWN { pitch = 0 } // stay on the surface unless you mean it
	if abs_f(pitch) < SWIM_BAND { pitch = 0 }          // a level look floats in place
	flat := lerp_f(1, cos_f(pitch), clamp_f(ahead, 0, 1))
	vertical := sin_f(pitch)
	if inp.jump { vertical = 1 } else if inp.stance != .Standing { vertical = -1 }
	if at_top && vertical > 0 { vertical = 0 } // the surface is a lid, not a launch pad
	vrate := SWIM_RISE if (inp.jump || inp.stance != .Standing) else speed
	want := Vec3{wx * speed * flat, clamp_f(vertical, -1, 1) * vrate, wz * speed * flat}
	k := clamp_f(SWIM_ACCEL * dt / max(speed, 0.5), 0, 1)
	m.vel.x += (want.x - m.vel.x) * k
	m.vel.z += (want.z - m.vel.z) * k
	if at_top && want.y >= -0.01 {
		// carried by the waves: a damped spring to the floating height
		m.vel.y += (sink * 30 - m.vel.y * 7) * dt
	} else {
		if wl < 0.1 && want.y == 0 { want.y = 0.16 } // lungs full of air
		m.vel.y += (want.y - m.vel.y) * k
	}
	m.vel.y = clamp_f(m.vel.y, -6, 6)

	nx, nz := m.pos.x + m.vel.x * dt, m.pos.z + m.vel.z * dt
	if terrain.height_at(terrain.ctx, nx, nz) <= m.pos.y + 0.6 || can_enter(m, terrain, nx, nz) { m.pos.x, m.pos.z = nx, nz } else { m.vel.x, m.vel.z = 0, 0 }
	collide_bodies(m, terrain, bodies, wx, wz)
	m.pos.y += m.vel.y * dt
	// never above the surface by swimming alone, never through the bottom
	if m.pos.y > water - SWIM_FLOAT + 0.35 { m.pos.y = water - SWIM_FLOAT + 0.35; m.vel.y = min(m.vel.y, 0) }
	floor := terrain.height_at(terrain.ctx, m.pos.x, m.pos.z)
	if m.pos.y < floor { m.pos.y = floor; m.vel.y = max(m.vel.y, 0) }
	// a low ledge out of the water can be climbed like any other
	if inp.jump && at_top {
		if lip, yaw, ok := find_ledge(m.pos, m.yaw, terrain, 0.8); ok { m.swim = false; mantle_begin(m, lip, yaw) }
	}
	return true
}

@(private)
can_enter :: proc(m: ^Move_State, terrain: Terrain_Procs, x, z: f32) -> bool {
	cur := terrain.height_at(terrain.ctx, m.pos.x, m.pos.z)
	next := terrain.height_at(terrain.ctx, x, z)
	// In the air only terrain above the feet is an obstacle, so you can jump onto things.
	floor := cur + 0.001 if m.grounded else max(cur, m.pos.y) + 0.001
	if next <= floor { return true }
	return terrain.normal_y(terrain.ctx, x, z) >= cos_f(MOVE_MAX_SLOPE_DEG * DEG2RAD)
}

// Players are solid. Running square into someone stops you dead (so you can hit them);
// clipping a shoulder slides you past.
@(private)
collide_bodies :: proc(m: ^Move_State, terrain: Terrain_Procs, bodies: []Body, wx, wz: f32) {
	for b in bodies {
		if m.pos.y > b.pos.y + BODY_HEIGHT || b.pos.y > m.pos.y + BODY_HEIGHT { continue }
		dx, dz := m.pos.x - b.pos.x, m.pos.z - b.pos.z
		d := sqrt_f(dx * dx + dz * dz)
		if d >= 2 * BODY_RADIUS { continue }
		if d < 0.001 { // exactly on top of each other: back out the way we face
			dx, dz, d = -sin_f(m.yaw), -cos_f(m.yaw), 1
		}
		nx, nz := dx / d, dz / d
		px := b.pos.x + nx * 2 * BODY_RADIUS
		pz := b.pos.z + nz * 2 * BODY_RADIUS
		if can_enter(m, terrain, px, pz) {
			m.pos.x, m.pos.z = px, pz
		}
		into := -(m.vel.x * nx + m.vel.z * nz)
		if into <= 0 { continue }
		spd := sqrt_f(m.vel.x * m.vel.x + m.vel.z * m.vel.z)
		if into > 0.82 * spd {
			m.vel.x, m.vel.z = 0, 0
		} else {
			m.vel.x += nx * into
			m.vel.z += nz * into
		}
	}
}

// ---- mantling ---------------------------------------------------------------

// find_ledge looks straight ahead for a wall with a flat top within reach. Returns the lip
// and the yaw that squares the body to the wall.
find_ledge :: proc(pos: Vec3, yaw: f32, terrain: Terrain_Procs, probe: f32) -> (lip: Vec3, wall_yaw: f32, ok: bool) {
	fx, fz := sin_f(yaw), cos_f(yaw)
	at :: proc(t: Terrain_Procs, x, z: f32) -> f32 { return t.height_at(t.ctx, x, z) }
	for d := f32(0.05); d <= probe; d += 0.05 {
		x, z := pos.x + fx * d, pos.z + fz * d
		h := at(terrain, x, z)
		up := h - pos.y
		if up < MANTLE_MIN || up > MANTLE_MAX { continue }
		if at(terrain, x + fx * 0.3, z + fz * 0.3) - h > 0.06 { continue } // not the top yet
		if h - at(terrain, x - fx * 0.5, z - fz * 0.5) < 0.6 { continue }  // a slope, not a wall
		// uphill direction of the wall face
		bx, bz := x - fx * 0.25, z - fz * 0.25
		gx := at(terrain, bx + 0.2, bz) - at(terrain, bx - 0.2, bz)
		gz := at(terrain, bx, bz + 0.2) - at(terrain, bx, bz - 0.2)
		gl := sqrt_f(gx * gx + gz * gz)
		if gl < 0.01 || (gx * fx + gz * fz) / gl < 0.6 { return } // not facing it
		return Vec3{x, h, z}, atan2_f(gx, gz), true
	}
	return
}

@(private)
mantle_begin :: proc(m: ^Move_State, lip: Vec3, yaw: f32) {
	m.mantle = Mantle{phase = .Reach, from = m.pos, lip = lip, yaw = yaw}
	m.stance = .Standing
	if m.grounded {
		// jump exactly high enough for the hands to meet the lip
		rise := max(0.0, lip.y - MANTLE_HANDS - m.pos.y)
		m.vel.y = sqrt_f(2 * MOVE_GRAVITY * (rise + 0.04))
	}
	m.grounded = false
}

mantle_climb_time :: proc(mt: Mantle) -> f32 {
	return lerp_f(0.55, 0.95, clamp_f((mt.lip.y - mt.from.y - MANTLE_MIN) / 1.2, 0, 1))
}

@(private)
smooth :: proc(a, b, x: f32) -> f32 {
	t := clamp_f((x - a) / (b - a), 0, 1)
	return t * t * (3 - 2 * t)
}

@(private)
mantle_step :: proc(m: ^Move_State, terrain: Terrain_Procs, inp: Move_Input, dt: f32) {
	mt := &m.mantle
	mt.t += dt
	fx, fz := sin_f(mt.yaw), cos_f(mt.yaw)
	m.yaw = angle_lerp(m.yaw, mt.yaw, clamp_f(18 * dt, 0, 1))
	hang_x := mt.lip.x - fx * MANTLE_HANG_BACK
	hang_z := mt.lip.z - fz * MANTLE_HANG_BACK
	switch mt.phase {
	case .None:
	case .Reach:
		k := clamp_f(16 * dt, 0, 1)
		m.pos.x = lerp_f(m.pos.x, hang_x, k)
		m.pos.z = lerp_f(m.pos.z, hang_z, k)
		m.vel.x, m.vel.z = 0, 0
		m.vel.y -= MOVE_GRAVITY * dt
		hang_y := mt.lip.y - MANTLE_HANDS
		m.pos.y += m.vel.y * dt
		gh := terrain.height_at(terrain.ctx, m.pos.x, m.pos.z)
		if m.pos.y < gh { m.pos.y = gh; m.vel.y = 0 }
		if m.pos.y >= hang_y - 0.02 && mt.t >= MANTLE_MIN_REACH {
			mt.phase = .Climb
			mt.t = 0
			mt.from = m.pos
			m.vel = {}
		} else if mt.t > 0.8 { // knocked off course: fall normally
			mt.phase = .None
		}
	case .Climb:
		u := clamp_f(mt.t / mantle_climb_time(mt^), 0, 1)
		over := smooth(0.35, 1, u)
		m.pos.y = lerp_f(mt.from.y, mt.lip.y, smooth(0, 0.85, u))
		m.pos.x = lerp_f(mt.from.x, mt.lip.x + fx * MANTLE_FORWARD, over)
		m.pos.z = lerp_f(mt.from.z, mt.lip.z + fz * MANTLE_FORWARD, over)
		if u >= 1 {
			mt.phase = .None
			m.pos.y = terrain.height_at(terrain.ctx, m.pos.x, m.pos.z)
			m.grounded = true
			m.land_t = 1
			// flow straight into running if the player is still pushing forward
			ahead := clamp_f(inp.wish_x * fx + inp.wish_z * fz, 0, 1)
			m.vel = Vec3{fx * 2 * ahead, 0, fz * 2 * ahead}
		}
	}
}
