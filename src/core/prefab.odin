// core/prefab — the runtime shape of a prefab sidecar.
//
// A Prefab is data: classname + loaded mesh + sockets + child bindings + params. It owns
// the loaded model (shared by all instances). See docs/MANIFEST.md for the on-disk form.
package core

import rl "vendor:raylib"
import "core:strconv"

Socket :: struct {
	name:      string,
	transform: Transform,
}

Child_Binding :: struct {
	socket: string,
	prefab: string,
	params: map[string]string,
}

// A masked pose record is a bone's parent-local rotation on the character's rig.
// Item sockets carry positions/orientations in ITEM space; the pose is separate.
Grip_Bone :: struct {
	name: string,
	rotation: [4]f32, // xyzw, parent-local on the character skeleton
}

Prefab :: struct {
	name:      string,
	classname: string,
	dir:       string,
	mesh_file: string,
	model:     rl.Model,
	loaded:    bool,
	bounds:    rl.BoundingBox, // of the model, item space
	sockets:   []Socket,
	children:  []Child_Binding,
	params:    map[string]string,
	grip_pose: []Grip_Bone,
	grip_prone_pose: []Grip_Bone,
}

prefab_param :: proc(p: ^Prefab, key: string, default_value := "") -> string {
	if v, ok := p.params[key]; ok {
		return v
	}
	return default_value
}

prefab_param_f32 :: proc(p: ^Prefab, key: string, default_value: f32) -> f32 {
	if v, ok := p.params[key]; ok {
		if f, ok2 := strconv.parse_f64(v); ok2 {
			return f32(f)
		}
	}
	return default_value
}

prefab_param_bool :: proc(p: ^Prefab, key: string, default_value: bool) -> bool {
	if v, ok := p.params[key]; ok {
		if b, ok2 := strconv.parse_bool(v); ok2 {
			return b
		}
	}
	return default_value
}

// prefab_socket finds a socket by name (nil if absent).
prefab_socket :: proc(p: ^Prefab, name: string) -> ^Socket {
	for &s in p.sockets {
		if s.name == name {
			return &s
		}
	}
	return nil
}


// The primary socket is the frame of the character wrist expressed in item space.
prefab_grip_socket :: proc(p: ^Prefab, left: bool) -> ^Socket {
	if p == nil { return nil }
	return prefab_socket(p, "socket.grip.left" if left else "socket.grip.right")
}

prefab_two_handed :: proc(p: ^Prefab) -> bool {
	if p == nil { return false }
	return prefab_param_bool(p, "two_handed", false) &&
		prefab_grip_socket(p, true) != nil && prefab_grip_socket(p, false) != nil
}
