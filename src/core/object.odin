// core/object — the base object record and its behaviour table.
//
// An Object is the runtime counterpart of a prefab: the identity (classname), the local
// transform, the parent link, and a vtable of procs. The concrete behaviour lives in a
// module's own struct, pointed to by `payload` (Odin has no inheritance, so the vtable +
// payload stand in for a class with virtual methods).
package core

import rl "vendor:raylib"
import sim "../sim"

Object :: struct {
	classname: string,
	prefab:    ^Prefab,
	vtable:    ^Object_VTable,
	payload:   rawptr,
	transform: Transform, // LOCAL, relative to `parent` (world for roots)
	parent:    ^Object,
	remove_me: bool, // set by behaviour to despawn from the world list (owner keeps it)
	net_id:    u32,  // stable replicated id from the world-manifest instance (0 = not replicated)
}

// Interact_Prompt is what an interactable object advertises to the interaction system:
// the verb shown in "PRESS F TO <VERB>", the reach distance, and how high above its origin
// the HUD prompt floats.
Interact_Prompt :: struct {
	verb:   string, // e.g. "PICK UP" (data-driven from prefab params)
	range:  f32,    // max distance from the actor, metres
	offset: f32,    // prompt height above the object origin, metres
	ok:     bool,   // false when currently not interactable (held, busy, ...)
}

Object_VTable :: struct {
	// All may be nil; callers guard.
	update:    proc(o: ^Object, dt: f32),
	draw:      proc(o: ^Object),
	interact:  proc(o: ^Object, actor: ^Object) -> bool,
	destroy:   proc(o: ^Object),
	// Optional interaction interface (an object becomes interactable by providing these):
	prompt:    proc(o: ^Object, actor: ^Object) -> Interact_Prompt,
	highlight: proc(o: ^Object, on: bool),
	// Optional human-readable name for UI (inventory, etc.). Falls back to classname.
	display_name: proc(o: ^Object) -> string,
	// Optional replication hooks (generic holder/transform is handled by the net layer):
	// net_capture writes item-specific props into the state; net_apply reads them back;
	// net_hold returns the local transform used when the item is carried by a player.
	net_capture: proc(o: ^Object, st: ^sim.Entity_Net),
	net_apply:   proc(o: ^Object, st: ^sim.Entity_Net),
	net_hold:    proc(o: ^Object) -> Transform,
}

// object_world_transform composes the local transform up the parent chain.
object_world_transform :: proc(o: ^Object) -> Transform {
	t := o.transform
	if o.parent != nil {
		return transform_compose(object_world_transform(o.parent), t)
	}
	return t
}

object_update :: proc(o: ^Object, dt: f32) {
	if o.vtable != nil && o.vtable.update != nil {
		o.vtable.update(o, dt)
	}
}

object_draw :: proc(o: ^Object) {
	if o.vtable != nil && o.vtable.draw != nil {
		o.vtable.draw(o)
	}
}

object_interact :: proc(o: ^Object, actor: ^Object) -> bool {
	if o.vtable != nil && o.vtable.interact != nil {
		return o.vtable.interact(o, actor)
	}
	return false
}

object_highlight :: proc(o: ^Object, on: bool) {
	if o.vtable != nil && o.vtable.highlight != nil {
		o.vtable.highlight(o, on)
	}
}

// object_prompt returns the object's interaction prompt and whether it is interactable.
object_prompt :: proc(o: ^Object, actor: ^Object) -> Interact_Prompt {
	if o.vtable != nil && o.vtable.prompt != nil {
		return o.vtable.prompt(o, actor)
	}
	return {}
}

object_destroy :: proc(o: ^Object) {
	if o.vtable != nil && o.vtable.destroy != nil {
		o.vtable.destroy(o)
	}
}

// object_is_interactable is true if the object advertises the interaction interface.
object_is_interactable :: proc(o: ^Object) -> bool {
	return o != nil && o.vtable != nil && o.vtable.prompt != nil
}

// object_display_name returns the object's UI name (falls back to its classname).
object_display_name :: proc(o: ^Object) -> string {
	if o == nil {
		return ""
	}
	if o.vtable != nil && o.vtable.display_name != nil {
		if n := o.vtable.display_name(o); len(n) > 0 {
			return n
		}
	}
	return o.classname
}

// object_net_capture asks the object to fill its custom replicated props.
object_net_capture :: proc(o: ^Object, st: ^sim.Entity_Net) {
	if o.vtable != nil && o.vtable.net_capture != nil {
		o.vtable.net_capture(o, st)
	}
}

// object_net_apply asks the object to read its custom replicated props from the state.
object_net_apply :: proc(o: ^Object, st: ^sim.Entity_Net) {
	if o.vtable != nil && o.vtable.net_apply != nil {
		o.vtable.net_apply(o, st)
	}
}

// object_net_hold returns the transform used when this item is carried in a hand.
object_net_hold :: proc(o: ^Object) -> Transform {
	if o.vtable != nil && o.vtable.net_hold != nil {
		return o.vtable.net_hold(o)
	}
	return transform_identity()
}
