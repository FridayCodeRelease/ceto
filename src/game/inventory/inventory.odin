// game/inventory — who carries what, and every way it can change.
//
// An item is always in exactly one Place. `move` is the only procedure that changes it:
// picking up, dropping, equipping, swapping, fitting an attachment and looting by drag and
// drop are all `move` with a different destination. The network layer replays the same Place
// for other players, so nothing in here (or in any item) knows about multiplayer.
//
// Slots:  1, 2 two-handed guns or the flag · 3 sidearm · 4 melee · 5 throwable
//         helmet · vest · backpack · bag (limited by size; vests and backpacks add space)
package inventory

import "core:fmt"
import rl "vendor:raylib"
import core "../../core"
import engine "../../engine"
import player "../player"
import objects "../objects"

Slot :: player.Slot
Attach_Slot :: objects.Attach_Slot

Place_Kind :: enum u8 { World, Gear, Bag, Fitted }

Place :: struct {
	kind:   Place_Kind,
	owner:  ^player.Player, // Gear, Bag
	slot:   Slot,           // Gear
	gun:    ^core.Object,   // Fitted
	attach: Attach_Slot,    // Fitted
	pos:    rl.Vector3,     // World
	yaw:    f32,
}

Rules :: struct {
	infinite_ammo: bool, // reloading does not use up rounds (training)
}

rules := Rules{infinite_ammo = true}

// Set once at startup; only needed to make a new stack of rounds.
world: ^core.World

BASE_CAPACITY :: f32(70)
REACH         :: f32(2.6) // vicinity radius

// ---- questions -----------------------------------------------------------------------
carried_place :: proc(p: ^player.Player, o: ^core.Object) -> (Place, bool) {
	if o == nil { return {}, false }
	for g, s in p.gear { if g == o { return {kind = .Gear, owner = p, slot = s}, true } }
	for b in p.bag { if b == o { return {kind = .Bag, owner = p}, true } }
	return {}, false
}

capacity :: proc(p: ^player.Player) -> f32 {
	c := BASE_CAPACITY
	for s in ([2]Slot{.Vest, .Backpack}) {
		if g := p.gear[s]; g != nil { c += core.prefab_param_f32(g.prefab, "capacity", 0) }
	}
	return c
}

item_size :: proc(o: ^core.Object) -> f32 {
	it := objects.item_of(o)
	return it.size * f32(it.count) if it != nil else 0
}

used :: proc(p: ^player.Player) -> (u: f32) {
	for b in p.bag { u += item_size(b) }
	return
}

// Which gear slot an item belongs in. Weapons can use either primary slot.
gear_ok :: proc(o: ^core.Object, slot: Slot) -> bool {
	it := objects.item_of(o)
	if it == nil { return false }
	#partial switch it.kind {
	case .Helmet:   return slot == .Helmet
	case .Vest:     return slot == .Vest
	case .Backpack: return slot == .Backpack
	case .Weapon:
		switch core.prefab_param(it.prefab, "weapon_class", "") {
		case "pistol":    return slot == .Sidearm
		case "melee":     return slot == .Melee
		case "throwable": return slot == .Throwable
		}
		return slot == .Primary1 || slot == .Primary2
	}
	return false
}

// Everything within reach on the ground, nearest first.
vicinity :: proc(p: ^player.Player, ents: ^core.Entities, allocator := context.temp_allocator) -> []^core.Object {
	out := make([dynamic]^core.Object, allocator)
	d2 :: proc(p: ^player.Player, o: ^core.Object) -> f32 { return rl.Vector3LengthSqr(o.transform.position - p.position) }
	for o in ents.items {
		it := objects.item_of(o)
		if it == nil || o.parent != nil || o.hidden || o.dead || it.kind == .Part { continue }
		if d2(p, o) > REACH * REACH { continue }
		at := len(out)
		for q, i in out { if d2(p, o) < d2(p, q) { at = i; break } }
		inject_at(&out, at, o)
	}
	return out[:]
}

