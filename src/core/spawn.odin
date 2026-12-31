// core/spawn — instantiate a prefab (and its children) into live objects.
//
// A spawner is looked up by the prefab's classname. Children are constructed at their
// socket's local transform and parented to the shell, so leaves only ever see local space.
package core

import "core:fmt"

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
