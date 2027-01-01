// game/player — the third-person avatar.
//
// Split by job:
//   player.odin  state, loading, the fixed sim step, inventory hands, drawing
//   anim.odin    which motion plays: locomotion blend, jump, stop, mantle, action layers
//   legs.odin    foot planting, ground adaptation, pelvis
//   weapon.odin  two-handed weapon carry / aim (both hands solved onto the gun)
//   grip.odin    hand anchors, one-handed items, finger poses
//
// Movement is camera-relative; ground collision is a query against the world's
// Terrain_Query, so the player never knows what kind of terrain it stands on.
package player

import rl "vendor:raylib"
import "core:c"
import "core:fmt"
import "core:strings"

import config "../../config"
import engine "../../engine"
import core "../../core"
import sim "../../sim"

// The asset this code owns (code tree mirrors asset tree).
MODEL_PATH :: "assets/characters/player/player.glb"

Hand :: enum {
	Left,
	Right,
}

// One-shot upper-body actions. Replicated by value, so append only.
Action :: enum u8 {
	None,
	Punch,
	Impact,
	Fire,
	Reload,
}

Player :: struct {
	is_local:    bool, // this client's own avatar (camera-aimed shots); remotes are false
	// ---- kinematic state (written by the sim step or by server snapshots) ----
	position:    rl.Vector3, // feet
	velocity:    rl.Vector3,
	yaw:         f32, // facing, radians (0 = +Z)
	grounded:    bool,
	land_t:      f32,
	stance:      sim.Stance,
	mantle:      sim.Mantle,

	// ---- intent (sent to the server) ----
	stance_wish: sim.Stance,
	wish:        rl.Vector3, // world-space desired move dir from the last step
	gait:        sim.Gait,
	aiming:      bool, // shoulder aim or sights
	sights:      bool, // looking down the sights (local only)
	aim_pitch:   f32,  // radians, + = up
	raise_t:     f32,  // seconds the weapon stays shouldered after firing
	jump_buffer: f32,  // a press just before landing still jumps
	jump_sent:   f32,  // the request is repeated for a few packets in case one is lost

	// ---- actions ----
	action:      Action,
	action_t:    f32,
	action_seq:  u8, // bumped per action so remotes replay each exactly once
	recoil:      f32,
	recoil_vel:  f32,

	// ---- presentation ----
	render_pos:  rl.Vector3, // interpolated between fixed steps; what everyone draws
	last_pos:    rl.Vector3,
	hide_head:   bool, // the camera is inside the helmet
	terrain:     core.Terrain_Query,
	model:       rl.Model,
	clips:       [Clip_Id]engine.Clip,
	// weapon-operation clips (retargeted PUBG humanoid anims, named reload_<stem>/recoil_<cal>)
	weapon_clips: map[string]engine.Clip,
	act_clip:     engine.Clip,
	act_clip_dur: f32,
	act_clip_valid: bool,
	anim:        Anim,
	feet:        [Hand]Foot,
	lip_hold:    f32, // hands pinned to a ledge
	pelvis:      f32, // hips offset for uneven ground
	pelvis_reach: f32, // and to keep pinned feet within reach
	pose:        engine.Skeleton_Pose,
	bone:        Bones,

	arm:         [Hand]Arm_Bones,
	hand_anchor: [Hand]core.Object,
	grip_prefab: [Hand]^core.Prefab,
	grip_weight: [Hand]f32,
	weapon:      Weapon_State,

	// Equipped objects are children of the final animated wrist anchors.
	anchor:      core.Object,
	left_hand:   ^core.Object,
	right_hand:  ^core.Object,
}

