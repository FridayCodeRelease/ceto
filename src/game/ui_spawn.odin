// game/ui_spawn — the training spawn tool (comma key, test levels only).
//
// Lists come from the catalogue, so a new item prefab appears here by itself. Clicking an
// item gives it to you if there is room, otherwise it lands at your feet.
package game

import rl "vendor:raylib"
import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:strings"
import engine "../engine"
import core "../core"
import player "player"
import objects "objects"
import inventory "inventory"

GEAR_SET_PATH :: "ceto_gear.json"
SPAWN_LIMIT   :: 200

Spawn_Panel :: struct {
	panel:    engine.UI_Panel,
	player:   ^player.Player,
	world:    ^core.World,
	controls: ^Controls,
	open:     map[string]bool,
	scroll:   [3]f32,
	slider:   ^f32,
	dirty:    bool,
	note:     cstring,
	note_t:   f32,
}

// A gear set is just prefab names: what is in each slot and what is fitted to it.
@(private)
Gear_Set :: struct {
	slots: [player.Slot]string,
	fit:   [player.Slot][objects.Attach_Slot]string,
	bag:   []struct { item: string, count: int },
}

@(private)
spawn_give :: proc(sp: ^Spawn_Panel, prefab: string) -> ^core.Object {
	o := core.world_spawn(sp.world, prefab, core.transform_identity())
	if o == nil { return nil }
	pos, yaw := inventory.drop_spot(sp.player)
	o.transform = objects.item_world_transform(o, pos, yaw)
	return o
}

@(private)
spawn_count :: proc(sp: ^Spawn_Panel) -> (n: int) {
	for o in sp.world.ents.items { if it := objects.item_of(o); it != nil && it.kind != .Part && !o.dead { n += 1 } }
	return
}

@(private)
say :: proc(sp: ^Spawn_Panel, text: cstring) { sp.note = text; sp.note_t = 2.5 }

