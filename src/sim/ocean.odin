// sim/ocean — the sea as a pure function of a clock.
//
// Tessendorf's method: the surface is thousands of sine waves with the energies of the
// Phillips spectrum, summed by an inverse FFT. Three square patches of different size
// ("cascades") each carry their own band of wavelengths and repeat across the world: 512 m for
// the swell you sail over, 91 m for waves, 17 m for chop.
//
// Nothing here depends on history except foam, which is decoration. Same seed, same `level`,
// same clock: same water, on every client and on the server. So the network carries a clock
// and one byte of weather, never a wave, and a boat on the server sits on the sea you see.
//
// Pure (no raylib). The renderer uploads `disp` and `grad`; gameplay calls `ocean_height`.
package sim

import "base:intrinsics"
import "core:math"
import "core:slice"

OCEAN_N        :: 128
OCEAN_CASCADES :: 3
OCEAN_PHYSICS  :: 2 // cascades gameplay feels; the smallest is under 30 cm of chop
OCEAN_SIZE     := [OCEAN_CASCADES]f32{512, 91, 17}
// wavelength bands (m): cascade i carries BAND[i+1] .. BAND[i]
@(private)
OCEAN_BAND := [OCEAN_CASCADES + 1]f32{600, 22, 4, 0.42}
// Every wave repeats exactly after this long, so the clock can wrap with no jump.
OCEAN_LOOP_TICKS :: 1 << 16 // at 60 Hz: 18 minutes
// Clock values carry 8 fractional bits, so drawing faster than 60 Hz still moves every frame.
OCEAN_SUB        :: 256
OCEAN_LOOP       :: f32(OCEAN_LOOP_TICKS) / 60
OCEAN_G          :: f32(9.81)

// ---- weather -------------------------------------------------------------------------
// `level` 0..1 slides through these. Blending amplitudes (not heights of finished seas)
// means weather can change while you watch and every wave keeps its phase.
Sea_State :: struct {
	wind:   f32, // m/s, sets how long the waves are
	height: f32, // significant wave height (m): the average of the highest third, trough to crest
	swell:  f32, // share of that from distant swell
	spread: f32, // higher = waves more in line with the wind
	chop:   f32, // how far crests are pinched together
	foam:   f32, // crests whose surface is squeezed below this break
}
SEA_STATES := [3]Sea_State{
	{wind = 4,  height = 0.32, swell = 0.75, spread = 1, chop = 1.05, foam = 0.30},
	{wind = 9,  height = 1.70, swell = 0.20, spread = 1, chop = 1.30, foam = 0.72},
	{wind = 14, height = 6.20, swell = 0.05, spread = 2, chop = 1.35, foam = 0.74},
}

@(private)
Mode :: struct {
	at:     i32,
	speed:  u32, // whole cycles per loop
	kx, kz: f32,
	kinv:   f32,
	a:      [3][4]f32, // per sea state: amplitude of +k (re, im) and of -k conjugated
}

Cascade :: struct {
	size:  f32,
	modes: []Mode,
	disp:  []([4]f32), // x, height, z offset; foam
	grad:  []([4]f32), // dh/dx, dh/dz, squeeze in x, squeeze in z
	foam:  []f32,
	slope_var: f32,    // mean square slope, for shading distant water
}

Ocean :: struct {
	cascades: [OCEAN_CASCADES]Cascade,
	wind_dir: f32,
	time:     u32, // clock of the field currently in `disp`
	level:    f32,
	chop:     f32,
	shore:    ^Shore, // may be nil: open ocean
	re, im:   [4][]f32, // scratch
	foam_tmp: []f32,
}

@(private)
Lane :: #simd[8]f32
@(private)
trig: [16384 + 4096]f32 // one turn of sine and a quarter more, so cos is the same table

@(private)
fft_w: [OCEAN_N / 2][2]f32
@(private)
fft_rev: [OCEAN_N]int
@(private)
tables_ready: bool

