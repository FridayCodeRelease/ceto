// game/ui_inventory — the inventory screen (Tab).
//
// Left to right: what is on the ground near you, what is in your bag, what you wear, you, and
// your weapons with their attachments. Everything is moved by dragging it where you want it;
// right click does the obvious thing. The screen only ever calls inventory.move / quick_use,
// so it cannot do anything the rules do not allow.
package game

import rl "vendor:raylib"
import "core:c"
import "core:fmt"
import engine "../engine"
import core "../core"
import player "player"
import objects "objects"
import inventory "inventory"

Inventory_Panel :: struct {
	panel:   engine.UI_Panel,
	player:  ^player.Player,
	world:   ^core.World,
	drag:    ^core.Object,
	grab:    rl.Vector2, // where the press started
	moving:  bool,       // the press has become a drag
	scroll:  [2]f32,     // vicinity, bag
	refused: f32,        // seconds left of the "no" flash
}

@(private)
Zone :: struct {
	r:    rl.Rectangle,
	to:   inventory.Place,
	item: ^core.Object, // what is there now, if it can be picked up from here
	ok:   bool,         // accepts drops
}

@(private)
LINE :: rl.Color{200, 204, 204, 90}

@(private)
slot_box :: proc(r: rl.Rectangle, hot, can: bool) {
	rl.DrawRectangleRec(r, {74, 80, 86, 120})
	col := LINE
	if can { col = {120, 210, 120, 220} }
	if hot { col = {240, 242, 240, 230} }
	rl.DrawRectangleLinesEx(r, 1.5 if hot || can else 1, col)
}

