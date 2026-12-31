// engine/mesh — turn plain Odin slices into raylib GPU meshes.
//
// raylib's Unload callbacks free mesh arrays with its own allocator, so any
// hand-built mesh must hand over memory allocated by raylib (MemAlloc). This
// module hides that rule: callers build a Mesh_Data with ordinary slices, and
// `model_from_data` copies it into raylib-owned memory and uploads it.
package engine

import rl "vendor:raylib"
import "core:c"
import "core:mem"

Mesh_Data :: struct {
	vertices:  []f32, // 3 per vertex
	texcoords: []f32, // 2 per vertex
	normals:   []f32, // 3 per vertex
	colors:    []u8,  // 4 per vertex (RGBA)
	indices:   []u16, // 3 per triangle
}

mesh_data_delete :: proc(md: ^Mesh_Data) {
	if md.vertices  != nil { delete(md.vertices);  md.vertices = nil }
	if md.texcoords != nil { delete(md.texcoords); md.texcoords = nil }
	if md.normals   != nil { delete(md.normals);   md.normals = nil }
	if md.colors    != nil { delete(md.colors);    md.colors = nil }
	if md.indices   != nil { delete(md.indices);   md.indices = nil }
}

@(private)
copy_into_raylib :: proc(dst: ^rawptr, src: rawptr, count: int, elem_size: int) {
	if count == 0 || src == nil {
		dst^ = nil
		return
	}
	bytes := count * elem_size
	p := rl.MemAlloc(c.uint(bytes))
	if p != nil {
		mem.copy(p, src, bytes)
	}
	dst^ = p
}

// mesh_from_data builds and uploads a GPU mesh. The returned mesh owns its
// buffers (freed by UnloadModel/UnloadMesh); `md` remains owned by the caller.
mesh_from_data :: proc(md: Mesh_Data, is_dynamic: bool) -> rl.Mesh {
	m: rl.Mesh
	m.vertexCount = c.int(len(md.vertices) / 3)
	m.triangleCount = c.int(len(md.indices) / 3)

	copy_into_raylib((^rawptr)(&m.vertices),  raw_data(md.vertices),  len(md.vertices),  size_of(f32))
	copy_into_raylib((^rawptr)(&m.texcoords), raw_data(md.texcoords), len(md.texcoords), size_of(f32))
	copy_into_raylib((^rawptr)(&m.normals),   raw_data(md.normals),   len(md.normals),   size_of(f32))
	copy_into_raylib((^rawptr)(&m.colors),    raw_data(md.colors),    len(md.colors),    size_of(u8))
	copy_into_raylib((^rawptr)(&m.indices),   raw_data(md.indices),   len(md.indices),   size_of(u16))

	rl.UploadMesh(&m, is_dynamic)
	return m
}

// model_from_data wraps a fresh mesh in a single-material model.
model_from_data :: proc(md: Mesh_Data, is_dynamic: bool) -> rl.Model {
	return rl.LoadModelFromMesh(mesh_from_data(md, is_dynamic))
}

// push_positions re-uploads the Y-displaced position array of a dynamic mesh.
// `mesh` must have been uploaded with dynamic=true.
mesh_update_positions :: proc(mesh: rl.Mesh, positions: []f32) {
	rl.UpdateMeshBuffer(mesh, 0, raw_data(positions), c.int(len(positions) * size_of(f32)), 0)
}
