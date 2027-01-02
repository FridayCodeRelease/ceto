// core/object — the base object record and its behaviour table.
//
// An Object is the runtime counterpart of a prefab: the identity (classname), the local
// transform, the parent link, and a vtable of procs. The concrete behaviour lives in a
// module's own struct, pointed to by `payload` (Odin has no inheritance, so the vtable +
// payload stand in for a class with virtual methods).
package core

import rl "vendor:raylib"
import "core:strconv"
import "core:strings"
import sim "../sim"

Object :: struct {
	classname: string,
	prefab:    ^Prefab,
	vtable:    ^Object_VTable,
	payload:   rawptr,
	transform: Transform, // LOCAL, relative to `parent` (world for roots)
	parent:    ^Object,
	hidden:    bool, // not drawn, nor anything fitted to it (inside a backpack)
	solid:     bool, // bullets hit its mesh
	dead:      bool, // used up: destroyed at the next sweep
	remove_me: bool, // set by behaviour to despawn from the world list (owner keeps it)
	runtime:   bool, // created while playing, not placed by the level
	tracked:   bool, // the network layer knows about it
	net_id:    u32,  // stable replicated id from the world-manifest instance (0 = not replicated)
	params:    map[string]string, // per-instance param overrides (child bindings etc.)
	children:  [dynamic]^Object, // live child objects (spawned off this prefab's sockets)
	tags:      map[string]bool,  // generic object state flags (e.g. "suppressed") read by fx
}

// Shot_Hit is the result of a projectile ray query: where it landed, the surface normal and
// how far the ray travelled. Passed to the generic `impact` hook of an object's fx children.
Shot_Hit :: struct {
	hit:      bool,
	position: rl.Vector3,
	normal:   rl.Vector3,
	distance: f32,
	body:     rawptr, // the player that was hit, if any (nil = world)
	head:     bool,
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
	// Optional "triggered" hook (weapon fires, machine starts, ...). The object's children
	// receive it too via object_fire_tree, so fx (sound, muzzle flash) are just child objects.
	fire: proc(o: ^Object, actor: ^Object),
	// Optional "impact" hook: something the object fired hit a surface here. Walked over the
	// subtree by object_impact_tree (decals, impact sounds, sparks...).
	impact: proc(o: ^Object, h: Shot_Hit),
	// Optional "reload" hook: a reload of `duration` seconds started. Walked over the subtree
	// by object_reload_tree so reload sounds/anims are just more children.
	reload: proc(o: ^Object, duration: f32),
}

// object_world_transform composes the local transform up the parent chain.
object_world_transform :: proc(o: ^Object) -> Transform {
	t := o.transform
	if o.parent != nil {
		return transform_compose(object_world_transform(o.parent), t)
	}
	return t
}

// object_visible is false when the object or anything it is fitted to is hidden.
object_visible :: proc(o: ^Object) -> bool {
	for q := o; q != nil; q = q.parent { if q.hidden { return false } }
	return true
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

// object_fire triggers the object's own `fire` hook (if any).
object_fire :: proc(o: ^Object, actor: ^Object = nil) {
	if o != nil && o.vtable != nil && o.vtable.fire != nil {
		o.vtable.fire(o, actor)
	}
}

// object_fire_tree fires every descendant of `o` (depth-first, not `o` itself). One call
// from the weapon's fire path drives its whole fx subtree: sounds, muzzle flash, and any
// future effect that is simply another child prefab. Reusable for any firing object.
object_fire_tree :: proc(o: ^Object, actor: ^Object = nil) {
	if o == nil { return }
	for c in o.children {
		object_fire(c, actor)
		object_fire_tree(c, actor)
	}
}

// object_impact notifies the object that a shot it (or an ancestor) fired hit a surface.
object_impact :: proc(o: ^Object, h: Shot_Hit) {
	if o != nil && o.vtable != nil && o.vtable.impact != nil {
		o.vtable.impact(o, h)
	}
}

// object_impact_tree delivers a shot hit to every child of `o` (depth-first, not `o`).
object_impact_tree :: proc(o: ^Object, h: Shot_Hit) {
	if o == nil { return }
	for c in o.children {
		object_impact(c, h)
		object_impact_tree(c, h)
	}
}

// object_reload notifies the object that a reload started (duration in seconds).
object_reload :: proc(o: ^Object, duration: f32) {
	if o != nil && o.vtable != nil && o.vtable.reload != nil {
		o.vtable.reload(o, duration)
	}
}

// object_reload_tree tells every child of `o` (depth-first) that a reload started.
object_reload_tree :: proc(o: ^Object, duration: f32) {
	if o == nil { return }
	for c in o.children {
		object_reload(c, duration)
		object_reload_tree(c, duration)
	}
}

// object_param reads a string param: instance overrides first, then the prefab sidecar.
object_param :: proc(o: ^Object, key: string, default_value := "") -> string {
	if o == nil { return default_value }
	if o.params != nil {
		if v, ok := o.params[key]; ok { return v }
	}
	if o.prefab != nil { return prefab_param(o.prefab, key, default_value) }
	return default_value
}

object_param_f32 :: proc(o: ^Object, key: string, default_value: f32) -> f32 {
	if o == nil { return default_value }
	if o.params != nil {
		if v, ok := o.params[key]; ok {
			if f, ok2 := strconv.parse_f64(v); ok2 { return f32(f) }
		}
	}
	if o.prefab != nil { return prefab_param_f32(o.prefab, key, default_value) }
	return default_value
}

object_param_bool :: proc(o: ^Object, key: string, default_value: bool) -> bool {
	if o == nil { return default_value }
	if o.params != nil {
		if v, ok := o.params[key]; ok {
			if b, ok2 := strconv.parse_bool(v); ok2 { return b }
		}
	}
	if o.prefab != nil { return prefab_param_bool(o.prefab, key, default_value) }
	return default_value
}

// object_tag reads a generic boolean state flag on the object (missing = false).
object_tag :: proc(o: ^Object, name: string) -> bool {
	if o == nil || o.tags == nil { return false }
	return o.tags[name]
}

// object_tag_set writes a generic boolean state flag (e.g. "suppressed" on a weapon).
object_tag_set :: proc(o: ^Object, name: string, on := true) {
	if o == nil { return }
	if o.tags == nil { o.tags = make(map[string]bool) }
	if name in o.tags { o.tags[name] = on } else if on { o.tags[strings.clone(name)] = on }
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
