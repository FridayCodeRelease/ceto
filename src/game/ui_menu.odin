// game/ui_menu — the system menu (Esc when no other UI is up): JOIN SERVER / QUIT GAME,
// with a small IP-address entry sub-screen for joining a running ceto-server.
package game

import rl "vendor:raylib"
import engine "../engine"

Menu_Sub :: enum {
	Main,
	Connect,
}

Menu_Panel :: struct {
	panel:             engine.UI_Panel,
	sub:               Menu_Sub,
	addr_buf:          [64]u8,
	addr_len:          int,
	quit_requested:    bool,
	connect_requested: bool,
}

// menu_open resets the menu to its top-level page (called when Esc opens it).
menu_open :: proc(m: ^Menu_Panel) {
	m.sub = .Main
	m.connect_requested = false
}

@(private)
menu_draw :: proc(p: ^engine.UI_Panel, ctx: ^engine.UI_Context) {
	m := (^Menu_Panel)(p.data)
	engine.ui_rect(0, 0, f32(ctx.width), f32(ctx.height), rl.Color{8, 12, 16, 175})

	w: f32 = 420
	h: f32 = 260
	x := (f32(ctx.width) - w) * 0.5
	y := (f32(ctx.height) - h) * 0.5
	engine.ui_rect(x, y, w, h, rl.Color{24, 28, 34, 245})
	engine.ui_rect_outline(x, y, w, h, 2, rl.Color{90, 100, 112, 255})

	switch m.sub {
	case .Main:
		engine.ui_text_centered("MENU", i32(ctx.width / 2), i32(y + 22), 26, rl.Color{236, 240, 244, 255})
		if engine.ui_button(ctx, x + 40, y + 78, w - 80, 48, "JOIN SERVER") {
			m.sub = .Connect
		}
		if engine.ui_button(ctx, x + 40, y + 138, w - 80, 48, "QUIT GAME") {
			m.quit_requested = true
		}
		engine.ui_text_centered("Esc to resume", i32(ctx.width / 2), i32(y + h) - 34, 16, rl.Color{200, 206, 212, 255})
	case .Connect:
		engine.ui_text_centered("JOIN SERVER", i32(ctx.width / 2), i32(y + 18), 24, rl.Color{236, 240, 244, 255})
		engine.ui_text("SERVER ADDRESS", i32(x + 40), i32(y + 62), 16, rl.Color{160, 170, 182, 255})
		submitted := engine.ui_text_input(ctx, x + 40, y + 86, w - 80, 44, m.addr_buf[:], &m.addr_len)
		if engine.ui_button(ctx, x + 40, y + 146, w - 80, 44, "CONNECT") || submitted {
			m.connect_requested = true
		}
		if engine.ui_button(ctx, x + 40, y + 198, w - 80, 34, "BACK") {
			m.sub = .Main
		}
	}
}

@(private)
menu_vtable := engine.UI_Panel_VTable{draw = menu_draw}
