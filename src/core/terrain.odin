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

// raycast_terrain marches a ray against the heightfield (the only collidable world surface
// today) and returns the first surface hit with its normal. `dir` need not be normalised.
raycast_terrain :: proc(tq: Terrain_Query, origin, dir: rl.Vector3, max_range: f32) -> Shot_Hit {
	if tq.height_at == nil {
		return {}
	}
	d := rl.Vector3Normalize(dir)
	step := f32(0.5)
	prev_t := f32(0)
	t := f32(0)
	for t <= max_range {
		q := origin + d * t
		if q.y <= terrain_height_at(tq, q.x, q.z) {
			lo, hi := prev_t, t
			for _ in 0 ..< 10 {
				mid := (lo + hi) * 0.5
				m := origin + d * mid
				if m.y <= terrain_height_at(tq, m.x, m.z) {
					hi = mid
				} else {
					lo = mid
				}
			}
			hp := origin + d * hi
			hp.y = terrain_height_at(tq, hp.x, hp.z)
			return Shot_Hit{hit = true, position = hp, normal = terrain_normal_at(tq, hp.x, hp.z), distance = hi}
		}
		prev_t = t
		t += step
	}
	return Shot_Hit{}
}

terrain_normal_at :: proc(tq: Terrain_Query, x, z: f32) -> rl.Vector3 {
	if tq.normal_at == nil {
		return {0, 1, 0}
	}
	return tq.normal_at(tq.ctx, x, z)
}
