// game/ui_map — the map view (top-down image) + minimap (HUD) and full map (M) panels.
//
// The map image is a top-down render exported by the terrain build scripts
// (assets/world/<level>/map.png), covering [-world_size/2, +world_size/2] in world X/Z,
// north-up (image top = -Z, left = -X). The player marker is placed by mapping the player's
// world position into that UV space.
package game

import rl "vendor:raylib"
import engine "../engine"
import player "player"

Map_View :: struct {
	texture:    rl.Texture,
	world_size: f32,
	loaded:     bool,
}

map_view_load :: proc(mv: ^Map_View, path: cstring, world_size: f32) {
	mv.world_size = world_size
	mv.texture = rl.LoadTexture(path)
	mv.loaded = mv.texture.id != 0
}

map_view_unload :: proc(mv: ^Map_View) {
	if mv.loaded {
		rl.UnloadTexture(mv.texture)
		mv.loaded = false
	}
}

// map_uv maps a world (x, z) position to map texture uv (origin top-left).
map_uv :: proc(mv: ^Map_View, x, z: f32) -> rl.Vector2 {
	if mv.world_size <= 0 {
		return rl.Vector2{0.5, 0.5}
	}
	return rl.Vector2{x / mv.world_size + 0.5, z / mv.world_size + 0.5}
}

// draw_map_into paints the map image into a square rect and draws the player marker.
draw_map_into :: proc(mv: ^Map_View, p: ^player.Player, x, y, size: f32) {
	engine.ui_rect(x, y, size, size, rl.Color{18, 24, 30, 255})
	if mv.loaded {
		engine.ui_image_rect(mv.texture, x, y, size, size)
	} else {
		engine.ui_text_centered("(no map)", i32(x + size / 2), i32(y + size / 2) - 9, 18, rl.Color{160, 170, 180, 255})
	}
	engine.ui_rect_outline(x, y, size, size, 2, rl.Color{200, 208, 216, 255})

	uv := map_uv(mv, p.position.x, p.position.z)
	mx := x + uv.x * size
	my := y + uv.y * size
	// world +x -> right, +z -> down (matches the map image orientation)
	dir := rl.Vector2{engine.sin_f(p.yaw), engine.cos_f(p.yaw)}
	tick := size * 0.045
	rl.DrawLineEx(rl.Vector2{mx, my}, rl.Vector2{mx + dir.x * tick, my + dir.y * tick}, 2.5, rl.Color{255, 240, 120, 255})
	rl.DrawCircleV(rl.Vector2{mx, my}, size * 0.018 + 2.0, rl.Color{0, 0, 0, 190})
	rl.DrawCircleV(rl.Vector2{mx, my}, size * 0.018, rl.Color{255, 240, 120, 255})
}

// ---- minimap (always-on HUD, bottom-right) ---------------------------------
Minimap_Panel :: struct {
	panel:  engine.UI_Panel,
	view:   ^Map_View,
	player: ^player.Player,
}

@(private)
minimap_draw :: proc(p: ^engine.UI_Panel, ctx: ^engine.UI_Context) {
	m := (^Minimap_Panel)(p.data)
	size: f32 = 200
	x := f32(ctx.width) - size - 16
	y := f32(ctx.height) - size - 44 // sit above the help line
	draw_map_into(m.view, m.player, x, y, size)
}

@(private)
minimap_vtable := engine.UI_Panel_VTable{draw = minimap_draw}

// ---- full map screen (M) ----------------------------------------------------
Map_Screen_Panel :: struct {
	panel:  engine.UI_Panel,
	view:   ^Map_View,
	player: ^player.Player,
}

@(private)
map_screen_draw :: proc(p: ^engine.UI_Panel, ctx: ^engine.UI_Context) {
	m := (^Map_Screen_Panel)(p.data)
	// dim the world behind
	engine.ui_rect(0, 0, f32(ctx.width), f32(ctx.height), rl.Color{8, 12, 16, 160})

	size := f32(min(ctx.width, ctx.height)) * 0.82
	x := (f32(ctx.width) - size) * 0.5
	y := (f32(ctx.height) - size) * 0.5
	draw_map_into(m.view, m.player, x, y, size)
	engine.ui_text_centered("MAP", i32(ctx.width / 2), i32(y) - 34, 26, rl.Color{236, 240, 244, 255})
	engine.ui_text_centered("M to close", i32(ctx.width / 2), i32(y + size) + 8, 16, rl.Color{200, 206, 212, 255})
}

@(private)
map_screen_vtable := engine.UI_Panel_VTable{draw = map_screen_draw}
