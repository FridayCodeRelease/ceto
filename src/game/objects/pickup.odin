// game/objects/pickup — everything a player can carry (classname "item.pickup").
//
// One class for guns, attachments, ammo, armour and the flag; the prefab's params say which:
//   kind            weapon | attachment | ammo | helmet | vest | backpack | part
//   item_name, size (backpack space each), count / max_stack (ammo)
//   weapon          weapon_class, attach (slots it has), caliber + the balance numbers
//   attachment      attach (slot it goes in), fits (weapon classes), mul_* (what it changes),
//                   tag (state it gives the gun, e.g. suppressed), zoom/reticle/lens (sights)
//   part            a piece of another prefab: shown or hidden with that gun's attachments
// The numbers are written by tools/build_items.py. Rules about who may carry what, and
// moving things around, live in game/inventory; this file is only the item itself.
package objects

import rl "vendor:raylib"
import "core:strings"
import core "../../core"
import engine "../../engine"
import player "../player"
import sim "../../sim"

PICKUP :: "item.pickup"

Kind :: enum { Other, Weapon, Attachment, Ammo, Helmet, Vest, Backpack, Part }

Attach_Slot :: enum u8 { Muzzle, Grip, Mag, Stock, Sight }

ATTACH_NAME := [Attach_Slot]string{.Muzzle = "muzzle", .Grip = "grip", .Mag = "mag", .Stock = "stock", .Sight = "sight"}

// A gun's numbers with its attachments applied. Recomputed only when those change.
Weapon_Stats :: struct {
	damage, velocity, rpm, reload_time: f32,
	mag:          int,
	pellets:      int,
	up, side:     f32, // degrees of view kick per shot
	first:        f32, // multiplier on the first shot
	grow:         f32, // shots until the kick reaches full strength
	settle:       f32, // share of a kick that springs back
	hip, aim:     f32, // spread, degrees
	pellet:       f32, // pellet pattern, degrees
	sway:         f32, // degrees
	ads_rate:     f32,
	zoom:         f32,
}

Pickup :: struct {
	obj:         core.Object,
	prefab:      ^core.Prefab,
	kind:        Kind,
	verb:        string,
	item_name:   string,
	range:       f32,
	hand:        player.Hand,
	hold:        core.Transform,
	prompt_h:    f32,
	highlighted: bool,
	size:        f32,
	spot:        rl.Vector3, // where it was put down; the model is lifted off this to rest on the ground
	yaw:         f32, // facing while lying in the world
	caliber:     string,
	// stacks
	count:       int,
	max_stack:   int,
	// attachments
	attach:      Attach_Slot,
	tag:         string,
	// weapons
	slots:       bit_set[Attach_Slot],
	fitted:      [Attach_Slot]^core.Object,
	stats:       Weapon_Stats,
	ammo:        f32,
	semi:        bool, // an automatic switched to single shots
	zero:        f32,  // metres
}

@(private)
pickup_vtable := core.Object_VTable{
	draw      = pickup_draw,
	destroy   = pickup_destroy,
	prompt    = pickup_prompt,
	highlight = pickup_highlight,
	display_name = pickup_display_name,
	net_hold  = pickup_net_hold,
	net_capture = pickup_net_capture,
	net_apply   = pickup_net_apply,
}

pickup_register :: proc(reg: ^core.Registry) {
	core.registry_register(reg, PICKUP, pickup_spawn)
}

// item_of returns the item payload, or nil if the object is not an item.
item_of :: proc(o: ^core.Object) -> ^Pickup {
	if o == nil || o.classname != PICKUP { return nil }
	return (^Pickup)(o.payload)
}

@(private)
list_has :: proc(csv, want: string) -> bool {
	rest := csv
	for part in strings.split_iterator(&rest, ",") {
		if strings.trim_space(part) == want { return true }
	}
	return false
}

