// game/net_client — client side of the UDP multiplayer layer.
//
// Two jobs:
//   1. Players: send our local player's intent; receive snapshots; spawn/drive remote
//      players (ordinary player.Player instances); reconcile the predicted local player.
//   2. Replicated world entities (items): each replicated object (prefab param `replicated`)
//      is captured into a generic `sim.Entity_Net`; when its state changes we send an
//      Entity_Update; when the server broadcasts a state we apply it to the local object
//      (move between world/hand, attach to local or remote players, apply custom props).
// Gameplay/object modules know nothing about networking — they just implement the optional
// `net_capture`/`net_apply`/`net_hold` object hooks for their own props.
package game

import rl "vendor:raylib"
import "core:fmt"
import "core:net"
import "core:time"
import proto "../net"
import sim "../sim"
import core "../core"
import player "player"
import inventory "inventory"
import objects "objects"
import engine "../engine"

Net_State :: enum {
	Disconnected,
	Connecting,
	Connected,
}

Player_Snap :: struct {
	present:  bool,
	pos:      rl.Vector3,
	vel:      rl.Vector3,
	net:      proto.Player_Net, // everything else, as received
}

Remote_Player :: struct {
	id: u8,
	p:  ^player.Player,
}

// A replicated local object (e.g. a flag) and its last known/sent state.
Rep_Entity :: struct {
	obj:             ^core.Object,
	id, kind:        u32,
	level:           bool, // placed by the level, so the server has it too
	resend:          time.Tick, // a lost packet must not lose a pickup: repeat until echoed
	rev:             u16, // the server's revision our knowledge is based on
	last_sent:       sim.Entity_Net,
	last_sent_valid: bool,
	pending:         bool, // local change sent, waiting for the server to echo it
	pending_deadline: time.Tick,
}

Net_Client :: struct {
	sock:       net.UDP_Socket,
	has_sock:   bool,
	state:      Net_State,
	server:     net.Endpoint,
	my_id:      u8,
	input_seq:  u32,
	last_hello: time.Tick,
	last_snap:  time.Tick,
	snaps:      [proto.MAX_PLAYERS + 1]Player_Snap,
	remotes:    [dynamic]Remote_Player,
	rep:        [dynamic]Rep_Entity,
	tick:       u32, // the server's clock when the last snapshot left
	sea:        u8,
	news:       bool, // a snapshot arrived this frame
}

net_client_init :: proc(nc: ^Net_Client) {
	nc.remotes = make([dynamic]Remote_Player)
	nc.rep = make([dynamic]Rep_Entity)
}

net_client_destroy :: proc(nc: ^Net_Client) {
	for r in nc.remotes {
		player.player_unload(r.p)
		free(r.p)
	}
	delete(nc.remotes)
	nc.remotes = nil
	delete(nc.rep)
	nc.rep = nil
	if nc.has_sock {
		net.close(nc.sock)
		nc.has_sock = false
	}
	nc.state = .Disconnected
}

// net_client_track picks up replicated objects that are new in the world, whoever made them.
net_client_track :: proc(nc: ^Net_Client, ents: ^core.Entities, level := false) {
	for o in ents.items {
		if o == nil || o.net_id == 0 || o.dead || o.tracked { continue }
		if !core.prefab_param_bool(o.prefab, "replicated", false) { continue }
		o.tracked = true
		append(&nc.rep, Rep_Entity{obj = o, id = o.net_id, kind = sim.hash_u32(o.prefab.name), level = level})
	}
}

net_client_connect :: proc(nc: ^Net_Client, addr_str: string) -> bool {
	ep, ok := net.parse_endpoint(addr_str)
	if !ok {
		ep, ok = net.parse_endpoint(fmt.tprintf("%s:%d", addr_str, proto.DEFAULT_PORT))
	}
	if !ok {
		fmt.eprintln("net: bad server address:", addr_str)
		return false
	}
	if !nc.has_sock {
		sock, serr := net.make_unbound_udp_socket(.IP4)
		if serr != nil {
			fmt.eprintln("net: socket failed:", serr)
			return false
		}
		net.set_blocking(sock, false)
		nc.sock = sock
		nc.has_sock = true
	}
	nc.server = ep
	nc.state = .Connecting
	nc.my_id = 0
	nc.last_hello = time.tick_now()
	net_client_send_hello(nc)
	fmt.printfln("net: connecting to %v ...", ep)
	return true
}

@(private)
net_client_send_hello :: proc(nc: ^Net_Client) {
	buf: [proto.MAX_PACKET]u8
	n := proto.encode_hello(buf[:], proto.Hello_Msg{version = proto.PROTOCOL_VERSION})
	net.send_udp(nc.sock, buf[:n], nc.server)
}

