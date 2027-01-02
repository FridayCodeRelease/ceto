// net/protocol — the ceto game wire protocol (tiny binary, little-endian, over UDP).
//
// Pure (no raylib, no sockets) so both the server and the game client share exactly one
// definition. Datagram layout: [magic0][magic1][type] then type-specific payload.
// Snapshots are full state each tick (loss-tolerant); the server is authoritative. Entity
// state is generic (`sim.Entity_Net`) so any replicated item props ride along without
// protocol changes.
package proto

import sim "../sim"

MAGIC0 :: u8('C')
MAGIC1 :: u8('T')
PROTOCOL_VERSION :: u8(6)
DEFAULT_PORT :: 27015

MAX_PLAYERS  :: sim.STATE_PLAYERS_MAX
MAX_ENTITIES :: 24 // per snapshot, packet space permitting; the server rotates through the rest
MAX_PACKET   :: 1400 // stay under a typical 1500 MTU

Msg :: enum u8 {
	Hello         = 1, // client -> server: join request
	Welcome       = 2, // server -> client: assigned player id
	Input         = 3, // client -> server: per-tick player intent
	Snapshot      = 4, // server -> client: authoritative players + entities
	Entity_Update = 5, // client -> server: accepted mutation of one entity's state
}

Hello_Msg :: struct {
	version: u8,
}

Welcome_Msg :: struct {
	id:   u8,
	tick: u32,
}

Input_Msg :: struct {
	seq:    u32,
	wish_x: f32,
	wish_z: f32,
	gait:   sim.Gait,
	jump:   bool,
	aiming: bool,
	armed:  bool,
	stance: sim.Stance,
	yaw:    f32, // client facing (so remote players strafe/face correctly)
	pitch:  f32, // where the client looks, + = up
	active:     u8, // which gear slot is in the hands
	lean:       i8, // peeking: -1 left, +1 right
	action:     u8, // player.Action currently or last playing
	action_seq: u8, // changes once per action
}

Player_Net :: struct {
	id:       u8,
	pos:      [3]f32,
	vel:      [3]f32,
	yaw:      f32,
	grounded: bool,
	aiming:   bool,
	stance:   sim.Stance,
	swim:     bool,
	pitch:    f32,
	active:   u8,
	lean:     i8,
	action:     u8,
	action_seq: u8,
	mantle:   sim.Mantle, // only the fields the pose needs travel: see put_player
}

Snapshot_Msg :: struct {
	tick:         u32, // also the clock of the sea
	sea:          u8,  // weather, 0..255; the waves follow from these two numbers
	count:        int,
	players:      [MAX_PLAYERS]Player_Net,
	entity_count: int,
	entities:     [MAX_ENTITIES]sim.Entity_Net,
}

// ---- little-endian field helpers -------------------------------------------
@(private)
put_u8 :: proc(b: []u8, off: ^int, v: u8) {
	b[off^] = v
	off^ += 1
}

@(private)
put_u32 :: proc(b: []u8, off: ^int, v: u32) {
	b[off^ + 0] = u8(v)
	b[off^ + 1] = u8(v >> 8)
	b[off^ + 2] = u8(v >> 16)
	b[off^ + 3] = u8(v >> 24)
	off^ += 4
}

@(private)
put_f32 :: proc(b: []u8, off: ^int, v: f32) {
	put_u32(b, off, transmute(u32)v)
}

@(private)
get_u8 :: proc(b: []u8, off: ^int) -> u8 {
	v := b[off^]
	off^ += 1
	return v
}

@(private)
get_u32 :: proc(b: []u8, off: ^int) -> u32 {
	v := u32(b[off^]) | (u32(b[off^ + 1]) << 8) | (u32(b[off^ + 2]) << 16) | (u32(b[off^ + 3]) << 24)
	off^ += 4
	return v
}

@(private)
get_f32 :: proc(b: []u8, off: ^int) -> f32 {
	return transmute(f32)get_u32(b, off)
}