player_load :: proc(p: ^Player) -> bool {
	// the player anchor gives held items a parent transform (see player_draw)
	p.anchor = core.Object{classname = "player", payload = p}
	p.left_hand = nil
	p.right_hand = nil

	p.model = rl.LoadModel(MODEL_PATH)
	if p.model.meshCount == 0 {
		return false
	}
	engine.lighting_apply(&p.model)

	// The asset ships a baked paladin texture; draw at full brightness.
	for i in 0 ..< int(p.model.materialCount) {
		p.model.materials[i].maps[rl.MaterialMapIndex.ALBEDO].color = rl.WHITE
	}

	engine.pose_init(&p.pose, p.model)
	grip_init(p)
	bones_find(p)

	cnt: c.int
	anims := rl.LoadModelAnimations(MODEL_PATH, &cnt)
	defer rl.UnloadModelAnimations(anims, cnt)
	for id in Clip_Id {
		for i in 0 ..< int(cnt) {
			if string(cstring(raw_data(anims[i].name[:]))) == CLIP_INFO[id].name {
				p.clips[id] = engine.clip_load(&p.pose, anims[i])
			}
		}
		if p.clips[id].frames == nil {
			rl.TraceLog(.WARNING, "player.glb has no clip '%s'", rl.TextFormat("%s", raw_data(CLIP_INFO[id].name)))
			return false
		}
	}
	// extra weapon-operation clips: anything named reload_* / recoil_*
	p.weapon_clips = make(map[string]engine.Clip)
	for i in 0 ..< int(cnt) {
		name := string(cstring(raw_data(anims[i].name[:])))
		if !has_prefix(name, "reload_") && !has_prefix(name, "recoil_") {
			continue
		}
		p.weapon_clips[strings.clone(name)] = engine.clip_load(&p.pose, anims[i])
	}
	return true
}

player_spawn :: proc(p: ^Player, terrain: core.Terrain_Query, x, z, yaw: f32) {
	p.terrain = terrain
	p.position = rl.Vector3{x, core.terrain_height_at(terrain, x, z), z}
	p.velocity = {}
	p.yaw = yaw
	p.grounded = true
	p.land_t = 1
	p.stance = .Standing
	p.stance_wish = .Standing
	p.mantle = {}
	p.action = .None
	p.render_pos = p.position
	p.last_pos = p.position
	anim_reset(p)
}

// ---- sim bridge ---------------------------------------------------------------
@(private)
adapter_height :: proc(ctx: rawptr, x, z: f32) -> f32 {
	return core.terrain_height_at((^core.Terrain_Query)(ctx)^, x, z)
}

@(private)
adapter_normal_y :: proc(ctx: rawptr, x, z: f32) -> f32 {
	return core.terrain_normal_at((^core.Terrain_Query)(ctx)^, x, z).y
}

player_armed :: proc(p: ^Player) -> bool { return weapon_held(p) != nil }

// player_update advances one fixed simulation step: camera-relative wish -> shared sim step.
// Animation is NOT stepped here; see player_evaluate_pose.
player_update :: proc(p: ^Player, cam: ^engine.ThirdPersonCamera, terrain: core.Terrain_Query, bodies: []sim.Body, inp: engine.Input, dt: f32) {
	p.terrain = terrain
	p.last_pos = p.position
	fwd := engine.camera_forward(cam)
	right := engine.camera_right(cam)
	wish := fwd * inp.move.y + right * inp.move.x
	if rl.Vector3Length(wish) > 1.0 {
		wish = rl.Vector3Normalize(wish)
	}
	p.wish = wish

	// Face where the camera looks (shooter-style). Free look (Alt) leaves the body alone.
	if !cam.free_look {
		target := engine.atan2_f(fwd.x, fwd.z)
		rate := config.PLAYER_AIM_TURN_RATE if p.aiming else config.PLAYER_TURN_RATE
		p.yaw = engine.angle_lerp(p.yaw, target, clamp(rate * dt, 0, 1))
	}
	p.jump_buffer = max(0, p.jump_buffer - dt)
	p.jump_sent = max(0, p.jump_sent - dt)

	procs := sim.Terrain_Procs{ctx = &p.terrain, height_at = adapter_height, normal_y = adapter_normal_y}
	m := sim.Move_State{
		pos      = {p.position.x, p.position.y, p.position.z},
		vel      = {p.velocity.x, p.velocity.y, p.velocity.z},
		yaw      = p.yaw,
		grounded = p.grounded,
		stance   = p.stance,
		land_t   = p.land_t,
		mantle   = p.mantle,
	}
	was_grounded := m.grounded
	sim.move_step(&m, procs, bodies, sim.Move_Input{
		wish_x = wish.x,
		wish_z = wish.z,
		yaw    = p.yaw,
		stance = p.stance_wish,
		gait   = p.gait,
		jump   = p.jump_buffer > 0,
		aiming = p.aiming,
		armed  = player_armed(p),
	}, dt)
	if was_grounded && !m.grounded && p.jump_buffer > 0 {
		p.jump_buffer = 0
		p.jump_sent = 0.05
	}
	p.position = {m.pos.x, m.pos.y, m.pos.z}
	p.velocity = {m.vel.x, m.vel.y, m.vel.z}
	p.yaw = m.yaw
	p.grounded = m.grounded
	p.stance = m.stance
	p.land_t = m.land_t
	p.mantle = m.mantle
}

