// ceto — entry point and frame loop.
//
// main only wires the subsystems together: build the object registry + prefab library,
// spawn the world from its manifest/prefabs, spawn the player, and run the fixed-step
// simulation + variable-rate render loop. No gameplay or rendering logic lives here.
package main

import rl "vendor:raylib"
import rlgl "vendor:raylib/rlgl"
import "core:fmt"
import "core:os"
import "core:strconv"
import "core:c"

import "config"
import "engine"
import "core"
import "game"
import "game/fx"
import "game/player"
import "game/objects"
import "world/island"
import sim "sim"

main :: proc() {
	rl.SetConfigFlags(rl.ConfigFlags{.VSYNC_HINT, .MSAA_4X_HINT})
	rl.InitWindow(config.WINDOW_W, config.WINDOW_H, config.WINDOW_TITLE)
	defer rl.CloseWindow()
	// Disable raylib's built-in escape-to-close; Esc is handled as Action.Back (UI/menu).
	rl.SetExitKey(.KEY_NULL)
	rl.SetTargetFPS(config.TARGET_FPS)
	rl.DisableCursor()
	rlgl.DisableBackfaceCulling()
	engine.input_bindings_init()
	engine.audio_init()
	defer engine.audio_shutdown()

	if !engine.lighting_init() {
		fmt.eprintln("ceto: failed to load lighting shader")
	}
	defer engine.lighting_shutdown()

	// ---- object registry: classname -> spawner -----------------------------
	reg: core.Registry
	core.registry_init(&reg)
	defer core.registry_destroy(&reg)
	island.island_register(&reg)
	fx.fx_register(&reg)
	defer fx.fx_shutdown()
	objects.prop_register(&reg)
	objects.spawn_player_register(&reg)
	objects.pickup_register(&reg)

	// ---- prefab library: name -> loaded prefab -----------------------------
	lib: core.Prefab_Library
	core.prefab_library_init(&lib)
	defer core.prefab_library_destroy(&lib)

	ents: core.Entities
	core.entities_init(&ents)
	defer core.entities_destroy(&ents)

	// ---- spawn the world from its manifest --------------------------------
	terrain: core.Terrain_Query
	level := "overworld"
	if lv := os.get_env_alloc("CETO_LEVEL", context.allocator); len(lv) > 0 {
		level = string(lv)
	}
	world_path := core.world_manifest_path(level)
	if core.world_spawn_file(&reg, &lib, &ents, world_path) == 0 {
		fmt.eprintln("ceto: no world instances loaded from", world_path)
	}
	terrain_world_size: f32 = 1.0
	terrain_prefab: ^core.Prefab = nil
	for o in ents.items {
		if o.classname == "terrain.island" || o.classname == "terrain.heightfield" {
			isl := (^island.Island)(o.payload)
			terrain = island.island_terrain_query(isl)
			terrain_world_size = isl.hm_size
			terrain_prefab = isl.prefab
			break
		}
	}

	// ---- find the spawn marker placed in the world (classname spawn.player) ----
	spawn_x: f32
	spawn_z: f32
	spawn_yaw: f32
	for o in ents.items {
		if o.classname == objects.SPAWN_PLAYER {
			wt := core.object_world_transform(o)
			spawn_x = wt.position.x
			spawn_z = wt.position.z
			spawn_yaw = core.quat_yaw(wt.rotation)
			fmt.printfln("ceto: player spawn marker at (%.1f, %.1f, %.1f) yaw=%.2f", wt.position.x, wt.position.y, wt.position.z, spawn_yaw)
			break
		}
	}

	// ---- spawn the player --------------------------------------------------
	p: player.Player
	if !player.player_load(&p) {
		fmt.eprintln("ceto: failed to load", player.MODEL_PATH)
		return
	}
	defer player.player_unload(&p)
	player.player_spawn(&p, terrain, spawn_x, spawn_z, spawn_yaw)
	p.is_local = true

	// dev hooks for headless weapon / ADS screenshots:
	//   CETO_EQUIP=item.ak47  equip that prefab in the right hand
	//   CETO_SIGHTS=1         start looking down the sights
	if eq := os.get_env_alloc("CETO_EQUIP", context.allocator); len(eq) > 0 {
		if pf := core.prefab_library_get(&lib, string(eq)); pf != nil {
			if o := core.spawn_prefab(&reg, &lib, &ents, pf, core.transform_identity()); o != nil {
				player.player_take(&p, o, .Right, core.object_net_hold(o))
				o.remove_me = true
				core.entities_sweep(&ents)
			}
		}
	}
	if len(os.get_env_alloc("CETO_SIGHTS", context.allocator)) > 0 {
		p.sights = true
	}

	cam: engine.ThirdPersonCamera
	// camera sits behind the player: looking along the player's facing (yaw + PI)
	engine.camera_init(&cam, p.position, p.yaw + engine.PI)
	// dev hook: CETO_PITCH=<rad> starts the camera looking up/down (screenshot aim tests)
	if pv := os.get_env_alloc("CETO_PITCH", context.allocator); len(pv) > 0 {
		if v, ok := strconv.parse_f64(string(pv)); ok { cam.pitch = f32(v) }
	}
	controls: game.Controls

	clk: engine.Fixed_Clock
	engine.clock_init(&clk, config.FIXED_DT, config.MAX_STEPS)

	interact: game.Interact_State

	// ---- UI: minimap always-on, map (M) + inventory (Tab) modals ----
	ui: engine.UI
	engine.ui_init(&ui)
	defer engine.ui_destroy(&ui)

	ui_state: game.UI_State
	map_path: cstring = ""
	if terrain_prefab != nil {
		map_path = fmt.ctprintf("%s/%s", terrain_prefab.dir, core.prefab_param(terrain_prefab, "map", "map.png"))
	}
	game.ui_state_init(&ui_state, &ui, &p, map_path, terrain_world_size)
	defer game.ui_state_destroy(&ui_state)

	// dev hook: CETO_UI=map|inventory opens a panel for headless screenshots
	if ui_req := os.get_env_alloc("CETO_UI", context.allocator); len(ui_req) > 0 {
		switch string(ui_req) {
		case "map":       game.ui_state_toggle_map(&ui_state)
		case "inventory": game.ui_state_toggle_inventory(&ui_state)
		case "menu":      ui_state.menu.panel.visible = true
		}
	}

	captured := true
	last_cursor_captured := true
	captured_frames := 0

	// ---- multiplayer client (UDP) ----
	nc: game.Net_Client
	game.net_client_init(&nc)
	defer game.net_client_destroy(&nc)
	game.net_client_scan_world(&nc, &ents)
	// dev hook: CETO_SERVER=ip:port auto-connects on startup
	if srv := os.get_env_alloc("CETO_SERVER", context.allocator); len(srv) > 0 {
		game.net_client_connect(&nc, string(srv))
	}
	// Dev helpers: CETO_SHOT renders one frame to a file then quits;
	// CETO_AUTORUN drives synthetic forward/run input for headless testing.
	shot_path := os.get_env_alloc("CETO_SHOT", context.allocator)
	have_shot := len(shot_path) > 0
	shot_cs := fmt.ctprintf("%s", shot_path)
	auto_run := len(os.get_env_alloc("CETO_AUTORUN", context.allocator)) > 0
	auto_pick := len(os.get_env_alloc("CETO_AUTOPICK", context.allocator)) > 0
	grip_debug := len(os.get_env_alloc("CETO_GRIP_DEBUG", context.allocator)) > 0
	// CETO_FIRE=<frame> fires the held weapon on that frame (headless flash/sound test)
	fire_dev := -1
	if fv := os.get_env_alloc("CETO_FIRE", context.allocator); len(fv) > 0 {
		fire_dev = 89
		if n, ok := strconv.parse_int(string(fv)); ok { fire_dev = n }
	}
	// CETO_HOLD_FIRE=<frame> holds the trigger from that frame on (chain-fire test)
	hold_fire := -1
	if hv := os.get_env_alloc("CETO_HOLD_FIRE", context.allocator); len(hv) > 0 {
		hold_fire = 30
		if n, ok := strconv.parse_int(string(hv)); ok { hold_fire = n }
	}
	// CETO_RELOAD=<frame> presses reload on that frame (headless reload-anim test)
	reload_dev := -1
	if rv := os.get_env_alloc("CETO_RELOAD", context.allocator); len(rv) > 0 {
		reload_dev = 30
		if n, ok := strconv.parse_int(string(rv)); ok { reload_dev = n }
	}
	// Force a stance in the testbed (works with CETO_AUTORUN/CETO_SHOT).
	switch string(os.get_env_alloc("CETO_STANCE", context.allocator)) {
	case "crouch": p.stance_wish = .Crouch
	case "prone":  p.stance_wish = .Prone
	}
	frame := 0

	for !rl.WindowShouldClose() {
		modal := engine.ui_any_modal(&ui)
		inp := engine.input_sample(captured && !modal)
		if auto_run {
			inp.move = rl.Vector2{0, 1}
			inp.run = true
		}
		if auto_pick && frame == 20 {
			inp.interact_pressed = true // synthetic interact for headless pickup test
		}
		if fire_dev >= 0 && frame == fire_dev {
			inp.primary_pressed = true // synthetic fire for headless flash/sound test
		}
		if reload_dev >= 0 && frame == reload_dev { inp.reload_pressed = true }
		if hold_fire >= 0 && frame >= hold_fire {
			inp.primary_down = true
			if frame == hold_fire { inp.primary_pressed = true }
		}
		if ui_state.menu.quit_requested { break }
		if inp.release_mouse {
			captured = !captured
		}
		if inp.back_pressed {
			game.ui_state_back(&ui_state)
		}
		if inp.map_pressed {
			game.ui_state_toggle_map(&ui_state)
		}
		if inp.inventory_pressed {
			game.ui_state_toggle_inventory(&ui_state)
		}
		if ui_state.menu.connect_requested {
			ui_state.menu.connect_requested = false
			addr := string(ui_state.menu.addr_buf[:ui_state.menu.addr_len])
			if game.net_client_connect(&nc, addr) {
				ui_state.menu.panel.visible = false
			}
		}
		// cursor is captured only while playing (not while a modal UI is open)
		modal = engine.ui_any_modal(&ui)
		effective_captured := captured && !modal
		if effective_captured != last_cursor_captured {
			if effective_captured { rl.DisableCursor() } else { rl.EnableCursor() }
			last_cursor_captured = effective_captured
			captured_frames = 0
		}
		// capturing the cursor warps it, which reads as one huge mouse move
		captured_frames += 1
		if captured_frames <= 3 { inp.mouse_delta = {} }
		frame_dt := rl.GetFrameTime()
		if !effective_captured {
			inp = {} // a menu is open: the character stands still
			if auto_run { inp.move = {0, 1} }
		}
		game.controls_update(&controls, &p, &cam, inp, frame_dt)

		steps, alpha := engine.clock_advance(&clk, frame_dt)
		body_buf: [sim.STATE_PLAYERS_MAX]sim.Body
		bodies := game.net_client_bodies(&nc, body_buf[:])
		for _ in 0 ..< steps {
			player.player_update(&p, &cam, terrain, bodies, inp, config.FIXED_DT)
		}
		core.entities_update(&ents, frame_dt)
		game.interaction_update(&interact, &p, &ents, inp)
		if inp.drop_pressed {
			drop_held_item(&p, &ents, terrain)
		}
		// ---- multiplayer: push local mutations first, then apply authority ----
		if nc.state == .Connected {
			game.net_client_sync_entities(&nc, &ents, &p)
		}
		game.net_client_poll(&nc, frame_dt, &ents, &p)
		if nc.state == .Connected {
			game.net_client_send_input(&nc, &p)
			game.net_client_reconcile_local(&nc, &p)
		}
		game.net_client_update_remotes(&nc, frame_dt)
		player.player_interpolate(&p, alpha)
		player.player_evaluate_pose(&p, frame_dt)
		game.controls_camera(&p, &cam, frame_dt)
		for r in nc.remotes { player.player_evaluate_pose(r.p, frame_dt) }
		core.entities_sweep(&ents)
		engine.lighting_update(cam.cam.position)
		engine.audio_set_listener(cam.cam.position)
		engine.ui_begin(&ui, frame_dt)
		engine.ui_update(&ui)

		// full ADS through an optic hides the world player+weapon (the overlay is the reticle)
		optic_ads := game.reticle_is_optic(&p) && cam.sights > 0.9

		// ---- shadow-map pass: render casters from the sun's view ----
		engine.lighting_shadow_begin(p.render_pos)
		for _, pf in lib.prefabs {
			engine.lighting_apply_shadow(&pf.model)
		}
		engine.lighting_apply_shadow(&p.model)
		for r in nc.remotes { engine.lighting_apply_shadow(&r.p.model) }
		core.entities_draw(&ents)
		if !optic_ads { player.player_draw(&p) }
		for r in nc.remotes { player.player_draw(r.p) }
		engine.lighting_shadow_end()
		for _, pf in lib.prefabs {
			engine.lighting_apply(&pf.model)
		}
		engine.lighting_apply(&p.model)
		for r in nc.remotes { engine.lighting_apply(&r.p.model) }
		engine.lighting_commit_shadow()

		rl.BeginDrawing()
		rl.ClearBackground(config.C_SKY_HORIZON)
		draw_sky(&cam)
		rl.BeginMode3D(cam.cam)
		core.entities_draw(&ents)
		if !optic_ads { player.player_draw(&p) }
		for r in nc.remotes { player.player_draw(r.p) }
		if grip_debug { player.player_draw_grip_debug(&p) }
		rl.EndMode3D()
		if !engine.ui_any_modal(&ui) {
			draw_interact_prompt(&cam, &interact)
			draw_crosshair(&cam, &p)
			game.draw_sight_reticle(&p, &cam)
		}
		draw_hud(&p)
		draw_net_status(&nc)
		engine.ui_draw(&ui)
		rl.EndDrawing()

		frame += 1
		if have_shot && frame >= 90 {
			rl.TakeScreenshot(shot_cs)
			break
		}
	}

	if ammo, ok := objects.pickup_ammo(p.right_hand); ok {
		fmt.printfln("ceto: exit pos=(%.1f, %.1f, %.1f) motion=%v ammo=%.0f", p.position.x, p.position.y, p.position.z, p.anim.motion, ammo)
	} else {
		fmt.printfln("ceto: exit pos=(%.1f, %.1f, %.1f) motion=%v", p.position.x, p.position.y, p.position.z, p.anim.motion)
	}
}