@(private)
write_header :: proc(b: []u8, t: Msg) -> int {
	b[0] = MAGIC0
	b[1] = MAGIC1
	b[2] = u8(t)
	return 3
}

read_header :: proc(data: []u8) -> (t: Msg, off: int, ok: bool) {
	if len(data) < 3 || data[0] != MAGIC0 || data[1] != MAGIC1 {
		return .Hello, 0, false
	}
	return Msg(data[2]), 3, true
}

// Angles travel as 16 bits (0.01 degree).
@(private)
put_angle :: proc(b: []u8, off: ^int, v: f32) {
	turn := v / 6.2831853
	turn -= sim.floor_f(turn)
	q := u32(turn * 65536) & 0xffff
	b[off^] = u8(q)
	b[off^ + 1] = u8(q >> 8)
	off^ += 2
}

@(private)
get_angle :: proc(b: []u8, off: ^int) -> f32 { // (-PI, PI]
	q := u32(b[off^]) | u32(b[off^ + 1]) << 8
	off^ += 2
	v := f32(q) / 65536 * 6.2831853
	return v - 6.2831853 if v > 3.1415927 else v
}

// ---- entity state -----------------------------------------------------------
// Only the fields the entity's location uses are sent.
ENTITY_MAX_BYTES :: 4 + 4 + 1 + 2 + 14 + 1 + sim.STATE_PROPS_MAX * 8

@(private)
put_entity :: proc(b: []u8, off: ^int, e: sim.Entity_Net) {
	put_u32(b, off, e.id)
	put_u32(b, off, e.kind)
	where_: u8 = 2 if e.parent != 0 else (1 if e.holder != 0 else 0)
	put_u8(b, off, (1 if e.present else 0) | where_ << 1)
	put_u8(b, off, u8(e.rev))
	put_u8(b, off, u8(e.rev >> 8))
	switch where_ {
	case 0:
		for v in e.pos { put_f32(b, off, v) }
		put_angle(b, off, e.yaw)
	case 1:
		put_u8(b, off, e.holder)
		put_u8(b, off, e.slot)
	case 2:
		put_u32(b, off, e.parent)
		put_u8(b, off, e.slot)
	}
	count := min(e.prop_count, sim.STATE_PROPS_MAX)
	put_u8(b, off, u8(count))
	for i in 0 ..< count {
		put_u32(b, off, e.props[i].key)
		put_f32(b, off, e.props[i].value)
	}
}

@(private)
get_entity :: proc(data: []u8, off: ^int) -> (e: sim.Entity_Net, ok: bool) {
	if len(data) < off^ + 11 { return e, false }
	e.id = get_u32(data, off)
	e.kind = get_u32(data, off)
	flags := get_u8(data, off)
	e.present = flags & 1 != 0
	e.rev = u16(get_u8(data, off)) | u16(get_u8(data, off)) << 8
	sizes := [4]int{14, 2, 5, 1 << 20}
	where_ := (flags >> 1) & 3
	if len(data) < off^ + sizes[where_] + 1 { return e, false }
	switch where_ {
	case 0:
		for &v in e.pos { v = get_f32(data, off) }
		e.yaw = get_angle(data, off)
	case 1:
		e.holder = get_u8(data, off)
		e.slot = get_u8(data, off)
	case 2:
		e.parent = get_u32(data, off)
		e.slot = get_u8(data, off)
	}
	count := int(get_u8(data, off))
	if count > sim.STATE_PROPS_MAX || len(data) < off^ + count * 8 { return e, false }
	e.prop_count = count
	for i in 0 ..< count {
		e.props[i].key = get_u32(data, off)
		e.props[i].value = get_f32(data, off)
	}
	return e, true
}

// ---- Hello ------------------------------------------------------------------
encode_hello :: proc(b: []u8, m: Hello_Msg) -> int {
	off := write_header(b, .Hello)
	put_u8(b, &off, m.version)
	return off
}

decode_hello :: proc(data: []u8) -> (m: Hello_Msg, ok: bool) {
	t, off, hok := read_header(data)
	if !hok || t != .Hello || len(data) < off + 1 {
		return m, false
	}
	return Hello_Msg{version = get_u8(data, &off)}, true
}