@(private)
spawn_draw :: proc(panel: ^engine.UI_Panel, ctx: ^engine.UI_Context) {
	sp := (^Spawn_Panel)(panel.data)
	w, h := f32(ctx.width), f32(ctx.height)
	s := h / 720
	ox := (w - 1280 * s) * 0.5
	sp.note_t = max(0, sp.note_t - ctx.dt)
	rl.DrawRectangle(0, 0, ctx.width, ctx.height, {0, 0, 0, 120})
	engine.ui_label("SPAWN TOOL", ox + 32 * s, 54 * s, 27 * s, INK, .Left, .Medium)
	col :: proc(ox, s: f32, i: int) -> rl.Rectangle { return {ox + (32 + 251.5 * f32(i)) * s, 93 * s, 241 * s, 538 * s} }
	titles := [4]cstring{"WEAPONS", "ATTACHMENTS", "ITEMS", "SENSITIVITY"}
	for t, i in titles {
		r := col(ox, s, i)
		rl.DrawRectangleRec(r, {10, 11, 13, 176})
		rl.DrawLineEx({r.x, r.y}, {r.x + r.width, r.y}, 2 * s, INK)
		engine.ui_label(t, r.x + 20 * s, r.y + 12 * s, 18 * s, FAINT, .Left, .Medium)
		rl.DrawLineEx({r.x + 8 * s, r.y + 41 * s}, {r.x + r.width - 8 * s, r.y + 41 * s}, 1, LINE)
	}
	lists := [3][]string{SPAWN_WEAPONS, SPAWN_ATTACHMENTS, SPAWN_ITEMS}
	for groups, i in lists { category_list(sp, ctx, groups, col(ox, s, i), s, i) }
	sliders(sp, ctx, col(ox, s, 3), s)

	// ---- right: counters and gear sets ----
	x, bw := ox + 1038 * s, 200 * s
	n := spawn_count(sp)
	rl.DrawRectangleRec({x, 445 * s, bw, 32 * s}, {30, 36, 44, 220})
	rl.DrawRectangleRec({x, 474 * s, bw * min(1, f32(n) / SPAWN_LIMIT), 3 * s}, {226, 130, 50, 255})
	engine.ui_label("ITEMS", x + 8 * s, 450 * s, 16 * s, INK, .Left, .Medium)
	engine.ui_label(fmt.ctprintf("%d/%d", n, SPAWN_LIMIT), x + bw - 8 * s, 453 * s, 13 * s, INK, .Right)
	if button(ctx, {x, 491 * s, bw, 40 * s}, "SAVE GEAR SET", s) { gear_save(sp); say(sp, "Gear set saved") }
	if button(ctx, {x, 538 * s, bw, 40 * s}, "LOAD GEAR SET", s) { say(sp, "Gear set loaded" if gear_load(sp) else "No saved gear set yet") }
	if button(ctx, {x, 585 * s, bw, 40 * s}, "EQUIP LV.3 GEAR", s) {
		for name in ([3]string{"item.helmet_3", "item.vest_3", "item.backpack_3"}) {
			if o := spawn_give(sp, name); o != nil { inventory.take(sp.player, o) }
		}
	}
	if button(ctx, {x, 398 * s, bw, 36 * s}, "CLEAR THE GROUND", s) {
		for o in sp.world.ents.items { // only what the tool made
			it := objects.item_of(o)
			if it != nil && it.kind != .Part && o.parent == nil && !o.hidden && o.runtime { o.dead = true; for att in it.fitted { if att != nil { att.dead = true } } }
		}
	}
	if button(ctx, {ox + 32 * s, 658 * s, 134 * s, 33 * s}, "CLOSE", s) { panel.visible = false }
	rules := cstring("Ammo: unlimited") if inventory.rules.infinite_ammo else cstring("Ammo: from your bag")
	if button(ctx, {ox + 180 * s, 658 * s, 190 * s, 33 * s}, rules, s) { inventory.rules.infinite_ammo = !inventory.rules.infinite_ammo }
	if sp.note_t > 0 { engine.ui_label(sp.note, ox + 400 * s, 664 * s, 16 * s, INK) }
	if !panel.visible || !ctx.mouse_down { sp.slider = nil }
	if sp.dirty && sp.slider == nil { settings_save(sp.controls.settings); sp.dirty = false }
}

@(private)
button :: proc(ctx: ^engine.UI_Context, r: rl.Rectangle, text: cstring, s: f32) -> bool {
	hot := engine.ui_hover(ctx, r)
	rl.DrawRectangleRec(r, {60, 66, 72, 220} if hot else {14, 16, 18, 200})
	rl.DrawRectangleLinesEx(r, 1, INK if hot else FAINT)
	engine.ui_label(text, r.x + r.width * 0.5, r.y + r.height * 0.5 - 9.5 * s, 16 * s, INK, .Center)
	return hot && ctx.mouse_pressed
}

