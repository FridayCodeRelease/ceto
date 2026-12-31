// engine/clock — fixed-timestep accumulator.
//
// Gameplay runs on a fixed step so that physics feels identical regardless of
// frame rate, while rendering runs uncapped. `advance` returns how many fixed
// steps to run this frame plus the leftover fraction (for later interpolation).
package engine

Fixed_Clock :: struct {
	step:      f32,
	max_steps: int,
	accum:     f32,
}

clock_init :: proc(c: ^Fixed_Clock, step: f32, max_steps: int) {
	c.step = step
	c.max_steps = max_steps
	c.accum = 0
}

// Feed a real frame delta; returns the number of fixed steps to simulate.
clock_advance :: proc(c: ^Fixed_Clock, frame_dt: f32) -> (steps: int, alpha: f32) {
	dt := frame_dt
	if dt > c.step * f32(c.max_steps) {
		dt = c.step * f32(c.max_steps) // avoid "death spiral" after a stall
	}
	c.accum += dt
	for c.accum >= c.step && steps < c.max_steps {
		c.accum -= c.step
		steps += 1
	}
	return steps, c.accum / c.step
}