@(private)
tables_init :: proc() {
	if tables_ready { return }
	for &v, i in trig { v = f32(math.sin(f64(i) / 16384 * math.TAU)) }
	for &w, i in fft_w {
		a := f64(i) / OCEAN_N * math.TAU
		w = {f32(math.cos(a)), f32(math.sin(a))} // + sign: inverse transform
	}
	bits := 0
	for 1 << uint(bits) < OCEAN_N { bits += 1 }
	for &r, i in fft_rev {
		r = 0
		for b in 0 ..< bits { if i & (1 << uint(b)) != 0 { r |= 1 << uint(bits - 1 - b) } }
	}
	tables_ready = true
}

// Two independent normal numbers that depend only on where they are used.
@(private)
gauss :: proc(cascade, i, j: int) -> (f32, f32) {
	h := u64(cascade) * 0x9E3779B97F4A7C15 ~ u64(i) * 0xC2B2AE3D27D4EB4F ~ u64(j) * 0x165667B19E3779F9
	next :: proc(h: ^u64) -> f64 {
		h^ += 0x9E3779B97F4A7C15
		z := h^
		z = (z ~ (z >> 30)) * 0xBF58476D1CE4E5B9
		z = (z ~ (z >> 27)) * 0x94D049BB133111EB
		z ~= z >> 31
		return (f64(z >> 11) + 0.5) / f64(1 << 53)
	}
	u, v := next(&h), next(&h)
	r := math.sqrt(-2 * math.ln(u))
	return f32(r * math.cos(math.TAU * v)), f32(r * math.sin(math.TAU * v))
}

// Phillips spectrum: energy at wave vector k for a wind speed, before scaling to a height.
@(private)
phillips :: proc(kx, kz: f32, s: Sea_State, wx, wz: f32) -> f32 {
	k2 := kx * kx + kz * kz
	k := sqrt_f(k2)
	l := s.wind * s.wind / OCEAN_G
	along := (kx * wx + kz * wz) / k
	dir := f32(math.pow(f64(abs(along)), f64(2 * s.spread)))
	if along < 0 { dir *= 0.06 } // waves running against the wind die out
	dir += 0.03
	return f32(math.exp(f64(-1 / (k2 * l * l)))) / (k2 * k2) * dir
}

// A narrow band of long waves from a storm far away, slightly across the wind.
@(private)
swell :: proc(kx, kz, wx, wz: f32) -> f32 {
	k := sqrt_f(kx * kx + kz * kz)
	kp := f32(math.TAU) / 62
	along := (kx * (wx * 0.9 - wz * 0.44) + kz * (wz * 0.9 + wx * 0.44)) / k
	if along <= 0 { return 0 }
	d := (k - kp) / (0.22 * kp)
	return f32(math.exp(f64(-d * d)) * math.pow(f64(along), 10))
}