reserve_ammo :: proc(p: ^player.Player, caliber: string) -> (n: int) {
	for b in p.bag {
		if it := objects.item_of(b); it.kind == .Ammo && it.caliber == caliber { n += it.count }
	}
	return
}

// ---- the one mutation ------------------------------------------------------------------
// Returns false, with nothing changed, if the destination will not take it. Whatever was in
// the way goes back where the newcomer came from, or to the ground if it cannot.
move :: proc(o: ^core.Object, to: Place) -> bool {
	it := objects.item_of(o)
	if it == nil || it.kind == .Part || o.dead { return false }
	from := current_place(o)
	switch to.kind {
	case .World:
		if from.owner != nil && !can_lose(from.owner, o) { return false }
		detach(o)
		o.transform = objects.item_world_transform(o, to.pos, to.yaw)
		return true

	case .Bag:
		if from.kind == .Bag && from.owner == to.owner { return true }
		if it.kind == .Weapon || it.kind == .Backpack { return false } // guns live in slots
		if it.kind == .Vest && from.kind == .Gear && from.owner == to.owner { return false } // it IS the space
		room := capacity(to.owner) - used(to.owner)
		if it.kind == .Ammo { return bag_ammo(o, to.owner, room) }
		if item_size(o) > room + 0.001 { return false }
		detach(o)
		o.hidden = true
		append(&to.owner.bag, o)
		return true

	case .Gear:
		if !gear_ok(o, to.slot) { return false }
		p := to.owner
		old := p.gear[to.slot]
		if old == o { return true }
		if old != nil {
			// a smaller backpack must still hold what is in the bag
			delta := core.prefab_param_f32(o.prefab, "capacity", 0) - core.prefab_param_f32(old.prefab, "capacity", 0)
			if delta < 0 && used(p) > capacity(p) + delta { return false }
			detach(old)
		}
		detach(o)
		place_gear(p, to.slot, o)
		if old != nil { put_back(old, from, p) }
		return true

	case .Fitted:
		if !objects.attachment_fits(o, to.gun) { return false }
		if it.attach != to.attach { return false }
		g := objects.item_of(to.gun)
		old := g.fitted[to.attach]
		if old == o { return true }
		holder := from.owner
		if h := current_place(to.gun).owner; holder == nil { holder = h }
		detach(o)
		if old != nil { detach(old) }
		objects.attachment_set(to.gun, to.attach, o)
		trim_magazine(to.gun, holder)
		if old != nil { put_back(old, from, holder) }
		return true
	}
	return false
}

current_place :: proc(o: ^core.Object) -> Place {
	if g := objects.item_of(o.parent); g != nil {
		for att, s in g.fitted {
			if att == o {
				pl := current_place(o.parent)
				return {kind = .Fitted, gun = o.parent, attach = s, owner = pl.owner}
			}
		}
	}
	if p := player.player_carrying(o); p != nil {
		pl, _ := carried_place(p, o)
		return pl
	}
	it := objects.item_of(o)
	if it == nil { return {kind = .World, pos = o.transform.position} }
	return {kind = .World, pos = it.spot, yaw = it.yaw}
}

// Taking off a vest or backpack needs the bag to fit without it.
@(private)
can_lose :: proc(p: ^player.Player, o: ^core.Object) -> bool {
	pl, ok := carried_place(p, o)
	if !ok || pl.kind != .Gear { return true }
	return used(p) <= capacity(p) - core.prefab_param_f32(o.prefab, "capacity", 0) + 0.001
}

@(private)
detach :: proc(o: ^core.Object) {
	pl := current_place(o)
	switch pl.kind {
	case .World:
	case .Fitted:
		objects.attachment_set(pl.gun, pl.attach, nil)
		trim_magazine(pl.gun, pl.owner)
	case .Gear:
		player.player_gear_set(pl.owner, pl.slot, nil)
	case .Bag:
		for b, i in pl.owner.bag { if b == o { ordered_remove(&pl.owner.bag, i); break } }
	}
	o.parent = nil
	o.hidden = false
	core.object_highlight(o, false)
}

