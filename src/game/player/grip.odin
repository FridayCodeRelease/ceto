// game/player/grip — hand anchors, one-handed carry poses and finger curls.
// Held objects are always rigid children of the final wrist. Two-handed weapons place both
// wrists in weapon.odin first; here they only get their fingers.
package player

import rl "vendor:raylib"
import core "../../core"
import engine "../../engine"
import config "../../config"

HANDS :: [2]Hand{.Left, .Right}

Arm_Bones :: struct {
	upper, lower, wrist: int,
}

@(private)
grip_init :: proc(p: ^Player) {
	for hand in HANDS {
		p.hand_anchor[hand] = core.Object{
			classname = "player.hand", parent = &p.anchor,
			transform = core.transform_identity(),
		}
	}
	p.arm[.Left] = {
		upper = engine.pose_find_bone(&p.pose, "mixamorig:LeftArm"),
		lower = engine.pose_find_bone(&p.pose, "mixamorig:LeftForeArm"),
		wrist = engine.pose_find_bone(&p.pose, "mixamorig:LeftHand"),
	}
	p.arm[.Right] = {
		upper = engine.pose_find_bone(&p.pose, "mixamorig:RightArm"),
		lower = engine.pose_find_bone(&p.pose, "mixamorig:RightForeArm"),
		wrist = engine.pose_find_bone(&p.pose, "mixamorig:RightHand"),
	}
}

other_hand :: proc(h: Hand) -> Hand { return .Left if h == .Right else .Right }

player_hand_item :: proc(p: ^Player, hand: Hand) -> ^core.Object {
	return p.left_hand if hand == .Left else p.right_hand
}

player_owns_item :: proc(p: ^Player, item: ^core.Object) -> bool { return player_carrying(item) == p && item != nil }

player_hand_reserved :: proc(p: ^Player, hand: Hand) -> bool {
	if player_hand_item(p, hand) != nil { return true }
	other := player_hand_item(p, other_hand(hand))
	return other != nil && core.prefab_two_handed(other.prefab)
}

// A two-handed item is owned exactly once, by its primary hand slot.
@(private)
grip_active :: proc(p: ^Player, hand: Hand) -> ^core.Object {
	o := player_hand_item(p, hand)
	if o != nil { return o }
	other := player_hand_item(p, other_hand(hand))
	if other != nil && core.prefab_two_handed(other.prefab) { return other }
	return nil
}

@(private)
grip_bone_rotation :: proc(bones: []core.Grip_Bone, name: string) -> (rl.Quaternion, bool) {
	for b in bones {
		if b.name == name {
			q := core.quat_make(b.rotation[0],b.rotation[1],b.rotation[2],b.rotation[3])
			return engine.quat_unit(q), true
		}
	}
	return rl.Quaternion(1), false
}

@(private)
grip_apply_mask :: proc(p: ^Player, hand: Hand, prefab: ^core.Prefab, weight: f32) {
	root := p.arm[hand].upper
	if root < 0 || prefab == nil || weight <= 0 { return }
	// Two-handed weapons solve their arms (weapon.odin); only the finger curls are authored.
	fingers_only := core.prefab_two_handed(prefab)
	bones := prefab.grip_pose
	if p.stance == .Prone && len(prefab.grip_prone_pose) > 0 { bones = prefab.grip_prone_pose }
	// Parent-first is important: each child is relative to the already edited parent.
	for i in 0 ..< len(p.pose.joints) {
		if !engine.pose_descends_from(&p.pose, i, root) { continue }
		if fingers_only && (i == p.arm[hand].upper || i == p.arm[hand].lower || i == p.arm[hand].wrist) { continue }
		if q, ok := grip_bone_rotation(bones, engine.pose_bone_name(&p.pose, i)); ok {
			engine.pose_set_local_rotation(&p.pose, i, q, weight)
		}
	}
}

@(private)
grip_wrist_pose :: proc(p: ^Player, hand: Hand) -> core.Transform {
	i := p.arm[hand].wrist
	if i < 0 { return core.transform_identity() }
	t := p.pose.joints[i]
	return core.Transform{position = t.translation, rotation = t.rotation, scale = t.scale.x}
}

