// engine/lighting — the lit-model shader, the sun shadow map, and their uniforms.
//
// Two shaders: `lit.{vs,fs}` (sun + hemisphere ambient + fog + shadow lookup) and
// `shadow.{vs,fs}` (depth pass from the sun's ortho view). A single shadow map follows the
// player. `lighting_apply` / `lighting_apply_shadow` swap a model's material shader; the
// shadow pass reuses the normal draw calls with the shadow shader installed.
package engine

import rl "vendor:raylib"
import rlgl "vendor:raylib/rlgl"
import "core:c"
import "../config"

LIT_VS    :: "assets/shaders/lit.vs"
LIT_FS    :: "assets/shaders/lit.fs"
SHADOW_VS :: "assets/shaders/shadow.vs"
SHADOW_FS :: "assets/shaders/shadow.fs"

@(private)
SHADOW_SLOT :: c.int(8) // texture unit the lit shader reads the shadow map from

@(private)
lit_state: struct {
	shader:           rl.Shader,
	shadow_shader:    rl.Shader,
	ok:               bool,
	shadow_ok:        bool,
	shadow_rt:        rl.RenderTexture2D,
	light_vp:         rl.Matrix,
	loc_cam_pos:      c.int,
	loc_sun_dir:      c.int,
	loc_sun_color:    c.int,
	loc_amb_sky:      c.int,
	loc_amb_ground:   c.int,
	loc_fog_color:    c.int,
	loc_fog_density:  c.int,
	loc_light_vp:     c.int,
	loc_shadow_map:   c.int,
	loc_shadow_texel: c.int,
	loc_emissive:     c.int,
	loc_studio:       c.int,
	shadow_pass:      bool,
}

// lighting_init loads both shaders, creates the shadow render target, and uploads the
// static lighting constants. Call after the GL context exists and before loading models.
lighting_init :: proc() -> bool {
	s := rl.LoadShader(LIT_VS, LIT_FS)
	if s.id == 0 {
		return false
	}
	lit_state.shader = s

	lit_state.loc_cam_pos      = rl.GetShaderLocation(s, "camPos")
	lit_state.loc_sun_dir      = rl.GetShaderLocation(s, "sunDir")
	lit_state.loc_sun_color    = rl.GetShaderLocation(s, "sunColor")
	lit_state.loc_amb_sky      = rl.GetShaderLocation(s, "ambSky")
	lit_state.loc_amb_ground   = rl.GetShaderLocation(s, "ambGround")
	lit_state.loc_fog_color    = rl.GetShaderLocation(s, "fogColor")
	lit_state.loc_fog_density  = rl.GetShaderLocation(s, "fogDensity")
	lit_state.loc_light_vp     = rl.GetShaderLocation(s, "lightVP")
	lit_state.loc_shadow_map   = rl.GetShaderLocation(s, "shadowMap")
	lit_state.loc_shadow_texel = rl.GetShaderLocation(s, "shadowTexel")
	lit_state.loc_emissive     = rl.GetShaderLocation(s, "emissive")
	lit_state.loc_studio       = rl.GetShaderLocation(s, "studio")
	zero: f32 = 0
	rl.SetShaderValue(s, lit_state.loc_emissive, &zero, .FLOAT)
	lighting_set_sea(-1e6, config.FOG_COLOR, config.FOG_DENSITY)

	sun := rl.Vector3Normalize(rl.Vector3{config.SUN_DIR[0], config.SUN_DIR[1], config.SUN_DIR[2]})
	rl.SetShaderValue(s, lit_state.loc_sun_dir, &sun, .VEC3)

	sc := rl.Vector3{config.SUN_COLOR[0], config.SUN_COLOR[1], config.SUN_COLOR[2]}
	rl.SetShaderValue(s, lit_state.loc_sun_color, &sc, .VEC3)

	sky := rl.Vector3{config.AMBIENT_SKY[0], config.AMBIENT_SKY[1], config.AMBIENT_SKY[2]}
	rl.SetShaderValue(s, lit_state.loc_amb_sky, &sky, .VEC3)

	gnd := rl.Vector3{config.AMBIENT_GROUND[0], config.AMBIENT_GROUND[1], config.AMBIENT_GROUND[2]}
	rl.SetShaderValue(s, lit_state.loc_amb_ground, &gnd, .VEC3)

	// shadow map sampler -> fixed texture unit; texel size for PCF
	unit := SHADOW_SLOT
	rl.SetShaderValue(s, lit_state.loc_shadow_map, &unit, .INT)
	inv := 1.0 / f32(config.SHADOW_SIZE)
	texel := rl.Vector2{inv, inv}
	rl.SetShaderValue(s, lit_state.loc_shadow_texel, &texel, .VEC2)

	lit_state.ok = true

	// shadow pass shader + render target (colour RT; depth is packed into colour)
	ss := rl.LoadShader(SHADOW_VS, SHADOW_FS)
	lit_state.shadow_shader = ss
	lit_state.shadow_ok = ss.id != 0
	if lit_state.shadow_ok {
		rt := rl.LoadRenderTexture(config.SHADOW_SIZE, config.SHADOW_SIZE)
		lit_state.shadow_rt = rt
		rl.SetTextureFilter(rt.texture, .POINT)
		rl.SetTextureWrap(rt.texture, .CLAMP)
	}
	return true
}