@(private)
inventory_draw :: proc(panel: ^engine.UI_Panel, ctx: ^engine.UI_Context) {
	inv := (^Inventory_Panel)(panel.data)
	p := inv.player
	w, h := f32(ctx.width), f32(ctx.height)
	s := h / 720
	ox := (w - 1280 * s) * 0.5
	at :: proc(ox, s, x, y, w, h: f32) -> rl.Rectangle { return {ox + x * s, y * s, w * s, h * s} }
	zones := make([dynamic]Zone, context.temp_allocator)
	inv.refused = max(0, inv.refused - ctx.dt)

	rl.DrawRectangle(0, 0, ctx.width, ctx.height, {8, 10, 12, 214})
	dragging := inv.drag if inv.moving else nil

	// ---- vicinity and bag: two scrolling lists ----
	near := inventory.vicinity(p, inv.world.ents)
	pos, yaw := p.position, p.yaw
	ground := at(ox, s, 62, 72, 166, 525)
	bag := at(ox, s, 246, 72, 172, 525)
	append(&zones, Zone{r = ground, to = {kind = .World}, ok = true}, Zone{r = bag, to = {kind = .Bag, owner = p}, ok = true})
	engine.ui_label("VICINITY", ground.x + 4 * s, 33 * s, 20 * s, INK, .Left, .Medium)
	engine.ui_label("INVENTORY", bag.x + 2 * s, 33 * s, 20 * s, INK, .Left, .Medium)
	rl.DrawLineEx({ox + 234 * s, 80 * s}, {ox + 234 * s, 594 * s}, 1, LINE)
	if dragging != nil {
		for r in ([2]rl.Rectangle{ground, bag}) { if engine.ui_hover(ctx, r) { rl.DrawRectangleRec(r, {255, 255, 255, 14}) } }
	}
	item_list(inv, ctx, &zones, near, ground, s, 0)
	item_list(inv, ctx, &zones, p.bag[:], bag, s, 1)
	// how full it is
	used, room := inventory.used(p), inventory.capacity(p)
	bar := at(ox, s, 436, 283, 5, 130)
	rl.DrawRectangleRec(bar, {255, 255, 255, 40})
	f := clamp(used / max(room, 1), 0, 1)
	rl.DrawRectangleRec({bar.x, bar.y + bar.height * (1 - f), bar.width, bar.height * f}, {236, 238, 236, 220} if f < 0.97 else {226, 92, 70, 230})
	engine.ui_label(fmt.ctprintf("%d / %d", int(used + 0.5), int(room)), bar.x + 5 * s, 416 * s, 13 * s, FAINT, .Right)

	// ---- worn ----
	for g in ([3]struct{slot: player.Slot, y: f32, name: cstring}{{.Helmet, 120, "HEAD"}, {.Backpack, 283, "PACK"}, {.Vest, 328, "VEST"}}) {
		r := at(ox, s, 447, g.y, 41, 41)
		o := p.gear[g.slot]
		can := dragging != nil && inventory.gear_ok(dragging, g.slot)
		slot_box(r, engine.ui_hover(ctx, r), can)
		if o != nil && o != dragging {
			thumb_draw(o.prefab, r)
			if d := core.prefab_param(o.prefab, "durability", ""); d != "" { engine.ui_label("100", r.x + r.width - 2 * s, r.y - 1 * s, 11 * s, INK, .Right) }
		} else if o == nil { engine.ui_label(g.name, r.x + r.width * 0.5, r.y + 14 * s, 11 * s, {255, 255, 255, 50}, .Center) }
		append(&zones, Zone{r = r, to = {kind = .Gear, owner = p, slot = g.slot}, item = o, ok = true})
	}

	character(p, at(ox, s, 480, 50, 300, 620), s)

	// ---- weapons ----
	rows := [5]struct{slot: player.Slot, r: rl.Rectangle}{
		{.Primary1, at(ox, s, 897, 52, 328, 142)}, {.Primary2, at(ox, s, 897, 200, 328, 142)},
		{.Sidearm, at(ox, s, 897, 348, 328, 136)}, {.Melee, at(ox, s, 897, 490, 158, 130)}, {.Throwable, at(ox, s, 1067, 490, 158, 130)},
	}
	for row, i in rows {
		o := p.gear[row.slot]
		r := row.r
		append(&zones, Zone{r = r, to = {kind = .Gear, owner = p, slot = row.slot}, item = o, ok = true})
		can := dragging != nil && inventory.gear_ok(dragging, row.slot)
		if can { rl.DrawRectangleRec(r, {120, 210, 120, 26}) } else if dragging == nil && o != nil && engine.ui_hover(ctx, r) { rl.DrawRectangleRec(r, {255, 255, 255, 10}) }
		rl.DrawLineEx({r.x, r.y + r.height}, {r.x + r.width, r.y + r.height}, 1, LINE)
		num := rl.Rectangle{r.x + 2 * s, r.y + 8 * s, 20 * s, 20 * s}
		rl.DrawRectangleRec(num, {0, 0, 0, 120})
		rl.DrawRectangleLinesEx(num, 1, INK if p.select == row.slot && o != nil else LINE)
		engine.ui_label(fmt.ctprintf("%d", i + 1), num.x + 10 * s, num.y + 2 * s, 14 * s, INK if o != nil else FAINT, .Center)
		if o == nil || o == dragging { continue }
		weapon_row(inv, ctx, &zones, o, r, s, i, dragging)
	}

	engine.ui_label("Drag to move    Right click: equip / fit / drop    Tab: close", ox + 1225 * s, 672 * s, 14 * s, FAINT, .Right)

	// ---- mouse: the smallest thing under it wins ----
	hot: ^Zone
	for &z in zones { if engine.ui_hover(ctx, z.r) && (hot == nil || z.r.width * z.r.height <= hot.r.width * hot.r.height) { hot = &z } }
	if inv.drag == nil {
		if hot != nil && hot.item != nil {
			if ctx.mouse_pressed { inv.drag = hot.item; inv.grab = ctx.mouse; inv.moving = false }
			if ctx.right_pressed && !inventory.quick_use(p, hot.item) { inv.refused = 0.35 }
			if !ctx.mouse_pressed { tooltip(hot.item, ctx.mouse, s, w, h) }
		}
	} else {
		if !inv.moving && rl.Vector2Distance(ctx.mouse, inv.grab) > 5 * s { inv.moving = true }
		if inv.moving {
			r := rl.Rectangle{ctx.mouse.x - 24 * s, ctx.mouse.y - 24 * s, 48 * s, 48 * s}
			rl.DrawRectangleRec(r, {20, 22, 24, 200})
			rl.DrawRectangleLinesEx(r, 1, INK)
			thumb_draw(inv.drag.prefab, r)
		}
		if ctx.mouse_released || !ctx.mouse_down {
			if inv.moving && !drop_on(inv, hot, pos, yaw) { inv.refused = 0.35 }
			inv.drag = nil
			inv.moving = false
		}
	}
	if inv.refused > 0 { engine.ui_label("Not enough space, or it does not fit there", w * 0.5, h - 40 * s, 17 * s, {240, 120, 96, u8(255 * min(1, inv.refused * 4))}, .Center) }
}