net_client_send_input :: proc(nc: ^Net_Client, p: ^player.Player) {
	if nc.state != .Connected {
		return
	}
	nc.input_seq += 1
	buf: [proto.MAX_PACKET]u8
	n := proto.encode_input(buf[:], proto.Input_Msg{
		seq    = nc.input_seq,
		wish_x = p.wish.x,
		wish_z = p.wish.z,
		gait   = p.gait,
		jump   = p.jump_sent > 0,
		aiming = p.aiming,
		armed  = player.player_armed(p),
		stance = p.stance_wish,
		yaw    = p.yaw,
		pitch  = p.aim_pitch,
		active = u8(p.select),
		lean   = i8(p.lean_wish),
		action     = u8(p.action),
		action_seq = p.action_seq,
	})
	net.send_udp(nc.sock, buf[:n], nc.server)
}

// net_client_poll drains incoming datagrams and applies authoritative state (players +
// entities). Call once per frame before sending local mutations.
net_client_poll :: proc(nc: ^Net_Client, dt: f32, w: ^core.World, local_p: ^player.Player) {
	if nc.state == .Disconnected || !nc.has_sock {
		return
	}
	buf: [proto.MAX_PACKET]u8
	for {
		n, _, rerr := net.recv_udp(nc.sock, buf[:])
		if rerr != .None {
			break
		}
		if n <= 0 {
			continue
		}
		t, _, ok := proto.read_header(buf[:n])
		if !ok {
			continue
		}
		#partial switch t {
		case .Welcome:
			w, wok := proto.decode_welcome(buf[:n])
			if wok && nc.state != .Connected {
				nc.my_id = w.id
				nc.state = .Connected
				// Tell the server about what we carry or have made. Level items we never touched
				// are its business: pushing them would undo what other players did with them.
				for &rep in nc.rep {
					st := capture_entity(nc, &rep, local_p)
					rep.last_sent = st
					rep.last_sent_valid = rep.level && st.holder == 0 && st.parent == 0
				}
				fmt.printfln("net: connected as player %d", w.id)
			}
		case .Snapshot:
			sn, sok := proto.decode_snapshot(buf[:n])
			if sok {
				nc.last_snap = time.tick_now()
				nc.tick, nc.sea, nc.news = sn.tick, sn.sea, true
				net_client_apply_snapshot(nc, &sn, w, local_p)
			}
		}
	}
	if nc.state == .Connecting {
		if time.duration_seconds(time.tick_since(nc.last_hello)) > 0.5 {
			nc.last_hello = time.tick_now()
			net_client_send_hello(nc)
		}
	}
}

@(private)
net_client_apply_snapshot :: proc(nc: ^Net_Client, sn: ^proto.Snapshot_Msg, w: ^core.World, local_p: ^player.Player) {
	for i in 0 ..< len(nc.snaps) {
		nc.snaps[i].present = false
	}
	for i in 0 ..< sn.count {
		p := sn.players[i]
		if int(p.id) >= len(nc.snaps) {
			continue
		}
		nc.snaps[p.id] = Player_Snap{
			present  = true,
			pos      = rl.Vector3{p.pos[0], p.pos[1], p.pos[2]},
			vel      = rl.Vector3{p.vel[0], p.vel[1], p.vel[2]},
			net      = p,
		}
		if p.id != nc.my_id {
			net_client_ensure_remote(nc, p.id, local_p)
		}
	}
	// drop remote players that are gone from the snapshot
	i := 0
	for i < len(nc.remotes) {
		r := nc.remotes[i]
		if !nc.snaps[r.id].present {
			// Detach owned items (including wrist children) before freeing the remote.
			for &rep in nc.rep {
				if rep.obj != nil && player.player_owns_item(r.p, rep.obj) {
					player.player_forget_item(r.p, rep.obj)
				}
			}
			player.player_unload(r.p)
			free(r.p)
			ordered_remove(&nc.remotes, i)
		} else {
			i += 1
		}
	}
	// apply authoritative replicated-entity states
	for i in 0 ..< sn.entity_count {
		st := &sn.entities[i]
		rep := find_rep(nc, st.id)
		if rep == nil { // someone spawned it: make our own copy
			name, known := item_name_of_kind(st.kind)
			if !st.present || !known { continue }
			o := core.world_spawn(w, name, core.transform_identity(), st.id)
			if o == nil { continue }
			net_client_track(nc, w.ents)
			rep = find_rep(nc, st.id)
			if rep == nil { continue }
		}
		rep.rev = st.rev
		if rep.pending {
			if time.tick_since(rep.pending_deadline) < 0 { // still waiting for our update to echo
				if !sim.entity_state_eq(st, &rep.last_sent) {
					continue // ignore stale authority while our local change is in flight
				}
				rep.pending = false
			} else {
				rep.pending = false // timed out; accept authority (sync will retry if needed)
			}
		}
		net_client_apply_entity(nc, rep, st, w, local_p)
		rep.last_sent = st^
		rep.last_sent_valid = true
	}
}

