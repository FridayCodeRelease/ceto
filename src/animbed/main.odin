// ceto-animbed — the animation test bed.
//
// Drives the REAL player code (same sim step, same animation graph, same IK the game uses)
// through scripted shooter sequences — strafing, stop/starts, jump, punch on the move, gun
// carry/aim, ledges, body collisions — and measures every rendered frame:
//
//   slide   planted-foot speed over the ground (cm/s, mean)      skating
//   float   lowest foot above the ground while grounded (cm, worst)
//   sink    deepest foot below the ground (cm, worst)
//   glide   frames travelling > 1 m/s with the legs not moving
//   pop     largest single-frame jump of a hip/hand/foot relative to the body (cm)
//   elbow   how far the right elbow points out sideways (deg; 90 = straight out) with a gun
//   grip    worst hand-to-weapon-grip distance (mm)
//   bone    worst bone stretch (%)
//
//   ./ceto-animbed                 run everything, print the table, exit 1 on a failure
//   ./ceto-animbed jump            only scenarios whose name contains "jump"
//   ./ceto-animbed gun --strip out write a filmstrip PNG per scenario into out/
//   ./ceto-animbed jog_stop --trace  per-frame feet: heights (cm), slide (cm/s), lock state
//   ./ceto-animbed ledge --strip out --from 0.6 --every 2   strip: start (s) and frames per tile
//   add --game to a strip or --watch to look through the game's own camera
//   ./ceto-animbed --watch         play the sequences in a window, on a loop
package main

import rl "vendor:raylib"
import rlgl "vendor:raylib/rlgl"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:strconv"
import "core:time"

import config "../config"
import engine "../engine"
import core "../core"
import player "../game/player"
import objects "../game/objects"
import fx "../game/fx"
import vehicle "../game/vehicle"
import island "../world/island"

DT :: f32(1.0 / 60.0)

Gait :: enum { Jog, Walk, Sprint }

// One stretch of input. Mouse: `turn`/`tilt` are radians per second.
Seg :: struct {
	secs:   f32,
	move:   [2]f32, // x right, y forward
	gait:   Gait,
	turn:   f32,
	tilt:   f32,
	jump, punch, fire, reload, crouch, prone, impact: bool, // pressed on the segment's first frame
	aim, ads: bool, // held for the segment
}

Item :: enum { None, Gun, Flag }

Scenario :: struct {
	name:  string,
	item:  Item,
	pos:   [2]f32,
	other: [2]f32, // second player, relative to the start (0,0 = none)
	mantle: bool,  // must finish standing on the platform
	segs:  []Seg,
}

Metrics :: struct {
	slide_sum:  f32,
	slide_n:    int,
	float_max:  f32,
	sink_max:   f32,
	glide:      int,
	pop_max:    f32,
	pop_what:   string,
	pop_time:   f32,
	elbow_max:  f32,
	grip_max:   f32,
	bone_max:   f32,
	speed_max:  f32,
	min_gap:    f32,
	end_speed:  f32,
	end:        rl.Vector3,
}

Bones :: struct { hips, ltoe, rtoe, lfoot, rfoot, lhand, rhand, rarm, larm, relbow, lelbow, lknee, rknee: int }

B: Bones
trace: bool
game_view: bool
eval_ns, eval_n: i64
strip_from: f32
strip_every: int

find :: proc(p: ^player.Player, n: string) -> int { return engine.pose_find_bone(&p.pose, strings.concatenate({"mixamorig:", n}, context.temp_allocator)) }

bones_init :: proc(p: ^player.Player) {
	B = {
		hips = find(p, "Hips"), ltoe = find(p, "LeftToeBase"), rtoe = find(p, "RightToeBase"),
		lfoot = find(p, "LeftFoot"), rfoot = find(p, "RightFoot"), lhand = find(p, "LeftHand"), rhand = find(p, "RightHand"),
		rarm = find(p, "RightArm"), larm = find(p, "LeftArm"), relbow = find(p, "RightForeArm"), lelbow = find(p, "LeftForeArm"),
		lknee = find(p, "LeftLeg"), rknee = find(p, "RightLeg"),
	}
}

