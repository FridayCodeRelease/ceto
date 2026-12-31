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
	yaw:      f32, // radians around world Y
	pitch:    f32, // radians above the focus plane
	distance: f32,
	height:   f32,       // look-at offset above the player's feet
	focus:    rl.Vector3, // smoothed point the camera looks at
	cam:      rl.Camera3D,
}

camera_init :: proc(c: ^ThirdPersonCamera, feet: rl.Vector3, yaw: f32 = 0) {
	c.yaw = yaw
	c.pitch = config.CAM_START_PITCH
	c.distance = config.CAM_DISTANCE
	c.height = config.CAM_HEIGHT
	c.focus = feet + rl.Vector3{0, c.height, 0}
	c.cam = rl.Camera3D{
		up         = {0, 1, 0},
		fovy       = config.CAM_FOV,
		projection = .PERSPECTIVE,
	}
	camera_place(c)
}

// camera_orbit applies mouse look. Only meaningful while the cursor is captured.
camera_orbit :: proc(c: ^ThirdPersonCamera, mouse_delta: rl.Vector2) {
	c.yaw -= mouse_delta.x * config.CAM_SENSITIVITY
	c.pitch += mouse_delta.y * config.CAM_SENSITIVITY
	c.pitch = rl.Clamp(c.pitch, config.CAM_PITCH_MIN, config.CAM_PITCH_MAX)
}

// camera_follow smoothly trails the player's feet and re-places the camera.
camera_follow :: proc(c: ^ThirdPersonCamera, feet: rl.Vector3, frame_dt: f32) {
	want := feet + rl.Vector3{0, c.height, 0}
	t := rl.Clamp(config.CAM_FOLLOW_LAG * frame_dt, 0, 1)
	c.focus = c.focus + (want - c.focus) * t
	camera_place(c)
}

@(private)
camera_place :: proc(c: ^ThirdPersonCamera) {
	horiz := cos_f(c.pitch)
	dir := rl.Vector3{
		sin_f(c.yaw) * horiz,
		sin_f(c.pitch),
		cos_f(c.yaw) * horiz,
	}
	c.cam.position = c.focus + dir * c.distance
	c.cam.target = c.focus
}

// camera_forward is the flattened, normalised view direction on the XZ plane.
camera_forward :: proc(c: ^ThirdPersonCamera) -> rl.Vector3 {
	return rl.Vector3Normalize(rl.Vector3{-sin_f(c.yaw), 0, -cos_f(c.yaw)})
}

// camera_right is the flattened right vector on the XZ plane (unit length).
camera_right :: proc(c: ^ThirdPersonCamera) -> rl.Vector3 {
	return rl.Vector3{cos_f(c.yaw), 0, -sin_f(c.yaw)}
}
