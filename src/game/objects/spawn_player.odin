// game/objects/spawn_player — the player spawn marker (classname "spawn.player").
//
// A placed prefab that marks where the player spawns (and which way they face). It has no
// draw proc: in the game it is invisible. In Blender it is the capsule you drag onto the
// island. main reads its world transform to position the player.
package objects

import core "../../core"

SPAWN_PLAYER :: "spawn.player"

Spawn_Player :: struct {
	obj: core.Object,
}

@(private)
spawn_player_vtable := core.Object_VTable{
	update   = nil,
	draw     = nil, // invisible in-game; this is a placement marker
	interact = nil,
	destroy  = spawn_player_destroy,
}

spawn_player_register :: proc(reg: ^core.Registry) {
	core.registry_register(reg, SPAWN_PLAYER, spawn_player_spawn)
}

spawn_player_spawn :: proc(prefab: ^core.Prefab, local: core.Transform) -> ^core.Object {
	sp := new(Spawn_Player)
	sp.obj = core.Object{
		classname = SPAWN_PLAYER,
		prefab    = prefab,
		vtable    = &spawn_player_vtable,
		payload   = sp,
		transform = local,
	}
	return &sp.obj
}

@(private)
spawn_player_destroy :: proc(o: ^core.Object) {
	sp := (^Spawn_Player)(o.payload)
	free(sp)
}
