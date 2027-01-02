// `ceto-animbed --net [ip:port]`: two complete clients in one process against a running
// server. Each has its own world; after every step both must agree on where everything is.
package main

import "core:fmt"
import "core:time"
import rl "vendor:raylib"
import sim "../sim"
import core "../core"
import engine "../engine"
import game "../game"
import inventory "../game/inventory"
import objects "../game/objects"
import player "../game/player"

@(private="file")
Client :: struct {
	w:    World,
	cw:   core.World,
	p:    ^player.Player,
	nc:   game.Net_Client,
	cam:  engine.ThirdPersonCamera,
}

@(private="file")
client_init :: proc(c: ^Client, addr: string, x: f32) {
	world_init(&c.w)
	c.cw = {reg = &c.w.reg, lib = &c.w.lib, ents = &c.w.ents, terrain = c.w.terrain}
	c.p = new(player.Player)
	player.player_load(c.p)
	player.player_spawn(c.p, c.w.terrain, x, -40, 0)
	c.p.is_local = true
	engine.camera_init(&c.cam, c.p.position, engine.PI)
	inventory.settle_world(&c.w.ents)
	game.net_client_init(&c.nc)
	game.net_client_track(&c.nc, &c.w.ents, level = true)
	game.net_client_connect(&c.nc, addr)
}

@(private="file")
pump :: proc(cs: []^Client, secs: f32) {
	for _ in 0 ..< int(secs * 60) {
		for c in cs {
			inventory.world = &c.cw
			player.player_update(c.p, &c.cam, c.w.terrain, nil, {}, DT)
			player.player_interpolate(c.p, 1)
			game.net_client_send_input(&c.nc, c.p)
			game.net_client_sync_entities(&c.nc, &c.cw, c.p)
			game.net_client_poll(&c.nc, DT, &c.cw, c.p)
			game.net_client_update_remotes(&c.nc, DT)
			core.entities_sweep(&c.w.ents)
		}
		free_all(context.temp_allocator)
		time.sleep(16 * time.Millisecond)
	}
}

@(private="file")
by_id :: proc(c: ^Client, id: u32) -> ^core.Object {
	for o in c.w.ents.items { if o.net_id == id && !o.dead { return o } }
	return nil
}

@(private="file")
differences :: proc(a, b: ^Client) -> (n: int) {
	for o in a.w.ents.items {
		it := objects.item_of(o)
		if it == nil || o.net_id == 0 || o.dead { continue }
		q := by_id(b, o.net_id)
		if q == nil { fmt.println("    missing on B:", o.prefab.name); n += 1; continue }
		x, y := inventory.current_place(o), inventory.current_place(q)
		same := x.kind == y.kind
		if same {
			#partial switch x.kind {
			case .Gear, .Bag: same = x.slot == y.slot && (x.owner == a.p) == (y.owner != b.p)
			case .Fitted: same = x.attach == y.attach && x.gun.net_id == y.gun.net_id
			case .World: d := x.pos - y.pos; same = d.x * d.x + d.y * d.y + d.z * d.z < 0.0004
			}
		}
		if !same { fmt.println("    differs:", o.prefab.name, x.kind, x.slot, x.pos, "/", y.kind, y.slot, y.pos); n += 1 }
	}
	return
}