pickup_spawn :: proc(prefab: ^core.Prefab, local: core.Transform) -> ^core.Object {
	p := new(Pickup)
	p.prefab = prefab
	switch core.prefab_param(prefab, "kind", "") {
	case "weapon":     p.kind = .Weapon
	case "attachment": p.kind = .Attachment
	case "ammo":       p.kind = .Ammo
	case "helmet":     p.kind = .Helmet
	case "vest":       p.kind = .Vest
	case "backpack":   p.kind = .Backpack
	case "part":       p.kind = .Part
	}
	p.verb = core.prefab_param(prefab, "interact_verb", "PICK UP")
	p.item_name = core.prefab_param(prefab, "item_name", prefab.name)
	p.range = core.prefab_param_f32(prefab, "interact_range", 3.0)
	p.hand = .Right if core.prefab_param(prefab, "hand", "right") != "left" else .Left
	p.prompt_h = core.prefab_param_f32(prefab, "prompt_height", 1.5)
	p.size = core.prefab_param_f32(prefab, "size", 10)
	p.caliber = core.prefab_param(prefab, "caliber", "")
	p.count = int(core.prefab_param_f32(prefab, "count", 1))
	p.max_stack = int(core.prefab_param_f32(prefab, "max_stack", 1))
	p.tag = core.prefab_param(prefab, "tag", "")
	p.zero = 100
	p.yaw = core.quat_yaw(local.rotation)
	slots := core.prefab_param(prefab, "attach", "")
	for name, slot in ATTACH_NAME {
		if !list_has(slots, name) { continue }
		if p.kind == .Weapon { p.slots += {slot} } else { p.attach = slot }
	}

	// The grip marker is a wrist frame in item space. Align it to the
	// animated wrist by applying inverse(marker) as the item's local transform.
	p.hold = core.Transform{position = {0.32, 1.0, 0.20}, rotation = engine.Quat(1), scale = 1}
	if socket := core.prefab_grip_socket(prefab, p.hand == .Left); socket != nil {
		p.hold = core.transform_inverse(socket.transform)
	}

	p.obj = core.Object{
		classname = PICKUP,
		prefab    = prefab,
		vtable    = &pickup_vtable,
		payload   = p,
		transform = local,
	}
	if p.kind == .Weapon {
		weapon_refresh(&p.obj)
		p.ammo = core.prefab_param_f32(prefab, "ammo", 0)
	}
	return &p.obj
}

// A `part` shows only in the state of the gun it belongs to.
@(private)
part_shown :: proc(o: ^core.Object) -> bool {
	gun := item_of(o.parent)
	if gun == nil { return true }
	switch core.object_param(o, "part", "") {
	case "iron":    return gun.fitted[.Sight] == nil
	case "mag":     return !core.object_tag(o.parent, "bigmag") && !core.object_tag(o.parent, "magout")
	case "mag_big": return core.object_tag(o.parent, "bigmag") && !core.object_tag(o.parent, "magout")
	}
	return true
}

@(private)
pickup_draw :: proc(o: ^core.Object) {
	p := (^Pickup)(o.payload)
	if p.prefab == nil || !p.prefab.loaded || !core.object_visible(o) { return }
	if p.kind == .Part && !part_shown(o) { return }
	// a fitted magazine is drawn as the gun's own (correct calibre) big/standard part
	if p.kind == .Attachment && p.attach == .Mag && o.parent != nil { return }
	// interaction highlight: additive glow (only while lying in the world)
	glow := p.highlighted && o.parent == nil
	if glow { engine.lighting_set_emissive(0.9) }
	core.draw_model(p.prefab.model, core.object_world_transform(o), rl.WHITE)
	if glow { engine.lighting_set_emissive(0.0) }
}

@(private)
pickup_prompt :: proc(o: ^core.Object, actor: ^core.Object) -> core.Interact_Prompt {
	p := (^Pickup)(o.payload)
	if o.parent != nil || o.hidden || p.kind == .Part { return {} } // carried, fitted, or a piece of something
	return core.Interact_Prompt{verb = p.verb, range = p.range, offset = p.prompt_h, ok = true}
}

@(private)
pickup_highlight :: proc(o: ^core.Object, on: bool) { (^Pickup)(o.payload).highlighted = on }

@(private)
pickup_display_name :: proc(o: ^core.Object) -> string { return (^Pickup)(o.payload).item_name }

// Guns lie on their side; everything else stands.
item_world_transform :: proc(o: ^core.Object, pos: rl.Vector3, yaw: f32) -> core.Transform {
	it := item_of(o)
	t := core.transform_from_yaw(pos, yaw)
	if it == nil { return t }
	it.yaw, it.spot = yaw, pos
	if it.kind == .Weapon && core.prefab_two_handed(it.prefab) {
		t.rotation = engine.quat_unit(t.rotation * engine.quat_axis({0, 0, 1}, engine.PI / 2))
		t.position.y += 0.045
	} else if it.prefab.loaded && it.kind != .Weapon {
		t.position.y -= it.prefab.bounds.min.y // rest on the ground whatever the model's origin
	}
	return t
}

// ---- attachments -----------------------------------------------------------------------

// Can this attachment go on this gun?
attachment_fits :: proc(att, gun: ^core.Object) -> bool {
	a, g := item_of(att), item_of(gun)
	if a == nil || g == nil || a.kind != .Attachment || g.kind != .Weapon { return false }
	if a.attach not_in g.slots { return false }
	return list_has(core.prefab_param(a.prefab, "fits", ""), core.prefab_param(g.prefab, "weapon_class", ""))
}

// Low-level: put it on / take it off. Use inventory.move, which keeps track of ownership.
attachment_set :: proc(gun: ^core.Object, slot: Attach_Slot, att: ^core.Object) {
	g := item_of(gun)
	if g == nil { return }
	if old := item_of(g.fitted[slot]); old != nil {
		if len(old.tag) > 0 { core.object_tag_set(gun, old.tag, false) }
		old.obj.parent = nil
	}
	g.fitted[slot] = att
	if a := item_of(att); a != nil {
		att.parent = gun
		att.hidden = false
		att.transform = core.transform_identity()
		name := [Attach_Slot]string{.Muzzle = "socket.attach.muzzle", .Grip = "socket.attach.grip", .Mag = "socket.attach.mag", .Stock = "socket.attach.stock", .Sight = "socket.attach.sight"}
		if s := core.prefab_socket(gun.prefab, name[slot]); s != nil { att.transform = s.transform }
		if len(a.tag) > 0 { core.object_tag_set(gun, a.tag, true) }
	}
	weapon_refresh(gun)
}