// ---- Welcome ----------------------------------------------------------------
encode_welcome :: proc(b: []u8, m: Welcome_Msg) -> int {
	off := write_header(b, .Welcome)
	put_u8(b, &off, m.id)
	put_u32(b, &off, m.tick)
	return off
}

decode_welcome :: proc(data: []u8) -> (m: Welcome_Msg, ok: bool) {
	t, off, hok := read_header(data)
	if !hok || t != .Welcome || len(data) < off + 5 {
		return m, false
	}
	m.id = get_u8(data, &off)
	m.tick = get_u32(data, &off)
	return m, true
}

// ---- Input ------------------------------------------------------------------
encode_input :: proc(b: []u8, m: Input_Msg) -> int {
	off := write_header(b, .Input)
	put_u32(b, &off, m.seq)
	put_f32(b, &off, m.wish_x)
	put_f32(b, &off, m.wish_z)
	flags: u8 = u8(m.gait)
	if m.jump { flags |= 4 }
	if m.aiming { flags |= 8 }
	if m.armed { flags |= 16 }
	if m.lean < 0 { flags |= 32 }
	if m.lean > 0 { flags |= 64 }
	put_u8(b, &off, flags)
	put_u8(b, &off, u8(m.stance))
	put_angle(b, &off, m.yaw)
	put_angle(b, &off, m.pitch)
	put_u8(b, &off, m.action)
	put_u8(b, &off, m.action_seq)
	put_u8(b, &off, m.active)
	return off
}

decode_input :: proc(data: []u8) -> (m: Input_Msg, ok: bool) {
	t, off, hok := read_header(data)
	if !hok || t != .Input || len(data) < off + 21 {
		return m, false
	}
	m.seq = get_u32(data, &off)
	m.wish_x = get_f32(data, &off)
	m.wish_z = get_f32(data, &off)
	flags := get_u8(data, &off)
	if flags & 3 > u8(sim.Gait.Sprint) { return m, false }
	m.gait = sim.Gait(flags & 3)
	m.jump = flags & 4 != 0
	m.aiming = flags & 8 != 0
	m.armed = flags & 16 != 0
	m.lean = -1 if flags & 32 != 0 else (1 if flags & 64 != 0 else 0)
	stance := get_u8(data, &off)
	if stance > u8(sim.Stance.Prone) { return m, false }
	m.stance = sim.Stance(stance)
	m.yaw = get_angle(data, &off)
	m.pitch = get_angle(data, &off)
	m.action = get_u8(data, &off)
	m.action_seq = get_u8(data, &off)
	m.active = get_u8(data, &off)
	return m, true
}

// ---- Entity_Update ----------------------------------------------------------
encode_entity_update :: proc(b: []u8, e: sim.Entity_Net) -> int {
	off := write_header(b, .Entity_Update)
	put_entity(b, &off, e)
	return off
}

decode_entity_update :: proc(data: []u8) -> (e: sim.Entity_Net, ok: bool) {
	t, off, hok := read_header(data)
	if !hok || t != .Entity_Update {
		return e, false
	}
	return get_entity(data, &off)
}

// ---- player state -------------------------------------------------------------
PLAYER_MIN_BYTES    :: 33
PLAYER_MANTLE_BYTES :: 22

@(private)
put_player :: proc(b: []u8, off: ^int, p: Player_Net) {
	put_u8(b, off, p.id)
	for v in p.pos { put_f32(b, off, v) }
	for v in p.vel { put_f32(b, off, v) }
	put_angle(b, off, p.yaw)
	put_angle(b, off, p.pitch)
	put_u8(b, off, (1 if p.grounded else 0) | (2 if p.aiming else 0) | u8(p.stance) << 2 | u8(p.mantle.phase) << 4 | (64 if p.swim else 0))
	put_u8(b, off, p.action)
	put_u8(b, off, p.action_seq)
	put_u8(b, off, p.active & 31 | (32 if p.lean < 0 else 0) | (64 if p.lean > 0 else 0))
	if p.mantle.phase != .None {
		put_f32(b, off, p.mantle.t)
		put_f32(b, off, p.mantle.from.y)
		put_f32(b, off, p.mantle.lip.x)
		put_f32(b, off, p.mantle.lip.y)
		put_f32(b, off, p.mantle.lip.z)
		put_angle(b, off, p.mantle.yaw)
	}
}

