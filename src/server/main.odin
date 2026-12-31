// ceto-server — authoritative game server (pure Odin, no raylib, no display).
//
// Loads the level's terrain (heightmap) + spawn from the world manifest, binds a UDP socket,
// and runs a fixed 60 Hz tick: each client sends its intent (wish direction / run / jump);
// the server integrates every player with the shared `sim.move_step` and broadcasts a full
// snapshot each tick. Clients predict locally and render remote players from snapshots.
//
// Build: odin build src/server -out:ceto-server
// Run:   ./ceto-server [level=testbed] [port=27015]
package main

import "core:fmt"
import "core:os"
import "core:net"
import "core:time"
import "core:strings"
import "core:strconv"
import "core:encoding/json"
import proto "../net"
import sim "../sim"

TICK_HZ       :: 60
TICK_DT       :: f32(1.0 / 60.0)
TICK_NS       :: 1_000_000_000 / TICK_HZ
CLIENT_TIMEOUT :: 5.0 // seconds

Client :: struct {
	active:       bool,
	addr:         net.Endpoint,
	id:           u8,
	move:         sim.Move_State,
	has_input:    bool,
	input:        sim.Move_Input, // latest intent
	jump_t:       f32,            // a jump request stays valid this long (s)
	pitch:        f32,
	action:       u8,
	action_seq:   u8,
	last_seen:    time.Tick,
}

Server :: struct {
	sock:         net.UDP_Socket,
	terrain:      sim.Terrain_Field,
	procs:        sim.Terrain_Procs,
	spawn:        sim.Vec3,
	clients:      [proto.MAX_PLAYERS]Client,
	tick:         u32,
	entities:     [proto.MAX_ENTITIES]sim.Entity_Net,
	entity_count: int,
}

// ---- level loading (world manifest -> terrain prefab -> CETH heightmap) -----
World_File :: struct {
	name:      string,
	instances: []World_Inst,
}

World_Inst :: struct {
	id:       string,
	prefab:   string,
	position: [3]f32,
	rotation: [4]f32,
	scale:    f32,
}

Prefab_File :: struct {
	name:      string,
	classname: string,
	mesh:      string,
	params:    map[string]string,
}

@(private)
prefab_stem :: proc(name: string) -> string {
	for i := len(name) - 1; i >= 0; i -= 1 {
		if name[i] == '.' {
			return name[i + 1:]
		}
	}
	return name
}

@(private)
quat_yaw :: proc(q: [4]f32) -> f32 {
	return 2 * sim.atan2_f(q[1], q[3])
}

@(private)
prefab_is_replicated :: proc(prefab_name: string) -> bool {
	if len(prefab_name) == 0 {
		return false
	}
	rel, _ := strings.replace_all(prefab_name, ".", "/", context.temp_allocator)
	dir := fmt.tprintf("assets/%s", rel)
	stem := prefab_stem(prefab_name)
	ppath := fmt.tprintf("%s/%s.prefab.json", dir, stem)
	pdata, perr := os.read_entire_file(ppath, context.allocator)
	if perr != nil {
		return false
	}
	defer delete(pdata)
	pf: Prefab_File
	if json.unmarshal(pdata, &pf) != nil {
		return false
	}
	v, ok := pf.params["replicated"]
	return ok && v == "true"
}

