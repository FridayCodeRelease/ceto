// game/player/first_person — what you see of yourself down the sights.
//
// The camera sits where the shooter's eye is, which is inside the character's helmet. Rather
// than hiding the whole body (no arms) or shrinking the head (the chest and pauldrons still
// poke into view), the model's triangles are sorted once at load so that everything skinned
// to the forearms and hands comes first. First person then draws just that leading run.
package player

import rl "vendor:raylib"
import "core:c"
import engine "../../engine"

@(private)
MESH_INDEX_BUFFER :: 6 // raylib's vboId slot for indices

@(private)
first_person_init :: proc(p: ^Player) {
	arm := make([]bool, len(p.pose.joints), context.temp_allocator)
	upper := make([]bool, len(p.pose.joints), context.temp_allocator)
	for h in HANDS {
		for i in 0 ..< len(arm) {
			if engine.pose_descends_from(&p.pose, i, p.arm[h].lower) { arm[i] = true }
		}
		upper[p.arm[h].upper] = true
	}
	for m in 0 ..< int(p.model.meshCount) {
		mesh := &p.model.meshes[m]
		n := int(mesh.triangleCount)
		count := 0
		if mesh.indices != nil && mesh.boneIndices != nil {
			inside :: proc(p: ^Player, mesh: ^rl.Mesh, arm, upper: []bool, v: int) -> bool {
				w: f32
				for k in 0 ..< 4 {
					b := int(mesh.boneIndices[v * 4 + k])
					if b >= len(arm) { continue }
					if arm[b] { w += mesh.boneWeights[v * 4 + k] }
					if upper[b] { // the sleeve near the elbow, not the shoulder armour
						at := rl.Vector3{mesh.vertices[v * 3], mesh.vertices[v * 3 + 1], mesh.vertices[v * 3 + 2]}
						bind := p.model.skeleton.bindPose[b].translation
						if rl.Vector3Distance(at, bind) > 0.16 { w += mesh.boneWeights[v * 4 + k] }
					}
				}
				return w > 0.5
			}
			sorted := make([]u16, n * 3, context.temp_allocator)
			rest := make([dynamic]u16, context.temp_allocator)
			for t in 0 ..< n {
				i := mesh.indices[t * 3:]
				if inside(p, mesh, arm, upper, int(i[0])) && inside(p, mesh, arm, upper, int(i[1])) && inside(p, mesh, arm, upper, int(i[2])) {
					sorted[count * 3], sorted[count * 3 + 1], sorted[count * 3 + 2] = i[0], i[1], i[2]
					count += 1
				} else {
					append(&rest, i[0], i[1], i[2])
				}
			}
			copy(sorted[count * 3:], rest[:])
			copy(mesh.indices[:n * 3], sorted)
			rl.UpdateMeshBuffer(mesh^, MESH_INDEX_BUFFER, raw_data(sorted), c.int(len(sorted) * size_of(u16)), 0)
		}
		append(&p.arm_tris, c.int(count))
	}
}

@(private)
first_person_draw :: proc(p: ^Player, yaw_deg, scale: f32) {
	at := p.render_pos
	m := rl.MatrixTranslate(at.x, at.y, at.z) * rl.MatrixRotateY(yaw_deg * engine.DEG2RAD) * rl.MatrixScale(scale, scale, scale) * p.model.transform
	for i in 0 ..< int(p.model.meshCount) {
		if p.arm_tris[i] <= 0 { continue }
		mesh := p.model.meshes[i]
		mesh.triangleCount = p.arm_tris[i]
		rl.DrawMesh(mesh, p.model.materials[p.model.meshMaterial[i]], m)
	}
}
