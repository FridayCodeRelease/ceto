// game/objects/pickup — reusable pick-up item behavior (classname "item.pickup").
//
// Any prefab using classname "item.pickup" becomes an interactable pickup; its data drives
// the verb, reach, which hand, and the hold transform when carried:
//   params (all optional):
//     interact_verb   e.g. "PICK UP"        (default "PICK UP")
//     interact_range  metres                (default 3.0)
//     hand            "right" | "left"      (default "right")
//     hold_x/y/z      legacy offset in player-local metres (no grip socket)
//     hold_yaw_deg    yaw offset when held
//     hold_scale      held scale
//     prompt_height   HUD prompt height above origin (m)
//
// On interact: the item is handed to the player (parented to the animated wrist or legacy player anchor, held in a
// hand slot) and flagged for despawn from the world list. The player now owns it.
package objects

import rl "vendor:raylib"
import core "../../core"
import engine "../../engine"
import player "../player"
import sim "../../sim"

PICKUP :: "item.pickup"

Pickup :: struct {
	obj:         core.Object,
	prefab:      ^core.Prefab,
	verb:        string,
	item_name:   string,
	range:       f32,
	hand:        player.Hand,
	hold:        core.Transform,
	prompt_h:    f32,
	highlighted: bool,
	// optional attachment (prefab params `attach_socket` / `attach_tag`): when used while a
	// firearm is held, the item becomes a child of that weapon at the socket and sets the tag
	attach_socket: string,
	attach_tag:    string,
	// optional firearm (prefab params `ammo` / `ammo_max`): replicated as a generic prop
	has_ammo:    bool,
	ammo:        f32,
	ammo_max:    f32,
}

@(private)
pickup_vtable := core.Object_VTable{
	update    = nil,
	draw      = pickup_draw,
	interact  = pickup_interact,
	destroy   = pickup_destroy,
	prompt    = pickup_prompt,
	highlight = pickup_highlight,
	display_name = pickup_display_name,
	net_hold  = pickup_net_hold,
	net_capture = pickup_net_capture,
	net_apply   = pickup_net_apply,
}

pickup_register :: proc(reg: ^core.Registry) {
	core.registry_register(reg, PICKUP, pickup_spawn)
}

pickup_spawn :: proc(prefab: ^core.Prefab, local: core.Transform) -> ^core.Object {
	p := new(Pickup)
	p.prefab = prefab
	p.verb = core.prefab_param(prefab, "interact_verb", "PICK UP")
	p.item_name = core.prefab_param(prefab, "item_name", prefab.name)
	p.range = core.prefab_param_f32(prefab, "interact_range", 3.0)
	p.hand = .Right if core.prefab_param(prefab, "hand", "right") != "left" else .Left
	p.prompt_h = core.prefab_param_f32(prefab, "prompt_height", 1.5)
	p.attach_socket = core.prefab_param(prefab, "attach_socket", "")
	p.attach_tag = core.prefab_param(prefab, "attach_tag", "")
	if v := core.prefab_param(prefab, "ammo", ""); len(v) > 0 {
		p.has_ammo = true
		p.ammo = core.prefab_param_f32(prefab, "ammo", 0)
		p.ammo_max = core.prefab_param_f32(prefab, "ammo_max", p.ammo)
	}

	hx := core.prefab_param_f32(prefab, "hold_x", 0.32)
	hy := core.prefab_param_f32(prefab, "hold_y", 1.0)
	hz := core.prefab_param_f32(prefab, "hold_z", 0.20)
	hyaw := core.prefab_param_f32(prefab, "hold_yaw_deg", 0.0) * engine.DEG2RAD
	hscale := core.prefab_param_f32(prefab, "hold_scale", 1.0)
	p.hold = core.Transform{
		position = {hx, hy, hz},
		rotation = core.quat_from_yaw(hyaw),
		scale    = hscale,
	}

	// The grip marker is a wrist frame in item space. Align it to the
	// animated wrist by applying inverse(marker) as the item's local transform.
	if socket := core.prefab_grip_socket(prefab, p.hand == .Left); socket != nil {
		sized := core.transform_identity()
		sized.scale = max(0.001, hscale)
		p.hold = core.transform_compose(sized, core.transform_inverse(socket.transform))
	}

	p.obj = core.Object{
		classname = PICKUP,
		prefab    = prefab,
		vtable    = &pickup_vtable,
		payload   = p,
		transform = local,
	}
	// prefab-level default state flags (e.g. "suppressed": "true")
	if core.prefab_param_bool(prefab, "suppressed", false) {
		core.object_tag_set(&p.obj, "suppressed")
	}
	return &p.obj
}

@(private)
pickup_draw :: proc(o: ^core.Object) {
	p := (^Pickup)(o.payload)
	if p.prefab == nil || !p.prefab.loaded {
		return
	}
	// interaction highlight: additive glow (only while lying in the world)
	glow := p.highlighted && o.parent == nil
	if glow {
		engine.lighting_set_emissive(0.9)
	}
	core.draw_model(p.prefab.model, core.object_world_transform(o), rl.WHITE)
	if glow {
		engine.lighting_set_emissive(0.0)
	}
}

