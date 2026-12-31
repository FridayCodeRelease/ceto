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
	if o.parent != nil { return {} } // already held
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
