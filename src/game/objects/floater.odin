// game/objects/floater — crates, barrels, buoys, a moored boat (classname "prop.floater").
//
// Sits on the waves where the level put it. Its pose is a function of the sea alone, so every
// player sees the same thing and nothing is sent. Params: half_l, half_w (m, how much water it
// averages over), sink (m, offset from the surface), lid (a mesh the sea may not show through).
package objects

import rl "vendor:raylib"
import "core:fmt"
import "core:strings"
import core "../../core"
import engine "../../engine"
import sim "../../sim"
import water "../../water"

PROP_FLOATER :: "prop.floater"

Floater :: struct {
	obj:    core.Object,
	prefab: ^core.Prefab,
	home:   rl.Vector3,
	yaw:    f32,
	half_l, half_w, sink: f32,
	lid:    rl.Model,
	has_lid: bool,
	last_y: f32,
	driven: bool, // something else moves it (a boat's physics)
}

@(private)
floater_vtable := core.Object_VTable{update = floater_update, draw = floater_draw, destroy = floater_destroy}

floater_register :: proc(reg: ^core.Registry) { core.registry_register(reg, PROP_FLOATER, floater_spawn) }

floater_spawn :: proc(prefab: ^core.Prefab, local: core.Transform) -> ^core.Object {
	f := new(Floater)
	f.prefab = prefab
	f.home, f.yaw = local.position, core.quat_yaw(local.rotation)
	f.half_l = core.prefab_param_f32(prefab, "half_l", 0.5)
	f.half_w = core.prefab_param_f32(prefab, "half_w", 0.5)
	f.sink = core.prefab_param_f32(prefab, "sink", 0)
	if lid := core.prefab_param(prefab, "lid", ""); lid != "" {
		f.lid = rl.LoadModel(strings.clone_to_cstring(fmt.tprintf("%s/%s", prefab.dir, lid), context.temp_allocator))
		f.has_lid = f.lid.meshCount > 0
	}
	f.obj = core.Object{classname = PROP_FLOATER, prefab = prefab, vtable = &floater_vtable, payload = f, transform = local, solid = true}
	return &f.obj
}

@(private)
floater_update :: proc(o: ^core.Object, dt: f32) {
	f := (^Floater)(o.payload)
	if !water.on() || f.driven { return }
	// it swings a little on its mooring, slowly and the same for everyone
	t := f32(water.clock_ticks() / 60)
	yaw := f.yaw + 0.16 * engine.sin_f(t * 0.21 + f.home.x) + 0.07 * engine.sin_f(t * 0.47 + f.home.z)
	x, z := f.home.x + 0.25 * engine.sin_f(t * 0.17 + f.home.z), f.home.z + 0.25 * engine.sin_f(t * 0.23 + f.home.x)
	y, rot := sim.float_pose(water.query(), x, z, yaw, f.half_l, f.half_w)
	o.transform.position = {x, y + f.sink, z}
	o.transform.rotation = rot
	// bobbing sends out rings
	v := (y - f.last_y) / max(dt, 0.001)
	f.last_y = y
	if abs(v) > 0.15 && abs(v) < 6 { water.disturb({x, y, z}, f.half_w * 1.1, f.half_l * 1.1, yaw, -v * 0.006, min(abs(v) * 0.012, 0.05)) }
}

@(private)
floater_draw :: proc(o: ^core.Object) {
	f := (^Floater)(o.payload)
	if f.prefab != nil && f.prefab.loaded { core.draw_model(f.prefab.model, core.object_world_transform(o), rl.WHITE) }
}

floater_draw_lid :: proc(o: ^core.Object) {
	if o.classname != PROP_FLOATER { return }
	f := (^Floater)(o.payload)
	if f.has_lid { core.draw_model(f.lid, core.object_world_transform(o), rl.WHITE) }
}

@(private)
floater_destroy :: proc(o: ^core.Object) {
	f := (^Floater)(o.payload)
	if f.has_lid { rl.UnloadModel(f.lid) }
	free(f)
}