load_world :: proc(s: ^Server, level: string) -> bool {
	world_path := fmt.tprintf("assets/world/%s/%s.world.json", level, level)
	data, err := os.read_entire_file(world_path, context.allocator)
	if err != nil {
		fmt.eprintln("server: cannot read", world_path)
		return false
	}
	defer delete(data)
	wf: World_File
	if uerr := json.unmarshal(data, &wf); uerr != nil {
		fmt.eprintln("server: bad world manifest", world_path)
		return false
	}

	terrain_prefab := ""
	spawn := [3]f32{0, 0, 0}
	for inst in wf.instances {
		if len(inst.prefab) >= 6 && inst.prefab[:6] == "world." {
			terrain_prefab = inst.prefab
		}
		if inst.prefab == "spawn.player" {
			spawn = inst.position
		}
	}
	if terrain_prefab == "" {
		fmt.eprintln("server: no terrain (world.*) prefab in", world_path)
		return false
	}

	// replicated world entities = manifest instances whose prefab declares `replicated`
	for inst in wf.instances {
		if s.entity_count >= proto.MAX_ENTITIES {
			break
		}
		if !prefab_is_replicated(inst.prefab) {
			continue
		}
		e := sim.Entity_Net{id = sim.net_id_hash(inst.id), present = true, yaw = quat_yaw(inst.rotation)}
		e.pos = inst.position
		s.entities[s.entity_count] = e
		s.entity_count += 1
	}

	rel, _ := strings.replace_all(terrain_prefab, ".", "/", context.temp_allocator)
	dir := fmt.tprintf("assets/%s", rel)
	stem := prefab_stem(terrain_prefab)
	ppath := fmt.tprintf("%s/%s.prefab.json", dir, stem)
	pdata, perr := os.read_entire_file(ppath, context.allocator)
	if perr != nil {
		fmt.eprintln("server: cannot read terrain prefab", ppath)
		return false
	}
	defer delete(pdata)
	pf: Prefab_File
	if uerr := json.unmarshal(pdata, &pf); uerr != nil {
		fmt.eprintln("server: bad terrain prefab", ppath)
		return false
	}

	hm := "terrain.height"
	if v, ok := pf.params["heightmap"]; ok && len(v) > 0 {
		hm = v
	}
	outside := f32(0)
	if v, ok := pf.params["outside_height"]; ok {
		if f, pok := strconv.parse_f64(v); pok {
			outside = f32(f)
		}
	}
	hmpath := fmt.tprintf("%s/%s", dir, hm)
	tf, ok := sim.terrain_field_load(hmpath, outside)
	if !ok {
		fmt.eprintln("server: cannot load heightmap", hmpath)
		return false
	}
	s.terrain = tf
	s.procs = sim.terrain_field_procs(&s.terrain)
	s.spawn = sim.Vec3{spawn[0], spawn[1], spawn[2]}
	return true
}

// ---- clients ----------------------------------------------------------------
@(private)
endpoint_eq :: proc(a, b: net.Endpoint) -> bool {
	if a.port != b.port {
		return false
	}
	#partial switch av in a.address {
	case net.IP4_Address:
		if bv, ok := b.address.(net.IP4_Address); ok {
			return av == bv
		}
	case net.IP6_Address:
		if bv, ok := b.address.(net.IP6_Address); ok {
			return av == bv
		}
	}
	return false
}

find_client :: proc(s: ^Server, ep: net.Endpoint) -> ^Client {
	for i in 0 ..< proto.MAX_PLAYERS {
		if s.clients[i].active && endpoint_eq(s.clients[i].addr, ep) {
			return &s.clients[i]
		}
	}
	return nil
}

join_client :: proc(s: ^Server, ep: net.Endpoint) -> ^Client {
	if c := find_client(s, ep); c != nil {
		return c
	}
	for i in 0 ..< proto.MAX_PLAYERS {
		if !s.clients[i].active {
			c := &s.clients[i]
			c^ = Client{}
			c.active = true
			c.addr = ep
			c.id = u8(i + 1)
			c.last_seen = time.tick_now()
			// spawn with a small lateral offset per id so two players don't overlap
			c.move.pos = sim.Vec3{s.spawn.x + f32(i) * 1.5, s.spawn.y, s.spawn.z}
			c.move.pos.y = s.procs.height_at(s.procs.ctx, c.move.pos.x, c.move.pos.z)
			c.move.grounded = true
			fmt.printfln("server: player %d joined", c.id)
			return c
		}
	}
	return nil
}

handle_packet :: proc(s: ^Server, data: []u8, from: net.Endpoint) {
	t, _, ok := proto.read_header(data)
	if !ok {
		return
	}
	#partial switch t {
	case .Hello:
		hm, hok := proto.decode_hello(data)
		if !hok || hm.version != proto.PROTOCOL_VERSION {
			return
		}
		c := join_client(s, from)
		if c == nil {
			return
		}
		buf: [proto.MAX_PACKET]u8
		n := proto.encode_welcome(buf[:], proto.Welcome_Msg{id = c.id, tick = s.tick})
		net.send_udp(s.sock, buf[:n], from)
	case .Input:
		im, iok := proto.decode_input(data)
		if !iok {
			return
		}
		c := find_client(s, from)
		if c == nil {
			return
		}
		c.last_seen = time.tick_now()
		c.has_input = true
		c.input = sim.Move_Input{
			wish_x = im.wish_x,
			wish_z = im.wish_z,
			yaw    = im.yaw, // trust the client's facing (camera-oriented)
			stance = im.stance,
			gait   = im.gait,
			aiming = im.aiming,
			armed  = im.armed,
		}
		c.pitch = im.pitch
		c.action = im.action
		c.action_seq = im.action_seq
		if im.jump {
			c.jump_t = 0.12
		}
	case .Entity_Update:
		e, eok := proto.decode_entity_update(data)
		if !eok {
			return
		}
		server_apply_entity(s, &e)
	case:
	}
}

