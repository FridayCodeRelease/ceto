// core/draw — draw a raylib model with a core.Transform (position + quaternion + scale).
package core

import rl "vendor:raylib"

draw_model :: proc(model: rl.Model, t: Transform, tint: rl.Color = rl.WHITE) {
	axis, angle := quat_to_axis_angle(t.rotation)
	rl.DrawModelEx(model, t.position, axis, angle, {t.scale, t.scale, t.scale}, tint)
}