// ocean_init builds the spectra. `cascades` is OCEAN_CASCADES for drawing, OCEAN_PHYSICS for
// a server. About 20 ms, once.
ocean_init :: proc(o: ^Ocean, wind_dir: f32, cascades := OCEAN_CASCADES) {
	tables_init()
	o.wind_dir = wind_dir
	wx, wz := sin_f(wind_dir), cos_f(wind_dir)
	N :: OCEAN_N
	lists: [OCEAN_CASCADES][dynamic]Mode
	wind_energy, swell_energy: [3]f64
	E :: struct { w: [3]f32, s: f32 }
	energies: [OCEAN_CASCADES][dynamic][2]E // +k, -k
	// energy has to be totalled over every cascade, even the ones not simulated here
	for c in 0 ..< OCEAN_CASCADES {
		dk := f32(math.TAU) / OCEAN_SIZE[c]
		lo, hi := f32(math.TAU) / OCEAN_BAND[c], f32(math.TAU) / OCEAN_BAND[c + 1]
		for i in 0 ..< N { for j in 0 ..< N {
			kx := f32(i if i < N / 2 else i - N) * dk
			kz := f32(j if j < N / 2 else j - N) * dk
			k := sqrt_f(kx * kx + kz * kz)
			if k < lo || k >= hi || i == N / 2 || j == N / 2 { continue }
			e: [2]E
			for s in 0 ..< 3 {
				e[0].w[s] = phillips(kx, kz, SEA_STATES[s], wx, wz) * dk * dk
				e[1].w[s] = phillips(-kx, -kz, SEA_STATES[s], wx, wz) * dk * dk
				wind_energy[s] += f64(e[0].w[s])
			}
			e[0].s = swell(kx, kz, wx, wz) * dk * dk
			e[1].s = swell(-kx, -kz, wx, wz) * dk * dk
			swell_energy[0] += f64(e[0].s)
			// deep-water dispersion, rounded to whole turns per loop
			w := sqrt_f(OCEAN_G * k)
			append(&lists[c], Mode{at = i32(i * N + j), speed = u32(w * OCEAN_LOOP / math.TAU + 0.5), kx = kx, kz = kz, kinv = 1 / k})
			append(&energies[c], e)
		} }
	}
	for c in 0 ..< OCEAN_CASCADES {
		for &m, n in lists[c] {
			i, j := int(m.at) / N, int(m.at) % N
			g0r, g0i := gauss(c, i, j)
			g1r, g1i := gauss(c, (N - i) % N, (N - j) % N)
			for s in 0 ..< 3 {
				st := SEA_STATES[s]
				variance := f64(st.height * st.height) / 16 // Hs = 4 sigma
				amp :: proc(e: E, s: int, variance: f64, st: Sea_State, we, se: f64) -> f32 {
					p := f64(e.w[s]) / we * (1 - f64(st.swell)) + f64(e.s) / se * f64(st.swell)
					return f32(math.sqrt(p * variance * 0.5) * 0.70710678)
				}
				a := amp(energies[c][n][0], s, variance, st, wind_energy[s], swell_energy[0])
				b := amp(energies[c][n][1], s, variance, st, wind_energy[s], swell_energy[0])
				m.a[s] = {g0r * a, g0i * a, g1r * b, -g1i * b}
			}
		}
		delete(energies[c])
		if c >= cascades { delete(lists[c]); continue }
		cs := &o.cascades[c]
		cs.size = OCEAN_SIZE[c]
		cs.modes = slice.clone(lists[c][:])
		delete(lists[c])
		cs.disp = make([][4]f32, N * N)
		cs.grad = make([][4]f32, N * N)
		cs.foam = make([]f32, N * N)
	}
	for f in 0 ..< 4 {
		o.re[f] = make([]f32, N * N)
		o.im[f] = make([]f32, N * N)
	}
	o.foam_tmp = make([]f32, N * N)
}

ocean_destroy :: proc(o: ^Ocean) {
	for &c in o.cascades { delete(c.modes); delete(c.disp); delete(c.grad); delete(c.foam) }
	for f in 0 ..< 4 { delete(o.re[f]); delete(o.im[f]) }
	delete(o.foam_tmp)
	o^ = {}
}