// lighting_apply gives a model the lit shader (main pass).
lighting_apply :: proc(model: ^rl.Model) {
	if !lit_state.ok {
		return
	}
	for i in 0 ..< int(model.materialCount) {
		model.materials[i].shader = lit_state.shader
	}
}

// lighting_apply_shadow gives a model the depth shader (shadow pass).
lighting_apply_shadow :: proc(model: ^rl.Model) {
	if !lit_state.shadow_ok {
		return
	}
	for i in 0 ..< int(model.materialCount) {
		model.materials[i].shader = lit_state.shadow_shader
	}
}

// lighting_shadow_begin starts the shadow-map pass around `focus` (usually the player).
// After it returns, draw the shadow casters, then call lighting_shadow_end.
lighting_shadow_begin :: proc(focus: rl.Vector3) {
	if !lit_state.ok || !lit_state.shadow_ok {
		return
	}
	sun := rl.Vector3Normalize(rl.Vector3{config.SUN_DIR[0], config.SUN_DIR[1], config.SUN_DIR[2]})
	light_pos := focus + sun * config.SHADOW_DISTANCE
	ext := config.SHADOW_EXTENT
	view := rl.MatrixLookAt(light_pos, focus, rl.Vector3{0, 1, 0})
	proj := rl.MatrixOrtho(-ext, ext, -ext, ext, config.SHADOW_NEAR, config.SHADOW_FAR)
	lit_state.light_vp = proj * view

	rl.BeginTextureMode(lit_state.shadow_rt)
	rl.ClearBackground(rl.Color{255, 255, 255, 255}) // packed depth 1.0 = far
	rlgl.EnableDepthTest()
	rlgl.EnableDepthMask()
	rlgl.SetMatrixProjection(proj)
	rlgl.SetMatrixModelview(view)
	lit_state.shadow_pass = true
}

// lighting_shadow_active reports whether the shadow depth pass is in progress.
lighting_shadow_active :: proc() -> bool {
	return lit_state.shadow_pass
}

lighting_shadow_end :: proc() {
	if !lit_state.shadow_ok {
		return
	}
	lit_state.shadow_pass = false
	rl.EndTextureMode()
}

// lighting_commit_shadow uploads the sun view-projection and binds the shadow map for the
// main pass. Call after the shadow pass, before drawing the scene.
lighting_commit_shadow :: proc() {
	if !lit_state.ok || !lit_state.shadow_ok {
		return
	}
	rl.SetShaderValueMatrix(lit_state.shader, lit_state.loc_light_vp, lit_state.light_vp)
	rlgl.ActiveTextureSlot(SHADOW_SLOT)
	rlgl.EnableTexture(lit_state.shadow_rt.texture.id)
	rlgl.ActiveTextureSlot(0)
}

// lighting_update uploads the camera position (for distance fog). Once per frame.
lighting_update :: proc(cam_pos: rl.Vector3) {
	if !lit_state.ok {
		return
	}
	cp := cam_pos
	rl.SetShaderValue(lit_state.shader, lit_state.loc_cam_pos, &cp, .VEC3)
}

// lighting_set_emissive drives the interaction highlight glow on the lit shader (0 = off).
lighting_set_emissive :: proc(v: f32) {
	if !lit_state.ok {
		return
	}
	val := v
	rl.SetShaderValue(lit_state.shader, lit_state.loc_emissive, &val, .FLOAT)
}

lighting_shutdown :: proc() {
	if lit_state.shadow_ok {
		rl.UnloadRenderTexture(lit_state.shadow_rt)
		rl.UnloadShader(lit_state.shadow_shader)
		lit_state.shadow_ok = false
	}
	if lit_state.ok {
		rl.UnloadShader(lit_state.shader)
		lit_state.ok = false
	}
}

// lighting_studio switches to a fixed key light for pictures of items (UI), independent of
// where the world's sun and shadows are.
lighting_studio :: proc(on: bool, toward_camera: rl.Vector3) {
	if !lit_state.ok { return }
	sun := rl.Vector3Normalize(rl.Vector3{config.SUN_DIR[0], config.SUN_DIR[1], config.SUN_DIR[2]})
	if on { sun = rl.Vector3Normalize(rl.Vector3Normalize(toward_camera) + {0, 0.8, 0}) }
	rl.SetShaderValue(lit_state.shader, lit_state.loc_sun_dir, &sun, .VEC3)
	flat: f32 = 1 if on else 0
	rl.SetShaderValue(lit_state.shader, lit_state.loc_studio, &flat, .FLOAT)
}

// lighting_set_sea: how high the waterline wets things, and the haze a level wants.
lighting_set_sea :: proc(wet_line: f32, fog: [3]f32, density: f32, ambient: f32 = 1) {
	sky := config.AMBIENT_SKY * ambient
	ground := config.AMBIENT_GROUND * (1 + (ambient - 1) * 2) // light comes back up off sand and sea
	rl.SetShaderValue(lit_state.shader, lit_state.loc_amb_sky, &sky, .VEC3)
	rl.SetShaderValue(lit_state.shader, lit_state.loc_amb_ground, &ground, .VEC3)
	wet, color, d := wet_line, fog, density
	rl.SetShaderValue(lit_state.shader, rl.GetShaderLocation(lit_state.shader, "wetLine"), &wet, .FLOAT)
	rl.SetShaderValue(lit_state.shader, lit_state.loc_fog_color, &color, .VEC3)
	rl.SetShaderValue(lit_state.shader, lit_state.loc_fog_density, &d, .FLOAT)
}
