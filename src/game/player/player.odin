// game/player — the third-person avatar.
//
// Owns its kinematic state (position / velocity / facing), its animated model, and a small
// animation state machine. Movement is camera-relative; ground collision is a query against
// the world's Terrain_Query, so the player never knows what kind of terrain it stands on.
package player

import rl "vendor:raylib"
import "core:c"

import config "../../config"
import engine "../../engine"
import core "../../core"
import sim "../../sim"

// The asset this code owns (code tree mirrors asset tree).
MODEL_PATH :: "assets/characters/player/player.glb"

Anim_State :: enum {
	Idle,
	Walk,
	Run,
	Jump,
	Crouch_Idle,
	Crouch_Walk,
	Prone_Idle,
	Prone_Crawl,
	// lateral locomotion relative to the facing direction
	Strafe_Walk_Left,
	Strafe_Walk_Right,
	Strafe_Run_Left,
	Strafe_Run_Right,
	// one-shot actions
	Impact,
	Punch,
	Fire,
	Reload,
	Climb_Ledge,
}

Hand :: enum {
	Left,
	Right,
}

Player :: struct {
	position:   rl.Vector3, // feet
	velocity:   rl.Vector3,
	yaw:        f32, // facing, radians (0 = +Z)
	grounded:   bool,
	stance:     sim.Stance,
	stance_wish: sim.Stance, // held absolute intent, sent to server
	wish:       rl.Vector3, // world-space desired move dir from the last step (sent to server)
	model:      rl.Model,
	anims:      [^]rl.ModelAnimation,
	anim_count: int,
	anim_index: [Anim_State]int,
	anim_state: Anim_State,
	anim_phase: f32, // normalized clip position, integrated incrementally

	// animation cross-fade (blend old state -> new state)
	anim_blend:      f32,
	anim_blending:   bool,
	prev_anim_state: Anim_State,
	prev_anim_phase: f32,

	// one-shot action overlay (Punch, Impact, ...); plays once then blends back
	action_state:   Anim_State,
	action_playing: bool,

	// ledge climb (kinematic traversal over the clip duration)
	climbing:   bool,
	climb_time: f32,
	climb_dur:  f32,
	climb_from: rl.Vector3,
	climb_to:   rl.Vector3,

	// Mutable final model-space pose and per-hand masked grip blend.
	pose: engine.Skeleton_Pose,
	arm: [Hand]Arm_Bones,
	hand_anchor: [Hand]core.Object,
	grip_prefab: [Hand]^core.Prefab,
	grip_weight: [Hand]f32,

	// Equipped objects are children of the final animated wrist anchors.
	anchor:     core.Object,
	left_hand:  ^core.Object,
	right_hand: ^core.Object,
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

	cnt: c.int
	p.anims = rl.LoadModelAnimations(MODEL_PATH, &cnt)
	p.anim_count = int(cnt)
	engine.pose_init(&p.pose, p.model)
	grip_init(p)
	for &idx in p.anim_index { idx = -1 }

	for i in 0 ..< p.anim_count {
		name := string(cstring(raw_data(p.anims[i].name[:])))
		switch name {
		case "idle": p.anim_index[.Idle] = i
		case "walk": p.anim_index[.Walk] = i
		case "run":  p.anim_index[.Run] = i
		case "jump": p.anim_index[.Jump] = i
		case "crouch_idle": p.anim_index[.Crouch_Idle] = i
		case "crouch_walk": p.anim_index[.Crouch_Walk] = i
		case "prone_idle": p.anim_index[.Prone_Idle] = i
		case "prone_crawl": p.anim_index[.Prone_Crawl] = i
		case "strafe_walk_left":  p.anim_index[.Strafe_Walk_Left] = i
		case "strafe_walk_right": p.anim_index[.Strafe_Walk_Right] = i
		case "strafe_run_left":   p.anim_index[.Strafe_Run_Left] = i
		case "strafe_run_right":  p.anim_index[.Strafe_Run_Right] = i
		case "impact": p.anim_index[.Impact] = i
		case "punch":  p.anim_index[.Punch] = i
		case "fire":   p.anim_index[.Fire] = i
		case "reload": p.anim_index[.Reload] = i
		case "climb_ledge": p.anim_index[.Climb_Ledge] = i
		}
	}
	// Neutral upper-body variants, when exported, supersede the original
	// sword/shield mocap without changing the state machine or clip lengths.
	for i in 0 ..< p.anim_count {
		name := string(cstring(raw_data(p.anims[i].name[:])))
		switch name {
		case "free_idle": p.anim_index[.Idle] = i
		case "free_walk": p.anim_index[.Walk] = i
		case "free_run":  p.anim_index[.Run] = i
		case "free_jump": p.anim_index[.Jump] = i
		case "free_crouch_idle": p.anim_index[.Crouch_Idle] = i
		case "free_crouch_walk": p.anim_index[.Crouch_Walk] = i
		}
	}
	return true
}