// Dropping onto a gun row fits an attachment to that gun; onto a list moves it there.
@(private)
drop_on :: proc(inv: ^Inventory_Panel, hot: ^Zone, pos: rl.Vector3, yaw: f32) -> bool {
	o := inv.drag
	if hot == nil { return true } // let go over nothing: changed your mind
	to := hot.to
	it := objects.item_of(o)
	if it.kind == .Attachment && to.kind == .Gear {
		gun := inv.player.gear[to.slot]
		if gun == nil { return false }
		return inventory.move(o, {kind = .Fitted, gun = gun, attach = it.attach})
	}
	if to.kind == .World {
		if inventory.current_place(o).kind == .World { return true }
		return inventory.drop(inv.player, o)
	}
	if to.kind == .Gear && it.kind == .Weapon && inv.player.active == .None {
		if !inventory.move(o, to) { return false }
		player.player_select(inv.player, to.slot)
		return true
	}
	return inventory.move(o, to)
}

@(private)
item_list :: proc(inv: ^Inventory_Panel, ctx: ^engine.UI_Context, zones: ^[dynamic]Zone, items: []^core.Object, area: rl.Rectangle, s: f32, which: int) {
	row := 40 * s
	full := row * f32(len(items))
	if engine.ui_hover(ctx, area) { inv.scroll[which] -= ctx.wheel * row }
	inv.scroll[which] = clamp(inv.scroll[which], 0, max(0, full - area.height))
	for o in items { thumb_of(objects.item_of(o).prefab) } // pictures cannot be made while clipping
	rl.BeginScissorMode(i32(area.x), i32(area.y), i32(area.width), i32(area.height))
	for o, i in items {
		r := rl.Rectangle{area.x, area.y + f32(i) * row - inv.scroll[which], area.width, row - 3 * s}
		if r.y + r.height < area.y || r.y > area.y + area.height { continue }
		hot := engine.ui_hover(ctx, r)
		rl.DrawRectangleRec(r, {255, 255, 255, 46 if hot else 24})
		if o == inv.drag && inv.moving { continue }
		it := objects.item_of(o)
		thumb_draw(it.prefab, {r.x + 2 * s, r.y, r.height, r.height})
		name_fit(it.item_name, r.x + r.height + 7 * s, r.y, r.width - r.height - (34 if it.count > 1 else 10) * s, r.height, s)
		if it.count > 1 { engine.ui_label(fmt.ctprintf("%d", it.count), r.x + r.width - 5 * s, r.y + 9 * s, 15 * s, INK, .Right) }
		clip := rl.GetCollisionRec(r, area)
		append(zones, Zone{r = clip, to = {kind = .Bag, owner = inv.player} if which == 1 else {kind = .World}, item = o, ok = true})
	}
	rl.EndScissorMode()
	if full > area.height {
		k := area.height / full
		rl.DrawRectangleRec({area.x + area.width + 2 * s, area.y + inv.scroll[which] * k, 2 * s, area.height * k}, FAINT)
	}
}

// One line if it fits, otherwise broken at a space onto two.
@(private)
name_fit :: proc(name: string, x, y, width, height, s: f32) {
	size := 13.5 * s
	if engine.ui_width(fmt.ctprintf("%s", name), size) <= width {
		engine.ui_label(fmt.ctprintf("%s", name), x, y + height * 0.5 - size * 0.56, size, INK)
		return
	}
	cut := len(name)
	for i := len(name) - 1; i > 0; i -= 1 {
		if name[i] == ' ' && engine.ui_width(fmt.ctprintf("%s", name[:i]), size) <= width { cut = i; break }
	}
	engine.ui_label(fmt.ctprintf("%s", name[:cut]), x, y + height * 0.5 - size * 1.08, size, INK)
	if cut < len(name) { engine.ui_label(fmt.ctprintf("%s", name[cut + 1:]), x, y + height * 0.5 - size * 0.06, size, INK) }
}