// ---- inverse FFT ---------------------------------------------------------------------
// One pass transforms down the columns, a whole row of numbers at a time, which is what lets
// the processor do eight columns at once. Transpose, and the same pass does the rows.
@(private)
fft_columns :: proc(re, im: []f32) {
	N :: OCEAN_N
	#no_bounds_check {
		for i in 0 ..< N {
			j := fft_rev[i]
			if j <= i { continue }
			for x := 0; x < N; x += 8 {
				swap :: #force_inline proc(a, b: ^f32) {
					u, v := intrinsics.unaligned_load((^Lane)(a)), intrinsics.unaligned_load((^Lane)(b))
					intrinsics.unaligned_store((^Lane)(a), v)
					intrinsics.unaligned_store((^Lane)(b), u)
				}
				swap(&re[i * N + x], &re[j * N + x])
				swap(&im[i * N + x], &im[j * N + x])
			}
		}
		for span := 1; span < N; span *= 2 {
			stride := N / (2 * span)
			for start := 0; start < N; start += 2 * span {
				for q in 0 ..< span {
					w := fft_w[q * stride]
					wr, wi := Lane(w[0]), Lane(w[1])
					a, b := (start + q) * N, (start + q + span) * N
					for x := 0; x < N; x += 8 {
						pr, pi := (^Lane)(&re[a + x]), (^Lane)(&im[a + x])
						qr, qi := (^Lane)(&re[b + x]), (^Lane)(&im[b + x])
						br, bi := intrinsics.unaligned_load(qr), intrinsics.unaligned_load(qi)
						ar, ai := intrinsics.unaligned_load(pr), intrinsics.unaligned_load(pi)
						tr := br * wr - bi * wi
						ti := br * wi + bi * wr
						intrinsics.unaligned_store(pr, ar + tr)
						intrinsics.unaligned_store(pi, ai + ti)
						intrinsics.unaligned_store(qr, ar - tr)
						intrinsics.unaligned_store(qi, ai - ti)
					}
				}
			}
		}
	}
}

@(private)
transpose :: proc(m: []f32) {
	N :: OCEAN_N
	B :: 16
	#no_bounds_check for bi := 0; bi < N; bi += B {
		for bj := bi; bj < N; bj += B {
			for i in bi ..< bi + B {
				for j in max(bj, i + 1) ..< bj + B { m[i * N + j], m[j * N + i] = m[j * N + i], m[i * N + j] }
			}
		}
	}
}

@(private)
fft_2d :: proc(re, im: []f32) {
	fft_columns(re, im)
	transpose(re)
	transpose(im)
	fft_columns(re, im)
}

// ---- stepping ------------------------------------------------------------------------

@(private)
state_mix :: proc(level: f32) -> [3]f32 {
	l := clamp_f(level, 0, 1) * 2
	if l < 1 { return {1 - l, l, 0} }
	return {0, 2 - l, l - 1}
}

// ocean_step fills the fields for `time`, in ticks * OCEAN_SUB (any time, in any order).
// `render` also produces slopes and foam; gameplay alone needs neither.
ocean_step :: proc(o: ^Ocean, time: u32, level: f32, render: bool, dt: f32 = 1.0 / 60) {
	N :: OCEAN_N
	mix := state_mix(level)
	chop, foam_at: f32
	for s in 0 ..< 3 { chop += SEA_STATES[s].chop * mix[s]; foam_at += SEA_STATES[s].foam * mix[s] }
	turn := time << 8 // fraction of the loop, as a 32-bit angle
	fields := 4 if render else 2
	for &cs, ci in o.cascades {
		if cs.modes == nil { continue }
		for f in 0 ..< fields { slice.zero(o.re[f]); slice.zero(o.im[f]) }
		#no_bounds_check for &m in cs.modes {
			// Integer angle: wraps by itself and is the same number on every machine.
			ang := (m.speed * turn) >> 18
			s, c := trig[ang], trig[ang + 4096]
			a := m.a[0] * mix[0] + m.a[1] * mix[1] + m.a[2] * mix[2]
			hr := a[0] * c + a[1] * s + a[2] * c - a[3] * s
			hi := a[1] * c - a[0] * s + a[3] * c + a[2] * s
			ux, uz := m.kx * m.kinv * chop, m.kz * m.kinv * chop
			at := int(m.at)
			// two real fields share each transform: field A in the real part, B in the imaginary
			// x offset = i kx/k h, B = height
			o.re[0][at] = -ux * hi - hi
			o.im[0][at] = ux * hr + hr
			// z offset, B = dh/dx = i kx h
			o.re[1][at] = -uz * hi - m.kx * hr
			o.im[1][at] = uz * hr - m.kx * hi
			if render {
				// dh/dz, B = d(x offset)/dx = -kx^2/k h
				xx := -ux * m.kx
				o.re[2][at] = -m.kz * hi - xx * hi
				o.im[2][at] = m.kz * hr + xx * hr
				// d(z offset)/dz, B = d(x offset)/dz
				zz, xz := -uz * m.kz, -ux * m.kz
				o.re[3][at] = zz * hr - xz * hi
				o.im[3][at] = zz * hi + xz * hr
			}
		}
		for f in 0 ..< fields { fft_2d(o.re[f], o.im[f]) }
		#no_bounds_check for i in 0 ..< N * N {
			cs.disp[i] = {o.re[0][i], o.im[0][i], o.re[1][i], cs.foam[i]}
		}
		if !render { continue }
		sum: f32
		#no_bounds_check for i in 0 ..< N * N {
			g := [4]f32{o.im[1][i], o.re[2][i], o.im[2][i], o.re[3][i]}
			cs.grad[i] = g
			sum += g[0] * g[0] + g[1] * g[1]
		}
		cs.slope_var = sum / (N * N)
		if ci < 2 { foam_step(o, &cs, o.im[3], foam_at, ci, dt) }
	}
	o.time = time
	o.level = level
	o.chop = chop
}

