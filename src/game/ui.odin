// game/ui — the game's UI state: owns the map view + the minimap/map/inventory panels and
// registers them with the engine UI manager.
package game

import engine "../engine"
import player "player"

UI_State :: struct {
	map_view:   Map_View,
	minimap:    Minimap_Panel,
	map_screen: Map_Screen_Panel,
	inventory:  Inventory_Panel,
}

ui_state_init :: proc(s: ^UI_State, ui: ^engine.UI, p: ^player.Player, map_path: cstring, world_size: f32) {
	map_view_load(&s.map_view, map_path, world_size)

	s.minimap.view = &s.map_view
	s.minimap.player = p
	s.minimap.panel = engine.UI_Panel{
		name    = "minimap",
		visible = true,
		modal   = false,
		vtable  = &minimap_vtable,
		data    = &s.minimap,
	}
	s.map_screen.view = &s.map_view
	s.map_screen.player = p
	s.map_screen.panel = engine.UI_Panel{
		name    = "map",
		visible = false,
		modal   = true,
		vtable  = &map_screen_vtable,
		data    = &s.map_screen,
	}
	s.inventory.player = p
	s.inventory.panel = engine.UI_Panel{
		name    = "inventory",
		visible = false,
		modal   = true,
		vtable  = &inventory_vtable,
		data    = &s.inventory,
	}

	engine.ui_add(ui, &s.minimap.panel)
	engine.ui_add(ui, &s.map_screen.panel)
	engine.ui_add(ui, &s.inventory.panel)
}

ui_state_toggle_map :: proc(s: ^UI_State) {
	s.map_screen.panel.visible = !s.map_screen.panel.visible
	if s.map_screen.panel.visible {
		s.inventory.panel.visible = false
	}
}

ui_state_toggle_inventory :: proc(s: ^UI_State) {
	s.inventory.panel.visible = !s.inventory.panel.visible
	if s.inventory.panel.visible {
		s.map_screen.panel.visible = false
	}
}

ui_state_destroy :: proc(s: ^UI_State) {
	map_view_unload(&s.map_view)
}