// `--sea [ip:port]`, with `ceto-server cove`: is everyone in the same water?
sea_checks :: proc(addr: string) -> int {
	fails := 0
	check :: proc(fails: ^int, what: string, ok: bool) { if !ok { fails^ += 1 }; fmt.printfln("  %s  %s", "ok  " if ok else "FAIL", what) }
	game.catalog_load()
	a, b := new(Client), new(Client)
	client_init(a, addr, 0); client_init(b, addr, 0)
	t := &a.w.terrain
	field: sim.Terrain_Field
	field, _ = sim.terrain_field_load("assets/world/cove/cove.height", -46)
	shore: sim.Shore
	pr := sim.terrain_field_procs(&field)
	sim.shore_build(&shore, pr.height_at, pr.ctx, field.size)
	sea: [2]sim.Ocean
	clock: [2]f64
	for &o in sea { sim.ocean_init(&o, 150 * sim.DEG2RAD, sim.OCEAN_PHYSICS); o.shore = &shore }
	_ = t
	worst, worst_sea, snap: f32
	low := f32(1e9)
	swam := [2]bool{}
	for c, i in ([2]^Client{a, b}) { c.p.water = sim.ocean_query(&sea[i]); player.player_spawn(c.p, c.w.terrain, -4 + f32(i) * 3, 4, 0) }
	FRAMES :: 60 * 32
	next := time.tick_now()
	for f in 0 ..< FRAMES {
		for c, i in ([2]^Client{a, b}) {
			inp: engine.Input
			if f > 90 { inp.move = {0, 1} }
			if f > 60 * 16 { c.cam.pitch = 0.7 } // dive
			if f > 60 * 24 { c.cam.pitch = -0.6 } // and come up
			c.cam.yaw = engine.PI
			c.p.aim_pitch = -c.cam.pitch
			player.player_select_stance(c.p, inp)
			player.player_update(c.p, &c.cam, c.w.terrain, nil, inp, DT)
			player.player_interpolate(c.p, 1)
			game.net_client_send_input(&c.nc, c.p)
			before := c.p.position
			game.net_client_poll(&c.nc, DT, &c.cw, c.p)
			clock[i] += 1
			if c.nc.news { // as water.set_clock does
				c.nc.news = false
				d := f64(c.nc.tick) - clock[i]
				clock[i] += d if abs(d) > 45 else d * 0.04
			}
			sim.ocean_step(&sea[i], u32(clock[i] * sim.OCEAN_SUB), f32(c.nc.sea) / 255, false)
			game.net_client_reconcile_local(&c.nc, c.p)
			game.net_client_update_remotes(&c.nc, DT)
			if f > 120 {
				snap = max(snap, rl.Vector3Distance(before, c.p.position))
				s := c.nc.snaps[c.nc.my_id]
				worst = max(worst, rl.Vector3Distance(s.pos, c.p.position))
				swam[i] |= c.p.swim && s.net.swim
				low = min(low, c.p.position.y)
			}
		}
		if f > 120 {
			for k in 0 ..< 8 { x, z := f32(k) * 31 - 100, f32(k) * 47 + 40; worst_sea = max(worst_sea, abs(sim.ocean_height(&sea[0], x, z) - sim.ocean_height(&sea[1], x, z))) }
		}
		free_all(context.temp_allocator)
		next = time.tick_add(next, 16_666_667)
		if left := time.tick_diff(time.tick_now(), next); left > 0 { time.sleep(left) }
	}
	check(&fails, fmt.tprintf("two players see the same waves (worst difference %.3f m)", worst_sea), worst_sea < 0.08)
	check(&fails, "both waded in and swam, on the server too", swam[0] && swam[1])
	check(&fails, fmt.tprintf("prediction stays with the server: at most %.2f m apart, biggest correction %.2f m", worst, snap), worst < 1.5 && snap < 0.5)
	check(&fails, fmt.tprintf("they dived to the sea floor (%.1f m down)", -low), low < -3.5)
	check(&fails, fmt.tprintf("and came back up to breathe (now %.1f and %.1f m below the surface)", sim.ocean_height(&sea[0], a.p.position.x, a.p.position.z) - a.p.position.y, sim.ocean_height(&sea[1], b.p.position.x, b.p.position.z) - b.p.position.y),
		abs(sim.ocean_height(&sea[0], a.p.position.x, a.p.position.z) - a.p.position.y - sim.SWIM_FLOAT) < 0.5)
	fmt.printfln("\n%d problem(s)", fails)
	return 1 if fails > 0 else 0
}

