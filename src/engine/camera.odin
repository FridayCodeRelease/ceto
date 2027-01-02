// engine/camera — a third-person orbit camera that trails the player.
//
// The camera owns its own yaw/pitch and a smoothed focus point. Gameplay reads
// `camera_forward` / `camera_right` to build movement relative to the view, so
// strafing and forward motion always match what the player sees (contra the
// world axes). No engine coupling beyond raylib + config.
package engine

import rl "vendor:raylib"
import "../config"

ThirdPersonCamera :: struct {
	yaw:       f32, // radians around world Y
	pitch:     f32, // radians above the focus plane (+ = looking down)
	height:    f32, // look-at offset above the player's feet
	base:      rl.Vector3, // player's feet, height smoothed
	aim:       f32, // 0 = normal, 1 = shoulder aim
	dist_scale: f32, // extra distance multiplier (vehicle scroll-wheel zoom); 1 = default
	sights:    f32, // 0..1 toward the weapon's sight line
	fov:       f32, // vertical, down the sights
	sway:      rl.Vector2, // sight wander added to the look (yaw, pitch)
	lean:      f32, // -1..1 peeking
	sens:      f32, // player's sensitivity setting for the current aim mode
	vert:      f32, // vertical multiplier
	free_look: bool, // Alt: orbit without turning the body
	free_from: [2]f32, // yaw/pitch to return to
	cam:       rl.Camera3D,
}

// The most recently placed camera, for world-space overlays that need a camera (billboards).
@(private)
active_camera: rl.Camera3D

camera_active :: proc() -> rl.Camera3D {
	return active_camera
}

// Height of solid ground at x,z; keeps the camera out of the terrain.
Ground_Query :: struct {
	ctx:    rawptr,
	height: proc(ctx: rawptr, x, z: f32) -> f32,
}

camera_init :: proc(c: ^ThirdPersonCamera, feet: rl.Vector3, yaw: f32 = 0) {
	c^ = {}
	c.yaw = yaw
	c.sens, c.vert = 1, 1
	c.fov = config.CAM_SIGHTS_FOV
	c.pitch = config.CAM_START_PITCH
	c.height = config.CAM_HEIGHT
	c.dist_scale = 1
	c.base = feet
	c.cam = rl.Camera3D{
		up         = {0, 1, 0},
		fovy       = config.CAM_FOV,
		projection = .PERSPECTIVE,
	}
	camera_follow(c, feet, config.CAM_HEIGHT, 1, {}, {}, false)
}

// camera_orbit applies mouse look, slowed with the zoom so aim speed on screen is constant.
camera_orbit :: proc(c: ^ThirdPersonCamera, mouse_delta: rl.Vector2) {
	s := config.CAM_SENSITIVITY * c.cam.fovy / config.CAM_FOV * c.sens
	c.yaw -= mouse_delta.x * s
	c.pitch = clamp(c.pitch + mouse_delta.y * s * c.vert, config.CAM_PITCH_MIN, config.CAM_PITCH_MAX)
}

camera_set_free_look :: proc(c: ^ThirdPersonCamera, on: bool) {
	if on && !c.free_look { c.free_from = {c.yaw, c.pitch} }
	if !on && c.free_look { c.yaw, c.pitch = c.free_from.x, c.free_from.y }
	c.free_look = on
}

camera_look :: proc(c: ^ThirdPersonCamera) -> rl.Vector3 {
	y, p := c.yaw + c.sway.x, c.pitch + c.sway.y
	h := cos_f(p)
	return {-sin_f(y) * h, -sin_f(p), -cos_f(y) * h}
}

// camera_follow places the camera for this frame. `sight` is the eye point behind the
// weapon's sights and is only used while `has_sight`.
camera_follow :: proc(c: ^ThirdPersonCamera, feet: rl.Vector3, height, frame_dt: f32, ground: Ground_Query, sight: rl.Vector3, has_sight: bool) {
	k := 1 - pow_f(2.7182818, -config.CAM_HEIGHT_RATE * frame_dt)
	c.base = {feet.x, c.base.y + (feet.y - c.base.y) * k, feet.z}
	c.height += (height - c.height) * k

	look := camera_look(c)
	side := config.CAM_SIDE + (config.CAM_AIM_SIDE - config.CAM_SIDE) * c.aim
	dist := (config.CAM_DISTANCE + (config.CAM_AIM_DISTANCE - config.CAM_DISTANCE) * c.aim) * max(c.dist_scale, 0.2)
	pivot := c.base + rl.Vector3{0, c.height, 0} + camera_right(c) * (side + config.LEAN_OFFSET * c.lean)
	// walk back from the pivot and stop short of the ground
	if ground.height != nil {
		for i in 1 ..= 12 {
			d := dist * f32(i) / 12
			q := pivot - look * d
			if q.y < ground.height(ground.ctx, q.x, q.z) + 0.18 {
				dist = max(0.25, dist * f32(i - 1) / 12)
				break
			}
		}
	}
	pos := pivot - look * dist
	fov := config.CAM_FOV + (config.CAM_AIM_FOV - config.CAM_FOV) * c.aim
	if has_sight && c.sights > 0 {
		s := smoothstep(0, 1, c.sights)
		pos += (sight - pos) * s
		fov += (c.fov - fov) * s
	}
	c.cam.position = pos
	c.cam.target = pos + look
	c.cam.fovy = fov
	active_camera = c.cam
}

// camera_forward is the flattened, normalised view direction on the XZ plane.
camera_forward :: proc(c: ^ThirdPersonCamera) -> rl.Vector3 {
	return rl.Vector3Normalize(rl.Vector3{-sin_f(c.yaw), 0, -cos_f(c.yaw)})
}

// camera_right is the flattened right vector on the XZ plane (unit length).
camera_right :: proc(c: ^ThirdPersonCamera) -> rl.Vector3 {
	return rl.Vector3{cos_f(c.yaw), 0, -sin_f(c.yaw)}
}