@(private)
drop_held_item :: proc(p: ^player.Player, ents: ^core.Entities, terrain: core.Terrain_Query) {
	item := player.player_drop(p, .Right)
	if item == nil { item = player.player_drop(p, .Left) }
	if item == nil { return }
	fwd := rl.Vector3{engine.sin_f(p.yaw), 0, engine.cos_f(p.yaw)}
	px := p.position.x + fwd.x * 1.3
	pz := p.position.z + fwd.z * 1.3
	gh := core.terrain_height_at(terrain, px, pz)
	item.parent = nil
	item.transform = core.Transform{position = {px, gh, pz}, rotation = core.quat_from_yaw(p.yaw), scale = 1}
	core.entities_add(ents, item)
}

@(private)
draw_interact_prompt :: proc(cam: ^engine.ThirdPersonCamera, st: ^game.Interact_State) {
	if !st.has_target || st.target == nil {
		return
	}
	wt := core.object_world_transform(st.target)
	world := wt.position + rl.Vector3{0, st.offset, 0}
	sp := rl.GetWorldToScreen(world, cam.cam)
	if sp.x < 0 || sp.x > f32(config.WINDOW_W) || sp.y < 0 || sp.y > f32(config.WINDOW_H) {
		return
	}
	text := fmt.ctprintf("PRESS %s TO %s", engine.action_label(.Interact), st.verb)
	w := rl.MeasureText(text, 22)
	rl.DrawText(text, c.int(sp.x) - w / 2 + 2, c.int(sp.y) + 2, 22, config.C_UI_SHADOW)
	rl.DrawText(text, c.int(sp.x) - w / 2, c.int(sp.y), 22, config.C_UI_TEXT)
}

