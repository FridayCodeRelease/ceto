// game/fx — reusable effect objects that hang off any parent prefab's sockets.
//
// Effects are ordinary objects (`fx.sound`, `fx.muzzle_flash`) spawned as children of a
// prefab (weapon, later vehicles, turrets...). The parent only has to call
// `core.object_fire_tree(parent, actor)` once on its fire/trigger path: the tree walk
// invokes each child's `fire` hook. What gets triggered is pure data from the prefab
// sidecar's `children` bindings:
//
//   fx.sound         one-shot sound(s); `sound` is a comma list (one is picked at random),
//                    `when`/`unless` gate it on a generic parent tag (e.g. "suppressed"),
//                    so the *weapon's state* decides which sound child plays.
//   fx.muzzle_flash  short additive billboard flash at its socket; `texture`, `scale`,
//                    `duration`.
//
// Both classes are stateless between shots except for timers, so any object can own them.
package fx

import rl "vendor:raylib"
import rlgl "vendor:raylib/rlgl"
import "core:fmt"
import "core:strings"

import core "../../core"
import engine "../../engine"

FX_SOUND        :: "fx.sound"
FX_MUZZLE_FLASH :: "fx.muzzle_flash"

fx_register :: proc(reg: ^core.Registry) {
	core.registry_register(reg, FX_SOUND, fx_sound_spawn)
	core.registry_register(reg, FX_MUZZLE_FLASH, fx_muzzle_spawn)
	core.registry_register(reg, FX_TRACER, fx_tracer_spawn)
	core.registry_register(reg, FX_DECAL, fx_decal_spawn)
	core.registry_register(reg, FX_CASING, fx_casing_spawn)
}

// ---- fx.sound ----------------------------------------------------------------------
Sound_Fx :: struct {
	sound:      string,
	rng:        engine.Rng,
	cooldown:   f32,
	cooldown_t: f32,
	// trigger="reload": scheduled one-shot `at` (0..1) of a reload's duration
	pending:    bool,
	pending_t:  f32,
}

@(private)
sound_vtable := core.Object_VTable{
	update = fx_sound_update,
	destroy = fx_sound_destroy,
	fire   = fx_sound_fire,
	impact = fx_sound_impact,
	reload = fx_sound_reload,
}

@(private)
fx_sound_spawn :: proc(prefab: ^core.Prefab, local: core.Transform) -> ^core.Object {
	f := new(Sound_Fx)
	engine.rng_seed(&f.rng, u64(uintptr(f)) ~ 0x9E3779B97F4A7C15)
	o := new(core.Object)
	o^ = core.Object{
		classname = FX_SOUND,
		prefab    = prefab,
		vtable    = &sound_vtable,
		payload   = f,
		transform = local,
	}
	return o
}

@(private)
fx_sound_update :: proc(o: ^core.Object, dt: f32) {
	f := (^Sound_Fx)(o.payload)
	if f.cooldown_t > 0 { f.cooldown_t = max(0, f.cooldown_t - dt) }
	if f.pending {
		f.pending_t -= dt
		if f.pending_t <= 0 {
			f.pending = false
			fx_sound_emit(o, f, core.object_world_transform(o).position, true)
		}
	}
}

@(private)
fx_sound_emit :: proc(o: ^core.Object, f: ^Sound_Fx, pos: rl.Vector3, gate_parent: bool) {
	if f.cooldown_t > 0 { return }
	if gate_parent {
		parent := o.parent // the object whose state gates this sound (e.g. the weapon)
		if w := core.object_param(o, "when", ""); len(w) > 0 && !core.object_tag(parent, w) { return }
		if u := core.object_param(o, "unless", ""); len(u) > 0 && core.object_tag(parent, u) { return }
	}
	list := core.object_param(o, "sound", "")
	if len(list) == 0 { return }
	// pick one take from the comma-separated list
	takes, _ := strings.split(list, ",", context.temp_allocator)
	idx := int(engine.rng_u32(&f.rng) % u32(len(takes)))
	path := strings.trim_space(takes[idx])
	volume := core.object_param_f32(o, "volume", 1.0)
	pitch := core.object_param_f32(o, "pitch", 1.0)
	jitter := core.object_param_f32(o, "pitch_jitter", 0.04)
	pitch *= 1 + engine.rng_range(&f.rng, -jitter, jitter)
	range_ := core.object_param_f32(o, "range", 120)
	engine.audio_play_at(path, pos, volume, pitch, range_)
	f.cooldown_t = core.object_param_f32(o, "cooldown", 0.02)
}

// `trigger` param selects what fires this sound: "fire" (default, weapon shot) or "impact".
@(private)
fx_sound_fire :: proc(o: ^core.Object, actor: ^core.Object) {
	if core.object_param(o, "trigger", "fire") != "fire" { return }
	f := (^Sound_Fx)(o.payload)
	fx_sound_emit(o, f, core.object_world_transform(o).position, true)
}