// Evaluate after movement/interaction/snapshot application and before either render pass.
@(private)
grip_apply :: proc(p: ^Player, dt: f32) {
	for hand in HANDS {
		item := grip_active(p, hand)
		want: f32 = 0
		if item != nil && item.prefab != nil && p.mantle.phase == .None && 
			core.prefab_grip_socket(item.prefab, hand == .Left) != nil {
			p.grip_prefab[hand] = item.prefab
			if !(player_swapping(p) && p.active != p.select) { want = 1 }
		}
		w := p.grip_weight[hand]
		step := dt / config.GRIP_BLEND_TIME
		if w < want { w = min(want, w+step) }
		if w > want { w = max(want, w-step) }
		p.grip_weight[hand] = w
		grip_apply_mask(p, hand, p.grip_prefab[hand], w)
		if w <= 0 { p.grip_prefab[hand] = nil }
	}
}

player_sync_anchors :: proc(p: ^Player) {
	p.anchor.transform = core.transform_from_yaw(p.render_pos, p.yaw)
	// The hand's model-space pose must use the exact yaw offset and scale that
	// player_draw uses for the skinned mesh.
	model_local := core.transform_from_yaw({}, config.PLAYER_MODEL_YAW, config.PLAYER_SCALE)
	for hand in HANDS {
		p.hand_anchor[hand].transform = core.transform_compose(model_local, grip_wrist_pose(p, hand))
	}
	// slung weapons: muzzle down behind each shoulder, clear of a backpack
	back := p.pose.joints[p.bone.spine2]
	turn := engine.pose_facing(&p.pose, p.bone.spine2)
	deep: f32 = -0.185 if p.gear[.Backpack] == nil else -0.30
	sling :: proc(at: rl.Vector3, turn: engine.Quat, pos: rl.Vector3, roll: f32) -> core.Transform {
		// barrel (+Z) points down the back, the flat of the gun lies against it
		q := engine.quat_axis({0, 0, 1}, roll) * engine.quat_axis({1, 0, 0}, engine.PI / 2) * engine.quat_axis({0, 0, 1}, engine.PI / 2)
		return {position = at + engine.quat_rot(turn, pos), rotation = engine.quat_unit(turn * q), scale = 1}
	}
	at := back.translation
	p.stow[.Primary1].transform = core.transform_compose(model_local, sling(at, turn, {-0.10, 0.10, deep}, 0.22))
	p.stow[.Primary2].transform = core.transform_compose(model_local, sling(at, turn, {0.10, 0.10, deep}, -0.22))
	p.stow[.Backpack].transform = core.transform_compose(model_local, core.Transform{position = at + engine.quat_rot(turn, {0, -0.02, -0.20}), rotation = turn, scale = 1})
	for s in ([2]Slot{.Primary1, .Primary2}) {
		if o := p.gear[s]; o != nil && !core.prefab_two_handed(o.prefab) { // the flag: pole up
			p.stow[s].transform = core.transform_compose(model_local, core.Transform{position = at + engine.quat_rot(turn, {0.12, -0.55, deep}), rotation = turn, scale = 0.9})
		}
	}
}

// Optional testbed visualization: wrist pivots (yellow) and authored grip sockets
// (cyan / magenta); overlap is redrawn by the depth-tested game world.
player_draw_grip_debug :: proc(p: ^Player) {
	for hand in HANDS {
		if p.arm[hand].wrist < 0 { continue }
		wrist := core.object_world_transform(&p.hand_anchor[hand])
		rl.DrawSphere(wrist.position, 0.028, rl.YELLOW)
		item := player_hand_item(p, hand)
		if item == nil { continue }
		wt := core.object_world_transform(item)
		for h in HANDS {
			if m := core.prefab_grip_socket(item.prefab, h == .Left); m != nil {
				t := core.transform_compose(wt, m.transform)
				color := rl.SKYBLUE if h == hand else rl.MAGENTA
				rl.DrawSphereWires(t.position, 0.041, 8, 8, color)
			}
		}
	}
}