// player_interpolate places the drawn body between the last two fixed steps.
player_interpolate :: proc(p: ^Player, alpha: f32) {
	if rl.Vector3Distance(p.last_pos, p.position) > 1.0 { p.last_pos = p.position } // teleport
	p.render_pos = p.last_pos + (p.position - p.last_pos) * alpha
}

// player_apply_net writes server snapshot state into the player's kinematic state.
player_apply_net :: proc(p: ^Player, pos, vel: rl.Vector3, yaw: f32, grounded: bool, stance: sim.Stance, mantle: sim.Mantle) {
	p.position = pos
	p.last_pos = pos
	p.velocity = vel
	p.yaw = yaw
	p.grounded = grounded
	p.stance = stance
	p.mantle = mantle
}

player_body :: proc(p: ^Player) -> sim.Body {
	return sim.Body{pos = {p.position.x, p.position.y, p.position.z}}
}

has_prefix :: proc(s, pre: string) -> bool {
	return len(s) >= len(pre) && s[:len(pre)] == pre
}

// player_action starts a one-shot upper-body action. Firing may interrupt itself.
player_action :: proc(p: ^Player, a: Action) -> bool {
	if p.mantle.phase != .None { return false }
	if p.action != .None && !(a == .Fire && p.action == .Fire) && a != .Impact { return false }
	p.action = a
	p.action_t = 0
	p.action_seq += 1
	p.act_clip_valid = false
	p.anim.use_ext = false
	gun := p.right_hand
	if gun != nil && gun.prefab != nil && (a == .Reload || a == .Fire) {
		name := ""
		dur: f32 = 0
		switch a {
		case .Reload:
			name = fmt.aprintf("reload_%s", core.prefab_stem(gun.prefab.name))
			dur = core.object_param_f32(gun, "reload_time", 0)
		case .Fire:
			if rc := core.object_param(gun, "recoil_clip", ""); len(rc) > 0 {
				name = rc
				dur = core.object_param_f32(gun, "recoil_time", 0)
			}
		case .None, .Punch, .Impact:
		}
		if len(name) > 0 {
			if c, ok := p.weapon_clips[name]; ok {
				p.act_clip = c
				p.act_clip_dur = dur if dur > 0 else f32(len(c.frames) - 1) / 60.0
				p.act_clip_valid = true
				p.anim.use_ext = true
			}
		}
	}
	p.anim.ext_fire = a == .Fire && p.act_clip_valid
	if a == .Fire {
		p.raise_t = config.WEAPON_RAISE_HOLD
		p.recoil_vel += config.WEAPON_RECOIL_KICK
	}
	return true
}

// Capture toggles once per rendered frame (not once per catch-up sim step).
player_select_stance :: proc(p: ^Player, inp: engine.Input) {
	if inp.prone_pressed {
		p.stance_wish = .Standing if p.stance_wish == .Prone else .Prone
	} else if inp.crouch_pressed {
		p.stance_wish = .Standing if p.stance_wish == .Crouch else .Crouch
	} else if inp.jump_pressed {
		if p.stance_wish != .Standing {
			p.stance_wish = .Standing // jump first gets you on your feet
		} else {
			p.jump_buffer = config.PLAYER_JUMP_BUFFER
		}
	}
}

