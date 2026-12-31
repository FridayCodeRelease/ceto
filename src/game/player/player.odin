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
	wish:       rl.Vector3, // world-space desired move dir from the last step (sent to server)
	model:      rl.Model,
	anims:      [^]rl.ModelAnimation,
	anim_count: int,
	anim_index: [Anim_State]int,
	anim_state: Anim_State,
	anim_time:  f32,

	// animation cross-fade (blend old state -> new state)
	anim_blend:      f32,
	anim_blending:   bool,
	prev_anim_state: Anim_State,
	prev_anim_time:  f32,

	// Held items & workspace: items parent to `anchor`, so they follow the player.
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

	for i in 0 ..< p.anim_count {
		name := string(cstring(raw_data(p.anims[i].name[:])))
		switch name {
		case "idle": p.anim_index[.Idle] = i
		case "walk": p.anim_index[.Walk] = i
		case "run":  p.anim_index[.Run] = i
		case "jump": p.anim_index[.Jump] = i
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
	p.anim_state = .Idle
	p.anim_time = 0
	p.anim_blend = 1
	p.anim_blending = false
	p.prev_anim_state = .Idle
	p.prev_anim_time = 0
}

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
	}
	sim.move_step(&m, procs, wish.x, wish.z, inp.run, inp.jump_pressed, dt)
	p.position = rl.Vector3{m.pos.x, m.pos.y, m.pos.z}
	p.velocity = rl.Vector3{m.vel.x, m.vel.y, m.vel.z}
	p.yaw = m.yaw
	p.grounded = m.grounded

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
player_apply_net :: proc(p: ^Player, pos, vel: rl.Vector3, yaw: f32, grounded: bool) {
	p.position = pos
	p.velocity = vel
	p.yaw = yaw
	p.grounded = grounded
}

// player_animate runs the animation state machine + cross-fade blending from the player's
// grounded flag and horizontal speed (`hspd`).
@(private)
player_animate :: proc(p: ^Player, hspd: f32, dt: f32) {
	// ---- animation state machine ----
	state := Anim_State.Idle
	switch {
	case !p.grounded:
		state = .Jump
	case hspd > config.PLAYER_RUN_SPEED * 0.6:
		state = .Run
	case hspd > 0.6:
		state = .Walk
	}
	if state != p.anim_state {
		// start a cross-fade from the old clip to the new one
		p.prev_anim_state = p.anim_state
		p.prev_anim_time = p.anim_time
		p.anim_state = state
		p.anim_time = 0
		p.anim_blend = 0
		p.anim_blending = true
	}

	p.anim_time += dt
	if p.anim_count > 0 {
		idx := p.anim_index[state]
		anim := p.anims[idx]
		period := f32(anim.keyframeCount) - 1
		fps := anim_fps_for(state, hspd, period)
		cur_frame := anim_frame(anim, p.anim_time, fps, state != .Jump)

		if p.anim_blending {
			p.anim_blend = min(1.0, p.anim_blend + dt / config.ANIM_BLEND_TIME)
			p.prev_anim_time += dt
			pidx := p.anim_index[p.prev_anim_state]
			panim := p.anims[pidx]
			pperiod := f32(panim.keyframeCount) - 1
			pfps := anim_fps_for(p.prev_anim_state, hspd, pperiod)
			pframe := anim_frame(panim, p.prev_anim_time, pfps, p.prev_anim_state != .Jump)
			rl.UpdateModelAnimationEx(p.model, panim, pframe, anim, cur_frame, p.anim_blend)
			if p.anim_blend >= 1.0 {
				p.anim_blending = false
			}
		} else {
			rl.UpdateModelAnimation(p.model, anim, cur_frame)
		}
	}
}

@(private)
anim_fps_for :: proc(state: Anim_State, hspd: f32, period: f32) -> f32 {
	base_fps: f32
	ref_speed: f32
	switch state {
	case .Idle: base_fps = config.ANIM_FPS_IDLE
	case .Walk: base_fps = config.ANIM_FPS_WALK; ref_speed = config.ANIM_REF_WALK_SPEED
	case .Run:  base_fps = config.ANIM_FPS_RUN;  ref_speed = config.ANIM_REF_RUN_SPEED
	case .Jump: base_fps = config.ANIM_FPS_JUMP
	}
	if state == .Jump && period > 0 {
		// play the jump clip once over the nominal airtime so takeoff/landing line up
		airtime := 2.0 * config.PLAYER_JUMP_SPEED / config.PLAYER_GRAVITY
		if airtime > 0.05 {
			return period / airtime
		}
	}
	rate: f32 = 1.0
	if ref_speed > 0 {
		rate = rl.Clamp(hspd / ref_speed, 0.35, 1.8)
	}
	return base_fps * rate
}

@(private)
anim_frame :: proc(anim: rl.ModelAnimation, time: f32, fps: f32, loop: bool) -> f32 {
	// Loop period is keyframeCount-1: raylib clamps nextFrame to the last keyframe, so
	// looping on the count holds the final pose for a frame (a visible hitch). Non-looping
	// clips (jump) clamp to the last frame so they don't loop while airborne.
	period := f32(anim.keyframeCount) - 1
	if period <= 0 {
		return 0
	}
	f := time * fps
	if loop {
		return engine.fmod_f(f, period)
	}
	return min(period, f)
}

player_draw :: proc(p: ^Player) {
	// keep the player anchor in sync so held items (children) follow
	p.anchor.transform = core.Transform{position = p.position, rotation = core.quat_from_yaw(p.yaw), scale = 1.0}

	deg := (p.yaw + config.PLAYER_MODEL_YAW) * engine.RAD2DEG
	s := config.PLAYER_SCALE
	rl.DrawModelEx(p.model, p.position, {0, 1, 0}, deg, {s, s, s}, rl.WHITE)

	// held items are children of the anchor; draw them at their composed transform
	if p.right_hand != nil { core.object_draw(p.right_hand) }
	if p.left_hand != nil { core.object_draw(p.left_hand) }
}

// player_take puts `item` into a hand slot, parenting it to the player anchor at the
// item's hold transform. Returns false if the hand is already full.
player_take :: proc(p: ^Player, item: ^core.Object, hand: Hand, local: core.Transform) -> bool {
	if item == nil {
		return false
	}
	if hand == .Right {
		if p.right_hand != nil { return false }
		p.right_hand = item
	} else {
		if p.left_hand != nil { return false }
		p.left_hand = item
	}
	item.remove_me = false
	item.parent = &p.anchor
	item.transform = local
	return true
}

// player_drop removes the item from the hand slot and returns it in world space.
player_drop :: proc(p: ^Player, hand: Hand) -> ^core.Object {
	item: ^core.Object
	if hand == .Right {
		item = p.right_hand
		p.right_hand = nil
	} else {
		item = p.left_hand
		p.left_hand = nil
	}
	if item != nil {
		wt := core.object_world_transform(item)
		item.parent = nil
		item.transform = wt
		item.remove_me = false
	}
	return item
}

player_unload :: proc(p: ^Player) {
	if p.anim_count > 0 && p.anims != nil {
		rl.UnloadModelAnimations(p.anims, c.int(p.anim_count))
	}
	if p.model.meshCount > 0 {
		rl.UnloadModel(p.model)
	}
}
