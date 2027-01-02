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

// What the body is doing right now. One place decides it; gameplay asks for capabilities.
Locomotion :: enum u8 {
	Foot,
	Swim,
	Swim_Edge, // climbing out of the water onto something (boat)
	Vehicle,
}

// What the body may do in a locomotion state. Systems gate on these, never on the state
// itself: swimming has hands full (no weapon, no stance, no peeking), a driver has hands full.
Capabilities :: struct {
	stance:  bool, // crouch / prone
	aim:     bool, // shoulder / sights
	fire:    bool, // shoot and punch
	reload:  bool,
	slots:   bool, // switch / holster items
	peek:    bool,
	sprint:  bool,
	impact:  bool, // flinch reaction
}

CAPS := [Locomotion]Capabilities{
	.Foot      = {stance = true, aim = true, fire = true, reload = true, slots = true, peek = true, sprint = true, impact = true},
	.Swim      = {}, // swim, dive/rise and climb out — nothing else
	.Swim_Edge = {}, // hauling out onto a boat: hands busy
	.Vehicle   = {}, // drive / exit — nothing else
}

player_locomotion :: proc(p: ^Player) -> Locomotion {
	if p.vehicle_obj != nil { return .Vehicle }
	if p.board_obj != nil { return .Swim_Edge }
	if p.swim { return .Swim }
	return .Foot
}

player_caps :: proc(p: ^Player) -> Capabilities {
	return CAPS[player_locomotion(p)]
}

// One-shot upper-body actions. Replicated by value, so append only.
Action :: enum u8 {
	None,
	Punch,
	Impact,
	Fire,
	Reload,
}

// Where carried things go. Slots 1-5 can be held in the hands. Replicated by value.
Slot :: enum u8 {
	None,
	Primary1,
	Primary2,
	Sidearm,
	Melee,
	Throwable,
	Helmet,
	Vest,
	Backpack,
}

// The shot being fired: who aims decides the line, the weapon's effects only follow it.
Shot :: struct {
	target: rl.Vector3, // world point the barrel is lined up with
	spread: f32,        // degrees
	zero:   f32,        // sights are set for this distance (m)
	pattern: f32,       // shotgun pattern, degrees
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
	ads_rate:    f32,  // how fast this gun comes up (1/s)
	raise_t:     f32,  // seconds the weapon stays shouldered after firing
	jump_buffer: f32,  // a press just before landing still jumps
	jump_sent:   f32,  // the request is repeated for a few packets in case one is lost

	// ---- vehicle / water state ----
	vehicle_obj:    ^core.Object, // vehicle we are sitting in (nil = on foot)
	vehicle_seat:   int,
	vehicle_driver: bool,
	ride_clip:      string, // seated clip name (weapon_clips)
	board_obj:      ^core.Object, // vehicle we are hauling out of the water onto
	board_t:        f32,
	board_dur:      f32,

	// ---- actions ----
	action:      Action,
	action_t:    f32,
	action_seq:  u8, // bumped per action so remotes replay each exactly once
	recoil:      f32,
	recoil_vel:  f32,

	// ---- presentation ----
	render_pos:  rl.Vector3, // interpolated between fixed steps; what everyone draws
	last_pos:    rl.Vector3,
	first_person: bool, // looking down the sights: only the arms are drawn
	arm_tris:    [dynamic]c.int, // per mesh: how many leading triangles are arms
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

	// ---- what is carried (rules: game/inventory) ----
	gear:        [Slot]^core.Object,
	bag:         [dynamic]^core.Object,
	active:      Slot, // in the hands
	select:      Slot, // being drawn; the old weapon goes away first
	select_t:    f32,
	holstered:   Slot, // X puts the weapon away and brings back the same one
	drop_turn:   f32,
	anchor:      core.Object,
	stow:        [Slot]core.Object, // where slung weapons hang, on the animated spine
	left_hand:   ^core.Object,
	right_hand:  ^core.Object, // always gear[active]

	// ---- aiming detail ----
	shot:        Shot,
	lean:        f32, // peeking, -1 left .. +1 right
	lean_wish:   f32,
	swim:        bool,
	water:       sim.Water_Query, // set for the local player in a level with a sea
	view_yaw:    f32, // look direction minus body yaw, so the gun points exactly where you look
}