net_checks :: proc(addr: string) -> int {
	fails := 0
	check :: proc(fails: ^int, what: string, ok: bool) { if !ok { fails^ += 1 }; fmt.printfln("  %s  %s", "ok  " if ok else "FAIL", what) }
	game.catalog_load()
	a, b := new(Client), new(Client)
	both := []^Client{a, b}
	client_init(a, addr, -40); client_init(b, addr, -38)
	pump(both, 1.5)
	check(&fails, "both connected and see each other", a.nc.state == .Connected && len(a.nc.remotes) == 1 && len(b.nc.remotes) == 1)
	check(&fails, "worlds start equal", differences(a, b) == 0)

	inventory.world = &a.cw
	hk := core.world_spawn(&a.cw, "item.hk416", core.transform_identity())
	dot := core.world_spawn(&a.cw, "item.sight_dot", core.transform_identity())
	pack := core.world_spawn(&a.cw, "item.backpack_2", core.transform_identity())
	ammo := core.world_spawn(&a.cw, "item.ammo_556", core.transform_identity())
	for o in ([4]^core.Object{hk, pack, ammo, dot}) { inventory.take(a.p, o) }
	pump(both, 1.5)
	check(&fails, "A's spawned kit shows up on A for B", differences(a, b) == 0)
	g := objects.item_of(by_id(b, hk.net_id))
	check(&fails, "with the sight fitted", g != nil && g.fitted[.Sight] != nil)

	hkid := hk.net_id
	inventory.drop(a.p, hk)
	pump(both, 1)
	check(&fails, "a dropped gun lies in the same spot for both", differences(a, b) == 0)
	inventory.take(b.p, by_id(b, hkid))
	pump(both, 1)
	check(&fails, "B picks it up with its sight", differences(a, b) == 0 && b.p.gear[.Primary1] != nil)

	// same item, same instant
	inventory.drop(b.p, by_id(b, hkid))
	pump(both, 1)
	oa, ob := inventory.take(a.p, by_id(a, hkid)), inventory.take(b.p, by_id(b, hkid))
	pump(both, 1.5)
	winners := int(a.p.gear[.Primary1] != nil) + int(b.p.gear[.Primary1] != nil)
	check(&fails, "both grab it in the same instant: exactly one gets it", oa && ob && winners == 1 && differences(a, b) == 0)

	// fill the level's guns into hands and out again, quickly
	n := 0
	for o in a.w.ents.items {
		it := objects.item_of(o)
		if it != nil && it.kind == .Weapon && o.parent == nil && o.net_id != 0 { inventory.take(a.p, o); n += 1; pump(both, 0.05) }
	}
	pump(both, 1.5)
	check(&fails, fmt.tprintf("%d quick swaps later both still agree", n), differences(a, b) == 0)

	// someone joins after everything has moved
	late := new(Client)
	client_init(late, addr, -36)
	pump([]^Client{a, b, late}, 3)
	check(&fails, "a late joiner sees the world as it is now, and does not reset it", differences(a, late) == 0 && differences(a, b) == 0)
	game.net_client_destroy(&late.nc)
	pump(both, 7)

	// A leaves without saying goodbye
	held := 0
	for s in a.p.gear { if s != nil { held += 1 } }
	pump([]^Client{b}, 7)
	stuck := 0
	for o in b.w.ents.items { if p := player.player_carrying(o); p != nil && p != b.p { for q in b.nc.remotes { if q.p == p { stuck += 1 } } } }
	check(&fails, fmt.tprintf("A (carrying %d) disconnects: everything is on the ground again", held), stuck == 0 && len(b.nc.remotes) == 0)
	lost := 0
	for o in b.w.ents.items { if it := objects.item_of(o); it != nil && it.kind != .Part && o.net_id != 0 && o.hidden && player.player_carrying(o) == nil { lost += 1; fmt.println("    invisible:", o.prefab.name) } }
	check(&fails, "and nothing vanished", lost == 0)
	fmt.printfln("\n%d problem(s)", fails)
	return 1 if fails > 0 else 0
}