player_spawn :: proc(p: ^Player, terrain: core.Terrain_Query, x, z, yaw: f32) {
	h := core.terrain_height_at(terrain, x, z)
	p.position = rl.Vector3{x, h, z}
	p.velocity = rl.Vector3{0, 0, 0}
	p.yaw = yaw
	p.grounded = true
	p.stance = .Standing
	p.stance_wish = .Standing
	p.anim_state = .Idle
	p.anim_phase = 0
	p.anim_blend = 1
	p.anim_blending = false
	p.prev_anim_state = .Idle
	p.prev_anim_phase = 0
	p.action_state = .Idle
	p.action_playing = false
	p.climbing = false
	p.climb_time = 0
}

@(private)
abs_f :: proc(x: f32) -> f32 { return -x if x < 0 else x }

// terrain adapter: core.Terrain_Query (rl.Vector3) -> sim.Terrain_Procs (pure)
@(private)
Terrain_Adapter :: struct {
	tq: core.Terrain_Query,
}

@(private)
adapter_height :: proc(ctx: rawptr, x, z: f32) -> f32 {
	return core.terrain_height_at((^Terrain_Adapter)(ctx).tq, x, z)
}

@(private)
adapter_normal_y :: proc(ctx: rawptr, x, z: f32) -> f32 {
	return core.terrain_normal_at((^Terrain_Adapter)(ctx).tq, x, z).y
}

// player_update advances one fixed simulation step: camera-relative wish -> shared sim step,
// then the animation state machine.
player_update :: proc(p: ^Player, cam: ^engine.ThirdPersonCamera, terrain: core.Terrain_Query, inp: engine.Input, dt: f32) {
	if p.climbing {
		p.climb_time += dt
		t := rl.Clamp(p.climb_time / p.climb_dur, 0, 1)
		ts := t * t * (3 - 2 * t)
		p.position = rl.Vector3{
			p.climb_from.x + (p.climb_to.x - p.climb_from.x) * ts,
			p.climb_from.y + (p.climb_to.y - p.climb_from.y) * ts,
			p.climb_from.z + (p.climb_to.z - p.climb_from.z) * ts,
		}
		p.velocity = rl.Vector3{0, 0, 0}
		p.grounded = true
		player_animate(p, 0, dt)
		if t >= 1.0 {
			p.climbing = false
			p.position = p.climb_to
		}
		return
	}

	fwd := engine.camera_forward(cam)
	right := engine.camera_right(cam)
	wish := fwd * inp.move.y + right * inp.move.x
	if rl.Vector3Length(wish) > 1.0 {
		wish = rl.Vector3Normalize(wish)
	}
	p.wish = wish

	adapter := Terrain_Adapter{tq = terrain}
	procs := sim.Terrain_Procs{ctx = &adapter, height_at = adapter_height, normal_y = adapter_normal_y}
	m := sim.Move_State{
		pos      = {p.position.x, p.position.y, p.position.z},
		vel      = {p.velocity.x, p.velocity.y, p.velocity.z},
		yaw      = p.yaw,
		grounded = p.grounded,
		stance   = p.stance,
	}
	sim.move_step(&m, procs, wish.x, wish.z, p.stance_wish, inp.run, inp.jump_pressed, dt)
	p.position = rl.Vector3{m.pos.x, m.pos.y, m.pos.z}
	p.velocity = rl.Vector3{m.vel.x, m.vel.y, m.vel.z}
	p.grounded = m.grounded
	p.stance = m.stance

	// Face the camera's forward direction (shooter-style), so A/D strafe sideways
	// instead of turning the character to face the movement direction.
	cf := engine.camera_forward(cam)
	if rl.Vector3Length(cf) > 0.001 {
		target := engine.atan2_f(cf.x, cf.z)
		p.yaw = engine.angle_lerp(p.yaw, target, rl.Clamp(config.PLAYER_TURN_RATE * dt, 0, 1))
	}

	hspd := engine.sqrt_f(p.velocity.x * p.velocity.x + p.velocity.z * p.velocity.z)
	player_animate(p, hspd, dt)
}