player_load :: proc(p: ^Player) -> bool {
	// the player anchor gives held items a parent transform (see player_draw)
	p.ads_rate = config.WEAPON_RAISE_RATE
	p.anchor = core.Object{classname = "player", payload = p}
	p.left_hand = nil
	p.right_hand = nil
	for &a in p.stow { a = core.Object{classname = "player.stow", parent = &p.anchor, transform = core.transform_identity()} }
	append(&all_players, p)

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
	first_person_init(p)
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
		// every clip that is not a core locomotion/action clip goes in the extra map
		core_clip := false
		for id in Clip_Id { if CLIP_INFO[id].name == name { core_clip = true; break } }
		if core_clip { continue }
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
	p.swim = false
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

	procs := sim.Terrain_Procs{ctx = &p.terrain, height_at = adapter_height, normal_y = adapter_normal_y, water = p.water}
	m := sim.Move_State{
		pos      = {p.position.x, p.position.y, p.position.z},
		vel      = {p.velocity.x, p.velocity.y, p.velocity.z},
		yaw      = p.yaw,
		grounded = p.grounded,
		stance   = p.stance,
		land_t   = p.land_t,
		mantle   = p.mantle,
		swim     = p.swim,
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
		pitch  = p.aim_pitch,
	}, dt)
	if was_grounded && !m.grounded && !m.swim && p.jump_buffer > 0 {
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
	p.swim = m.swim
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
	if p.action != .None && !(p.action == .Fire && (a == .Fire || a == .Reload)) && a != .Impact { return false }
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
			name = fmt.tprintf("reload_%s", core.prefab_stem(gun.prefab.name))
			dur = p.weapon.fit.reload_time if p.weapon.fit.reload_time > 0 else core.object_param_f32(gun, "reload_time", 0)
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
	if a == .Reload && gun != nil {
		rdur := p.act_clip_dur if p.act_clip_valid else core.object_param_f32(gun, "reload_time", config.WEAPON_RELOAD_TIME)
		core.object_reload_tree(gun, rdur)
	}
	p.anim.ext_fire = a == .Fire && p.act_clip_valid
	if a == .Fire {
		p.raise_t = config.WEAPON_RAISE_HOLD
		p.recoil_vel = min(p.recoil_vel + config.WEAPON_RECOIL_KICK, config.WEAPON_RECOIL_KICK * 1.5)
	}
	return true
}

// Capture toggles once per rendered frame (not once per catch-up sim step).
player_select_stance :: proc(p: ^Player, inp: engine.Input) {
	switch player_locomotion(p) {
	case .Swim: // Space up, crouch down, for as long as they are held
		p.stance_wish = .Crouch if inp.crouch_down else .Standing
		if inp.jump_down { p.jump_buffer = config.PLAYER_JUMP_BUFFER; p.jump_sent = 0.05 }
		return
	case .Swim_Edge, .Vehicle:
		return
	case .Foot:
	}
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
		select_advance(p, dt)
		actions_advance(p, dt)
		weapon_advance(p, dt)
		local := anim_evaluate(p, dt)      // what the body wants to do
		engine.pose_from_local(&p.pose, &local)
		if player_locomotion(p) == .Foot {
			legs_solve(p, dt)              // feet meet the ground and stay put
			if weapon_held(p) != nil || p.weapon.weight > 0 {
				weapon_solve(p)            // chest, head, gun, both hands
			} else {
				look_solve(p, 1)
			}
			lip_solve(p, dt)               // hands on a ledge
			grip_apply(p, dt)              // one-handed items and fingers
		}
		engine.pose_submit(&p.pose, p.model)
	}
	player_sync_anchors(p)
}