// Foam is born where the surface folds over itself (Tessendorf's Jacobian), then spreads and
// fades: each step blurs the last one a little, which is what keeps it soft-edged.
@(private)
foam_step :: proc(o: ^Ocean, cs: ^Cascade, xz: []f32, threshold: f32, index: int, dt: f32) {
	N :: OCEAN_N
	fade := f32(math.exp(f64(-dt / (5.0 if index == 0 else 2.6))))
	spread := clamp_f(dt * 1.6, 0, 0.2)
	copy(o.foam_tmp, cs.foam)
	// one patch rarely folds on its own; leave room for the other one's share
	at := threshold + (0.16 if index == 0 else 0.06)
	#no_bounds_check for z in 0 ..< N {
		up, dn := ((z + N - 1) % N) * N, ((z + 1) % N) * N
		row := z * N
		for x in 0 ..< N {
			i := row + x
			g := cs.grad[i]
			j := (1 + g[2]) * (1 + g[3]) - xz[i] * xz[i]
			near := (o.foam_tmp[up + x] + o.foam_tmp[dn + x] + o.foam_tmp[row + (x + 1) % N] + o.foam_tmp[row + (x + N - 1) % N]) * 0.25
			v := (o.foam_tmp[i] + (near - o.foam_tmp[i]) * spread) * fade
			v = max(v, clamp_f((at - j) * 3.2, 0, 1))
			cs.foam[i] = v
			cs.disp[i][3] = v
		}
	}
}

// ---- reading the sea -----------------------------------------------------------------

@(private)
patch_sample :: proc(c: ^Cascade, x, z: f32) -> [4]f32 {
	N :: OCEAN_N
	fx, fz := x / c.size * N, z / c.size * N
	x0, z0 := floor_f(fx), floor_f(fz)
	tx, tz := fx - x0, fz - z0
	i0, j0 := int(x0) & (N - 1), int(z0) & (N - 1)
	i1, j1 := (i0 + 1) & (N - 1), (j0 + 1) & (N - 1)
	#no_bounds_check {
		a := c.disp[j0 * N + i0] * (1 - tx) + c.disp[j0 * N + i1] * tx
		b := c.disp[j1 * N + i0] * (1 - tx) + c.disp[j1 * N + i1] * tx
		return a * (1 - tz) + b * tz
	}
}