@(private)
place_gear :: proc(p: ^player.Player, slot: Slot, o: ^core.Object) {
	o.hidden = slot == .Helmet || slot == .Vest // the knight is already wearing his
	player.player_gear_set(p, slot, o)
}

@(private)
put_back :: proc(o: ^core.Object, from: Place, p: ^player.Player) {
	#partial switch from.kind {
	case .Gear:
		if gear_ok(o, from.slot) && from.owner.gear[from.slot] == nil { place_gear(from.owner, from.slot, o); return }
	case .Fitted:
		if objects.item_of(from.gun).fitted[from.attach] == nil && objects.attachment_fits(o, from.gun) {
			objects.attachment_set(from.gun, from.attach, o)
			return
		}
	case .World:
		o.transform = objects.item_world_transform(o, from.pos, from.yaw)
		return
	}
	if p != nil {
		if move(o, {kind = .Bag, owner = p}) { return }
		pos, yaw := drop_spot(p)
		o.transform = objects.item_world_transform(o, pos, yaw)
	}
}

// Removing an extended magazine hands the extra rounds back.
@(private)
trim_magazine :: proc(gun: ^core.Object, p: ^player.Player) {
	g := objects.item_of(gun)
	extra := int(g.ammo) - g.stats.mag
	if extra <= 0 { return }
	g.ammo = f32(g.stats.mag)
	if p == nil { return }
	for b in p.bag {
		if it := objects.item_of(b); it.kind == .Ammo && it.caliber == g.caliber { it.count += extra; return }
	}
	if world == nil { return }
	stack := core.world_spawn(world, fmt.tprintf("item.ammo_%s", g.caliber), core.transform_identity())
	if stack == nil { return }
	objects.item_of(stack).count = extra
	if !move(stack, {kind = .Bag, owner = p}) { drop(p, stack) }
}

// Ammo merges into the stack already carried and splits when there is not room for all.
@(private)
bag_ammo :: proc(o: ^core.Object, p: ^player.Player, room: f32) -> bool {
	it := objects.item_of(o)
	n := min(it.count, int(room / max(it.size, 0.001) + 0.001))
	if n <= 0 { return false }
	for b in p.bag {
		s := objects.item_of(b)
		if s.kind == .Ammo && s.caliber == it.caliber {
			s.count += n
			it.count -= n
			if it.count <= 0 { detach(o); o.hidden = true; o.dead = true }
			return true
		}
	}
	if n < it.count { return false } // first stack of this calibre has to fit whole
	detach(o)
	o.hidden = true
	append(&p.bag, o)
	return true
}

use_ammo :: proc(p: ^player.Player, caliber: string, want: int) -> (got: int) {
	for b in p.bag {
		it := objects.item_of(b)
		if it.kind != .Ammo || it.caliber != caliber { continue }
		n := min(it.count, want - got)
		it.count -= n
		got += n
		if it.count <= 0 { b.dead = true }
	}
	for i := len(p.bag) - 1; i >= 0; i -= 1 { if p.bag[i].dead { ordered_remove(&p.bag, i) } }
	return
}

// force puts an item where the server says it is, rules or not.
force :: proc(o: ^core.Object, to: Place) {
	detach(o)
	switch to.kind {
	case .World: o.transform = objects.item_world_transform(o, to.pos, to.yaw)
	case .Bag:
		o.hidden = true
		append(&to.owner.bag, o)
	case .Gear:
		if old := to.owner.gear[to.slot]; old != nil { detach(old); old.hidden = true } // its own update follows
		place_gear(to.owner, to.slot, o)
	case .Fitted:
		if old := objects.item_of(to.gun).fitted[to.attach]; old != nil { detach(old); old.hidden = true }
		objects.attachment_set(to.gun, to.attach, o)
	}
}