player_draw :: proc(p: ^Player) {
	deg := (p.yaw + config.PLAYER_MODEL_YAW) * engine.RAD2DEG
	s := config.PLAYER_SCALE
	if p.first_person && !engine.lighting_shadow_active() {
		first_person_draw(p, deg, s)
		return
	}
	rl.DrawModelEx(p.model, p.render_pos, {0, 1, 0}, deg, {s, s, s}, rl.WHITE)

}

// Every loaded player, so an item can be traced to whoever carries it.
@(private)
all_players: [dynamic]^Player

player_carrying :: proc(o: ^core.Object) -> ^Player {
	if o == nil { return nil }
	for p in all_players {
		for g in p.gear { if g == o { return p } }
		for b in p.bag { if b == o { return p } }
	}
	return nil
}

// player_gear_set is the low-level slot write; game/inventory decides what may go where.
player_gear_set :: proc(p: ^Player, slot: Slot, o: ^core.Object) {
	p.gear[slot] = o
	gear_refresh(p)
}

// Hang every slotted item off the right anchor: the active one in the hand, the rest slung.
@(private)
gear_refresh :: proc(p: ^Player) {
	p.right_hand = p.gear[p.active] if p.active != .None else nil
	for o, s in p.gear {
		if o == nil || s == .None { continue }
		if s == p.active {
			o.parent = &p.hand_anchor[.Right]
			o.transform = core.object_net_hold(o)
		} else {
			o.parent = &p.stow[s]
			o.transform = core.transform_identity()
		}
	}
}

// player_select draws the weapon in a slot (None = put away what is in hand).
player_select :: proc(p: ^Player, slot: Slot) {
	if slot != .None && p.gear[slot] == nil { return }
	if p.select == slot { return }
	p.select = slot
	if p.select_t <= 0 { p.select_t = config.WEAPON_SWAP_TIME }
	if slot != .None { p.holstered = .None }
}

// Selecting is two halves: the old weapon comes down, then the new one comes up.
@(private)
select_advance :: proc(p: ^Player, dt: f32) {
	if p.gear[p.select] == nil && p.select != .None { p.select = .None }
	if p.active == p.select && p.select_t <= 0 {
		if p.right_hand != p.gear[p.active] { gear_refresh(p) }
		return
	}
	before := p.select_t
	p.select_t = max(0, p.select_t - dt)
	half := config.WEAPON_SWAP_TIME * 0.5
	if p.active != p.select && (p.select_t <= half || p.active == .None) && before > 0 {
		p.active = p.select
		gear_refresh(p)
		p.select_t = min(p.select_t, half)
	}
}

player_swapping :: proc(p: ^Player) -> bool { return p.select_t > 0 }

// player_take puts an item straight into the hand (test bed and dev hooks).
player_take :: proc(p: ^Player, item: ^core.Object, hand: Hand, local: core.Transform) -> bool {
	if item == nil { return false }
	p.gear[.Primary1] = item
	p.active, p.select = .Primary1, .Primary1
	gear_refresh(p)
	return true
}

player_forget_item :: proc(p: ^Player, item: ^core.Object) {
	for &g in p.gear { if g == item { g = nil } }
	for i := len(p.bag) - 1; i >= 0; i -= 1 { if p.bag[i] == item { ordered_remove(&p.bag, i) } }
	if item != nil { item.parent = nil; item.hidden = false }
	gear_refresh(p)
}

player_unload :: proc(p: ^Player) {
	for q, i in all_players { if q == p { unordered_remove(&all_players, i); break } }
	for g in p.gear { if g != nil { player_forget_item(p, g) } }
	for len(p.bag) > 0 { player_forget_item(p, p.bag[0]) }
	delete(p.bag)
	delete(p.arm_tris)
	engine.pose_destroy(&p.pose)
	for &clip in p.clips { engine.clip_unload(&clip) }
	for _, &c in p.weapon_clips { engine.clip_unload(&c) }
	delete(p.weapon_clips)
	if p.model.meshCount > 0 {
		rl.UnloadModel(p.model)
	}
}
