// game/ui_inventory — the inventory screen (Tab): shows the player's hand slots.
package game

import rl "vendor:raylib"
import "core:fmt"
import engine "../engine"
import core "../core"
import player "player"

Inventory_Panel :: struct {
	panel:  engine.UI_Panel,
	player: ^player.Player,
}

@(private)
inventory_slot :: proc(label: cstring, item: ^core.Object, x, y, w, h: f32) {
	engine.ui_rect(x, y, w, h, rl.Color{40, 46, 54, 235})
	engine.ui_rect_outline(x, y, w, h, 2, rl.Color{90, 100, 112, 255})
	engine.ui_text(label, i32(x + 12), i32(y + 10), 16, rl.Color{160, 170, 182, 255})
	if item != nil {
		name := core.object_display_name(item)
		engine.ui_text_centered(fmt.ctprintf("%s", name), i32(x + w / 2), i32(y + h / 2), 24, rl.Color{240, 230, 170, 255})
	} else {
		engine.ui_text_centered("- empty -", i32(x + w / 2), i32(y + h / 2), 18, rl.Color{110, 118, 128, 255})
	}
}

@(private)
inventory_draw :: proc(p: ^engine.UI_Panel, ctx: ^engine.UI_Context) {
	inv := (^Inventory_Panel)(p.data)
	engine.ui_rect(0, 0, f32(ctx.width), f32(ctx.height), rl.Color{8, 12, 16, 150})

	w: f32 = 560
	h: f32 = 320
	x := (f32(ctx.width) - w) * 0.5
	y := (f32(ctx.height) - h) * 0.5
	engine.ui_rect(x, y, w, h, rl.Color{24, 28, 34, 245})
	engine.ui_rect_outline(x, y, w, h, 2, rl.Color{90, 100, 112, 255})
	engine.ui_text("INVENTORY", i32(x + 20), i32(y + 16), 24, rl.Color{236, 240, 244, 255})

	slot_w := (w - 60) * 0.5
	slot_h: f32 = 120
	left, right := inv.player.left_hand, inv.player.right_hand
	left_label, right_label := cstring("LEFT HAND"), cstring("RIGHT HAND")
	if left == nil && right != nil && core.prefab_two_handed(right.prefab) { left = right; left_label = "SUPPORT HAND" }
	if right == nil && left != nil && core.prefab_two_handed(left.prefab) { right = left; right_label = "SUPPORT HAND" }
	inventory_slot(left_label, left, x + 20, y + 70, slot_w, slot_h)
	inventory_slot(right_label, right, x + 40 + slot_w, y + 70, slot_w, slot_h)

	engine.ui_text_centered("Tab to close", i32(ctx.width / 2), i32(y + h) - 34, 16, rl.Color{200, 206, 212, 255})
}

@(private)
inventory_vtable := engine.UI_Panel_VTable{draw = inventory_draw}
