// game/net_client — client side of the UDP multiplayer layer.
//
// Owns the socket and connection state. Each frame the game sends its local player's intent
// (wish direction / run / jump) and drains server snapshots. The local player keeps predicting
// with the shared `sim.move_step`; remote players are spawned as normal `player.Player`s
// (same model/animation code) and driven from the server snapshots. `main` draws them and
// reconciles the local player if it drifts too far from authority.
package game

import rl "vendor:raylib"
import "core:fmt"
import "core:net"
import "core:time"
import proto "../net"
import player "player"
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
	yaw:      f32,
	grounded: bool,
}

Remote_Player :: struct {
	id: u8,
	p:  ^player.Player,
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
}

net_client_init :: proc(nc: ^Net_Client) {
	nc.remotes = make([dynamic]Remote_Player)
}

net_client_destroy :: proc(nc: ^Net_Client) {
	for r in nc.remotes {
		player.player_unload(r.p)
		free(r.p)
	}
	delete(nc.remotes)
	nc.remotes = nil
	if nc.has_sock {
		net.close(nc.sock)
		nc.has_sock = false
	}
	nc.state = .Disconnected
}

net_client_connect :: proc(nc: ^Net_Client, addr_str: string) -> bool {
	ep, ok := net.parse_endpoint(addr_str)
	if !ok {
		// allow a bare IP by appending the default port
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

net_client_send_input :: proc(nc: ^Net_Client, wish_x, wish_z: f32, run, jump: bool) {
	if nc.state != .Connected {
		return
	}
	nc.input_seq += 1
	buf: [proto.MAX_PACKET]u8
	n := proto.encode_input(buf[:], proto.Input_Msg{
		seq    = nc.input_seq,
		wish_x = wish_x,
		wish_z = wish_z,
		run    = run,
		jump   = jump,
	})
	net.send_udp(nc.sock, buf[:n], nc.server)
}

net_client_update :: proc(nc: ^Net_Client, dt: f32) {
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
				fmt.printfln("net: connected as player %d", w.id)
			}
		case .Snapshot:
			sn, sok := proto.decode_snapshot(buf[:n])
			if sok {
				nc.last_snap = time.tick_now()
				net_client_apply_snapshot(nc, &sn)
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
net_client_apply_snapshot :: proc(nc: ^Net_Client, sn: ^proto.Snapshot_Msg) {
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
			yaw      = p.yaw,
			grounded = p.grounded,
		}
		if p.id != nc.my_id {
			net_client_ensure_remote(nc, p.id)
		}
	}
	// drop remote players that are gone from the snapshot
	i := 0
	for i < len(nc.remotes) {
		r := nc.remotes[i]
		if !nc.snaps[r.id].present {
			player.player_unload(r.p)
			free(r.p)
			ordered_remove(&nc.remotes, i)
		} else {
			i += 1
		}
	}
}

@(private)
net_client_ensure_remote :: proc(nc: ^Net_Client, id: u8) {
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
	rp.yaw = s.yaw
	rp.grounded = s.grounded
	rp.anim_blend = 1
	rp.prev_anim_state = .Idle
	append(&nc.remotes, Remote_Player{id = id, p = rp})
	fmt.printfln("net: player %d appeared", id)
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
		rp.velocity = s.vel
		rp.yaw = engine.angle_lerp(rp.yaw, s.yaw, k)
		rp.grounded = s.grounded
		player.player_remote_update(rp, dt)
	}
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
		player.player_apply_net(p, s.pos, s.vel, s.yaw, s.grounded)
	}
}
