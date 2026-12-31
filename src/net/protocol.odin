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
PROTOCOL_VERSION :: u8(3)
DEFAULT_PORT :: 27015

MAX_PLAYERS  :: sim.STATE_PLAYERS_MAX
MAX_ENTITIES :: sim.STATE_ENTITIES_MAX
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
	run:    bool,
	jump:   bool,
	stance: sim.Stance,
	yaw:    f32, // client facing (so remote players strafe/face correctly)
}

Player_Net :: struct {
	id:       u8,
	pos:      [3]f32,
	vel:      [3]f32,
	yaw:      f32,
	grounded: bool,
	stance:   sim.Stance,
}

Snapshot_Msg :: struct {
	tick:         u32,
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

// ---- entity state -----------------------------------------------------------
@(private)
put_entity :: proc(b: []u8, off: ^int, e: sim.Entity_Net) {
	put_u32(b, off, e.id)
	put_u8(b, off, 1 if e.present else 0)
	put_f32(b, off, e.pos[0])
	put_f32(b, off, e.pos[1])
	put_f32(b, off, e.pos[2])
	put_f32(b, off, e.yaw)
	put_u8(b, off, e.holder)
	put_u8(b, off, e.hand)
	count := e.prop_count
	if count > sim.STATE_PROPS_MAX { count = sim.STATE_PROPS_MAX }
	put_u8(b, off, u8(count))
	for i in 0 ..< count {
		put_u32(b, off, e.props[i].key)
		put_f32(b, off, e.props[i].value)
	}
}

@(private)
get_entity :: proc(data: []u8, off: ^int) -> (e: sim.Entity_Net, ok: bool) {
	if len(data) < off^ + 23 {
		return e, false
	}
	e.id = get_u32(data, off)
	e.present = get_u8(data, off) != 0
	e.pos[0] = get_f32(data, off)
	e.pos[1] = get_f32(data, off)
	e.pos[2] = get_f32(data, off)
	e.yaw = get_f32(data, off)
	e.holder = get_u8(data, off)
	e.hand = get_u8(data, off)
	count := int(get_u8(data, off))
	if count > sim.STATE_PROPS_MAX || len(data) < off^ + count * 8 {
		return e, false
	}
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
	put_u8(b, &off, 1 if m.run else 0)
	put_u8(b, &off, 1 if m.jump else 0)
	put_u8(b, &off, u8(m.stance))
	put_f32(b, &off, m.yaw)
	return off
}

decode_input :: proc(data: []u8) -> (m: Input_Msg, ok: bool) {
	t, off, hok := read_header(data)
	if !hok || t != .Input || len(data) < off + 19 {
		return m, false
	}
	m.seq = get_u32(data, &off)
	m.wish_x = get_f32(data, &off)
	m.wish_z = get_f32(data, &off)
	m.run = get_u8(data, &off) != 0
	m.jump = get_u8(data, &off) != 0
	stance := get_u8(data, &off)
	if stance > u8(sim.Stance.Prone) { return m, false }
	m.stance = sim.Stance(stance)
	m.yaw = get_f32(data, &off)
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

// ---- Snapshot ---------------------------------------------------------------
encode_snapshot :: proc(b: []u8, m: Snapshot_Msg) -> int {
	off := write_header(b, .Snapshot)
	put_u32(b, &off, m.tick)
	count := m.count
	if count > MAX_PLAYERS { count = MAX_PLAYERS }
	put_u8(b, &off, u8(count))
	for i in 0 ..< count {
		p := m.players[i]
		put_u8(b, &off, p.id)
		put_f32(b, &off, p.pos[0])
		put_f32(b, &off, p.pos[1])
		put_f32(b, &off, p.pos[2])
		put_f32(b, &off, p.vel[0])
		put_f32(b, &off, p.vel[1])
		put_f32(b, &off, p.vel[2])
		put_f32(b, &off, p.yaw)
		put_u8(b, &off, 1 if p.grounded else 0)
		put_u8(b, &off, u8(p.stance))
	}
	ecount := m.entity_count
	if ecount > MAX_ENTITIES { ecount = MAX_ENTITIES }
	put_u8(b, &off, u8(ecount))
	for i in 0 ..< ecount {
		put_entity(b, &off, m.entities[i])
	}
	return off
}

decode_snapshot :: proc(data: []u8) -> (m: Snapshot_Msg, ok: bool) {
	t, off, hok := read_header(data)
	if !hok || t != .Snapshot || len(data) < off + 5 {
		return m, false
	}
	m.tick = get_u32(data, &off)
	count := int(get_u8(data, &off))
	if count > MAX_PLAYERS || len(data) < off + count * 31 + 1 {
		return m, false
	}
	m.count = count
	for i in 0 ..< count {
		p: Player_Net
		p.id = get_u8(data, &off)
		p.pos[0] = get_f32(data, &off)
		p.pos[1] = get_f32(data, &off)
		p.pos[2] = get_f32(data, &off)
		p.vel[0] = get_f32(data, &off)
		p.vel[1] = get_f32(data, &off)
		p.vel[2] = get_f32(data, &off)
		p.yaw = get_f32(data, &off)
		p.grounded = get_u8(data, &off) != 0
		stance := get_u8(data, &off)
		if stance > u8(sim.Stance.Prone) { return m, false }
		p.stance = sim.Stance(stance)
		m.players[i] = p
	}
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
