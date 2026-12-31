// core/terrain — the gameplay-facing ground contract.
//
// Gameplay (the player) must not know what kind of terrain it walks on. A terrain object
// exposes this small query table; the player asks it for ground height / normal and stays
// decoupled from the island prefab.
package core

import rl "vendor:raylib"

Terrain_Query :: struct {
	ctx:       rawptr,
	height_at: proc(ctx: rawptr, x, z: f32) -> f32,
	normal_at: proc(ctx: rawptr, x, z: f32) -> rl.Vector3,
}

terrain_height_at :: proc(tq: Terrain_Query, x, z: f32) -> f32 {
	if tq.height_at == nil {
		return 0
	}
	return tq.height_at(tq.ctx, x, z)
}

terrain_normal_at :: proc(tq: Terrain_Query, x, z: f32) -> rl.Vector3 {
	if tq.normal_at == nil {
		return {0, 1, 0}
	}
	return tq.normal_at(tq.ctx, x, z)
}