// player_remote_update advances a remote player's animation only (movement is driven by the
// server snapshot; see game/net_client.odin).
player_remote_update :: proc(p: ^Player, dt: f32) {
	hspd := engine.sqrt_f(p.velocity.x * p.velocity.x + p.velocity.z * p.velocity.z)
	player_animate(p, hspd, dt)
}

// player_apply_net writes server snapshot state into the player's kinematic state.
player_apply_net :: proc(p: ^Player, pos, vel: rl.Vector3, yaw: f32, grounded: bool, stance: sim.Stance) {
	p.position = pos
	p.velocity = vel
	p.yaw = yaw
	p.grounded = grounded
	p.stance = stance
}

// player_find_ledge probes the terrain ahead for a climbable ledge (a step taller than a
// walkable slope but within reach) and returns the spot on top to climb onto.
player_find_ledge :: proc(p: ^Player, terrain: core.Terrain_Query) -> (to: rl.Vector3, ok: bool) {
	if p.climbing || !p.grounded { return to, false }
	fx := engine.sin_f(p.yaw)
	fz := engine.cos_f(p.yaw)
	feet := p.position.y
	edge := f32(0)
	top := f32(0)
	for d := f32(0.5); d <= 2.3; d += 0.3 {
		h := core.terrain_height_at(terrain, p.position.x + fx * d, p.position.z + fz * d)
		if h - feet > 0.9 && h - feet < 2.6 {
			edge = d
			top = h
			break
		}
	}
	if edge == 0 { return to, false }
	td := edge + 0.7
	to = rl.Vector3{p.position.x + fx * td, top, p.position.z + fz * td}
	return to, true
}

// player_start_climb begins a ledge climb toward `to` (plays the climb_ledge clip while
// kinematically traversing up/forward).
player_start_climb :: proc(p: ^Player, to: rl.Vector3) {
	if p.climbing || p.anim_index[.Climb_Ledge] < 0 { return }
	p.climbing = true
	p.climb_time = 0
	p.climb_dur = config.ANIM_DURATION_CLIMB_LEDGE
	p.climb_from = p.position
	p.climb_to = to
	p.action_state = .Climb_Ledge
	p.action_playing = true
	p.velocity = rl.Vector3{0, 0, 0}
}

// player_action starts a one-shot action overlay (Punch, Impact, Fire, Reload) if none is running.
player_action :: proc(p: ^Player, state: Anim_State) {
	if p.action_playing { return }
	if p.anim_index[state] < 0 { return }
	p.action_state = state
	p.action_playing = true
}

