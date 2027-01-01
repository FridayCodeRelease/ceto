// game/settings — the player's own preferences, kept in ceto.cfg next to the game.
package game

import "core:encoding/json"
import "core:os"
import engine "../engine"

SETTINGS_PATH :: "ceto.cfg"

// Sliders run 0-100; 50 is the built-in feel. The scale is exponential, so a small
// step feels the same size anywhere along the slider.
Settings :: struct {
	general:   f32,
	vertical:  f32, // multiplier, 0.5-1.5
	aim:       f32,
	ads:       f32,
	universal: bool, // one slider (ads) for every scope
	scope:     [6]f32, // 2x 3x 4x 6x 8x 15x
}

SCOPE_ZOOMS := [6]f32{2, 3, 4, 6, 8, 15}

settings_default :: proc() -> Settings {
	return Settings{general = 50, vertical = 1, aim = 50, ads = 50, scope = {50, 50, 50, 50, 50, 50}}
}

settings_load :: proc() -> Settings {
	s := settings_default()
	data, err := os.read_entire_file(SETTINGS_PATH, context.temp_allocator)
	if err != nil { return s }
	read := s
	if json.unmarshal(data, &read, allocator = context.temp_allocator) != nil { return s }
	for v in ([3]^f32{&read.general, &read.aim, &read.ads}) { v^ = clamp(v^, 0, 100) }
	for &v in read.scope { v = clamp(v, 0, 100) }
	read.vertical = clamp(read.vertical, 0.5, 1.5)
	return read
}

settings_save :: proc(s: Settings) {
	data, err := json.marshal(s, {pretty = true}, context.temp_allocator)
	if err == nil { _ = os.write_entire_file(SETTINGS_PATH, data) }
}

slider_gain :: proc(v: f32) -> f32 { return engine.pow_f(10, (v - 50) / 50) }

// Look sensitivity for how the player is aiming right now.
settings_sens :: proc(s: Settings, aiming, sights: bool, zoom: f32) -> f32 {
	g := slider_gain(s.general)
	if sights {
		if zoom > 1 && !s.universal {
			for z, i in SCOPE_ZOOMS { if zoom == z { return g * slider_gain(s.scope[i]) } }
		}
		return g * slider_gain(s.ads)
	}
	return g * slider_gain(s.aim) if aiming else g
}