@(private)
net_client_ensure_remote :: proc(nc: ^Net_Client, id: u8, local_p: ^player.Player) {
	for r in nc.remotes {
		if r.id == id {
			return
		}
	}
	rp := new(player.Player)
	if !player.player_load(rp) {
		free(rp)
		return
	}
	s := nc.snaps[id]
	rp.position = s.pos
	rp.velocity = s.vel
	rp.terrain = local_p.terrain
	rp.last_pos = s.pos
	rp.render_pos = s.pos
	rp.yaw = s.net.yaw
	rp.grounded = s.net.grounded
	rp.stance = s.net.stance
	rp.swim = s.net.swim
	rp.action_seq = s.net.action_seq
	append(&nc.remotes, Remote_Player{id = id, p = rp})
	fmt.printfln("net: player %d appeared", id)
}

@(private)
find_rep :: proc(nc: ^Net_Client, id: u32) -> ^Rep_Entity {
	for &rep in nc.rep {
		if rep.id == id {
			return &rep
		}
	}
	return nil
}

@(private)
find_player :: proc(nc: ^Net_Client, local_p: ^player.Player, id: u8) -> ^player.Player {
	if id == 0 {
		return nil
	}
	if id == nc.my_id {
		return local_p
	}
	for r in nc.remotes {
		if r.id == id {
			return r.p
		}
	}
	return nil
}

// net_client_apply_entity puts our copy where the server says it is. Same `move` as when the
// local player does it; if our inventory disagrees about the destination the server wins.
@(private)
net_client_apply_entity :: proc(nc: ^Net_Client, rep: ^Rep_Entity, st: ^sim.Entity_Net, w: ^core.World, local_p: ^player.Player) {
	o := rep.obj
	if o == nil || o.dead { return }
	if !st.present {
		if p := player.player_carrying(o); p != nil { player.player_forget_item(p, o) }
		o.hidden = true
		o.dead = true
		rep.obj = nil
		return
	}
	now := capture_entity(nc, rep, local_p)
	if now.holder != st.holder || now.slot != st.slot || now.parent != st.parent || (st.holder == 0 && st.parent == 0 && (now.pos != st.pos || now.yaw != st.yaw)) {
		to: inventory.Place
		switch {
		case st.parent != 0:
			g := find_rep(nc, st.parent)
			if g == nil || g.obj == nil { return } // its gun has not arrived yet; next round
			if st.slot > u8(max(inventory.Attach_Slot)) { return }
			to = {kind = .Fitted, gun = g.obj, attach = inventory.Attach_Slot(st.slot)}
		case st.holder != 0:
			p := find_player(nc, local_p, st.holder)
			if p == nil { o.hidden = true; return }
			to = {kind = .Bag, owner = p}
			if st.slot <= u8(max(player.Slot)) && st.slot != 0 { to.kind, to.slot = .Gear, player.Slot(st.slot) }
		case:
			to = {kind = .World, pos = {st.pos[0], st.pos[1], st.pos[2]}, yaw = st.yaw}
		}
		inventory.force(o, to)
	}
	core.object_net_apply(o, st)
}

BAG_SLOT :: u8(0)

@(private)
capture_entity :: proc(nc: ^Net_Client, rep: ^Rep_Entity, local_p: ^player.Player) -> sim.Entity_Net {
	o := rep.obj
	st := sim.Entity_Net{id = rep.id, kind = rep.kind, rev = rep.rev}
	if o == nil || o.dead { return st } // present = false
	st.present = true
	pl := inventory.current_place(o)
	switch pl.kind {
	case .Fitted:
		st.parent = pl.gun.net_id
		st.slot = u8(pl.attach)
	case .Gear, .Bag:
		st.holder = nc.my_id
		for r in nc.remotes { if r.p == pl.owner { st.holder = r.id } }
		st.slot = u8(pl.slot) if pl.kind == .Gear else BAG_SLOT
	case .World:
		st.pos = {pl.pos.x, pl.pos.y, pl.pos.z}
		st.yaw = pl.yaw
	}
	core.object_net_capture(o, &st)
	return st
}