// ---- intentions (what a key press or a double click means) --------------------------------
drop_spot :: proc(p: ^player.Player) -> (pos: rl.Vector3, yaw: f32) {
	p.drop_turn += 2.4 // golden angle: a pile spreads out instead of stacking
	a := p.yaw + 0.9 * engine.sin_f(p.drop_turn)
	r := 0.75 + 0.3 * engine.cos_f(p.drop_turn * 1.7)
	pos = p.position + {engine.sin_f(a) * r, 0, engine.cos_f(a) * r}
	pos.y = core.terrain_height_at(p.terrain, pos.x, pos.z)
	return pos, p.yaw + p.drop_turn
}

drop :: proc(p: ^player.Player, o: ^core.Object) -> bool {
	if o == nil || p == nil { return false }
	pos, yaw := drop_spot(p)
	return move(o, {kind = .World, pos = pos, yaw = yaw})
}

// take puts an item wherever it is most useful: F on the ground item, or a right click.
take :: proc(p: ^player.Player, o: ^core.Object) -> bool {
	it := objects.item_of(o)
	if it == nil { return false }
	#partial switch it.kind {
	case .Weapon:
		for s in Slot { if gear_ok(o, s) && p.gear[s] == nil { return equip(p, o, s) } }
		// both full: swap with the one in hand
		s := p.active if gear_ok(o, p.active) else Slot.None
		if s == .None { for q in Slot { if gear_ok(o, q) { s = q; break } } }
		return equip(p, o, s)
	case .Helmet, .Vest, .Backpack:
		for s in Slot { if gear_ok(o, s) { return move(o, {kind = .Gear, owner = p, slot = s}) } }
	case .Attachment:
		// the gun in hand first, then the others, but only into an empty slot
		if fit_somewhere(p, o, p.gear[p.active]) { return true }
		for s in ([3]Slot{.Primary1, .Primary2, .Sidearm}) { if fit_somewhere(p, o, p.gear[s]) { return true } }
	}
	return move(o, {kind = .Bag, owner = p})
}

@(private)
fit_somewhere :: proc(p: ^player.Player, att, gun: ^core.Object) -> bool {
	g := objects.item_of(gun)
	a := objects.item_of(att)
	if g == nil || !objects.attachment_fits(att, gun) || g.fitted[a.attach] != nil { return false }
	return move(att, {kind = .Fitted, gun = gun, attach = a.attach})
}

@(private)
equip :: proc(p: ^player.Player, o: ^core.Object, slot: Slot) -> bool {
	had := p.active
	if !move(o, {kind = .Gear, owner = p, slot = slot}) { return false }
	if had == .None || had == slot { player.player_select(p, slot) }
	return true
}

// Put on/take off, fit/remove, or drop, depending on where it is (right click in the UI).
quick_use :: proc(p: ^player.Player, o: ^core.Object) -> bool {
	pl := current_place(o)
	#partial switch pl.kind {
	case .World:  return take(p, o)
	case .Fitted: return move(o, {kind = .Bag, owner = p}) || drop(p, o)
	case .Gear:   return drop(p, o)
	case .Bag:
		it := objects.item_of(o)
		if it.kind == .Attachment {
			if fit_somewhere(p, o, p.gear[p.active]) { return true }
			for s in ([3]Slot{.Primary1, .Primary2, .Sidearm}) { if fit_somewhere(p, o, p.gear[s]) { return true } }
			// nothing empty: swap on the gun in hand
			if g := p.gear[p.active]; g != nil { return move(o, {kind = .Fitted, gun = g, attach = it.attach}) }
			return false
		}
		if it.kind == .Helmet || it.kind == .Vest { return take(p, o) }
	}
	return false
}

// Level-placed items rest properly on the ground from the start.
settle_world :: proc(ents: ^core.Entities) {
	for o in ents.items {
		it := objects.item_of(o)
		if it == nil || o.parent != nil || it.kind == .Part { continue }
		o.transform = objects.item_world_transform(o, o.transform.position, it.yaw)
	}
}