// Capture toggles once per rendered frame (not once per catch-up sim step).
player_select_stance :: proc(p: ^Player, inp: engine.Input) {
	if inp.prone_pressed {
		p.stance_wish = .Standing if p.stance_wish == .Prone else .Prone
	} else if inp.crouch_pressed {
		p.stance_wish = .Standing if p.stance_wish == .Crouch else .Crouch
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

@(private)
anim_stance :: proc(s: Anim_State) -> sim.Stance {
	switch s {
	case .Crouch_Idle, .Crouch_Walk: return .Crouch
	case .Prone_Idle, .Prone_Crawl: return .Prone
	case .Idle, .Walk, .Run, .Jump, .Strafe_Walk_Left, .Strafe_Walk_Right, .Strafe_Run_Left, .Strafe_Run_Right, .Impact, .Punch, .Fire, .Reload, .Climb_Ledge: return .Standing
	}
	return .Standing
}

@(private)
anim_is_run_state :: proc(s: Anim_State) -> bool {
	return s == .Run || s == .Strafe_Run_Left || s == .Strafe_Run_Right
}

@(private)
anim_is_move_state :: proc(s: Anim_State) -> bool {
	#partial switch s {
	case .Walk, .Run, .Strafe_Walk_Left, .Strafe_Walk_Right, .Strafe_Run_Left, .Strafe_Run_Right: return true
	case: return false
	}
}

// Signed lateral speed component of velocity relative to facing (positive = player's right).
@(private)
anim_strafe_amount :: proc(p: ^Player, hspd: f32) -> f32 {
	if hspd < 0.001 { return 0 }
	dx := p.velocity.x / hspd
	dz := p.velocity.z / hspd
	return dx * (-engine.cos_f(p.yaw)) + dz * engine.sin_f(p.yaw)
}

@(private)
anim_select :: proc(p: ^Player, hspd: f32) -> Anim_State {
	if p.action_playing { return p.action_state }
	switch p.stance {
	case .Crouch:
		threshold := config.ANIM_CROUCH_EXIT if p.anim_state == .Crouch_Walk else config.ANIM_CROUCH_ENTER
		return .Crouch_Walk if hspd > threshold else .Crouch_Idle
	case .Prone:
		threshold := config.ANIM_PRONE_EXIT if p.anim_state == .Prone_Crawl else config.ANIM_PRONE_ENTER
		return .Prone_Crawl if hspd > threshold else .Prone_Idle
	case .Standing:
		if !p.grounded { return .Jump }
		run_threshold := config.ANIM_RUN_EXIT if anim_is_run_state(p.anim_state) else config.ANIM_RUN_ENTER
		walk_threshold := config.ANIM_MOVE_EXIT if anim_is_move_state(p.anim_state) else config.ANIM_MOVE_ENTER
		if hspd <= walk_threshold { return .Idle }
		strafe := anim_strafe_amount(p, hspd)
		if is_run := hspd > run_threshold; true {
			if abs_f(strafe) > config.ANIM_STRAFE_THRESHOLD {
				if strafe < 0 {
					return .Strafe_Run_Left if is_run else .Strafe_Walk_Left
				}
				return .Strafe_Run_Right if is_run else .Strafe_Walk_Right
			}
			return .Run if is_run else .Walk
		}
	}
	return .Idle
}

// This asset's walk and run have left-foot-forward poses at ~25% and
// right-foot-forward at ~75%. Preserve normalized phase between the two.
@(private)
anim_upright_gait :: proc(s: Anim_State) -> bool {
	return s == .Walk || s == .Run
}

@(private)
anim_safe_state :: proc(p: ^Player, s: Anim_State) -> Anim_State {
	if p.anim_index[s] >= 0 { return s }
	return .Idle
}

// Advance normalized phase using incremental cadence. Wrap the loop each
// update; jump is a one-shot. Changing speed can never rewind its phase.
@(private)
anim_advance :: proc(s: Anim_State, phase, hspd, dt: f32) -> f32 {
	duration: f32
	ref_speed: f32
	switch s {
	case .Idle: duration = config.ANIM_DURATION_IDLE
	case .Walk: duration = config.ANIM_DURATION_WALK; ref_speed = config.ANIM_REF_WALK_SPEED
	case .Run:  duration = config.ANIM_DURATION_RUN; ref_speed = config.ANIM_REF_RUN_SPEED
	case .Jump:
		duration = 2.0 * config.PLAYER_JUMP_SPEED / config.PLAYER_GRAVITY
		if duration <= 0.05 { duration = config.ANIM_DURATION_JUMP }
	case .Crouch_Idle: duration = config.ANIM_DURATION_CROUCH_IDLE
	case .Crouch_Walk: duration = config.ANIM_DURATION_CROUCH_WALK; ref_speed = config.ANIM_REF_CROUCH_SPEED
	case .Prone_Idle:  duration = config.ANIM_DURATION_PRONE_IDLE
	case .Prone_Crawl: duration = config.ANIM_DURATION_PRONE_CRAWL; ref_speed = config.ANIM_REF_PRONE_SPEED
	case .Strafe_Walk_Left, .Strafe_Walk_Right: duration = config.ANIM_DURATION_STRAFE_WALK; ref_speed = config.ANIM_REF_STRAFE_WALK_SPEED
	case .Strafe_Run_Left, .Strafe_Run_Right:   duration = config.ANIM_DURATION_STRAFE_RUN;  ref_speed = config.ANIM_REF_STRAFE_RUN_SPEED
	case .Impact: duration = config.ANIM_DURATION_IMPACT
	case .Punch:  duration = config.ANIM_DURATION_PUNCH
	case .Fire:   duration = config.ANIM_DURATION_FIRE
	case .Reload: duration = config.ANIM_DURATION_RELOAD
	case .Climb_Ledge: duration = config.ANIM_DURATION_CLIMB_LEDGE
	}
	rate: f32 = 1.0
	if ref_speed > 0 { rate = rl.Clamp(hspd / ref_speed, 0.0, 1.8) }
	next := phase + dt * rate / duration
	if s == .Jump || s == .Impact || s == .Punch || s == .Fire || s == .Reload || s == .Climb_Ledge { return min(1.0, next) }
	return engine.fmod_f(next, 1.0)
}

@(private)
anim_keyframe :: proc(anim: rl.ModelAnimation, phase: f32) -> f32 {
	return max(f32(anim.keyframeCount) - 1.0, 0.0) * phase
}

// Separate cadence from transition progress. Smoothstep the blend weights;
// keep previous and current clip phases advancing independently.
@(private)
player_animate :: proc(p: ^Player, hspd: f32, dt: f32) {
	if p.anim_count <= 0 || p.anim_index[.Idle] < 0 { return }
	state := anim_safe_state(p, anim_select(p, hspd))
	// Let a short fade finish before starting another one; otherwise rapid toggles
	// discard the partially blended pose and visibly snap. Jump remains immediate.
	if p.anim_blending && state != .Jump { state = p.anim_state }
	if state != p.anim_state {
		p.prev_anim_state = p.anim_state
		p.prev_anim_phase = p.anim_phase
		p.anim_state = state
		if !(anim_upright_gait(p.prev_anim_state) && anim_upright_gait(state)) {
			p.anim_phase = 0
		}
		p.anim_blend = 0
		p.anim_blending = true
	}

	p.anim_phase = anim_advance(state, p.anim_phase, hspd, dt)
	if p.action_playing && p.anim_state == p.action_state && p.anim_phase >= 1.0 {
		p.action_playing = false
	}
	if p.anim_blending {
		blend_time := config.ANIM_BLEND_TIME
		if anim_stance(p.prev_anim_state) != anim_stance(state) { blend_time = config.ANIM_STANCE_BLEND_TIME }
		p.anim_blend = min(1.0, p.anim_blend + dt / blend_time)
		p.prev_anim_phase = anim_advance(p.prev_anim_state, p.prev_anim_phase, hspd, dt)
		if p.anim_blend >= 1.0 { p.anim_blending = false }
	}
}

// One visual evaluation per render frame, after input and network changes.
// Locomotion -> masked carry pose -> support-arm IK -> skin -> attachments.
player_evaluate_pose :: proc(p: ^Player, dt: f32) {
	if p.anim_count > 0 && p.anim_index[.Idle] >= 0 && len(p.pose.joints) > 0 {
		anim := p.anims[p.anim_index[p.anim_state]]
		frame := anim_keyframe(anim, p.anim_phase)
		if p.anim_blending {
			prev := p.anims[p.anim_index[p.prev_anim_state]]
			t := p.anim_blend
			engine.pose_sample_blend(&p.pose, prev, anim_keyframe(prev,p.prev_anim_phase), anim, frame, t*t*(3.0-2.0*t))
		} else {
			engine.pose_sample(&p.pose, anim, frame)
		}
		grip_apply(p, dt)
		engine.pose_submit(&p.pose, p.model)
	}
	player_sync_anchors(p)
}

player_draw :: proc(p: ^Player) {
	deg := (p.yaw + config.PLAYER_MODEL_YAW) * engine.RAD2DEG
	s := config.PLAYER_SCALE
	rl.DrawModelEx(p.model, p.position, {0, 1, 0}, deg, {s, s, s}, rl.WHITE)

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
	if p.anim_count > 0 && p.anims != nil {
		rl.UnloadModelAnimations(p.anims, c.int(p.anim_count))
	}
	if p.model.meshCount > 0 {
		rl.UnloadModel(p.model)
	}
}
