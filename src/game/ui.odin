// game/ui — the game's UI state: owns the map view + the minimap/map/inventory panels and
// registers them with the engine UI manager.
package game

import engine "../engine"
import core "../core"
import player "player"

UI_State :: struct {
	map_view:   Map_View,
	minimap:    Minimap_Panel,
	map_screen: Map_Screen_Panel,
	inventory:  Inventory_Panel,
	menu:       Menu_Panel,
	spawn:      Spawn_Panel,
}

ui_state_init :: proc(s: ^UI_State, ui: ^engine.UI, p: ^player.Player, w: ^core.World, ct: ^Controls, map_path: cstring, world_size: f32) {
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
	s.inventory.world = w
	s.spawn.player, s.spawn.world, s.spawn.controls = p, w, ct
	s.spawn.panel = engine.UI_Panel{name = "spawn", modal = true, vtable = &spawn_vtable, data = &s.spawn}
	s.inventory.panel = engine.UI_Panel{
		name    = "inventory",
		visible = false,
		modal   = true,
		vtable  = &inventory_vtable,
		data    = &s.inventory,
	}
	s.menu.panel = engine.UI_Panel{
		name    = "menu",
		visible = false,
		modal   = true,
		vtable  = &menu_vtable,
		data    = &s.menu,
	}
	s.menu.sub = .Main
	prefill := "127.0.0.1:27015"
	for i in 0 ..< len(prefill) {
		s.menu.addr_buf[i] = prefill[i]
	}
	s.menu.addr_len = len(prefill)

	engine.ui_add(ui, &s.minimap.panel)
	engine.ui_add(ui, &s.map_screen.panel)
	engine.ui_add(ui, &s.inventory.panel)
	engine.ui_add(ui, &s.spawn.panel)
	engine.ui_add(ui, &s.menu.panel)
}

ui_state_toggle_map :: proc(s: ^UI_State) {
	s.map_screen.panel.visible = !s.map_screen.panel.visible
	if s.map_screen.panel.visible {
		s.inventory.panel.visible = false
		s.menu.panel.visible = false
		s.spawn.panel.visible = false
	}
}

ui_state_toggle_inventory :: proc(s: ^UI_State) {
	s.inventory.panel.visible = !s.inventory.panel.visible
	if s.inventory.panel.visible {
		s.map_screen.panel.visible = false
		s.menu.panel.visible = false
		s.spawn.panel.visible = false
	}
}

ui_state_toggle_spawn :: proc(s: ^UI_State) {
	s.spawn.panel.visible = !s.spawn.panel.visible
	if s.spawn.panel.visible {
		s.map_screen.panel.visible = false
		s.inventory.panel.visible = false
		s.menu.panel.visible = false
	}
}

// ui_state_back implements Esc: close the top-most open UI, or open the menu if none is up.
ui_state_back :: proc(s: ^UI_State) {
	if s.menu.panel.visible {
		if s.menu.sub == .Connect {
			s.menu.sub = .Main
		} else {
			s.menu.panel.visible = false
		}
		return
	}
	if s.map_screen.panel.visible {
		s.map_screen.panel.visible = false
		return
	}
	if s.inventory.panel.visible {
		s.inventory.panel.visible = false
		return
	}
	if s.spawn.panel.visible {
		s.spawn.panel.visible = false
		return
	}
	menu_open(&s.menu)
	s.menu.panel.visible = true
}

ui_state_destroy :: proc(s: ^UI_State) {
	map_view_unload(&s.map_view)
}
