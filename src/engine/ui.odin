// engine/ui — immediate-mode UI foundation (game-agnostic).
//
// A tiny retained panel manager + drawing helpers:
//   * UI_Panel has a vtable (draw/update) so any screen is a removable/optional module,
//     mirroring the object/prefab vtable style used elsewhere.
//   * A `modal` panel (map, inventory) frees the cursor and blocks camera look while visible.
//   * Helpers take a UI_Context (mouse/mouse state/screen size), so panels never read raylib
//     input directly and stay testable / rebindable.
package engine

import rl "vendor:raylib"

UI_Context :: struct {
	width:         i32,
	height:        i32,
	mouse:         rl.Vector2,
	mouse_pressed: bool,
	mouse_down:    bool,
	dt:            f32,
}

UI_Panel :: struct {
	name:    string,
	visible: bool,
	modal:   bool, // while visible: cursor is freed, camera look blocked
	vtable:  ^UI_Panel_VTable,
	data:    rawptr,
}

UI_Panel_VTable :: struct {
	update: proc(p: ^UI_Panel, ctx: ^UI_Context),
	draw:   proc(p: ^UI_Panel, ctx: ^UI_Context),
}

UI :: struct {
	ctx:    UI_Context,
	panels: [dynamic]^UI_Panel,
}

ui_init :: proc(u: ^UI) {
	u.panels = make([dynamic]^UI_Panel)
}

ui_destroy :: proc(u: ^UI) {
	delete(u.panels)
	u.panels = nil
}

ui_add :: proc(u: ^UI, p: ^UI_Panel) {
	append(&u.panels, p)
}

// ui_begin refreshes the UI context from raylib once per frame (before update/draw).
ui_begin :: proc(u: ^UI, dt: f32) {
	u.ctx.width = i32(rl.GetScreenWidth())
	u.ctx.height = i32(rl.GetScreenHeight())
	u.ctx.mouse = rl.GetMousePosition()
	u.ctx.mouse_pressed = rl.IsMouseButtonPressed(.LEFT)
	u.ctx.mouse_down = rl.IsMouseButtonDown(.LEFT)
	u.ctx.dt = dt
}

ui_any_modal :: proc(u: ^UI) -> bool {
	for p in u.panels {
		if p.visible && p.modal {
			return true
		}
	}
	return false
}

ui_update :: proc(u: ^UI) {
	for p in u.panels {
		if p.visible && p.vtable != nil && p.vtable.update != nil {
			p.vtable.update(p, &u.ctx)
		}
	}
}

ui_draw :: proc(u: ^UI) {
	for p in u.panels {
		if p.visible && p.vtable != nil && p.vtable.draw != nil {
			p.vtable.draw(p, &u.ctx)
		}
	}
}

// ---- immediate-mode drawing helpers ----------------------------------------
ui_rect :: proc(x, y, w, h: f32, color: rl.Color) {
	rl.DrawRectangle(i32(x), i32(y), i32(w), i32(h), color)
}

ui_rect_outline :: proc(x, y, w, h, thick: f32, color: rl.Color) {
	rl.DrawRectangleLinesEx(rl.Rectangle{x, y, w, h}, thick, color)
}

ui_text :: proc(text: cstring, x, y: i32, size: i32, color: rl.Color) {
	rl.DrawText(text, x + 2, y + 2, size, rl.Color{0, 0, 0, 150})
	rl.DrawText(text, x, y, size, color)
}

ui_text_centered :: proc(text: cstring, cx, y: i32, size: i32, color: rl.Color) {
	w := rl.MeasureText(text, size)
	ui_text(text, cx - w / 2, y, size, color)
}

ui_image_rect :: proc(tex: rl.Texture2D, x, y, w, h: f32, tint: rl.Color = rl.WHITE) {
	src := rl.Rectangle{0, 0, f32(tex.width), f32(tex.height)}
	dst := rl.Rectangle{x, y, w, h}
	rl.DrawTexturePro(tex, src, dst, rl.Vector2{0, 0}, 0, tint)
}

ui_hit :: proc(x, y, w, h: f32, mouse: rl.Vector2) -> bool {
	return rl.CheckCollisionPointRec(mouse, rl.Rectangle{x, y, w, h})
}

// ui_button draws a simple button and returns true if clicked this frame.
ui_button :: proc(ctx: ^UI_Context, x, y, w, h: f32, label: cstring) -> bool {
	hover := ui_hit(x, y, w, h, ctx.mouse)
	bg := rl.Color{70, 78, 88, 240} if !hover else rl.Color{96, 110, 126, 255}
	ui_rect(x, y, w, h, bg)
	ui_rect_outline(x, y, w, h, 2, rl.Color{20, 24, 30, 255})
	ui_text_centered(label, i32(x + w / 2), i32(y + h / 2) - 9, 18, rl.Color{236, 240, 244, 255})
	return hover && ctx.mouse_pressed
}