@(private)
pickup_prompt :: proc(o: ^core.Object, actor: ^core.Object) -> core.Interact_Prompt {
	p := (^Pickup)(o.payload)
	if o.parent != nil { return {} } // already held / attached
	if len(p.attach_socket) > 0 { // attachment: only usable while a fitting firearm is held
		if actor == nil || actor.payload == nil { return {} }
		pl := (^player.Player)(actor.payload)
		gun := pl.right_hand
		if gun == nil || core.prefab_socket(gun.prefab, p.attach_socket) == nil { return {} }
		if len(p.attach_tag) > 0 && core.object_tag(gun, p.attach_tag) { return {} }
		return core.Interact_Prompt{verb = p.verb, range = p.range, offset = p.prompt_h, ok = true}
	}
	if actor != nil && actor.payload != nil {
		pl := (^player.Player)(actor.payload)
		if player.player_hand_reserved(pl, p.hand) { return {} }
		if core.prefab_two_handed(p.prefab) && player.player_hand_reserved(pl, player.other_hand(p.hand)) { return {} }
	}
	return core.Interact_Prompt{
		verb   = p.verb,
		range  = p.range,
		offset = p.prompt_h,
		ok     = true,
	}
}

@(private)
pickup_highlight :: proc(o: ^core.Object, on: bool) {
	p := (^Pickup)(o.payload)
	p.highlighted = on
}

@(private)
pickup_interact :: proc(o: ^core.Object, actor: ^core.Object) -> bool {
	p := (^Pickup)(o.payload)
	if actor == nil || actor.payload == nil {
		return false
	}
	pl := (^player.Player)(actor.payload)
	if len(p.attach_socket) > 0 {
		// attach to the held firearm: parent-child at the weapon socket + set its state tag
		gun := pl.right_hand
		if gun == nil { return false }
		sock := core.prefab_socket(gun.prefab, p.attach_socket)
		if sock == nil { return false }
		o.parent = gun
		o.transform = sock.transform
		p.highlighted = false
		if len(p.attach_tag) > 0 { core.object_tag_set(gun, p.attach_tag, true) }
		return true // stays live as a child of the weapon
	}
	if !player.player_take(pl, o, p.hand, p.hold) {
		return false
	}
	p.highlighted = false
	o.remove_me = true // despawn from the world; the player now owns it (child of the wrist/anchor)
	return true
}

@(private)
pickup_display_name :: proc(o: ^core.Object) -> string {
	p := (^Pickup)(o.payload)
	return p.item_name
}

// ---- firearm helpers (firearms are pickups with an `ammo` param) ----
pickup_is_firearm :: proc(o: ^core.Object) -> bool {
	if o == nil || o.classname != PICKUP { return false }
	return ((^Pickup)(o.payload)).has_ammo
}

// pickup_try_fire consumes a round and fires the weapon's fx tree: one call walks every
// child (sounds gated on weapon state, muzzle flash, future effects). The weapon state
// itself decides which children actually do something.
pickup_try_fire :: proc(o: ^core.Object, actor: ^core.Object = nil) -> bool {
	if !pickup_is_firearm(o) { return false }
	p := (^Pickup)(o.payload)
	if p.ammo <= 0 { return false }
	p.ammo -= 1
	core.object_fire_tree(o, actor)
	return true
}

// pickup_ammo reports the rounds left in a firearm (ok = false if not a firearm).
pickup_ammo :: proc(o: ^core.Object) -> (ammo: f32, ok: bool) {
	if !pickup_is_firearm(o) { return 0, false }
	return ((^Pickup)(o.payload)).ammo, true
}

pickup_can_reload :: proc(o: ^core.Object) -> bool {
	if !pickup_is_firearm(o) { return false }
	p := (^Pickup)(o.payload)
	return p.ammo < p.ammo_max
}

pickup_reload :: proc(o: ^core.Object) -> bool {
	if !pickup_is_firearm(o) { return false }
	p := (^Pickup)(o.payload)
	if p.ammo >= p.ammo_max { return false }
	p.ammo = p.ammo_max
	return true
}

@(private)
pickup_net_capture :: proc(o: ^core.Object, st: ^sim.Entity_Net) {
	p := (^Pickup)(o.payload)
	if p.has_ammo {
		sim.entity_set_prop(st, sim.prop_key("ammo"), p.ammo)
	}
}

@(private)
pickup_net_apply :: proc(o: ^core.Object, st: ^sim.Entity_Net) {
	p := (^Pickup)(o.payload)
	if p.has_ammo {
		if v, ok := sim.entity_get_prop(st, sim.prop_key("ammo")); ok {
			p.ammo = v
		}
	}
}

// pickup_net_hold reports the local transform used when the item is carried in a hand.
@(private)
pickup_net_hold :: proc(o: ^core.Object) -> core.Transform {
	p := (^Pickup)(o.payload)
	return p.hold
}

@(private)
pickup_destroy :: proc(o: ^core.Object) {
	p := (^Pickup)(o.payload)
	free(p)
}
