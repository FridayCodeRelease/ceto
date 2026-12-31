// The scripted sequences: the things a shooter player actually does all match long.
package main

import "core:fmt"
import "core:strings"

F :: [2]f32{0, 1}
K :: [2]f32{0, -1}
L :: [2]f32{-1, 0}
R :: [2]f32{1, 0}
D :: f32(0.70710678)

SCENARIOS := []Scenario{
	{name = "idle", segs = {{secs = 2}}},
	{name = "idle_look_around", segs = {{secs = 0.6, turn = 3}, {secs = 0.5}, {secs = 0.6, turn = -5}, {secs = 0.6}}},
	{name = "walk_fwd", segs = {{secs = 2, move = F, gait = .Walk}}},
	{name = "jog_fwd", segs = {{secs = 2, move = F}}},
	{name = "sprint_fwd", segs = {{secs = 2, move = F, gait = .Sprint}}},
	{name = "jog_left", segs = {{secs = 2, move = L}}},
	{name = "jog_right", segs = {{secs = 2, move = R}}},
	{name = "jog_back", segs = {{secs = 2, move = K}}},
	{name = "jog_fwd_right", segs = {{secs = 2, move = {D, D}}}},
	{name = "jog_back_left", segs = {{secs = 2, move = {-D, -D}}}},
	{name = "walk_left", segs = {{secs = 2, move = L, gait = .Walk}}},
	{name = "adad_strafe", segs = {{secs = 0.35, move = L}, {secs = 0.35, move = R}, {secs = 0.35, move = L}, {secs = 0.35, move = R}, {secs = 0.5}}},
	{name = "tap_start_stop", segs = {{secs = 0.25, move = F}, {secs = 0.3}, {secs = 0.25, move = R}, {secs = 0.3}, {secs = 0.4, move = K}, {secs = 0.6}}},
	{name = "sprint_stop", segs = {{secs = 1, move = F, gait = .Sprint}, {secs = 1.2}}},
	{name = "jog_stop_go", segs = {{secs = 0.8, move = F}, {secs = 0.15}, {secs = 0.7, move = F}, {secs = 0.8}}},
	{name = "sprint_curve", segs = {{secs = 0.5, move = F, gait = .Sprint}, {secs = 1.2, move = F, gait = .Sprint, turn = 2}, {secs = 0.5}}},
	{name = "jump_still", segs = {{secs = 1.4, jump = true}}},
	{name = "jump_jog", segs = {{secs = 0.6, move = F}, {secs = 1.3, move = F, jump = true}}},
	{name = "jump_sprint_stop", segs = {{secs = 0.6, move = F, gait = .Sprint}, {secs = 0.5, move = F, gait = .Sprint, jump = true}, {secs = 1}}},
	{name = "punch_still", segs = {{secs = 1.3, punch = true}}},
	{name = "punch_jog", segs = {{secs = 0.7, move = F}, {secs = 1.2, move = F, punch = true}}},
	{name = "punch_strafe", segs = {{secs = 0.5, move = L}, {secs = 1.2, move = L, punch = true}}},
	{name = "hit_jog", segs = {{secs = 0.5, move = F}, {secs = 1, move = F, impact = true}}},
	{name = "run_into_player", other = {0, 4}, segs = {{secs = 1.6, move = F, gait = .Sprint}, {secs = 1, move = F, punch = true}}},
	{name = "brush_past_player", other = {0.45, 4}, segs = {{secs = 2, move = F}}},
	{name = "crouch_moves", segs = {{secs = 0.6, crouch = true}, {secs = 1.2, move = F}, {secs = 0.8, move = L}, {secs = 0.5}, {secs = 0.8, crouch = true}}},
	{name = "prone_moves", segs = {{secs = 1, prone = true}, {secs = 1.5, move = F}, {secs = 1, prone = true}}},
	{name = "ledge_run_jump", pos = {3.8, 13.0}, mantle = true, segs = {{secs = 0.62, move = F}, {secs = 2.0, move = F, jump = true}, {secs = 0.6}}},
	{name = "ledge_still_jump", pos = {3.8, 16.3}, mantle = true, segs = {{secs = 2.0, jump = true}, {secs = 0.6}}},
	{name = "stairs_up", pos = {30, 4.5}, segs = {{secs = 1.6, move = F}, {secs = 0.6}}},
	{name = "ramp30_up_stop", pos = {-10, 5}, segs = {{secs = 0.75, move = F}, {secs = 1}}},
	{name = "flag_jog", item = .Flag, segs = {{secs = 1.5, move = F}, {secs = 0.7}}},
	{name = "gun_idle", item = .Gun, segs = {{secs = 2}}},
	{name = "gun_walk", item = .Gun, segs = {{secs = 1.5, move = F, gait = .Walk}}},
	{name = "gun_jog", item = .Gun, segs = {{secs = 1.5, move = F}, {secs = 0.6}}},
	{name = "gun_sprint", item = .Gun, segs = {{secs = 1.5, move = F, gait = .Sprint}, {secs = 0.7}}},
	{name = "gun_strafe_adad", item = .Gun, segs = {{secs = 0.6, move = L}, {secs = 0.6, move = R}, {secs = 0.6, move = L}, {secs = 0.5}}},
	{name = "gun_hipfire", item = .Gun, segs = {{secs = 0.5}, {secs = 0.2, fire = true}, {secs = 0.2, fire = true}, {secs = 0.6, fire = true}}},
	{name = "gun_hipfire_jog", item = .Gun, segs = {{secs = 0.5, move = F}, {secs = 0.2, move = F, fire = true}, {secs = 0.2, move = L, fire = true}, {secs = 0.6, move = L, fire = true}}},
	{name = "gun_aim_strafe", item = .Gun, segs = {{secs = 0.4, aim = true}, {secs = 0.7, move = L, aim = true}, {secs = 0.7, move = R, aim = true}, {secs = 0.4}}},
	{name = "gun_aim_up_down", item = .Gun, segs = {{secs = 0.3, aim = true}, {secs = 0.7, aim = true, tilt = -1.2}, {secs = 0.7, aim = true, tilt = 2.2}, {secs = 0.4, aim = true}}},
	{name = "gun_ads", item = .Gun, segs = {{secs = 0.5, ads = true}, {secs = 0.7, move = F, ads = true, gait = .Walk}, {secs = 0.3, ads = true, fire = true}, {secs = 0.4}}},
	{name = "gun_reload_jog", item = .Gun, segs = {{secs = 0.4, move = F, fire = true}, {secs = 2.0, move = F, reload = true}}},
	{name = "gun_jump", item = .Gun, segs = {{secs = 0.5, move = F}, {secs = 1.3, move = F, jump = true}}},
	{name = "gun_crouch", item = .Gun, segs = {{secs = 0.6, crouch = true}, {secs = 1, move = F}, {secs = 0.6, aim = true}}},
	{name = "gun_prone", item = .Gun, segs = {{secs = 1.2, prone = true}, {secs = 0.8, move = F}, {secs = 0.4, aim = true}}},
}

