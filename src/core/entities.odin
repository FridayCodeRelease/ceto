// core/entities — the flat list of live objects the world owns.
//
// Spawned roots and their children all live here; parent links carry the transforms. The
// manager drives the vtable uniformly (update on the fixed step, draw at render).
package core

Entities :: struct {
	items: [dynamic]^Object,
}

entities_init :: proc(e: ^Entities) {
	e.items = make([dynamic]^Object)
}

entities_add :: proc(e: ^Entities, o: ^Object) {
	if o != nil {
		append(&e.items, o)
	}
}

entities_contains :: proc(e: ^Entities, o: ^Object) -> bool {
	for it in e.items {
		if it == o {
			return true
		}
	}
	return false
}

entities_update :: proc(e: ^Entities, dt: f32) {
	for o in e.items {
		object_update(o, dt)
	}
}

entities_draw :: proc(e: ^Entities) {
	for o in e.items {
		object_draw(o)
	}
}

// entities_sweep removes objects that a behaviour flagged `remove_me` (e.g. a picked-up
// item that the player/hand now owns). It does NOT destroy them — ownership moved.
entities_sweep :: proc(e: ^Entities) {
	n := 0
	for o in e.items { if o != nil && o.dead { for c in o.children { c.dead = true } } }
	for i in 0 ..< len(e.items) {
		o := e.items[i]
		if o != nil && o.dead { object_destroy(o); continue }
		if o == nil || o.remove_me {
			continue
		}
		e.items[n] = o
		n += 1
	}
	if n != len(e.items) {
		resize(&e.items, n)
	}
}

entities_destroy :: proc(e: ^Entities) {
	// Reverse order so children are freed before their parents.
	for i := len(e.items) - 1; i >= 0; i -= 1 {
		object_destroy(e.items[i])
	}
	delete(e.items)
	e.items = nil
}
