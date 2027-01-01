// game/fx/decal — bullet-hole decals left on surfaces by shot impacts.
//
// `fx.decal` is a child of the weapon. The tracer raycast delivers a Shot_Hit via
// core.object_impact_tree; the decal object keeps a small ring buffer of world-space hits
// (position, surface normal, random spin/size) and draws each as a surface-aligned alpha
// quad (offset slightly along the normal). Oldest marks are recycled once the buffer fills
// (`max` param). Decals stay where the shot landed even as the weapon moves.
package fx

import rl "vendor:raylib"
import rlgl "vendor:raylib/rlgl"
import "core:fmt"

import core "../../core"
import engine "../../engine"

FX_DECAL :: "fx.decal"

@(private)
DECAL_CAP :: 96

Decal_Entry :: struct {
	pos:    rl.Vector3,
	normal: rl.Vector3,
	spin:   f32,
	size:   f32,
}

Decal_Fx :: struct {
	items: [DECAL_CAP]Decal_Entry,
	count: int,
	next:  int,
	rng:   engine.Rng,
}

@(private)
decal_vtable := core.Object_VTable{
	draw    = fx_decal_draw,
	impact  = fx_decal_impact,
	destroy = fx_decal_destroy,
}

@(private)
fx_decal_spawn :: proc(prefab: ^core.Prefab, local: core.Transform) -> ^core.Object {
	f := new(Decal_Fx)
	engine.rng_seed(&f.rng, u64(uintptr(f)) ~ 0x5A17D3C9B4127E01)
	o := new(core.Object)
	o^ = core.Object{
		classname = FX_DECAL,
		prefab    = prefab,
		vtable    = &decal_vtable,
		payload   = f,
		transform = local,
	}
	return o
}

@(private)
fx_decal_destroy :: proc(o: ^core.Object) {
	free(o.payload)
	free(o)
}

@(private)
fx_decal_impact :: proc(o: ^core.Object, h: core.Shot_Hit) {
	if !h.hit || h.body != nil { // people do not keep bullet holes
		return
	}
	f := (^Decal_Fx)(o.payload)
	maxn := clamp(int(core.object_param_f32(o, "max", 48)), 1, DECAL_CAP)
	base := core.object_param_f32(o, "size", 0.11)
	e := Decal_Entry{
		pos    = h.position + h.normal * 0.02,
		normal = h.normal,
		spin   = engine.rng_range(&f.rng, 0, 6.2831853),
		size   = base * engine.rng_range(&f.rng, 0.8, 1.2),
	}
	if f.count < maxn {
		f.items[f.count] = e
		f.count += 1
	} else {
		f.items[f.next % maxn] = e
		f.next = (f.next + 1) % maxn
	}
}

@(private)
decal_ready: bool
@(private)
decal_model: rl.Model
@(private)
decal_tex: rl.Texture2D
@(private)
decal_tex_path: string

@(private)
decal_ensure :: proc(path: string) -> bool {
	if decal_ready && decal_tex_path == path {
		return true
	}
	if decal_ready {
		rl.UnloadTexture(decal_tex)
		rl.UnloadModel(decal_model)
		decal_ready = false
	}
	v := [?]f32{-0.5, 0, -0.5, 0.5, 0, -0.5, 0.5, 0, 0.5, -0.5, 0, 0.5}
	uv := [?]f32{0, 0, 1, 0, 1, 1, 0, 1}
	n := [?]f32{0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0}
	idx := [?]u16{0, 1, 2, 0, 2, 3}
	col := [?]u8{255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255}
	md := engine.Mesh_Data{
		vertices  = v[:],
		texcoords = uv[:],
		normals   = n[:],
		colors    = col[:],
		indices   = idx[:],
	}
	m := engine.mesh_from_data(md, false)
	model := rl.LoadModelFromMesh(m)
	tex := rl.LoadTexture(fmt.ctprintf("%s", path))
	if model.meshCount == 0 || tex.id == 0 {
		if tex.id != 0 { rl.UnloadTexture(tex) }
		if model.meshCount != 0 { rl.UnloadModel(model) }
		return false
	}
	model.materials[0].maps[rl.MaterialMapIndex.ALBEDO].texture = tex
	model.materials[0].maps[rl.MaterialMapIndex.ALBEDO].color = rl.WHITE
	decal_model = model
	decal_tex = tex
	decal_tex_path = path
	decal_ready = true
	return true
}

@(private)
decal_orient :: proc(normal: rl.Vector3, spin: f32) -> (rl.Vector3, f32) {
	up := rl.Vector3{0, 1, 0}
	d := rl.Vector3DotProduct(up, normal)
	align: engine.Quat = core.quat_identity()
	if d < 0.9999 {
		axis := rl.Vector3CrossProduct(up, normal)
		if rl.Vector3Length(axis) > 1e-6 {
			align = engine.quat_axis(rl.Vector3Normalize(axis), engine.acos_f(clamp(d, -1, 1)))
		} else {
			align = engine.quat_axis({1, 0, 0}, engine.PI) // facing straight down
		}
	}
	q := align * engine.quat_axis(up, spin)
	return core.quat_to_axis_angle(q)
}

@(private)
fx_decal_draw :: proc(o: ^core.Object) {
	f := (^Decal_Fx)(o.payload)
	if f.count == 0 || engine.lighting_shadow_active() {
		return
	}
	path := core.object_param(o, "texture", "assets/fx/decal/decal.png")
	if !decal_ensure(path) {
		return
	}
	rl.BeginBlendMode(.ALPHA)
	rlgl.DisableDepthMask()
	for i in 0 ..< f.count {
		e := f.items[i]
		axis, ang := decal_orient(e.normal, e.spin)
		rl.DrawModelEx(decal_model, e.pos, axis, ang, {e.size, e.size, e.size}, rl.WHITE)
	}
	rlgl.DrawRenderBatchActive()
	rl.EndBlendMode()
	rlgl.EnableDepthMask()
}

// decal_shutdown releases the shared decal model/texture (program exit).
decal_shutdown :: proc() {
	if decal_ready {
		rl.UnloadTexture(decal_tex)
		rl.UnloadModel(decal_model)
		decal_ready = false
	}
}
