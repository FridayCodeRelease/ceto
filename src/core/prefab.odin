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

Prefab :: struct {
	name:      string,
	classname: string,
	dir:       string,
	mesh_file: string,
	model:     rl.Model,
	loaded:    bool,
	sockets:   []Socket,
	children:  []Child_Binding,
	params:    map[string]string,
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