@(private)
draw_net_status :: proc(nc: ^game.Net_Client) {
	text: cstring = nil
	switch nc.state {
	case .Connecting: text = "CONNECTING..."
	case .Connected:  text = fmt.ctprintf("ONLINE  player #%d  (%d remote)", nc.my_id, len(nc.remotes))
	case .Disconnected:
	}
	if text != nil {
		rl.DrawText(text, 10, 62, 18, config.C_UI_TEXT)
	}
}

// Four ticks that open up with movement and recoil; hidden while looking down the sights.
@(private)
draw_crosshair :: proc(cam: ^engine.ThirdPersonCamera, p: ^player.Player) {
	if cam.sights > 0.3 || cam.free_look { return }
	cx, cy := f32(config.WINDOW_W) * 0.5, f32(config.WINDOW_H) * 0.5
	if !player.player_armed(p) {
		rl.DrawCircleV({cx, cy}, 2, config.C_UI_TEXT)
		return
	}
	spd := rl.Vector3Length({p.velocity.x, 0, p.velocity.z})
	gap := (5 + spd * 2.2 + p.recoil * 90) * (1 - 0.45 * cam.aim)
	if !p.grounded { gap += 12 }
	for d in ([4]rl.Vector2{{1, 0}, {-1, 0}, {0, 1}, {0, -1}}) {
		a := rl.Vector2{cx, cy} + d * gap
		rl.DrawLineEx(a, a + d * 7, 3, config.C_UI_SHADOW)
		rl.DrawLineEx(a, a + d * 7, 1.5, config.C_UI_TEXT)
	}
}