@(private)
get_player :: proc(b: []u8, off: ^int) -> (p: Player_Net, ok: bool) {
	if len(b) < off^ + PLAYER_MIN_BYTES { return p, false }
	p.id = get_u8(b, off)
	for &v in p.pos { v = get_f32(b, off) }
	for &v in p.vel { v = get_f32(b, off) }
	p.yaw = get_angle(b, off)
	p.pitch = get_angle(b, off)
	flags := get_u8(b, off)
	p.grounded = flags & 1 != 0
	p.aiming = flags & 2 != 0
	p.swim = flags & 64 != 0
	stance, phase := (flags >> 2) & 3, (flags >> 4) & 3
	if stance > u8(sim.Stance.Prone) || phase > u8(sim.Mantle_Phase.Climb) { return p, false }
	p.stance = sim.Stance(stance)
	p.mantle.phase = sim.Mantle_Phase(phase)
	p.action = get_u8(b, off)
	p.action_seq = get_u8(b, off)
	hands := get_u8(b, off)
	p.active = hands & 31
	p.lean = -1 if hands & 32 != 0 else (1 if hands & 64 != 0 else 0)
	if p.mantle.phase != .None {
		if len(b) < off^ + PLAYER_MANTLE_BYTES { return p, false }
		p.mantle.t = get_f32(b, off)
		p.mantle.from.y = get_f32(b, off)
		p.mantle.lip.x = get_f32(b, off)
		p.mantle.lip.y = get_f32(b, off)
		p.mantle.lip.z = get_f32(b, off)
		p.mantle.yaw = get_angle(b, off)
	}
	return p, true
}

// ---- Snapshot ---------------------------------------------------------------
encode_snapshot :: proc(b: []u8, m: Snapshot_Msg) -> int {
	off := write_header(b, .Snapshot)
	put_u32(b, &off, m.tick)
	put_u8(b, &off, m.sea)
	count := m.count
	if count > MAX_PLAYERS { count = MAX_PLAYERS }
	put_u8(b, &off, u8(count))
	for i in 0 ..< count {
		put_player(b, &off, m.players[i])
	}
	ecount := m.entity_count
	if ecount > MAX_ENTITIES { ecount = MAX_ENTITIES }
	count_at := off
	put_u8(b, &off, 0)
	fitted := 0
	for i in 0 ..< ecount {
		if off + ENTITY_MAX_BYTES > len(b) { break }
		put_entity(b, &off, m.entities[i])
		fitted += 1
	}
	b[count_at] = u8(fitted)
	return off
}

decode_snapshot :: proc(data: []u8) -> (m: Snapshot_Msg, ok: bool) {
	t, off, hok := read_header(data)
	if !hok || t != .Snapshot || len(data) < off + 6 {
		return m, false
	}
	m.tick = get_u32(data, &off)
	m.sea = get_u8(data, &off)
	count := int(get_u8(data, &off))
	if count > MAX_PLAYERS || len(data) < off + count * PLAYER_MIN_BYTES + 1 {
		return m, false
	}
	m.count = count
	for i in 0 ..< count {
		p, pok := get_player(data, &off)
		if !pok { return m, false }
		m.players[i] = p
	}
	if len(data) < off + 1 { return m, false }
	ecount := int(get_u8(data, &off))
	if ecount > MAX_ENTITIES {
		return m, false
	}
	m.entity_count = ecount
	for i in 0 ..< ecount {
		e, eok := get_entity(data, &off)
		if !eok {
			return m, false
		}
		m.entities[i] = e
	}
	return m, true
}
