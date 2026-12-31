// engine/random — deterministic, allocation-free pseudo-random numbers.
//
// World generation and prop scattering must be reproducible from a single seed
// (so the island looks the same every run). We use a tiny xorshift64* rather
// than core:math/rand so the stream is stable and dependency-free.
package engine

Rng :: struct {
	state: u64,
}

rng_seed :: proc(r: ^Rng, seed: u64) {
	s := seed
	if s == 0 {
		s = 0x9E3779B97F4A7C15
	}
	r.state = s
}

rng_u32 :: proc(r: ^Rng) -> u32 {
	x := r.state
	x ~= x >> 12
	x ~= x << 25
	x ~= x >> 27
	r.state = x
	return u32((x * 2685821657736338717) >> 32)
}

// uniform float in [0, 1)
rng_f32 :: proc(r: ^Rng) -> f32 {
	return f32(rng_u32(r) >> 8) / f32(1 << 24)
}

// uniform float in [lo, hi)
rng_range :: proc(r: ^Rng, lo, hi: f32) -> f32 {
	return lo + rng_f32(r) * (hi - lo)
}
