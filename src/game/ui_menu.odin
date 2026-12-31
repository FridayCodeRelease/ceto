// game/ui_menu — the pause/system menu (opened with Esc when no other UI is up).
// Currently a single "QUIT GAME" button; clicking it sets `quit_requested` and main exits.
package game

import rl "vendor:raylib"
import engine "../engine"

Menu_Panel :: struct {
	panel:          engine.UI_Panel,
	quit_requested: bool,
}

@(private)
menu_draw :: proc(p: ^engine.UI_Panel, ctx: ^engine.UI_Context) {
	m := (^Menu_Panel)(p.data)
	engine.ui_rect(0, 0, f32(ctx.width), f32(ctx.height), rl.Color{8, 12, 16, 175})

	w: f32 = 380
	h: f32 = 210
	x := (f32(ctx.width) - w) * 0.5
	y := (f32(ctx.height) - h) * 0.5
	engine.ui_rect(x, y, w, h, rl.Color{24, 28, 34, 245})
	engine.ui_rect_outline(x, y, w, h, 2, rl.Color{90, 100, 112, 255})
	engine.ui_text_centered("MENU", i32(ctx.width / 2), i32(y + 22), 26, rl.Color{236, 240, 244, 255})

	if engine.ui_button(ctx, x + 40, y + 84, w - 80, 50, "QUIT GAME") {
		m.quit_requested = true
	}
	engine.ui_text_centered("Esc to resume", i32(ctx.width / 2), i32(y + h) - 36, 16, rl.Color{200, 206, 212, 255})
}

@(private)
menu_vtable := engine.UI_Panel_VTable{draw = menu_draw}
