// sim/math — tiny f32 math + Vec3 for the renderer-free simulation layer.
// (No raylib import, so the headless server can link it standalone.)
package sim

import "core:math"

Vec3 :: struct {
	x, y, z: f32,
}

DEG2RAD :: f32(math.PI / 180.0)
RAD2DEG :: f32(180.0 / math.PI)

sin_f :: proc(x: f32) -> f32 { return f32(math.sin(f64(x))) }
cos_f :: proc(x: f32) -> f32 { return f32(math.cos(f64(x))) }
atan2_f :: proc(y, x: f32) -> f32 { return f32(math.atan2(f64(y), f64(x))) }
abs_f :: proc(x: f32) -> f32 { return x if x >= 0 else -x }
sqrt_f :: proc(x: f32) -> f32 { return f32(math.sqrt(f64(x))) }
floor_f :: proc(x: f32) -> f32 { return f32(math.floor(f64(x))) }
fmod_f :: proc(a, b: f32) -> f32 { return a - b * floor_f(a / b) }
clamp_f :: proc(x, lo, hi: f32) -> f32 { return x < lo ? lo : (x > hi ? hi : x) }
lerp_f :: proc(a, b, t: f32) -> f32 { return a + (b - a) * t }

angle_delta :: proc(from, to: f32) -> f32 {
	return fmod_f(to - from + f32(math.PI), f32(2 * math.PI)) - f32(math.PI)
}

angle_lerp :: proc(from, to, t: f32) -> f32 {
	return from + angle_delta(from, to) * t
}
