// core/spawn — instantiate a prefab (and its children) into live objects.
//
// A spawner is looked up by the prefab's classname. Children are constructed at their
// socket's local transform and parented to the shell, so leaves only ever see local space.
package core

import "core:fmt"
import "core:time"
import sim "../sim"

// spawn_prefab constructs the object for `prefab` at `local` (relative to `parent`, or
// world if parent is nil), attaches any children at their sockets, and appends everything
// to `ents`. Returns the root object (or nil if no spawner is registered).
spawn_prefab :: proc(reg: ^Registry, lib: ^Prefab_Library, ents: ^Entities, prefab: ^Prefab, local: Transform, parent: ^Object = nil) -> ^Object {
	spawn, ok := reg.spawners[prefab.classname]
	if !ok {
		fmt.eprintfln("core: no spawner for classname '%s' (prefab '%s')", prefab.classname, prefab.name)
		return nil
	}
	o := spawn(prefab, local)
	if o == nil {
		return nil
	}
	o.parent = parent
	if parent != nil {
		append(&parent.children, o)
	}
	entities_add(ents, o)

	for c in prefab.children {
		sock := prefab_socket(prefab, c.socket)
		if sock == nil {
			fmt.eprintfln("core: prefab '%s': child socket '%s' not found", prefab.name, c.socket)
			continue
		}
		child_prefab := prefab_library_get(lib, c.prefab)
		if child_prefab == nil {
			continue
		}
		child := spawn_prefab(reg, lib, ents, child_prefab, sock.transform, o)
		if child != nil && len(c.params) > 0 {
			// per-binding param overrides (instance params win over the child prefab's)
			if child.params == nil {
				child.params = make(map[string]string)
			}
			for k, v in c.params {
				child.params[k] = v
			}
		}
	}
	return o
}

// World bundles what it takes to create and find live objects, so callers pass one thing.
World :: struct {
	reg:     ^Registry,
	lib:     ^Prefab_Library,
	ents:    ^Entities,
	terrain: Terrain_Query,
	next_id: u32, // salt for ids of objects spawned at run time
}

// world_spawn creates a prefab by name at run time, with a fresh replicated id.
world_spawn :: proc(w: ^World, name: string, local: Transform, net_id: u32 = 0) -> ^Object {
	pf := prefab_library_get(w.lib, name)
	if pf == nil { return nil }
	o := spawn_prefab(w.reg, w.lib, w.ents, pf, local)
	if o == nil { return nil }
	o.net_id = net_id
	o.runtime = true
	if net_id == 0 {
		w.next_id += 1
		o.net_id = sim.net_id_hash(fmt.tprintf("spawn.%d.%d", w.next_id, rand_salt()))
	}
	return o
}

@(private)
rand_salt :: proc() -> i64 { return time.now()._nsec }