@(private)
category_list :: proc(sp: ^Spawn_Panel, ctx: ^engine.UI_Context, groups: []string, r: rl.Rectangle, s: f32, which: int) {
	area := rl.Rectangle{r.x, r.y + 46 * s, r.width, r.height - 52 * s}
	row := 21.5 * s
	y := area.y - sp.scroll[which]
	rl.BeginScissorMode(i32(area.x), i32(area.y), i32(area.width), i32(area.height))
	for g in groups {
		line := rl.Rectangle{area.x + 8 * s, y, area.width - 16 * s, row}
		hot := engine.ui_hover(ctx, line) && engine.ui_hover(ctx, area)
		any := false
		for e in catalog { if e.category == g { any = true; break } }
		tint := INK if any else FAINT
		open := sp.open[g]
		if hot { rl.DrawRectangleRec(line, {255, 255, 255, 18}) }
		c := rl.Vector2{line.x + 9 * s, y + row * 0.5}
		if open { rl.DrawLineEx(c + {-4, -2} * s, c + {0, 2} * s, 1.4 * s, tint); rl.DrawLineEx(c + {0, 2} * s, c + {4, -2} * s, 1.4 * s, tint) } else {
			rl.DrawLineEx(c + {-2, -4} * s, c + {2, 0} * s, 1.4 * s, tint); rl.DrawLineEx(c + {2, 0} * s, c + {-2, 4} * s, 1.4 * s, tint)
		}
		engine.ui_label(fmt.ctprintf("%s", strings.to_upper(g, context.temp_allocator)), line.x + 20 * s, y + 2 * s, 15 * s, tint)
		if hot && ctx.mouse_pressed { sp.open[g] = !open }
		y += row
		if !open { continue }
		if !any { engine.ui_label("nothing yet", line.x + 34 * s, y + 2 * s, 13 * s, FAINT); y += row }
		for e in catalog {
			if e.category != g { continue }
			line.y = y
			over := engine.ui_hover(ctx, line) && engine.ui_hover(ctx, area)
			if over { rl.DrawRectangleRec(line, {255, 255, 255, 30}) }
			engine.ui_label(fmt.ctprintf("%s", e.name), line.x + 34 * s, y + 2.5 * s, 14 * s, INK if over else rl.Color{210, 214, 212, 220})
			if over && ctx.mouse_pressed {
				if spawn_count(sp) >= SPAWN_LIMIT { say(sp, "Item limit reached: clear the ground first") } else if o := spawn_give(sp, e.prefab); o != nil {
					name := e.name
					if inventory.take(sp.player, o) { say(sp, fmt.caprintf("%s added", name)) } else { say(sp, fmt.caprintf("%s dropped at your feet", name)) }
				}
			}
			y += row
		}
	}
	rl.EndScissorMode()
	full := y + sp.scroll[which] - area.y
	if engine.ui_hover(ctx, area) { sp.scroll[which] -= ctx.wheel * row * 2 }
	sp.scroll[which] = clamp(sp.scroll[which], 0, max(0, full - area.height))
}

@(private)
sliders :: proc(sp: ^Spawn_Panel, ctx: ^engine.UI_Context, r: rl.Rectangle, s: f32) {
	st := &sp.controls.settings
	y := r.y + 48 * s
	slider :: proc(sp: ^Spawn_Panel, ctx: ^engine.UI_Context, r: rl.Rectangle, y: ^f32, s: f32, name: cstring, v: ^f32, lo, hi: f32, on := true) {
		engine.ui_label(name, r.x + 20 * s, y^, 15 * s, INK if on else FAINT)
		x0, x1 := r.x + 21 * s, r.x + 194 * s
		cy := y^ + 27 * s
		rl.DrawLineEx({x0, cy}, {x1, cy}, 1.5 * s, LINE)
		k := (v^ - lo) / (hi - lo)
		rl.DrawRectangleRec({x0 + (x1 - x0) * k - 3 * s, cy - 6 * s, 6 * s, 12 * s}, INK if on else FAINT)
		engine.ui_label(fmt.ctprintf("%.0f", v^) if hi > 2 else fmt.ctprintf("%.2f", v^), x1 + 9 * s, cy - 9 * s, 14 * s, INK if on else FAINT)
		if on && ctx.mouse_pressed && engine.ui_hover(ctx, {x0 - 6 * s, cy - 9 * s, x1 - x0 + 12 * s, 18 * s}) { sp.slider = v }
		if sp.slider == v && ctx.mouse_down {
			t := clamp((ctx.mouse.x - x0) / (x1 - x0), 0, 1)
			n := lo + (hi - lo) * t
			n = engine.floor_f(n + 0.5) if hi > 2 else engine.floor_f(n * 20 + 0.5) / 20
			if n != v^ { v^ = n; sp.dirty = true }
		}
		y^ += 43 * s
	}
	slider(sp, ctx, r, &y, s, "General Sensitivity", &st.general, 0, 100)
	slider(sp, ctx, r, &y, s, "Vertical Sensitivity Multiplier", &st.vertical, 0.5, 1.5)
	slider(sp, ctx, r, &y, s, "Aim Sensitivity", &st.aim, 0, 100)
	slider(sp, ctx, r, &y, s, "ADS Sensitivity", &st.ads, 0, 100)
	engine.ui_label("Universal Sensitivity", r.x + 20 * s, y, 15 * s, INK)
	t := rl.Rectangle{r.x + 50 * s, y + 18 * s, 120 * s, 20 * s}
	engine.ui_label("<      Enable      >" if st.universal else "<      Disable      >", t.x + t.width * 0.5, t.y, 14 * s, INK if engine.ui_hover(ctx, t) else {210, 214, 212, 220}, .Center)
	if engine.ui_hover(ctx, t) && ctx.mouse_pressed { st.universal = !st.universal; sp.dirty = true; sp.slider = nil }
	y += 43 * s
	names := [6]cstring{"2x Scope Sensitivity", "3x Scope Sensitivity", "4x Scope Sensitivity", "6x Scope Sensitivity", "8x Scope Sensitivity", "15x Scope Sensitivity"}
	for n, i in names { slider(sp, ctx, r, &y, s, n, &st.scope[i], 0, 100, !st.universal) }
}

