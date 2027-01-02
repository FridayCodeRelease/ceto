// ceto-seatest: checks the sea and floating bodies without a window.
package main

import "core:fmt"
import "core:math"
import "core:os"
import "core:time"
import sim "../sim"

fails := 0
check :: proc(what: string, ok: bool) { if !ok { fails += 1 }; fmt.printfln("  %s  %s", "ok  " if ok else "FAIL", what) }

main :: proc() {
	t0 := time.tick_now()
	a, b: sim.Ocean
	sim.ocean_init(&a, 0.6)
	fmt.printfln("spectrum %.0f ms", time.duration_milliseconds(time.tick_since(t0)))
	sim.ocean_init(&b, 0.6, sim.OCEAN_PHYSICS)
	bench :: proc(o: ^sim.Ocean, render: bool) -> f64 {
		t := time.tick_now()
		for i in 0 ..< 100 { sim.ocean_step(o, u32(i) * sim.OCEAN_SUB, 0.5, render) }
		return time.duration_milliseconds(time.tick_since(t)) / 100
	}
	fmt.printfln("one step: client %.2f ms (worker thread), server %.2f ms", bench(&a, true), bench(&b, false))

	fmt.println("waves")
	for l, n in ([3]f32{0, 0.5, 1}) {
		var, slope: f64
		lo, hi, foam: f32
		for s in 0 ..< 8 {
			sim.ocean_step(&a, u32(s) * 4001 * sim.OCEAN_SUB, l, true)
			N :: sim.OCEAN_N
			for i in 0 ..< 4000 {
				x, z := f32(i % 63) * 8.1, f32(i / 63) * 8.1
				h := sim.ocean_height(&a, x, z)
				var += f64(h * h); lo = min(lo, h); hi = max(hi, h)
			}
			for c in a.cascades { slope += f64(c.slope_var) }
			for f in a.cascades[0].foam { foam += f }
			for f in a.cascades[1].foam { foam += f }
		}
		hs := 4 * math.sqrt(var / 32000)
		fmt.printfln("  level %.1f: significant height %.2f m (want %.2f), %.1f..%.1f m, rms slope %.2f, foam %.3f", l, hs, sim.SEA_STATES[n].height, lo, hi, math.sqrt(slope / 8), foam / 8 / (2 * sim.OCEAN_N * sim.OCEAN_N))
		check("height is what the weather table says", abs(hs / f64(sim.SEA_STATES[n].height) - 1) < 0.25)
	}
	// determinism
	worst: f32
	for i in 0 ..< 50 {
		tick := u32(i) * 7919 * sim.OCEAN_SUB
		sim.ocean_step(&a, tick, 0.7, true)
		sim.ocean_step(&b, tick, 0.7, false)
		for k in 0 ..< 200 { x, z := f32(k) * 13.7 - 900, f32(k * k % 977); worst = max(worst, abs(sim.ocean_height(&a, x, z) - sim.ocean_height(&b, x, z))) }
	}
	check(fmt.tprintf("client and server agree on the water (worst %.6f m)", worst), worst < 1e-4)
	sim.ocean_step(&a, 5, 0.7, true); h0 := sim.ocean_height(&a, 33, 44)
	sim.ocean_step(&a, 5 + sim.OCEAN_LOOP_TICKS * sim.OCEAN_SUB, 0.7, true)
	check("the clock wraps without a jump", abs(sim.ocean_height(&a, 33, 44) - h0) < 1e-5)
	// height really is the height of the displaced surface
	err: f32
	for i in 0 ..< 500 {
		x, z := f32(i) * 3.3, f32(i) * 1.7
		d := sim.ocean_displace(&a, x, z)
		err = max(err, abs(sim.ocean_height(&a, x + d.x, z + d.z) - d.y))
	}
	check(fmt.tprintf("looking up a height finds the drawn surface (worst %.3f m)", err), err < 0.25)
	// continuity: how far does a point move in one tick
	jump, prev: f32
	for i in 0 ..< 600 {
		sim.ocean_step(&b, u32(i) * sim.OCEAN_SUB, 1, false)
		h := sim.ocean_height(&b, 10, 10)
		if i > 0 { jump = max(jump, abs(h - prev)) }
		prev = h
	}
	check(fmt.tprintf("motion is smooth (storm: at most %.2f m per tick)", jump), jump < 0.2)

	fmt.println("boats")
	w := sim.ocean_query(&b)
	flat := sim.Water_Query{height = proc(_: rawptr, x, z: f32) -> f32 { return 0 }}
	h := sim.hull_box({3, 1.6, 9}, 6000)
	h.pos.y = 2
	for _ in 0 ..< 1200 { sim.hull_step(&h, flat, 1.0 / 60) }
	under := h.wet
	check(fmt.tprintf("settles on flat water, %.0f%% under, still", under * 100), abs(h.vel.y) < 0.005 && abs(h.spin.x) + abs(h.spin.z) < 0.005 && under > 0.1 && under < 0.5)
	h.rot = quaternion(w = math.cos(f32(0.45)), x = f32(0), y = f32(0), z = math.sin(f32(0.45)))
	for _ in 0 ..< 900 { sim.hull_step(&h, flat, 1.0 / 60) }
	check("rolled 50 degrees, it rights itself", sim.rot_vec(h.rot, {0, 1, 0}).y > 0.999)
	for l in ([3]f32{0, 0.5, 1}) {
		h.pos, h.vel, h.spin, h.rot = {0, 1, 0}, {}, {}, 1
		tilt, off: f32 = 1, 0
		finite := true
		for i in 0 ..< 60 * 300 {
			sim.ocean_step(&b, u32(i) * sim.OCEAN_SUB, l, false)
			sim.hull_step(&h, w, 1.0 / 60)
			if i < 120 { continue }
			tilt = min(tilt, sim.rot_vec(h.rot, {0, 1, 0}).y)
			off = max(off, abs(h.pos.y - sim.ocean_height(&b, h.pos.x, h.pos.z)))
			if !(abs(h.pos.y) < 100) { finite = false; break }
		}
		drift := math.sqrt(h.pos.x * h.pos.x + h.pos.z * h.pos.z)
		check(fmt.tprintf("5 minutes at level %.1f: stays afloat and upright (worst lean %.0f deg, %.1f m off the surface, drifted %.0f m)", l, math.to_degrees(math.acos(tilt)), off, drift), finite && tilt > 0.5 && off < 3)
	}
	fmt.printfln("\n%d problem(s)", fails)
	os.exit(1 if fails > 0 else 0)
}