weapon_refresh :: proc(gun: ^core.Object) {
	g := item_of(gun)
	if g == nil || g.kind != .Weapon { return }
	f :: proc(g: ^Pickup, key: string, def: f32) -> f32 { return core.prefab_param_f32(g.prefab, key, def) }
	s := Weapon_Stats{
		damage = f(g, "damage", 40), velocity = f(g, "velocity", 800), rpm = f(g, "fire_rate", 600),
		reload_time = f(g, "reload_time", 2), mag = int(f(g, "ammo_max", 30)), pellets = int(f(g, "pellets", 1)),
		up = f(g, "recoil_up", 1.2), side = f(g, "recoil_side", 0.3), first = 1, grow = f(g, "recoil_grow", 5),
		settle = f(g, "recoil_settle", 0.2), hip = f(g, "spread_hip", 3), aim = f(g, "spread_aim", 1.5), pellet = 1.6,
		sway = f(g, "sway", 0.3), ads_rate = f(g, "ads_rate", 20), zoom = 1,
	}
	big := false
	for att in g.fitted {
		a := item_of(att)
		if a == nil { continue }
		m :: proc(a: ^Pickup, key: string) -> f32 { return core.prefab_param_f32(a.prefab, key, 1) }
		s.up *= m(a, "mul_up")
		s.side *= m(a, "mul_side")
		s.first *= m(a, "mul_first")
		s.hip *= m(a, "mul_hip")
		s.pellet *= m(a, "mul_pellet")
		s.sway *= m(a, "mul_sway")
		s.ads_rate *= m(a, "mul_ads")
		s.reload_time *= m(a, "mul_reload")
		if a.attach == .Sight { s.zoom = core.prefab_param_f32(a.prefab, "zoom", 1) }
		if core.prefab_param_f32(a.prefab, "big", 0) > 0 { big = true }
	}
	if big { s.mag = int(f(g, "ammo_big", f32(s.mag))) }
	core.object_tag_set(gun, "bigmag", big)
	g.stats = s
}

// ---- firearms --------------------------------------------------------------------------
pickup_is_firearm :: proc(o: ^core.Object) -> bool {
	it := item_of(o)
	return it != nil && it.kind == .Weapon && len(it.caliber) > 0
}

// pickup_try_fire consumes a round and fires the weapon's fx tree: one call walks every
// child (sounds gated on weapon state, muzzle flash, tracer, casing).
pickup_try_fire :: proc(o: ^core.Object, actor: ^core.Object = nil) -> bool {
	it := item_of(o)
	if !pickup_is_firearm(o) || it.ammo < 1 { return false }
	it.ammo -= 1
	core.object_fire_tree(o, actor)
	return true
}

pickup_ammo :: proc(o: ^core.Object) -> (ammo: f32, ok: bool) {
	if !pickup_is_firearm(o) { return 0, false }
	return item_of(o).ammo, true
}

pickup_can_reload :: proc(o: ^core.Object) -> bool {
	return pickup_is_firearm(o) && int(item_of(o).ammo) < item_of(o).stats.mag
}

// Top up the magazine with at most `available` rounds; returns how many went in.
pickup_reload :: proc(o: ^core.Object, available: int = max(int)) -> int {
	if !pickup_is_firearm(o) { return 0 }
	it := item_of(o)
	n := min(it.stats.mag - int(it.ammo), available)
	if n <= 0 { return 0 }
	it.ammo += f32(n)
	return n
}

// ---- replication: only what is specific to the item. Where it is, is generic. -----------
@(private)
pickup_net_capture :: proc(o: ^core.Object, st: ^sim.Entity_Net) {
	p := (^Pickup)(o.payload)
	if p.kind == .Weapon && len(p.caliber) > 0 { sim.entity_set_prop(st, sim.prop_key("ammo"), p.ammo) }
	if p.kind == .Ammo { sim.entity_set_prop(st, sim.prop_key("count"), f32(p.count)) }
}

@(private)
pickup_net_apply :: proc(o: ^core.Object, st: ^sim.Entity_Net) {
	p := (^Pickup)(o.payload)
	if v, ok := sim.entity_get_prop(st, sim.prop_key("ammo")); ok { p.ammo = v }
	if v, ok := sim.entity_get_prop(st, sim.prop_key("count")); ok { p.count = int(v) }
}

@(private)
pickup_net_hold :: proc(o: ^core.Object) -> core.Transform { return (^Pickup)(o.payload).hold }

@(private)
pickup_destroy :: proc(o: ^core.Object) { free((^Pickup)(o.payload)) }
