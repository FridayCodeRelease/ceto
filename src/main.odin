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
import "core:strings"
import "core:c"

import "config"
import "engine"
import "core"
import "game"
import "game/fx"
import "game/player"
import "game/objects"
import "game/vehicle"
import "game/inventory"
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

	engine.ui_fonts_load()
	defer engine.ui_fonts_unload()
	defer game.thumbs_unload()
	defer game.reticle_unload()
	game.catalog_load()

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
	vehicle.vehicle_register(&reg)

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

	world := core.World{reg = &reg, lib = &lib, ents = &ents, terrain = terrain}
	core.hit_scene.terrain = terrain
	core.hit_scene.ents = &ents
	inventory.world = &world
	inventory.settle_world(&ents)
	test_level := level == "testbed" // the spawn tool and free ammunition are for practice only
	inventory.rules.infinite_ammo = test_level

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
	//   CETO_EQUIP=item.ak47,item.sight_dot  give these, in order (guns first, then what fits)
	//   CETO_SIGHTS=1                        start looking down the sights
	if eq := os.get_env_alloc("CETO_EQUIP", context.allocator); len(eq) > 0 {
		rest := string(eq)
		for name in strings.split_iterator(&rest, ",") {
			if o := core.world_spawn(&world, name, core.transform_identity()); o != nil { inventory.take(&p, o) }
		}
		p.active, p.select_t = p.select, 0
		player.player_gear_set(&p, .None, nil) // refresh the hands at once
	}
	controls: game.Controls
	game.controls_init(&controls)
	if len(os.get_env_alloc("CETO_SIGHTS", context.allocator)) > 0 {
		controls.want_sights = true
	}

	if len(os.get_env_alloc("CETO_SWIM", context.allocator)) > 0 { p.swimming = true }
	// CETO_VEHICLE=vehicle.boat[,drive]  spawn a vehicle in front of the spawn; `drive` seats us
	if vv := os.get_env_alloc("CETO_VEHICLE", context.allocator); len(vv) > 0 {
		req := string(vv)
		name := req
		drive := false
		if i := strings.index_byte(req, ','); i >= 0 {
			name = req[:i]
			drive = strings.contains(req[i + 1:], "drive")
		}
		at := p.position + rl.Vector3{engine.sin_f(p.yaw) * 4.0, 0, engine.cos_f(p.yaw) * 4.0}
		if o := core.world_spawn(&world, name, core.Transform{position = at, rotation = core.quat_from_yaw(p.yaw), scale = 1}); o != nil && drive {
			vehicle.vehicle_enter(o, &p)
		}
	}

	cam: engine.ThirdPersonCamera
	// camera sits behind the player: looking along the player's facing (yaw + PI)
	engine.camera_init(&cam, p.position, p.yaw + engine.PI)
	if yv := os.get_env_alloc("CETO_YAW", context.allocator); len(yv) > 0 {
		if v, ok := strconv.parse_f64(string(yv)); ok { cam.yaw += f32(v) }
	}
	// dev hook: CETO_PITCH=<rad> starts the camera looking up/down (screenshot aim tests)
	if pv := os.get_env_alloc("CETO_PITCH", context.allocator); len(pv) > 0 {
		if v, ok := strconv.parse_f64(string(pv)); ok { cam.pitch = f32(v) }
	}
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
	game.ui_state_init(&ui_state, &ui, &p, &world, &controls, map_path, terrain_world_size)
	defer game.ui_state_destroy(&ui_state)

	// dev hook: CETO_UI=map|inventory opens a panel for headless screenshots
	if ui_req := os.get_env_alloc("CETO_UI", context.allocator); len(ui_req) > 0 {
		switch string(ui_req) {
		case "map":       game.ui_state_toggle_map(&ui_state)
		case "inventory": game.ui_state_toggle_inventory(&ui_state)
		case "spawn":     game.ui_state_toggle_spawn(&ui_state)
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
	game.net_client_track(&nc, &ents, level = true)
	// dev hook: CETO_SERVER=ip:port auto-connects on startup
	if srv := os.get_env_alloc("CETO_SERVER", context.allocator); len(srv) > 0 {
		game.net_client_connect(&nc, string(srv))
	}
	// Dev helpers: CETO_SHOT renders one frame to a file then quits;
	// CETO_AUTORUN drives synthetic forward/run input for headless testing.
	shot_path := os.get_env_alloc("CETO_SHOT", context.allocator)
	have_shot := len(shot_path) > 0
	shot_cs := fmt.caprintf("%s", shot_path)
	auto_run := len(os.get_env_alloc("CETO_AUTORUN", context.allocator)) > 0
	// CETO_STEP pretends every frame took 1/60 s, CETO_FRAME=<n> picks the frame for CETO_SHOT
	step_dev := len(os.get_env_alloc("CETO_STEP", context.allocator)) > 0
	shot_frame := 90
	if fv := os.get_env_alloc("CETO_FRAME", context.allocator); len(fv) > 0 { shot_frame, _ = strconv.parse_int(fv) }
	aim_dev := len(os.get_env_alloc("CETO_AIM", context.allocator)) > 0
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
		if aim_dev { inp.secondary_down = true; inp.secondary_pressed = frame == 1 } // CETO_AIM: shoulder the gun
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
		if inp.spawn_pressed && test_level { game.ui_state_toggle_spawn(&ui_state) }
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
		frame_dt := f32(1.0 / 60) if step_dev else rl.GetFrameTime()
		if !effective_captured {
			inp = {} // a menu is open: the character stands still
			if auto_run { inp.move = {0, 1} }
		}
		game.controls_fit(&p)
		game.controls_update(&controls, &p, &cam, inp, frame_dt)

		steps, alpha := engine.clock_advance(&clk, frame_dt)
		body_buf: [sim.STATE_PLAYERS_MAX]sim.Body
		bodies := game.net_client_bodies(&nc, body_buf[:])
		for _ in 0 ..< steps {
			if p.vehicle_obj == nil {
				player.player_update(&p, &cam, terrain, bodies, inp, config.FIXED_DT)
			}
			vehicle.vehicles_step(&ents, terrain, config.FIXED_DT)
		}
		vehicle.vehicles_sync_riders(&ents)
		core.entities_update(&ents, frame_dt)
		engine.audio_update()
		game.interaction_update(&interact, &p, &ents, inp)
		if inp.drop_pressed { inventory.drop(&p, p.right_hand) }
		// ---- multiplayer: push local mutations first, then apply authority ----
		if nc.state == .Connected {
			game.net_client_sync_entities(&nc, &world, &p)
		}
		game.net_client_poll(&nc, frame_dt, &world, &p)
		if nc.state == .Connected {
			game.net_client_send_input(&nc, &p)
			game.net_client_reconcile_local(&nc, &p)
		}
		game.net_client_update_remotes(&nc, frame_dt)
		player.player_interpolate(&p, alpha)
		player.player_evaluate_pose(&p, frame_dt)
		game.controls_camera(&controls, &p, &cam, frame_dt)
		for r in nc.remotes { player.player_evaluate_pose(r.p, frame_dt) }
		shooters := make([dynamic]^player.Player, context.temp_allocator)
		append(&shooters, &p)
		for r in nc.remotes { append(&shooters, r.p) }
		game.controls_bodies(shooters[:])
		core.entities_sweep(&ents)
		engine.lighting_update(cam.cam.position)
		engine.audio_set_listener(cam.cam.position)
		engine.ui_begin(&ui, frame_dt)
		engine.ui_update(&ui)

		// ---- shadow-map pass: render casters from the sun's view ----
		engine.lighting_shadow_begin(p.render_pos)
		for _, pf in lib.prefabs {
			engine.lighting_apply_shadow(&pf.model)
		}
		engine.lighting_apply_shadow(&p.model)
		for r in nc.remotes { engine.lighting_apply_shadow(&r.p.model) }
		core.entities_draw(&ents)
		player.player_draw(&p)
		for r in nc.remotes { player.player_draw(r.p) }
		engine.lighting_shadow_end()
		for _, pf in lib.prefabs {
			engine.lighting_apply(&pf.model)
		}
		engine.lighting_apply(&p.model)
		for r in nc.remotes { engine.lighting_apply(&r.p.model) }
		engine.lighting_commit_shadow()

		// ---- a magnified scope sees the world through its own camera ----
		lens := game.lens_of(&p, &cam)
		if lens.ok && lens.zoom > 1 {
			rl.BeginTextureMode(game.scope_target())
			draw_world(game.scope_camera(lens, &controls, &cam), &ents, &p, &nc, game.SCOPE_PX, game.SCOPE_PX, through_scope = true)
			rl.EndTextureMode()
		}

		rl.BeginDrawing()
		draw_world(cam.cam, &ents, &p, &nc, rl.GetScreenWidth(), rl.GetScreenHeight(), through_scope = false)
		if grip_debug { rl.BeginMode3D(cam.cam); player.player_draw_grip_debug(&p); rl.EndMode3D() }
		if !engine.ui_any_modal(&ui) {
			game.draw_sight_reticle(lens, &cam)
			draw_interact_prompt(&cam, &interact)
			game.hud_draw(&controls, &p, &cam)
		}
		draw_debug(&p, test_level)
		draw_net_status(&nc)
		engine.ui_draw(&ui)
		rl.EndDrawing()

		free_all(context.temp_allocator)
		frame += 1
		if have_shot && frame >= shot_frame {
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

// One view of the world. Through a scope your own gun and arms are not in the picture.
@(private)
draw_world :: proc(view: rl.Camera3D, ents: ^core.Entities, p: ^player.Player, nc: ^game.Net_Client, w, h: c.int, through_scope: bool) {
	rl.ClearBackground(config.C_SKY_HORIZON)
	draw_sky(view, w, h)
	rl.BeginMode3D(view)
	for o in ents.items {
		if through_scope && o.parent != nil {
			root := o
			for root.parent != nil { root = root.parent }
			if root == &p.anchor && o.classname != fx.FX_TRACER { continue }
		}
		core.object_draw(o)
	}
	if !through_scope { player.player_draw(p) }
	for r in nc.remotes { player.player_draw(r.p) }
	rl.EndMode3D()
}

@(private)
draw_interact_prompt :: proc(cam: ^engine.ThirdPersonCamera, st: ^game.Interact_State) {
	if !st.has_target || st.target == nil {
		return
	}
	wt := core.object_world_transform(st.target)
	world := wt.position + rl.Vector3{0, st.offset, 0}
	sp := rl.GetWorldToScreen(world, cam.cam)
	if sp.x < 0 || sp.x > f32(rl.GetScreenWidth()) || sp.y < 0 || sp.y > f32(rl.GetScreenHeight()) {
		return
	}
	text := fmt.ctprintf("[%s]  %s  %s", engine.action_label(.Interact), st.verb, st.name)
	engine.ui_label(text, sp.x, sp.y, 19 * f32(rl.GetScreenHeight()) / 720, config.C_UI_TEXT, .Center)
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
		engine.ui_label(text, 10, 46, 15, config.C_UI_TEXT)
	}
}

@(private)
draw_sky :: proc(view: rl.Camera3D, w, h: c.int) {
	// vertical sky gradient (zenith -> horizon haze)
	rl.DrawRectangleGradientV(0, 0, w, h, config.C_SKY_ZENITH, config.C_SKY_HORIZON)

	// visible sun: project the sun direction into screen space and draw a disc + halo
	sun := rl.Vector3Normalize(rl.Vector3{config.SUN_DIR[0], config.SUN_DIR[1], config.SUN_DIR[2]})
	if rl.Vector3DotProduct(sun, rl.Vector3Normalize(view.target - view.position)) <= 0 { return } // behind us
	sp := rl.GetWorldToScreenEx(view.position + sun * 10000.0, view, w, h)
	size := engine.tan_f(config.CAM_FOV * 0.5 * engine.DEG2RAD) / engine.tan_f(view.fovy * 0.5 * engine.DEG2RAD) * f32(h) / 720
	if sp.x > -150 * size && sp.x < f32(w) + 150 * size && sp.y > -150 * size && sp.y < f32(h) + 150 * size {
		rl.DrawCircleGradient(sp, 120 * size, config.C_SUN_GLOW, rl.Color{255, 240, 200, 0})
		rl.DrawCircleV(sp, 24 * size, config.C_SUN_CORE)
	}
}

// Small print for development: frame rate, position, keys.
@(private)
draw_debug :: proc(p: ^player.Player, test_level: bool) {
	s := f32(rl.GetScreenHeight()) / 720
	dim := rl.Color{238, 240, 238, 130}
	engine.ui_label(fmt.ctprintf("%d fps    %.1f  %.1f  %.1f", rl.GetFPS(), p.position.x, p.position.y, p.position.z), 10 * s, 6 * s, 13 * s, dim)
	help := cstring("Tab inventory   1-5 weapons   X holster   B fire mode   Q/E peek   PgUp/PgDn zero   G drop") if !test_level else cstring("Tab inventory   , spawn tool   1-5 weapons   X holster   B fire mode   Q/E peek   PgUp/PgDn zero   G drop")
	engine.ui_label(help, 10 * s, 24 * s, 12 * s, dim)
}