// Offset of the piece of water that rests at (x, z). The vertex shader does the same sum.
ocean_displace :: proc(o: ^Ocean, x, z: f32) -> Vec3 {
	depth, dist := shore_at(o.shore, x, z)
	d: [4]f32
	for i in 0 ..< OCEAN_PHYSICS {
		if o.cascades[i].disp == nil { continue }
		d += patch_sample(&o.cascades[i], x, z) * shore_damp(i, depth)
	}
	return {d[0], d[1] + shore_surge(o, x, z, dist), d[2]}
}

// Height of the water at a fixed spot. Crests are pinched sideways, so first find which
// piece of water has been carried here.
ocean_height :: proc(o: ^Ocean, x, z: f32) -> f32 {
	px, pz := x, z
	d: Vec3
	for _ in 0 ..< 4 {
		d = ocean_displace(o, px, pz)
		px, pz = x - d.x, z - d.z
	}
	return d.y
}

// ---- meeting the land ----------------------------------------------------------------
// Waves feel the bottom: each band flattens over the depth it needs, and close to the beach
// slow rollers take over that always travel straight in, whichever way the wind blows.
// The renderer puts the same map in a texture and runs the same formulas (ocean.glsl).

Shore :: struct {
	res:  int,
	size: f32,
	data: []([4]f32), // depth below mean sea level, distance to the waterline (+ = out at sea)
}

SHORE_FAR  :: f32(400)
SHORE_DEEP :: f32(60)

@(private)
step_smooth :: proc(a, b, x: f32) -> f32 {
	t := clamp_f((x - a) / (b - a), 0, 1)
	return t * t * (3 - 2 * t)
}

shore_damp :: proc(cascade: int, depth: f32) -> f32 {
	FULL := [OCEAN_CASCADES]f32{16, 4.5, 1.1}
	return step_smooth(-0.1, 1, depth / FULL[cascade])
}

shore_at :: proc(s: ^Shore, x, z: f32) -> (depth, dist: f32) {
	if s == nil || s.data == nil { return SHORE_DEEP, SHORE_FAR }
	h := s.size * 0.5
	if abs(x) >= h || abs(z) >= h { return SHORE_DEEP, SHORE_FAR }
	n := s.res
	fx, fz := (x + h) / s.size * f32(n - 1), (z + h) / s.size * f32(n - 1)
	i, j := min(int(fx), n - 2), min(int(fz), n - 2)
	tx, tz := fx - f32(i), fz - f32(j)
	a := s.data[j * n + i] * (1 - tx) + s.data[j * n + i + 1] * tx
	b := s.data[(j + 1) * n + i] * (1 - tx) + s.data[(j + 1) * n + i + 1] * tx
	v := a * (1 - tz) + b * tz
	return v[0], v[1]
}

shore_clock :: proc(time: u32) -> f32 {
	LOOP :: OCEAN_LOOP_TICKS * OCEAN_SUB
	return f32((time % LOOP) * ROLLER_TURNS % LOOP) / LOOP
}

ROLLER_LENGTH :: f32(19)
ROLLER_TURNS  :: 128 // per loop: one every 8.5 s
// 0..1 through the roller passing this spot; 0 is its crest
shore_phase :: proc(o: ^Ocean, x, z, dist: f32) -> f32 {
	bend := 0.22 * sin_f(x * 0.031 + z * 0.017) + 0.16 * sin_f(z * 0.043 - x * 0.021)
	p := dist / ROLLER_LENGTH + bend + shore_clock(o.time)
	return p - floor_f(p)
}

@(private)
shore_surge :: proc(o: ^Ocean, x, z, dist: f32) -> f32 {
	if dist > 70 { return 0 }
	size := 0.55 + 0.75 * o.level
	c := 0.5 + 0.5 * cos_f(shore_phase(o, x, z, dist) * math.TAU)
	body := step_smooth(-6, 9, dist) * (1 - step_smooth(28, 70, dist))
	// a sharp crest over a long flat trough, and the whole waterline breathing with it
	return size * (body * (c * c * c * 0.52 - 0.14) + (1 - step_smooth(4, 22, dist)) * (c - 0.5) * 0.20)
}

