// core/hit — what a bullet can touch.
//
// One scene, one query. Anything that flies (bullets, later grenades) asks `hit_segment`
// about the stretch it covers this frame and never needs to know what the world is made of:
// terrain, static props (exact triangles) and player bodies.
package core

import rl "vendor:raylib"
import engine "../engine"

Hit_Body :: struct {
	id:     rawptr, // whose body (shooters ignore their own)
	pos:    rl.Vector3, // feet
	height: f32,
}

Hit_Scene :: struct {
	terrain: Terrain_Query,
	ents:    ^Entities,
	bodies:  [dynamic]Hit_Body,
}

hit_scene: Hit_Scene

HIT_BODY_RADIUS :: f32(0.26)
HIT_HEAD_RADIUS :: f32(0.15)

hit_segment :: proc(a, b: rl.Vector3, ignore: rawptr = nil, ignore_obj: ^Object = nil) -> (best: Shot_Hit) {
	d := b - a
	length := rl.Vector3Length(d)
	if length < 0.00001 { return }
	dir := d / length
	best = raycast_terrain(hit_scene.terrain, a, dir, length)
	reach := best.distance if best.hit else length
	ray := rl.Ray{position = a, direction = dir}

	if hit_scene.ents != nil {
		for o in hit_scene.ents.items {
			if o == nil || o == ignore_obj || !o.solid || o.prefab == nil || !o.prefab.loaded { continue }
			wt := object_world_transform(o)
			// bounding sphere first
			box := o.prefab.bounds
			mid := transform_point(wt, (box.min + box.max) * 0.5)
			rad := rl.Vector3Length(box.max - box.min) * 0.5 * wt.scale
			t := clamp(rl.Vector3DotProduct(mid - a, dir), 0, reach)
			if rl.Vector3Distance(a + dir * t, mid) > rad { continue }
			axis, ang := quat_to_axis_angle(wt.rotation)
			m := rl.MatrixTranslate(wt.position.x, wt.position.y, wt.position.z) *
				rl.MatrixRotate(axis, ang * engine.DEG2RAD) * rl.MatrixScale(wt.scale, wt.scale, wt.scale) * o.prefab.model.transform
			for i in 0 ..< int(o.prefab.model.meshCount) {
				c := rl.GetRayCollisionMesh(ray, o.prefab.model.meshes[i], m)
				if c.hit && c.distance < reach {
					reach = c.distance
					n := c.normal
					if rl.Vector3DotProduct(n, dir) > 0 { n = -n }
					best = Shot_Hit{hit = true, position = c.point, normal = n, distance = c.distance}
				}
			}
		}
	}

	for body in hit_scene.bodies {
		if body.id == ignore { continue }
		// head sphere, then an upright capsule for the rest
		head := body.pos + {0, body.height - HIT_HEAD_RADIUS, 0}
		if t, ok := ray_sphere(a, dir, head, HIT_HEAD_RADIUS); ok && t < reach {
			reach = t
			best = Shot_Hit{hit = true, body = body.id, head = true, position = a + dir * t, normal = -dir, distance = t}
		}
		for k in 0 ..< 5 {
			c := body.pos + {0, HIT_BODY_RADIUS + (body.height - 2 * HIT_HEAD_RADIUS - 2 * HIT_BODY_RADIUS) * f32(k) / 4, 0}
			if t, ok := ray_sphere(a, dir, c, HIT_BODY_RADIUS); ok && t < reach {
				reach = t
				best = Shot_Hit{hit = true, body = body.id, position = a + dir * t, normal = -dir, distance = t}
			}
		}
	}
	return
}

@(private)
ray_sphere :: proc(o, d, c: rl.Vector3, r: f32) -> (t: f32, ok: bool) {
	m := o - c
	b := rl.Vector3DotProduct(m, d)
	q := rl.Vector3DotProduct(m, m) - r * r
	if q > 0 && b > 0 { return }
	disc := b * b - q
	if disc < 0 { return }
	return max(0, -b - engine.sqrt_f(disc)), true
}
