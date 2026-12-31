// core/registry — classname -> spawner.
//
// Concrete object modules register their spawner here at startup; the loader resolves a
// prefab's `classname` through it. This is the one table that turns data into behaviour.
package core

Spawn_Proc :: proc(prefab: ^Prefab, local: Transform) -> ^Object

Registry :: struct {
	spawners: map[string]Spawn_Proc,
}

registry_init :: proc(r: ^Registry) {
	r.spawners = make(map[string]Spawn_Proc)
}

registry_destroy :: proc(r: ^Registry) {
	delete(r.spawners)
	r.spawners = nil
}

registry_register :: proc(r: ^Registry, classname: string, spawn: Spawn_Proc) {
	r.spawners[classname] = spawn
}