@(private)
draw_sky :: proc(cam: ^engine.ThirdPersonCamera) {
	// vertical sky gradient (zenith -> horizon haze)
	rl.DrawRectangleGradientV(0, 0, config.WINDOW_W, config.WINDOW_H, config.C_SKY_ZENITH, config.C_SKY_HORIZON)

	// visible sun: project the sun direction into screen space and draw a disc + halo
	sun := rl.Vector3Normalize(rl.Vector3{config.SUN_DIR[0], config.SUN_DIR[1], config.SUN_DIR[2]})
	far_pt := cam.cam.position + sun * 10000.0
	sp := rl.GetWorldToScreen(far_pt, cam.cam)
	if sp.x > -150 && sp.x < f32(config.WINDOW_W) + 150 && sp.y > -150 && sp.y < f32(config.WINDOW_H) + 150 {
		rl.DrawCircleGradient(sp, 120, config.C_SUN_GLOW, rl.Color{255, 240, 200, 0})
		rl.DrawCircleV(sp, 24, config.C_SUN_CORE)
	}
}

@(private)
draw_hud :: proc(p: ^player.Player) {
	rl.DrawFPS(10, 10)
	pos := fmt.ctprintf("pos  %.1f  %.1f  %.1f", p.position.x, p.position.y, p.position.z)
	rl.DrawText(pos, 10, 38, 18, config.C_UI_TEXT)
	help := cstring("WASD   Shift sprint   Ctrl walk   Space jump/climb   C crouch   Z prone   LMB fire/punch   RMB aim (tap: sights)   R reload   F use   G drop   Alt look   Esc menu")
	rl.DrawText(help, 10, config.WINDOW_H - 24, 14, config.C_UI_TEXT)
}