// ---- gear sets ---------------------------------------------------------------------------
@(private)
gear_save :: proc(sp: ^Spawn_Panel) {
	g: Gear_Set
	p := sp.player
	for o, slot in p.gear {
		it := objects.item_of(o)
		if it == nil { continue }
		g.slots[slot] = it.prefab.name
		for att, a in it.fitted { if x := objects.item_of(att); x != nil { g.fit[slot][a] = x.prefab.name } }
	}
	g.bag = make(type_of(g.bag), len(p.bag), context.temp_allocator)
	for o, i in p.bag { it := objects.item_of(o); g.bag[i] = {it.prefab.name, it.count} }
	if data, err := json.marshal(g, {pretty = true}, context.temp_allocator); err == nil { _ = os.write_entire_file(GEAR_SET_PATH, data) }
}

@(private)
gear_load :: proc(sp: ^Spawn_Panel) -> bool {
	data, err := os.read_entire_file(GEAR_SET_PATH, context.temp_allocator)
	if err != nil { return false }
	g: Gear_Set
	if json.unmarshal(data, &g, allocator = context.temp_allocator) != nil { return false }
	p := sp.player
	for i := len(p.bag) - 1; i >= 0; i -= 1 { discard(p.bag[i]) }
	for o in p.gear { if o != nil { discard(o) } }
	for name, slot in g.slots {
		if name == "" { continue }
		o := spawn_give(sp, name)
		if o == nil || !inventory.move(o, {kind = .Gear, owner = p, slot = slot}) { continue }
		for att, a in g.fit[slot] {
			if att == "" { continue }
			if x := spawn_give(sp, att); x != nil { inventory.move(x, {kind = .Fitted, gun = o, attach = a}) }
		}
		objects.pickup_reload(o)
	}
	for b in g.bag {
		if o := spawn_give(sp, b.item); o != nil { objects.item_of(o).count = max(1, b.count); inventory.move(o, {kind = .Bag, owner = p}) }
	}
	for s in ([5]player.Slot{.Primary1, .Primary2, .Sidearm, .Melee, .Throwable}) { if p.gear[s] != nil { player.player_select(p, s); break } }
	return true
}

@(private)
discard :: proc(o: ^core.Object) {
	it := objects.item_of(o)
	for att in it.fitted { if att != nil { att.dead = true } }
	inventory.force(o, {kind = .World, pos = {0, -100, 0}})
	o.hidden = true
	o.dead = true
}

@(private)
spawn_vtable := engine.UI_Panel_VTable{draw = spawn_draw}