World :: struct {
	reg: core.Registry, lib: core.Prefab_Library, ents: core.Entities,
	terrain: core.Terrain_Query,
	gun, flag: ^core.Object,
}

bed_level := "testbed"

world_init :: proc(w: ^World) {
	core.registry_init(&w.reg)
	island.island_register(&w.reg)
	fx.fx_register(&w.reg)
	objects.prop_register(&w.reg)
	objects.floater_register(&w.reg)
	objects.spawn_player_register(&w.reg)
	objects.pickup_register(&w.reg)
	vehicle.vehicle_register(&w.reg)
	core.prefab_library_init(&w.lib)
	core.entities_init(&w.ents)
	core.world_spawn_file(&w.reg, &w.lib, &w.ents, core.world_manifest_path(bed_level))
	defer { core.hit_scene.terrain = w.terrain; core.hit_scene.ents = &w.ents }
	for o in w.ents.items {
		if o.classname == "terrain.island" || o.classname == "terrain.heightfield" {
			w.terrain = island.island_terrain_query((^island.Island)(o.payload))
		}
		if o.prefab != nil && o.prefab.name == "item.ak47" { w.gun = o }
		else if w.gun == nil && o.prefab != nil && core.prefab_two_handed(o.prefab) { w.gun = o }
		if o.prefab != nil && o.prefab.name == "item.flag" { w.flag = o }
	}
}

joint_world :: proc(p: ^player.Player, i: int) -> rl.Vector3 {
	return bed_pos(p) + core.quat_rotate(core.quat_from_yaw(p.yaw), p.pose.joints[i].translation)
}

Strip :: struct { tile, sheet: rl.RenderTexture2D }
TILE_W: i32 = 300
TILE_H: i32 = 340

draw_scene :: proc(w: ^World, p, other: ^player.Player, cam: rl.Camera3D, held: ^core.Object) {
	rl.ClearBackground(config.C_SKY_HORIZON)
	engine.lighting_update(cam.position)
	rl.BeginMode3D(cam)
	for o in w.ents.items { core.object_draw(o) }
	rl.DrawGrid(60, 0.5)
	player.player_draw(p)
	if other != nil { player.player_draw(other) }
	rl.EndMode3D()
}

bed_camera :: proc(p: ^player.Player, front, behind: bool) -> rl.Camera3D {
	c := bed_pos(p) + rl.Vector3{0, 0.95, 0}
	side := rl.Vector3{-2.5, 0.35, 1.0} if !front else rl.Vector3{-0.75, 0.35, 2.6}
	if behind { side = {-2.6, 1.0, -1.6} if !front else {1.9, 1.3, -2.3} } // keeps walls out of the way
	return rl.Camera3D{position = c + side, target = c, up = {0, 1, 0}, fovy = 45, projection = .PERSPECTIVE}
}

