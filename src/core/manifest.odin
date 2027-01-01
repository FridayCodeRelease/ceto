// core/manifest — the sidecar loader: prefab name -> Prefab, and a library/cache of them.
//
// raylib can load geometry but not prefab semantics (classname, sockets, children), so we
// carry those in `<name>.prefab.json` and parse them here. Path convention:
//   prefab "world.island" -> assets/world/island/island.prefab.json  (+ island.glb)
package core

import rl "vendor:raylib"
import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:strings"
import engine "../engine"

@(private)
Prefab_Manifest :: struct {
	name:      string,
	classname: string,
	mesh:      string,
	sockets:   []Socket_JSON,
	children:  []Child_JSON,
	params:    map[string]string,
	grip_pose: []Grip_Bone,
	grip_prone_pose: []Grip_Bone,
}

@(private)
Socket_JSON :: struct {
	name:     string,
	position: [3]f32,
	rotation: [4]f32,
	scale:    f32,
}

@(private)
Child_JSON :: struct {
	socket: string,
	prefab: string,
	params: map[string]string,
}

prefab_stem :: proc(name: string) -> string {
	for i := len(name) - 1; i >= 0; i -= 1 {
		if name[i] == '.' {
			return name[i + 1:]
		}
	}
	return name
}

// prefab_asset_dir returns the asset folder for a prefab name (temp-allocated string).
prefab_asset_dir :: proc(name: string) -> string {
	rel, _ := strings.replace_all(name, ".", "/", context.temp_allocator)
	return fmt.tprintf("assets/%s", rel)
}

prefab_load_from_disk :: proc(name: string) -> ^Prefab {
	dir := prefab_asset_dir(name)
	stem := prefab_stem(name)
	manifest_path := fmt.tprintf("%s/%s.prefab.json", dir, stem)

	data, err := os.read_entire_file(manifest_path, context.allocator)
	if err != nil {
		fmt.eprintfln("core: cannot read prefab manifest '%s'", manifest_path)
		return nil
	}
	defer delete(data)

	mj: Prefab_Manifest
	if uerr := json.unmarshal(data, &mj); uerr != nil {
		fmt.eprintfln("core: bad prefab manifest '%s': %v", manifest_path, uerr)
		return nil
	}

	p := new(Prefab)
	p.name = strings.clone(name)
	p.classname = mj.classname
	p.dir = strings.clone(dir)
	p.mesh_file = mj.mesh
	p.params = mj.params
	p.grip_pose = mj.grip_pose
	p.grip_prone_pose = mj.grip_prone_pose

	if len(mj.sockets) > 0 {
		p.sockets = make([]Socket, len(mj.sockets))
		for s, i in mj.sockets {
			rot := quat_make(s.rotation[0], s.rotation[1], s.rotation[2], s.rotation[3])
			if rot.x == 0 && rot.y == 0 && rot.z == 0 && rot.w == 0 {
				rot = quat_identity()
			}
			sc := s.scale
			if sc == 0 {
				sc = 1
			}
			p.sockets[i] = Socket{
				name      = s.name,
				transform = Transform{
					position = {s.position[0], s.position[1], s.position[2]},
					rotation = rot,
					scale    = sc,
				},
			}
		}
	}

	if len(mj.children) > 0 {
		p.children = make([]Child_Binding, len(mj.children))
		for c, i in mj.children {
			p.children[i] = Child_Binding{socket = c.socket, prefab = c.prefab, params = c.params}
		}
	}

	if len(p.mesh_file) > 0 {
		model_path := fmt.ctprintf("%s/%s", p.dir, p.mesh_file)
		p.model = rl.LoadModel(model_path)
		// without mipmaps detailed metal sparkles as soon as it is a few metres away
		for m in 0 ..< int(p.model.materialCount) {
			tex := &p.model.materials[m].maps[rl.MaterialMapIndex.ALBEDO].texture
			if tex.id == 0 || tex.width <= 4 || tex.mipmaps > 1 { continue }
			rl.GenTextureMipmaps(tex)
			rl.SetTextureFilter(tex^, .TRILINEAR)
		}
		p.loaded = p.model.meshCount > 0
		if !p.loaded {
			fmt.eprintfln("core: failed to load prefab mesh '%s'", model_path)
		} else {
			p.bounds = rl.GetModelBoundingBox(p.model)
			engine.lighting_apply(&p.model)
		}
	}

	return p
}

prefab_destroy :: proc(p: ^Prefab) {
	if p == nil {
		return
	}
	if p.loaded {
		rl.UnloadModel(p.model)
		p.loaded = false
	}
	delete(p.sockets)
	delete(p.children)
	delete(p.params)
	delete(p.grip_pose)
	delete(p.grip_prone_pose)
	free(p)
}

// ---- prefab library (name -> loaded prefab) --------------------------------
Prefab_Library :: struct {
	prefabs: map[string]^Prefab,
}

prefab_library_init :: proc(lib: ^Prefab_Library) {
	lib.prefabs = make(map[string]^Prefab)
}

prefab_library_get :: proc(lib: ^Prefab_Library, name: string) -> ^Prefab {
	if p, ok := lib.prefabs[name]; ok {
		return p
	}
	p := prefab_load_from_disk(name)
	if p == nil {
		return nil
	}
	lib.prefabs[strings.clone(name)] = p
	return p
}

prefab_library_destroy :: proc(lib: ^Prefab_Library) {
	for _, p in lib.prefabs {
		prefab_destroy(p)
	}
	delete(lib.prefabs)
	lib.prefabs = nil
}
