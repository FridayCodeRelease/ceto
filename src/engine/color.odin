// engine/color — tiny colour helpers for baked vertex lighting.
package engine

import rl "vendor:raylib"

color_lerp :: proc(a, b: rl.Color, t: f32) -> rl.Color {
	tt := t < 0 ? 0 : (t > 1 ? 1 : t)
	return rl.Color{
		u8(rl.Clamp(f32(a[0]) + (f32(b[0]) - f32(a[0])) * tt, 0, 255)),
		u8(rl.Clamp(f32(a[1]) + (f32(b[1]) - f32(a[1])) * tt, 0, 255)),
		u8(rl.Clamp(f32(a[2]) + (f32(b[2]) - f32(a[2])) * tt, 0, 255)),
		a[3],
	}
}

// color_scale multiplies RGB by s (keeps alpha). Used to bake shading.
color_scale :: proc(a: rl.Color, s: f32) -> rl.Color {
	return rl.Color{
		u8(rl.Clamp(f32(a[0]) * s, 0, 255)),
		u8(rl.Clamp(f32(a[1]) * s, 0, 255)),
		u8(rl.Clamp(f32(a[2]) * s, 0, 255)),
		a[3],
	}
}