player_camera_height :: proc(p: ^Player) -> f32 {
	switch p.stance {
	case .Standing: return config.CAM_HEIGHT
	case .Crouch:   return config.CAM_CROUCH_HEIGHT
	case .Prone:    return config.CAM_PRONE_HEIGHT
	}
	return config.CAM_HEIGHT
}

// One visual evaluation per render frame, after input and network changes. Everything here
// is presentation: it reads the kinematic state and never writes it.
player_evaluate_pose :: proc(p: ^Player, dt: f32) {
	if dt > 0 {
		actions_advance(p, dt)
		weapon_advance(p, dt)
		local := anim_evaluate(p, dt)      // what the body wants to do
		engine.pose_from_local(&p.pose, &local)
		legs_solve(p, dt)                  // feet meet the ground and stay put
		if weapon_held(p) != nil || p.weapon.weight > 0 {
			if p.action == .Reload && p.act_clip_valid && p.anim.use_ext {
				// retargeted humanoid reload clip drives both arms; the gun rides the right
				// wrist (hand anchor + socket hold) instead of the IK hold
			} else {
				weapon_solve(p)            // chest, head, gun, both hands
			}
		} else {
			look_solve(p, 1)
		}
		lip_solve(p, dt)                   // hands on a ledge
		grip_apply(p, dt)                  // one-handed items and fingers
		if p.hide_head { head_collapse(p) }
		engine.pose_submit(&p.pose, p.model)
	}
	player_sync_anchors(p)
}

player_draw :: proc(p: ^Player) {
	deg := (p.yaw + config.PLAYER_MODEL_YAW) * engine.RAD2DEG
	s := config.PLAYER_SCALE
	rl.DrawModelEx(p.model, p.render_pos, {0, 1, 0}, deg, {s, s, s}, rl.WHITE)

	// Draw held items using the final wrist/legacy anchor transform.
	if p.right_hand != nil { core.object_draw(p.right_hand) }
	if p.left_hand != nil { core.object_draw(p.left_hand) }
}

// player_take equips the item. Current inventory is only the two equipped slots;
// a future backpack can own inactive objects without changing pose/attachment code.
player_take :: proc(p: ^Player, item: ^core.Object, hand: Hand, local: core.Transform) -> bool {
	if item == nil { return false }
	if player_hand_item(p, hand) == item { return true }
	if player_owns_item(p, item) || player_hand_reserved(p, hand) { return false }
	if core.prefab_two_handed(item.prefab) && player_hand_reserved(p, other_hand(hand)) { return false }
	has_socket := core.prefab_grip_socket(item.prefab, hand == .Left) != nil
	if has_socket && p.arm[hand].wrist < 0 { return false }
	if core.prefab_two_handed(item.prefab) && p.arm[other_hand(hand)].wrist < 0 { return false }
	if hand == .Right { p.right_hand = item } else { p.left_hand = item }
	item.remove_me = false
	item.parent = &p.hand_anchor[hand] if has_socket else &p.anchor
	item.transform = local
	return true
}

// Drop preserves the currently rendered item transform before clearing ownership.
// World placement (e.g. a terrain snap) belongs to the caller.
player_drop :: proc(p: ^Player, hand: Hand) -> ^core.Object {
	item := player_hand_item(p, hand)
	if item == nil { return nil }
	player_sync_anchors(p)
	wt := core.object_world_transform(item)
	if hand == .Right { p.right_hand = nil } else { p.left_hand = nil }
	item.parent = nil
	item.transform = wt
	item.remove_me = false
	return item
}

player_forget_item :: proc(p: ^Player, item: ^core.Object) {
	if p.right_hand == item { player_drop(p, .Right) }
	if p.left_hand == item { player_drop(p, .Left) }
}

player_unload :: proc(p: ^Player) {
	engine.pose_destroy(&p.pose)
	for &clip in p.clips { engine.clip_unload(&clip) }
	for _, &c in p.weapon_clips { engine.clip_unload(&c) }
	delete(p.weapon_clips)
	if p.model.meshCount > 0 {
		rl.UnloadModel(p.model)
	}
}