@(private)
fx_sound_reload :: proc(o: ^core.Object, duration: f32) {
	if core.object_param(o, "trigger", "fire") != "reload" { return }
	f := (^Sound_Fx)(o.payload)
	at := clamp(core.object_param_f32(o, "at", 0.5), 0, 1)
	f.pending = true
	f.pending_t = at * max(duration, 0.05)
}

@(private)
fx_sound_impact :: proc(o: ^core.Object, h: core.Shot_Hit) {
	if !h.hit { return }
	if core.object_param(o, "trigger", "fire") != "impact" { return }
	f := (^Sound_Fx)(o.payload)
	fx_sound_emit(o, f, h.position, false)
}

@(private)
fx_sound_destroy :: proc(o: ^core.Object) {
	free(o.payload)
	free(o)
}

// ---- fx.muzzle_flash ---------------------------------------------------------------
Muzzle_Fx :: struct {
	age:      f32,
	duration: f32,
	active:   bool,
	drawn:    bool, // guarantees at least one rendered frame even at very low fps
	rng:      engine.Rng,
}

@(private)
muzzle_vtable := core.Object_VTable{
	update = fx_muzzle_update,
	draw   = fx_muzzle_draw,
	destroy = fx_muzzle_destroy,
	fire   = fx_muzzle_fire,
}

@(private)
fx_muzzle_spawn :: proc(prefab: ^core.Prefab, local: core.Transform) -> ^core.Object {
	f := new(Muzzle_Fx)
	engine.rng_seed(&f.rng, u64(uintptr(f)) ~ 0x5851F42D4C957F2D)
	o := new(core.Object)
	o^ = core.Object{
		classname = FX_MUZZLE_FLASH,
		prefab    = prefab,
		vtable    = &muzzle_vtable,
		payload   = f,
		transform = local,
	}
	return o
}

@(private)
fx_muzzle_fire :: proc(o: ^core.Object, actor: ^core.Object) {
	f := (^Muzzle_Fx)(o.payload)
	if core.object_tag(o.parent, "suppressed") || core.object_tag(o.parent, "noflash") { return }
	f.age = 0
	f.duration = max(0.01, core.object_param_f32(o, "duration", 0.06))
	f.active = true
	f.drawn = false
}

@(private)
fx_muzzle_update :: proc(o: ^core.Object, dt: f32) {
	f := (^Muzzle_Fx)(o.payload)
	if f.active {
		f.age += dt
		if f.age >= f.duration && f.drawn { f.active = false }
	}
}

@(private)
fx_muzzle_draw :: proc(o: ^core.Object) {
	f := (^Muzzle_Fx)(o.payload)
	if !f.active { return }
	if engine.lighting_shadow_active() { return }
	path := core.object_param(o, "texture", "assets/fx/muzzle_flash/muzzle_flash.png")
	tex, ok := flash_texture(path)
	if !ok { return }
	first := !f.drawn
	f.drawn = true

	k := clamp(f.age / f.duration, 0, 1)
	if first { k = 0 } // low-fps frames can step past the whole flash; show the peak once
	base := core.object_param_f32(o, "scale", 0.42)
	size := base * (0.85 + 0.3 * engine.rng_f32(&f.rng)) * (1 + 0.5 * k)
	alpha := clamp(1 - k, 0, 1) * 0.95
	tint := rl.Color{255, 250, 235, u8(255 * alpha)}
	pos := core.object_world_transform(o).position
	roll := engine.rng_range(&f.rng, -25, 25) // degrees
	if rl.Vector3Distance(pos, engine.camera_active().position) < 1.25 { size *= 0.5; tint.a = tint.a / 2 } // in your own sights: do not blind the shooter
	sz := rl.Vector2{size, size}
	src := rl.Rectangle{0, 0, f32(tex.width), f32(tex.height)}

	cam := engine.camera_active()
	// light has no depth: writing it would cut off the tracer leaving the barrel
	rlgl.DrawRenderBatchActive()
	rlgl.DisableDepthMask()
	rl.BeginBlendMode(.ADDITIVE)
	rl.DrawBillboardPro(cam, tex, src, pos, {0, 1, 0}, sz,
		{sz.x * 0.5, sz.y * 0.5}, roll, tint)
	rl.EndBlendMode()
	rlgl.EnableDepthMask()
}

@(private)
fx_muzzle_destroy :: proc(o: ^core.Object) {
	free(o.payload)
	free(o)
}

// ---- shared flash texture cache ----------------------------------------------------
@(private)
flash_textures: map[string]rl.Texture2D

@(private)
flash_texture :: proc(path: string) -> (rl.Texture2D, bool) {
	if t, ok := flash_textures[path]; ok {
		return t, t.id != 0
	}
	tex := rl.LoadTexture(fmt.ctprintf("%s", path))
	if tex.id != 0 {
		rl.SetTextureFilter(tex, .BILINEAR)
	}
	flash_textures[strings.clone(path)] = tex
	return tex, tex.id != 0
}

// fx_shutdown releases cached textures (program exit).
fx_shutdown :: proc() {
	decal_shutdown()
	for _, tex in flash_textures {
		if tex.id != 0 { rl.UnloadTexture(tex) }
	}
	delete(flash_textures)
	flash_textures = nil
}