// shore_build turns a heightfield into the map above. Exact distances (two passes of the
// squared distance transform), nudged to where the ground really crosses sea level.
shore_build :: proc(s: ^Shore, height_at: proc(ctx: rawptr, x, z: f32) -> f32, ctx: rawptr, size: f32, res := 512) {
	s.res, s.size = res, size
	s.data = make([][4]f32, res * res)
	cell := size / f32(res - 1)
	h := make([]f32, res * res)
	defer delete(h)
	for j in 0 ..< res { for i in 0 ..< res { h[j * res + i] = height_at(ctx, f32(i) * cell - size * 0.5, f32(j) * cell - size * 0.5) } }
	to_land, to_sea := make([]f32, res * res), make([]f32, res * res)
	defer { delete(to_land); delete(to_sea) }
	BIG :: f32(1e9)
	for v, i in h { to_land[i] = 0 if v > 0 else BIG; to_sea[i] = 0 if v <= 0 else BIG }
	distance_transform(to_land, res)
	distance_transform(to_sea, res)
	for j in 0 ..< res { for i in 0 ..< res {
		at := j * res + i
		d := (sqrt_f(to_land[at]) - 0.5 if h[at] <= 0 else 0.5 - sqrt_f(to_sea[at])) * cell
		s.data[at] = {min(-h[at], SHORE_DEEP), clamp_f(d, -SHORE_FAR, SHORE_FAR), 0, 0}
	} }
	// soften both: the waves should not show every dent in the sea floor
	tmp := make([][4]f32, res * res)
	defer delete(tmp)
	for _ in 0 ..< 3 {
		copy(tmp, s.data)
		for j in 1 ..< res - 1 { for i in 1 ..< res - 1 {
			at := j * res + i
			s.data[at] = (tmp[at] * 2 + tmp[at - 1] + tmp[at + 1] + tmp[at - res] + tmp[at + res]) / 6
		} }
	}
	// fade to open ocean at the edge of the map
	for j in 0 ..< res { for i in 0 ..< res {
		edge := f32(min(i, j, res - 1 - i, res - 1 - j)) / f32(res) * 10
		v := &s.data[j * res + i]
		if edge < 1 { v[0] = lerp_f(SHORE_DEEP, v[0], edge); v[1] = lerp_f(SHORE_FAR, v[1], edge) }
	} }
}

shore_destroy :: proc(s: ^Shore) { delete(s.data); s^ = {} }

// Felzenszwalb & Huttenlocher: lower envelope of parabolas, rows then columns.
@(private)
distance_transform :: proc(f: []f32, n: int) {
	line, out := make([]f32, n), make([]f32, n)
	v, z := make([]int, n), make([]f32, n + 1)
	defer { delete(line); delete(out); delete(v); delete(z) }
	for axis in 0 ..< 2 {
		for a in 0 ..< n {
			for b in 0 ..< n { line[b] = f[a * n + b] if axis == 0 else f[b * n + a] }
			k := 0
			v[0], z[0], z[1] = 0, -1e20, 1e20
			for q in 1 ..< n {
				s: f32
				for {
					p := v[k]
					s = ((line[q] + f32(q * q)) - (line[p] + f32(p * p))) / f32(2 * q - 2 * p)
					if s > z[k] || k == 0 { break }
					k -= 1
				}
				if s <= z[k] { s = z[k] }
				k += 1
				v[k], z[k], z[k + 1] = q, s, 1e20
			}
			k = 0
			for q in 0 ..< n {
				for z[k + 1] < f32(q) { k += 1 }
				d := f32(q - v[k])
				out[q] = d * d + line[v[k]]
			}
			for b in 0 ..< n { if axis == 0 { f[a * n + b] = out[b] } else { f[b * n + a] = out[b] } }
		}
	}
}
