// engine/math — small f32 wrappers and scalar helpers.
//
// Odin's core:math works in f64; the renderer and simulation want f32. Rather
// than scatter casts across every system, keep the handful of conversions and
// the few geometry helpers we actually use in one place.
package engine

import "core:math"

PI      :: f32(3.14159265358979323846)
TWO_PI  :: f32(6.28318530717958647692)
DEG2RAD :: PI / 180.0
RAD2DEG :: 180.0 / PI

sin_f :: proc(x: f32) -> f32 { return f32(math.sin(f64(x))) }
cos_f :: proc(x: f32) -> f32 { return f32(math.cos(f64(x))) }
tan_f :: proc(x: f32) -> f32 { return f32(math.tan(f64(x))) }
atan2_f :: proc(y, x: f32) -> f32 { return f32(math.atan2(f64(y), f64(x))) }
acos_f :: proc(x: f32) -> f32 { return f32(math.acos(f64(x))) }
sqrt_f :: proc(x: f32) -> f32 { return f32(math.sqrt(f64(x))) }
pow_f :: proc(a, b: f32) -> f32 { return f32(math.pow(f64(a), f64(b))) }
floor_f :: proc(x: f32) -> f32 { return f32(math.floor(f64(x))) }
abs_f :: proc(x: f32) -> f32 {
	return -x if x < 0 else x
}
fmod_f :: proc(a, b: f32) -> f32 { return a - b * floor_f(a / b) }

max_f :: proc(a, b: f32) -> f32 {
	return a if a > b else b
}
min_f :: proc(a, b: f32) -> f32 {
	return a if a < b else b
}

// smoothstep with a Hermite ease; tolerates a > b (produces an inverted ramp).
smoothstep :: proc(a, b, x: f32) -> f32 {
	t := (x - a) / (b - a)
	t = t < 0 ? 0 : (t > 1 ? 1 : t)
	return t * t * (3.0 - 2.0 * t)
}

// shortest signed angular difference, in (-PI, PI]
angle_delta :: proc(from, to: f32) -> f32 {
	d := fmod_f(to - from + PI, TWO_PI) - PI
	return d
}

// interpolate angle `from` toward `to` by t in [0,1] along the short arc.
angle_lerp :: proc(from, to, t: f32) -> f32 {
	return from + angle_delta(from, to) * t
}
