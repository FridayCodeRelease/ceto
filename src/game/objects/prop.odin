// game/objects/prop — the generic static prop object (classname "prop.static").
//
// Any placed scenery prefab (tree, rock, ...) shares this one behaviour: it owns its
// prefab's shared mesh and draws it with the object's world transform. No per-prop code
// is needed; the prefab sidecar supplies the mesh and the world manifest the transform.
package objects

import rl "vendor:raylib"
import core "../../core"

PROP_STATIC :: "prop.static"

Prop_Static :: struct {
	obj:    core.Object,
	prefab: ^core.Prefab,
}

@(private)
prop_vtable := core.Object_VTable{
	update   = nil,
	draw     = prop_draw,
	interact = nil,
	destroy  = prop_destroy,
}

prop_register :: proc(reg: ^core.Registry) {
	core.registry_register(reg, PROP_STATIC, prop_spawn)
}

prop_spawn :: proc(prefab: ^core.Prefab, local: core.Transform) -> ^core.Object {
	p := new(Prop_Static)
	p.prefab = prefab
	p.obj = core.Object{
		classname = PROP_STATIC,
		prefab    = prefab,
		vtable    = &prop_vtable,
		payload   = p,
		transform = local,
		solid     = true,
	}
	return &p.obj
}

@(private)
prop_draw :: proc(o: ^core.Object) {
	p := (^Prop_Static)(o.payload)
	if p.prefab != nil && p.prefab.loaded {
		core.draw_model(p.prefab.model, core.object_world_transform(o), rl.WHITE)
	}
}

@(private)
prop_destroy :: proc(o: ^core.Object) {
	p := (^Prop_Static)(o.payload)
	free(p)
}