run :: proc(w: ^World, s: Scenario, strip_dir: string, watch: bool) -> (m: Metrics) {
	p := new(player.Player); defer free(p)
	if !player.player_load(p) { fmt.eprintln("animbed: no player model"); os.exit(2) }
	defer player.player_unload(p)
	bones_init(p)
	start := s.pos if s.pos != {0, 0} else [2]f32{-40, -40} // open flat ground
	player.player_spawn(p, w.terrain, start.x, start.y, 0)
	p.is_local = true
	other: ^player.Player
	if s.other != {0, 0} {
		other = new(player.Player)
		player.player_load(other)
		player.player_spawn(other, w.terrain, start.x + s.other.x, start.y + s.other.y, engine.PI)
	}
	defer if other != nil { player.player_unload(other); free(other) }

	held: ^core.Object
	switch s.item { case .None: case .Gun: held = w.gun; case .Flag: held = w.flag }
	held_home: core.Transform
	if held != nil {
		held_home = held.transform
		player.player_take(p, held, .Right, core.object_net_hold(held))
		objects.pickup_reload(held)
	}
	defer if held != nil { player.player_forget_item(p, held); held.parent = nil; held.transform = held_home }

	cam: engine.ThirdPersonCamera
	engine.camera_init(&cam, p.position, engine.PI)
	total: f32
	for g in s.segs { total += g.secs }
	SETTLE :: 45
	frames := int(total * 60) + SETTLE
	strip: Strip
	if strip_dir != "" {
		strip.tile = rl.LoadRenderTexture(TILE_W, TILE_H)
		strip.sheet = rl.LoadRenderTexture(TILE_W * 10, TILE_H * 2)
	}
	bind: [128]f32
	for i in 0 ..< len(p.pose.joints) {
		par := int(p.pose.bones[i].parent)
		if par >= 0 { bind[i] = rl.Vector3Distance(p.model.skeleton.bindPose[i].translation, p.model.skeleton.bindPose[par].translation) }
	}

	m.min_gap = 99
	prev, rel_prev: [7]rl.Vector3
	names := [7]string{"hips", "Ltoe", "Rtoe", "Lfoot", "Rfoot", "Lhand", "Rhand"}
	shown := 0
	slow_t: f32 // seconds of slow movement on the ground
	up_t: f32 = 1 // seconds since last prone or climbing
	for f in -SETTLE ..< int(total * 60) {
		seg: Seg
		first := false
		t := f32(0)
		for g in s.segs {
			n := int(g.secs * 60)
			if f >= 0 && f < int(t * 60 + 0.5) + n { seg = g; first = f == int(t * 60 + 0.5); break }
			t += g.secs
		}
		bed_step(p, other, &cam, w.terrain, held, seg, first)
		tick := time.tick_now()
		player.player_evaluate_pose(p, DT)
		eval_ns += i64(time.tick_since(tick)); eval_n += 1
		bed_camera_step(p, &cam)
		if other != nil { player.player_evaluate_pose(other, DT) }

		if f == 0 && watch { fmt.println("  ", s.name) }
		if f >= -1 {
			ids := [7]int{B.hips, B.ltoe, B.rtoe, B.lfoot, B.rfoot, B.lhand, B.rhand}
			cur, rel: [7]rl.Vector3
			for id, k in ids { cur[k] = joint_world(p, id); rel[k] = p.pose.joints[id].translation }
			hspd := rl.Vector3Length({p.velocity.x, 0, p.velocity.z})
			m.speed_max = max(m.speed_max, hspd)
			m.end_speed = hspd
			m.end = p.position
			if other != nil { m.min_gap = min(m.min_gap, rl.Vector3Length((p.position - other.position) * {1, 0, 1})) }
			if f >= 0 {
				upright := p.stance != .Prone && !bed_climbing(p)
				up_t = up_t + DT if upright else 0
				upright = upright && up_t > 0.35 // getting up moves the feet by design
				slow_t = slow_t + DT if p.grounded && hspd < 2 else 0
				lowest: f32 = 99
				legs: f32
				for k in 1 ..= 2 {
					h := cur[k].y - core.terrain_height_at(w.terrain, cur[k].x, cur[k].z)
					ankle := cur[k + 2].y - core.terrain_height_at(w.terrain, cur[k + 2].x, cur[k + 2].z) - 0.112
					low := min(h, ankle)
					lowest = min(lowest, low)
					d := (cur[k] - prev[k]) * {1, 0, 1}
					legs = max(legs, rl.Vector3Distance(rel[k], rel_prev[k]))
					if upright && p.grounded {
						if h < 0.02 { m.slide_sum += rl.Vector3Length(d) * 60; m.slide_n += 1 }
						m.sink_max = max(m.sink_max, -low)
					}
				}
				if trace {
					fmt.printf("%.3f v%5.2f %v/%v ph%.2f", f32(f) / 60, hspd, p.anim.motion, p.anim.heading, p.anim.phase)
					for h, k in ([2]player.Hand{.Left, .Right}) {
						ft := p.feet[h]
						state := "step" if ft.stepping > 0 else ("LOCK" if ft.locked else "free")
						gh := core.terrain_height_at(w.terrain, cur[k + 1].x, cur[k + 1].z)
						fmt.printf(" | %v %s toe%5.1f ank%5.1f slide%5.0f err%5.1f", h, state, (cur[k + 1].y - gh) * 100, (cur[k + 3].y - gh) * 100 - 11.2, rl.Vector3Length((cur[k + 1] - prev[k + 1]) * {1, 0, 1}) * 6000, rl.Vector3Length((ft.at - ft.last_src) * {1, 0, 1}) * 100)
					}
					fmt.println()
				}
				// running has a real flight phase; only slow movement must keep a foot down
				if upright && slow_t > 0.15 { m.float_max = max(m.float_max, lowest) }
				if upright && p.grounded && hspd > 1.0 && legs < 0.004 { m.glide += 1 }
				for k in 0 ..< 7 {
					d := rl.Vector3Distance(rel[k], rel_prev[k]) 
					if d > m.pop_max { m.pop_max = d; m.pop_what = names[k]; m.pop_time = f32(f) / 60 }
				}
				for i in 0 ..< len(p.pose.joints) {
					par := int(p.pose.bones[i].parent)
					if par < 0 || bind[i] < 0.03 || game_view { continue } // the sights view hides the head
					l := rl.Vector3Distance(p.pose.joints[i].translation, p.pose.joints[par].translation)
					m.bone_max = max(m.bone_max, abs(l - bind[i]) / bind[i])
				}
				if s.item == .Gun && p.stance != .Prone && !bed_climbing(p) && p.weapon.clip == 0 { // reload clips are authored
					j := p.pose.joints
					out := rl.Vector3Normalize(j[B.rarm].translation - j[B.larm].translation)
					ua := rl.Vector3Normalize(j[B.relbow].translation - j[B.rarm].translation)
					m.elbow_max = max(m.elbow_max, 90 - engine.acos_f(clamp(rl.Vector3DotProduct(out, ua), -1, 1)) * engine.RAD2DEG)
				}
				if s.item == .Gun && !bed_climbing(p) {
					wt := core.object_world_transform(held)
					for left in ([2]bool{false, true}) {
						if left && bed_support_free(p) { continue }
						sock := core.transform_compose(wt, core.prefab_grip_socket(held.prefab, left).transform)
						off := joint_world(p, B.lhand if left else B.rhand) - sock.position
						if left { // sliding back along the handguard is fine, leaving it is not
							barrel := core.quat_rotate(wt.rotation, {0, 0, 1})
							off -= barrel * clamp(rl.Vector3DotProduct(off, barrel), -0.35, 0)
						}
						m.grip_max = max(m.grip_max, rl.Vector3Length(off))
					}
				}
			}
			prev = cur; rel_prev = rel
		}

		if strip_dir != "" && f >= 0 {
			step := strip_every if strip_every > 0 else max(1, int(total * 60) / 10)
			f0 := int(strip_from * 60)
			if f >= f0 && (f - f0) % step == 0 && shown < 10 {
				for view in 0 ..< 2 {
					rl.BeginTextureMode(strip.tile)
					draw_scene(w, p, other, cam.cam if game_view else bed_camera(p, view == 1, s.mantle), held)
					rl.DrawText(fmt.ctprintf("%.2fs", f32(f) / 60), 8, 8, 20, rl.BLACK)
					rl.EndTextureMode()
					rl.BeginTextureMode(strip.sheet)
					rl.DrawTextureRec(strip.tile.texture, rl.Rectangle{0, 0, f32(TILE_W), -f32(TILE_H)}, {f32(i32(shown) * TILE_W), f32(i32(view) * TILE_H)}, rl.WHITE)
					rl.EndTextureMode()
				}
				shown += 1
			}
		}
		if watch {
			if rl.WindowShouldClose() { os.exit(0) }
			rl.BeginDrawing()
			draw_scene(w, p, other, cam.cam if game_view else bed_camera(p, false, s.mantle), held)
			rl.DrawText(fmt.ctprintf("%s", s.name), 20, 20, 30, rl.BLACK)
			rl.EndDrawing()
		}
		free_all(context.temp_allocator)
	}
	if strip_dir != "" {
		img := rl.LoadImageFromTexture(strip.sheet.texture)
		rl.ImageFlipVertical(&img)
		rl.ExportImage(img, fmt.ctprintf("%s/%s.png", strip_dir, s.name))
		rl.UnloadImage(img)
		rl.UnloadRenderTexture(strip.tile)
		rl.UnloadRenderTexture(strip.sheet)
	}
	return
}

