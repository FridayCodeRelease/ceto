// `ceto-animbed --guns`: what every gun actually does when you hold the trigger and never
// touch the mouse, then the inventory rules. Numbers come from the game's own code path.
package main

import "core:fmt"
import rl "vendor:raylib"
import config "../config"
import core "../core"
import engine "../engine"
import game "../game"
import inventory "../game/inventory"
import objects "../game/objects"
import player "../game/player"

@(private="file")
fails: int

@(private="file")
check :: proc(what: string, ok: bool) {
	if !ok { fails += 1 }
	fmt.printfln("  %s  %s", "ok  " if ok else "FAIL", what)
}

@(private="file")
bag_of :: proc(p: ^player.Player) -> inventory.Place { return {kind = .Bag, owner = p} }
@(private="file")
slot_of :: proc(p: ^player.Player, s: player.Slot) -> inventory.Place { return {kind = .Gear, owner = p, slot = s} }

gun_checks :: proc(w: ^World) -> int {
	cw := core.World{reg = &w.reg, lib = &w.lib, ents = &w.ents, terrain = w.terrain}
	inventory.world = &cw
	game.catalog_load()
	p := new(player.Player)
	if !player.player_load(p) { return 2 }
	p.is_local = true
	make_item :: proc(cw: ^core.World, name: string) -> ^core.Object {
		o := core.world_spawn(cw, name, core.transform_identity())
		if o == nil { fmt.println("  missing prefab", name); fails += 1 }
		return o
	}
	frame :: proc(w: ^World, p: ^player.Player, cam: ^engine.ThirdPersonCamera, inp: engine.Input, dt: f32) {
		game.controls_fit(p)
		game.controls_update(&controls, p, cam, inp, dt)
		player.player_update(p, cam, w.terrain, nil, inp, dt)
		player.player_interpolate(p, 1)
		player.player_evaluate_pose(p, dt)
		game.controls_camera(&controls, p, cam, dt)
		free_all(context.temp_allocator)
	}

	fmt.printfln("%-26s %5s %6s %6s %7s %7s %7s %7s", "gun (sights, mouse still)", "shots", "secs", "rpm", "want", "climb", "per", "side")
	for e in game.catalog_entries() {
		o := core.world_spawn(&cw, e.prefab, core.transform_identity())
		if o == nil { continue }
		if !objects.pickup_is_firearm(o) { o.dead = true; continue }
		player.player_spawn(p, w.terrain, -40, -40, 0)
		inventory.move(o, slot_of(p, .Primary1))
		player.player_select(p, .Primary1)
		game.controls_init(&controls)
		controls.want_sights = true
		cam: engine.ThirdPersonCamera
		engine.camera_init(&cam, p.position, engine.PI)
		for _ in 0 ..< 90 { frame(w, p, &cam, {}, DT); controls.want_sights = true }
		g := objects.item_of(o)
		objects.pickup_reload(o)
		pitch0, yaw0 := cam.pitch, cam.yaw
		start := int(g.ammo)
		want := g.stats.rpm
		auto := core.object_param(o, "fire_mode", "semi") == "auto"
		t, last, side, peak: f32
		for f in 0 ..< 60 * 40 {
			had := g.ammo
			inp := engine.Input{primary_down = true, primary_pressed = f == 0 || (!auto && f % 2 == 0)}
			if g.ammo < 1 { break }
			frame(w, p, &cam, inp, DT)
			if g.ammo < had { last = t }
			side = max(side, abs(cam.yaw - yaw0))
			peak = max(peak, pitch0 - cam.pitch)
			t += DT
		}
		shots := start - int(g.ammo)
		rpm := f32(shots - 1) / max(last, 0.001) * 60 if shots > 1 else want
		climb := peak * engine.RAD2DEG
		bad := auto && abs(rpm / want - 1) > 0.03 || climb < 0.5 || shots != start
		if bad { fails += 1 }
		fmt.printfln("%-26s %5d %6.2f %6.0f %7.0f %7.1f %7.2f %7.2f  %s", e.name, shots, last, rpm, want, climb, climb / f32(max(1, shots)), side * engine.RAD2DEG, "PROBLEM" if bad else "ok")
		inventory.force(o, {kind = .World})
		o.dead = true
		core.entities_sweep(&w.ents)
	}

	// ---- rules ----
	fmt.println("\ninventory rules")
	player.player_spawn(p, w.terrain, -40, -40, 0)
	inventory.rules.infinite_ammo = false
	ak, hk := make_item(&cw, "item.ak47"), make_item(&cw, "item.hk416")
	flag := make_item(&cw, "item.flag")
	check("a rifle fits slot 1", inventory.move(ak, slot_of(p, .Primary1)))
	check("a rifle does not fit the sidearm slot", !inventory.move(hk, slot_of(p, .Sidearm)))
	check("a rifle does not go in the bag", !inventory.move(hk, bag_of(p)))
	check("the flag takes a whole primary slot", inventory.move(flag, slot_of(p, .Primary2)) && p.gear[.Primary2] == flag)
	check("dropping a gun on a full slot swaps them", inventory.move(hk, slot_of(p, .Primary2)) && p.gear[.Primary2] == hk && inventory.current_place(flag).kind == .World)
	check("slots 1 and 2 trade places", inventory.move(ak, slot_of(p, .Primary2)) && p.gear[.Primary2] == ak && p.gear[.Primary1] == hk)
	grip, stock := make_item(&cw, "item.grip_vertical"), make_item(&cw, "item.stock_tactical")
	fit :: proc(gun: ^core.Object, a: objects.Attach_Slot) -> inventory.Place { return {kind = .Fitted, gun = gun, attach = a} }
	check("the AK takes no grip", !inventory.move(grip, fit(ak, .Grip)))
	check("the AK takes no stock", !inventory.move(stock, fit(ak, .Stock)))
	h := objects.item_of(hk)
	before := h.stats.up
	check("the HK416 takes a grip", inventory.move(grip, fit(hk, .Grip)))
	check("...and kicks less for it", h.stats.up < before)
	check("taking it off restores the gun", inventory.move(grip, bag_of(p)) && h.stats.up == before)
	check("a grip does not go in the sight slot", !inventory.move(grip, fit(hk, .Sight)))
	dot, x4 := make_item(&cw, "item.sight_dot"), make_item(&cw, "item.sight_4x")
	check("sights swap from the bag", inventory.move(dot, bag_of(p)) && inventory.move(x4, fit(hk, .Sight)) && inventory.move(dot, fit(hk, .Sight)) && inventory.current_place(x4).kind == .Bag)
	check("attachments move between guns directly", inventory.move(dot, fit(ak, .Sight)) && h.fitted[.Sight] == nil)
	check("a dropped gun keeps its attachments", inventory.drop(p, ak) && objects.item_of(ak).fitted[.Sight] == dot)
	// ammunition
	am := make_item(&cw, "item.ammo_556")
	n := objects.item_of(am).count
	check("ammo goes in the bag", inventory.move(am, bag_of(p)) && inventory.reserve_ammo(p, h.caliber) == n)
	h.ammo = 0
	got := objects.pickup_reload(hk, inventory.reserve_ammo(p, h.caliber))
	inventory.use_ammo(p, h.caliber, got)
	check("reloading takes exactly those rounds", got == h.stats.mag && inventory.reserve_ammo(p, h.caliber) == n - got)
	mag := make_item(&cw, "item.mag_ext_ar")
	inventory.move(mag, fit(hk, .Mag))
	rest := inventory.reserve_ammo(p, h.caliber)
	h.ammo = f32(h.stats.mag)
	extra := h.stats.mag
	check("an extended magazine holds more", extra > got)
	inventory.move(mag, bag_of(p))
	check("removing it hands the extra rounds back", int(h.ammo) == h.stats.mag && inventory.reserve_ammo(p, h.caliber) == rest + extra - h.stats.mag)
	// space
	pack := make_item(&cw, "item.backpack_3")
	room := inventory.capacity(p)
	check("a backpack adds space", inventory.move(pack, slot_of(p, .Backpack)) && inventory.capacity(p) > room)
	filled := 0
	for _ in 0 ..< 200 {
		a := make_item(&cw, "item.ammo_762")
		if !inventory.move(a, bag_of(p)) { a.dead = true; break }
		filled += 1
	}
	check("the bag fills up and never overflows", filled < 200 && inventory.used(p) <= inventory.capacity(p) + 0.01)
	check("a full backpack cannot be taken off", !inventory.drop(p, pack) && p.gear[.Backpack] == pack)
	small := make_item(&cw, "item.backpack_1")
	check("nor swapped for one too small", !inventory.move(small, slot_of(p, .Backpack)))
	_ = config.BREATH_TIME
	_ = rl.PI
	fmt.printfln("\n%d problem(s)", fails)
	return 1 if fails > 0 else 0
}