// net_client_sync_entities detects local changes to replicated objects and pushes them to the
// server (which accepts and rebroadcasts them). Call when connected.
net_client_sync_entities :: proc(nc: ^Net_Client, w: ^core.World, local_p: ^player.Player) {
	if nc.state != .Connected { return }
	net_client_track(nc, w.ents)
	buf: [proto.MAX_PACKET]u8
	for i := 0; i < len(nc.rep); {
		rep := &nc.rep[i]
		if rep.pending && time.tick_since(rep.resend) > 100 * time.Millisecond && time.tick_since(rep.pending_deadline) < 0 {
			n := proto.encode_entity_update(buf[:], rep.last_sent)
			net.send_udp(nc.sock, buf[:n], nc.server)
			rep.resend = time.tick_now()
		}
		gone := rep.obj == nil || rep.obj.dead
		st := capture_entity(nc, rep, local_p)
		if gone && (rep.obj == nil || rep.pending && !rep.last_sent.present) { // told everyone
			rep.obj = nil
			i += 1
			continue
		}
		if !(rep.last_sent_valid && sim.entity_state_eq(&st, &rep.last_sent)) {
			n := proto.encode_entity_update(buf[:], st)
			net.send_udp(nc.sock, buf[:n], nc.server)
			rep.last_sent = st
			rep.last_sent_valid = true
			rep.pending = true
			rep.resend = time.tick_now()
			rep.pending_deadline = time.tick_add(time.tick_now(), time.Duration(400_000_000))
		}
		if gone { rep.obj = nil } // the object is freed at the end of this frame
		i += 1
	}
}

// net_client_update_remotes smooths each remote player toward its latest snapshot and advances
// its animation. Call once per rendered frame.
net_client_update_remotes :: proc(nc: ^Net_Client, dt: f32) {
	k := rl.Clamp(14.0 * dt, 0.0, 1.0)
	for r in nc.remotes {
		s := nc.snaps[r.id]
		if !s.present {
			continue
		}
		rp := r.p
		rp.position = rl.Vector3{
			rl.Lerp(rp.position.x, s.pos.x, k),
			rl.Lerp(rp.position.y, s.pos.y, k),
			rl.Lerp(rp.position.z, s.pos.z, k),
		}
		rp.render_pos = rp.position
		rp.last_pos = rp.position
		rp.velocity = s.vel
		rp.yaw = engine.angle_lerp(rp.yaw, s.net.yaw, k)
		rp.grounded = s.net.grounded
		rp.stance = s.net.stance
	rp.swim = s.net.swim
		rp.mantle = s.net.mantle
		rp.aiming = s.net.aiming
		if s.net.active <= u8(player.Slot.Throwable) { player.player_select(rp, player.Slot(s.net.active)) }
		rp.lean_wish = f32(s.net.lean)
		lean_update(rp, dt)
		controls_fit(rp)
		rp.aim_pitch += (s.net.pitch - rp.aim_pitch) * k
		if rp.action_seq != s.net.action_seq { // something new happened over there: play it once
			if s.net.action > u8(player.Action.None) && s.net.action <= u8(max(player.Action)) {
				rp.action = .None
				player.player_action(rp, player.Action(s.net.action))
				if rp.action == .Fire {
					// remote shot: fire the weapon's fx subtree (positional sound + flash)
					controls_remote_shot(rp)
					core.object_fire_tree(rp.right_hand, &rp.anchor)
				}
			}
			rp.action_seq = s.net.action_seq
		}
	}
}

// net_client_bodies lists the other players for collision prediction.
net_client_bodies :: proc(nc: ^Net_Client, out: []sim.Body) -> []sim.Body {
	n := 0
	if nc.state != .Connected { return out[:0] }
	for r in nc.remotes {
		if n >= len(out) { break }
		out[n] = player.player_body(r.p)
		n += 1
	}
	return out[:n]
}

// net_client_reconcile_local snaps the predicted local player back to the server position if
// it has drifted too far (e.g. after a packet loss or a physics divergence).
net_client_reconcile_local :: proc(nc: ^Net_Client, p: ^player.Player) {
	if nc.state != .Connected || nc.my_id == 0 {
		return
	}
	s := nc.snaps[nc.my_id]
	if !s.present {
		return
	}
	dx := p.position.x - s.pos.x
	dy := p.position.y - s.pos.y
	dz := p.position.z - s.pos.z
	if dx * dx + dy * dy + dz * dz > 2.25 { // > 1.5 m
		player.player_apply_net(p, s.pos, s.vel, s.net.yaw, s.net.grounded, s.net.stance, s.net.mantle)
		p.swim = s.net.swim
		return
	}
	// Standing still on both ends: ease out what little disagreement is left, so a punch
	// lands where both players see each other.
	if rl.Vector3Length(p.velocity) < 0.05 && rl.Vector3Length(s.vel) < 0.05 && p.mantle.phase == .None {
		p.position -= rl.Vector3{dx, dy, dz} * 0.05
	}
}