@(private)
weapon_row :: proc(inv: ^Inventory_Panel, ctx: ^engine.UI_Context, zones: ^[dynamic]Zone, o: ^core.Object, r: rl.Rectangle, s: f32, index: int, dragging: ^core.Object) {
	g := objects.item_of(o)
	engine.ui_label(fmt.ctprintf("%s", g.item_name), r.x + 30 * s, r.y + 6 * s, 18 * s, INK, .Left, .Medium)
	if objects.pickup_is_firearm(o) {
		x := r.x + r.width - 4 * s
		if inventory.rules.infinite_ammo {
			infinity({x - 7 * s, r.y + 19 * s}, 4 * s, FAINT)
			engine.ui_label(fmt.ctprintf("%d", int(g.ammo)), x - 18 * s, r.y + 6 * s, 18 * s, INK, .Right, .Medium)
		} else {
			engine.ui_label(fmt.ctprintf("%d / %d", int(g.ammo), inventory.reserve_ammo(inv.player, g.caliber)), x, r.y + 6 * s, 18 * s, INK, .Right, .Medium)
		}
		engine.ui_label(fmt.ctprintf("%s", core.prefab_param(g.prefab, "caliber_name", "")), x, r.y + 27 * s, 13 * s, FAINT, .Right)
	}
	pic := rl.Rectangle{r.x + 48 * s, r.y + 32 * s, r.width - 100 * s, r.height - 46 * s}
	if index < 2 && core.prefab_two_handed(g.prefab) { weapon_picture(index, o, pic) } else { thumb_draw(g.prefab, pic) }

	// attachment slots sit around the gun: muzzle left, grip and magazine below, stock right, sight on top
	box := 33 * s
	places := [objects.Attach_Slot]rl.Vector2{
		.Muzzle = {2 * s, r.height - box - 6 * s}, .Grip = {78 * s, r.height - box - 6 * s}, .Mag = {146 * s, r.height - box - 6 * s},
		.Stock = {r.width - box - 4 * s, r.height - box - 6 * s}, .Sight = {186 * s, 20 * s},
	}
	names := [objects.Attach_Slot]cstring{.Muzzle = "MUZZLE", .Grip = "GRIP", .Mag = "MAG", .Stock = "STOCK", .Sight = "SIGHT"}
	for slot in objects.Attach_Slot {
		if slot not_in g.slots { continue }
		q := rl.Rectangle{r.x + places[slot].x, r.y + places[slot].y, box, box}
		att := g.fitted[slot]
		can := dragging != nil && objects.attachment_fits(dragging, o) && objects.item_of(dragging).attach == slot
		slot_box(q, engine.ui_hover(ctx, q), can)
		if att != nil && att != dragging { thumb_draw(att.prefab, q) } else if att == nil { engine.ui_label(names[slot], q.x + box * 0.5, q.y + 11 * s, 10 * s, {255, 255, 255, 64}, .Center) }
		append(zones, Zone{r = q, to = {kind = .Fitted, gun = o, attach = slot}, item = att, ok = true})
	}
}