// What counts as fixed. Thresholds are deliberately tight: they are regression gates.
bed_judge :: proc(s: Scenario, m: Metrics, slide: f32) -> string {
	b := strings.builder_make(context.temp_allocator)
	moved := m.speed_max > 0.3
	prone := strings.contains(s.name, "prone")
	if !prone && slide > (25 if moved else 8) { fmt.sbprint(&b, "SKATE ") }
	if m.float_max > 0.03 { fmt.sbprint(&b, "FLOAT ") }
	if m.sink_max > 0.04 { fmt.sbprint(&b, "SINK ") }
	if m.glide > 2 { fmt.sbprint(&b, "GLIDE ") }
	if m.pop_max > (0.40 if s.mantle else 0.30) { // reaching for a ledge is meant to be quick
		fmt.sbprint(&b, "POP ") }
	if m.bone_max > 0.02 { fmt.sbprint(&b, "STRETCH ") }
	if s.item == .Gun {
		if m.elbow_max > 50 { fmt.sbprint(&b, "ELBOW ") }
		if m.grip_max > 0.02 { fmt.sbprint(&b, "GRIP ") }
	}
	if s.name == "run_into_player" && (m.min_gap < 0.5 || m.end_speed > 0.1) { fmt.sbprint(&b, "WALKED-THROUGH ") }
	if s.name == "brush_past_player" && m.min_gap < 0.5 { fmt.sbprint(&b, "OVERLAP ") }
	if s.mantle && m.end.y < 1.9 { fmt.sbprint(&b, "NO-CLIMB ") }
	return strings.to_string(b)
}
