// core/world_manifest — load a level's world manifest and spawn its instances.
//
// A world manifest (assets/world/<level>/<level>.world.json) is a plain list of placed
// prefab instances (see docs/MANIFEST.md). This loader reads it and spawns each instance
// through the prefab library + registry, the same path a single prefab takes.
package core

import "core:encoding/json"
import "core:fmt"
import "core:os"
import sim "../sim"

@(private)
World_Manifest :: struct {
	name:      string,
	instances: []World_Instance,
}

@(private)
World_Instance :: struct {
	id:       string,
	prefab:   string,
	position: [3]f32,
	rotation: [4]f32,
	scale:    f32,
}

world_manifest_path :: proc(level: string) -> string {
	return fmt.tprintf("assets/world/%s/%s.world.json", level, level)
}

// world_spawn_file loads a world manifest and spawns every instance into `ents`.
// Returns the number of instances spawned.
world_spawn_file :: proc(reg: ^Registry, lib: ^Prefab_Library, ents: ^Entities, path: string) -> int {
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil {
		fmt.eprintfln("core: cannot read world manifest '%s'", path)
		return 0
	}
	defer delete(data)

	wm: World_Manifest
	if uerr := json.unmarshal(data, &wm); uerr != nil {
		fmt.eprintfln("core: bad world manifest '%s': %v", path, uerr)
		return 0
	}

	count := 0
	for inst in wm.instances {
		prefab := prefab_library_get(lib, inst.prefab)
		if prefab == nil {
			fmt.eprintfln("core: world instance '%s' -> unknown prefab '%s'", inst.id, inst.prefab)
			continue
		}
		rot := quat_make(inst.rotation[0], inst.rotation[1], inst.rotation[2], inst.rotation[3])
		if rot.x == 0 && rot.y == 0 && rot.z == 0 && rot.w == 0 {
			rot = quat_identity()
		}
		sc := inst.scale
		if sc == 0 {
			sc = 1
		}
		xf := Transform{
			position = {inst.position[0], inst.position[1], inst.position[2]},
			rotation = rot,
			scale    = sc,
		}
		if obj := spawn_prefab(reg, lib, ents, prefab, xf, nil); obj != nil {
			obj.net_id = sim.net_id_hash(inst.id)
			count += 1
		}
	}
	return count
}