// server_apply_entity accepts a client's entity state as the new global truth (last write
// wins; no validation/anti-cheat by design). Unknown ids are added if there is room.
@(private)
server_apply_entity :: proc(s: ^Server, e: ^sim.Entity_Net) {
	for i in 0 ..< s.entity_count {
		if s.entities[i].id == e.id {
			s.entities[i] = e^
			return
		}
	}
	if s.entity_count < proto.MAX_ENTITIES {
		s.entities[s.entity_count] = e^
		s.entity_count += 1
	}
}

step_tick :: proc(s: ^Server) {
	s.tick += 1
	for i in 0 ..< proto.MAX_PLAYERS {
		c := &s.clients[i]
		if !c.active {
			continue
		}
		if time.duration_seconds(time.tick_since(c.last_seen)) > CLIENT_TIMEOUT {
			fmt.printfln("server: player %d timed out", c.id)
			c.active = false
			continue
		}
		// everyone else is solid
		bodies: [proto.MAX_PLAYERS]sim.Body
		count := 0
		for k in 0 ..< proto.MAX_PLAYERS {
			if k != i && s.clients[k].active {
				bodies[count] = sim.Body{pos = s.clients[k].move.pos}
				count += 1
			}
		}
		inp := c.input
		if !c.has_input {
			inp.stance = c.move.stance
			inp.yaw = c.move.yaw
		}
		inp.jump = c.jump_t > 0
		c.jump_t = max(0, c.jump_t - TICK_DT)
		was_grounded := c.move.grounded
		sim.move_step(&c.move, s.procs, bodies[:count], inp, TICK_DT)
		if was_grounded && !c.move.grounded { c.jump_t = 0 }
	}

	// broadcast a full snapshot to every active client
	snap: proto.Snapshot_Msg
	snap.tick = s.tick
	n := 0
	for i in 0 ..< proto.MAX_PLAYERS {
		c := &s.clients[i]
		if !c.active {
			continue
		}
		snap.players[n] = proto.Player_Net{
			id       = c.id,
			pos      = {c.move.pos.x, c.move.pos.y, c.move.pos.z},
			vel      = {c.move.vel.x, c.move.vel.y, c.move.vel.z},
			yaw      = c.move.yaw,
			grounded = c.move.grounded,
			stance   = c.move.stance,
			aiming   = c.input.aiming,
			pitch    = c.pitch,
			action   = c.action,
			action_seq = c.action_seq,
			mantle   = c.move.mantle,
		}
		n += 1
	}
	snap.count = n
	snap.entity_count = s.entity_count
	for i in 0 ..< s.entity_count {
		snap.entities[i] = s.entities[i]
	}
	if n == 0 {
		return
	}
	buf: [proto.MAX_PACKET]u8
	blen := proto.encode_snapshot(buf[:], snap)
	for i in 0 ..< proto.MAX_PLAYERS {
		c := &s.clients[i]
		if c.active {
			net.send_udp(s.sock, buf[:blen], c.addr)
		}
	}
}

main :: proc() {
	level := "testbed"
	port := 27015
	if len(os.args) > 1 {
		level = os.args[1]
	}
	if len(os.args) > 2 {
		if p, ok := strconv.parse_int(os.args[2]); ok {
			port = int(p)
		}
	}

	s: Server
	if !load_world(&s, level) {
		return
	}
	sock, berr := net.make_bound_udp_socket(net.Address(net.IP4_Any), port)
	if berr != nil {
		fmt.eprintln("server: bind failed:", berr)
		return
	}
	net.set_blocking(sock, false)
	s.sock = sock
	defer net.close(sock)
	fmt.printfln("ceto-server: level=%s udp:%d @ %d Hz", level, port, TICK_HZ)

	buf: [proto.MAX_PACKET]u8
	tick_dur := time.Duration(TICK_NS)
	for {
		start := time.tick_now()

		// drain all pending datagrams (non-blocking)
		for {
			n, from, rerr := net.recv_udp(sock, buf[:])
			if rerr != .None {
				break
			}
			if n > 0 {
				handle_packet(&s, buf[:n], from)
			}
		}

		step_tick(&s)

		// pace to 60 Hz
		elapsed := time.tick_since(start)
		if elapsed < tick_dur {
			time.sleep(tick_dur - elapsed)
		}
	}
}