main :: proc() {
	filter, strip_dir, net_addr, sea_addr: string
	watch, guns := false, false
	for i := 1; i < len(os.args); i += 1 {
		switch os.args[i] {
		case "--watch": watch = true
		case "--guns": guns = true
		case "--sea": sea_addr = "127.0.0.1:27015" if i + 1 >= len(os.args) else os.args[i + 1]; i += 1
		case "--net": net_addr = "127.0.0.1:27015" if i + 1 >= len(os.args) else os.args[i + 1]; i += 1
		case "--trace": trace = true
		case "--game": game_view = true; TILE_W, TILE_H = 640, 360
		case "--from": i += 1; v, _ := strconv.parse_f64(os.args[i]); strip_from = f32(v)
		case "--every": i += 1; strip_every, _ = strconv.parse_int(os.args[i])
		case "--strip": i += 1; strip_dir = os.args[i]
		case: filter = os.args[i]
		}
	}
	rl.SetTraceLogLevel(.ERROR)
	if !watch { rl.SetConfigFlags({.WINDOW_HIDDEN}) } else { rl.SetConfigFlags({.VSYNC_HINT, .MSAA_4X_HINT}) }
	rl.InitWindow(1100, 700, "ceto animbed")
	if watch { rl.SetTargetFPS(60) }
	rlgl.DisableBackfaceCulling()
	engine.lighting_init()
	if sea_addr != "" { bed_level = "cove"; code := sea_checks(sea_addr); rl.CloseWindow(); os.exit(code) }
	if net_addr != "" { code := net_checks(net_addr); rl.CloseWindow(); os.exit(code) }
	w: World
	world_init(&w)

	if guns { code := gun_checks(&w); rl.CloseWindow(); os.exit(code) }

	fmt.printfln("%-22s %7s %6s %6s %6s %-17s %6s %6s %6s", "scenario", "slide", "float", "sink", "glide", "pop", "elbow", "grip", "bone")
	fails := 0
	for {
		for s in SCENARIOS {
			if filter != "" && !strings.contains(s.name, filter) { continue }
			m := run(&w, s, strip_dir, watch)
			slide := m.slide_sum / f32(max(1, m.slide_n)) * 100
			problems := bed_judge(s, m, slide)
			if problems != "" { fails += 1 }
			pop := fmt.tprintf("%.1f %s@%.2f", m.pop_max * 100, m.pop_what, m.pop_time)
			fmt.printfln("%-22s %7.1f %6.1f %6.1f %6d %-17s %6.0f %6.1f %6.1f  %s", s.name, slide, m.float_max * 100, m.sink_max * 100, m.glide, pop, m.elbow_max, m.grip_max * 1000, m.bone_max * 100, problems if problems != "" else "ok")
		}
		if !watch { break }
	}
	fmt.printfln("%d scenario(s) with problems   (pose + skinning: %.2f ms per character per frame)", fails, f64(eval_ns) / f64(max(1, eval_n)) / 1e6)
	rl.CloseWindow()
	os.exit(1 if fails > 0 else 0)
}