// What an attachment changes, or what a gun does, in words.
@(private)
tooltip :: proc(o: ^core.Object, m: rl.Vector2, s, w, h: f32) {
	it := objects.item_of(o)
	lines := make([dynamic]cstring, context.temp_allocator)
	#partial switch it.kind {
	case .Attachment:
		for m in ([8]struct{key: string, label: string}{{"mul_up", "Vertical recoil"}, {"mul_side", "Horizontal recoil"}, {"mul_first", "First-shot recoil"}, {"mul_hip", "Hip-fire spread"}, {"mul_pellet", "Pellet spread"}, {"mul_sway", "Weapon sway"}, {"mul_ads", "Aiming speed"}, {"mul_reload", "Reload time"}}) {
			if v := core.prefab_param_f32(it.prefab, m.key, 1); v != 1 { append(&lines, fmt.ctprintf("%s  %+d%%", m.label, int((v - 1) * 100 + (0.5 if v > 1 else -0.5)))) }
		}
		if core.prefab_param_f32(it.prefab, "big", 0) > 0 { append(&lines, "More rounds") }
		if it.tag == "suppressed" { append(&lines, "Quieter, no muzzle flash") }
		if it.tag == "noflash" { append(&lines, "No muzzle flash") }
		if z := core.prefab_param_f32(it.prefab, "zoom", 0); z > 0 { append(&lines, fmt.ctprintf("%dx magnification", int(z))) }
	case .Weapon:
		if objects.pickup_is_firearm(o) {
			g := it.stats
			append(&lines, fmt.ctprintf("Damage  %d%s", int(g.damage), fmt.tprintf(" x %d", g.pellets) if g.pellets > 1 else ""))
			append(&lines, fmt.ctprintf("Fire rate  %d / min", int(g.rpm)), fmt.ctprintf("Bullet speed  %d m/s", int(g.velocity)), fmt.ctprintf("Magazine  %d", g.mag))
			append(&lines, fmt.ctprintf("Recoil  %.2f up, %.2f side", g.up * (1 - g.settle), g.side), fmt.ctprintf("Reload  %.1f s", g.reload_time))
		}
	case .Helmet, .Vest: append(&lines, fmt.ctprintf("Damage taken  -%d%%", int(core.prefab_param_f32(it.prefab, "armor", 0) * 100 + 0.5)))
	}
	if c := core.prefab_param_f32(it.prefab, "capacity", 0); c > 0 { append(&lines, fmt.ctprintf("Capacity  +%d", int(c))) }
	if u := inventory.item_size(o); u > 0 && it.kind != .Weapon { append(&lines, fmt.ctprintf("Size  %.0f", u)) }
	tw := engine.ui_width(fmt.ctprintf("%s", it.item_name), 16 * s, .Medium)
	for l in lines { tw = max(tw, engine.ui_width(l, 13 * s)) }
	r := rl.Rectangle{m.x + 16 * s, m.y + 12 * s, tw + 20 * s, (30 + 18 * f32(len(lines))) * s}
	r.x = min(r.x, w - r.width - 4 * s)
	r.y = min(r.y, h - r.height - 4 * s)
	rl.DrawRectangleRec(r, {12, 14, 16, 235})
	rl.DrawRectangleLinesEx(r, 1, LINE)
	engine.ui_label(fmt.ctprintf("%s", it.item_name), r.x + 10 * s, r.y + 5 * s, 16 * s, INK, .Left, .Medium)
	for l, i in lines { engine.ui_label(l, r.x + 10 * s, r.y + (26 + 18 * f32(i)) * s, 13 * s, {200, 204, 204, 255}) }
}

// The player as they stand right now, seen from the front.
@(private)
character :: proc(p: ^player.Player, r: rl.Rectangle, s: f32) {
	rt := studio(2, c.int(r.width * 1.5), c.int(r.height * 1.5))
	rl.BeginTextureMode(rt)
	rl.ClearBackground({})
	fwd := rl.Vector3{engine.sin_f(p.yaw - 0.12), 0, engine.cos_f(p.yaw - 0.12)}
	mid := p.render_pos + {0, 0.88, 0}
	cam := rl.Camera3D{position = mid + fwd * 5.5 + {0, 0.25, 0}, target = mid, up = {0, 1, 0}, fovy = 20.5, projection = .PERSPECTIVE}
	rl.BeginMode3D(cam)
	engine.lighting_studio(true, cam.position - cam.target)
	fp := p.first_person
	p.first_person = false
	player.player_draw(p)
	p.first_person = fp
	for o, slot in p.gear {
		g := objects.item_of(o)
		if g == nil || o.hidden { continue }
		core.object_draw(o)
		for child in o.children { if objects.item_of(child) != nil { core.object_draw(child) } }
		for att in g.fitted { if att != nil { core.object_draw(att) } }
	}
	rl.EndMode3D()
	engine.lighting_studio(false, {})
	rl.EndTextureMode()
	rl.DrawTexturePro(rt.texture, {0, 0, f32(rt.texture.width), -f32(rt.texture.height)}, r, {}, 0, rl.WHITE)
}

@(private)
inventory_vtable := engine.UI_Panel_VTable{draw = inventory_draw}
