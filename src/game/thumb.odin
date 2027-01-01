// game/thumb — pictures of items for the UI, rendered from the items themselves, so new
// items never need an icon drawn. Loose items are cached by prefab; a gun in a slot is drawn
// live with whatever is fitted to it.
package game

import rl "vendor:raylib"
import "core:c"
import core "../core"
import engine "../engine"
import objects "objects"

@(private)
thumbs: map[string]rl.RenderTexture2D
@(private)
THUMB_PX :: 160

@(private)
thumb_camera :: proc(box: rl.BoundingBox, aspect: f32, angled: bool) -> rl.Camera3D {
	mid := (box.min + box.max) * 0.5
	size := box.max - box.min
	// from the character's left: barrels point left on screen
	dir := rl.Vector3{1, 0.02, 0} if !angled else rl.Vector3Normalize({1, 0.45, 0.55})
	wide := max(size.z, 0.02) if !angled else rl.Vector3Length(size) * 0.9
	tall := max(size.y, 0.02) if !angled else rl.Vector3Length(size) * 0.9
	return rl.Camera3D{position = mid + dir * 3, target = mid, up = {0, 1, 0}, fovy = max(tall, wide / aspect) * 1.12, projection = .ORTHOGRAPHIC}
}

thumb_of :: proc(prefab: ^core.Prefab) -> (tex: rl.Texture2D, ok: bool) {
	if prefab == nil || !prefab.loaded { return }
	if t, found := thumbs[prefab.name]; found { return t.texture, true }
	rt := rl.LoadRenderTexture(THUMB_PX, THUMB_PX)
	rl.BeginTextureMode(rt)
	rl.ClearBackground({})
	cam := thumb_camera(prefab.bounds, 1, true)
	rl.BeginMode3D(cam)
	engine.lighting_studio(true, cam.position - cam.target)
	rl.DrawModel(prefab.model, {}, 1, rl.WHITE)
	rl.EndMode3D()
	engine.lighting_studio(false, {})
	rl.EndTextureMode()
	rl.SetTextureFilter(rt.texture, .BILINEAR)
	thumbs[prefab.name] = rt
	return rt.texture, true
}

thumb_draw :: proc(prefab: ^core.Prefab, r: rl.Rectangle, tint := rl.WHITE) {
	if tex, ok := thumb_of(prefab); ok {
		side := min(r.width, r.height)
		dst := rl.Rectangle{r.x + (r.width - side) * 0.5, r.y + (r.height - side) * 0.5, side, side}
		rl.DrawTexturePro(tex, {0, 0, THUMB_PX, -THUMB_PX}, dst, {}, 0, tint)
	}
}

@(private)
studio_rt: [3]rl.RenderTexture2D // two weapon rows and the character

@(private)
studio :: proc(i: int, w, h: c.int) -> rl.RenderTexture2D {
	if studio_rt[i].texture.width != w || studio_rt[i].texture.height != h {
		if studio_rt[i].id != 0 { rl.UnloadRenderTexture(studio_rt[i]) }
		studio_rt[i] = rl.LoadRenderTexture(w, h)
	}
	return studio_rt[i]
}

// A weapon side-on with its parts and attachments, muzzle to the left.
weapon_picture :: proc(slot: int, gun: ^core.Object, r: rl.Rectangle) {
	g := objects.item_of(gun)
	if g == nil || !g.prefab.loaded { return }
	rt := studio(slot, c.int(r.width * 2), c.int(r.height * 2))
	parent, at, hidden := gun.parent, gun.transform, gun.hidden
	gun.parent, gun.transform, gun.hidden = nil, core.transform_identity(), false
	rl.BeginTextureMode(rt)
	rl.ClearBackground({})
	box := g.prefab.bounds
	if g.fitted[.Sight] != nil { box.max.y += 0.05 }
	if g.fitted[.Muzzle] != nil { box.max.z += 0.08 }
	if .Mag in g.slots { box.min.y = min(box.min.y, -0.13) }
	cam := thumb_camera(box, r.width / r.height, false)
	rl.BeginMode3D(cam)
	engine.lighting_studio(true, cam.position - cam.target)
	core.object_draw(gun)
	for child in gun.children { if objects.item_of(child) != nil { core.object_draw(child) } }
	for att in g.fitted { if att != nil { core.object_draw(att) } }
	rl.EndMode3D()
	engine.lighting_studio(false, {})
	rl.EndTextureMode()
	gun.parent, gun.transform, gun.hidden = parent, at, hidden
	rl.DrawTexturePro(rt.texture, {0, 0, f32(rt.texture.width), -f32(rt.texture.height)}, r, {}, 0, rl.WHITE)
}

thumbs_unload :: proc() {
	for _, t in thumbs { rl.UnloadRenderTexture(t) }
	delete(thumbs)
	for t in studio_rt { if t.id != 0 { rl.UnloadRenderTexture(t) } }
}
