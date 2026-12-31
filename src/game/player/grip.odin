// game/player/grip — weapon/item carry is a masked pose layer, not a locomotion state.
// Primary: attach the object rigidly to the final wrist. Secondary: solve the
// other arm to the item's secondary wrist socket with the authored elbow as pole.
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

player_owns_item :: proc(p: ^Player, item: ^core.Object) -> bool {
	return item != nil && (p.left_hand == item || p.right_hand == item)
}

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
pose_for_state :: proc(prefab: ^core.Prefab, state: Anim_State) -> []core.Grip_Bone {
	if (state == .Prone_Idle || state == .Prone_Crawl) && len(prefab.grip_prone_pose) > 0 {
		return prefab.grip_prone_pose
	}
	return prefab.grip_pose
}

@(private)
grip_bone_rotation :: proc(bones: []core.Grip_Bone, name: string) -> (rl.Quaternion, bool) {
	for b in bones {
		if b.name == name {
			q := core.quat_make(b.rotation[0],b.rotation[1],b.rotation[2],b.rotation[3])
			if rl.QuaternionLength(q) < 0.001 { return rl.Quaternion(1), false }
			return rl.QuaternionNormalize(q), true
		}
	}
	return rl.Quaternion(1), false
}

@(private)
grip_apply_mask :: proc(p: ^Player, hand: Hand, prefab: ^core.Prefab, weight: f32) {
	root := p.arm[hand].upper
	if root < 0 || prefab == nil || weight <= 0 { return }
	current := pose_for_state(prefab, p.anim_state)
	previous := current
	state_weight: f32 = 1.0
	if p.anim_blending {
		previous = pose_for_state(prefab, p.prev_anim_state)
		t := p.anim_blend
		state_weight = t*t*(3.0-2.0*t)
	}
	// Raylib requires topologically ordered joints. Parent-first is important:
	// the rotation of each child is relative to the already edited parent.
	for i in 0 ..< len(p.pose.joints) {
		if !engine.pose_descends_from(&p.pose, i, root) { continue }
		name := engine.pose_bone_name(&p.pose, i)
		q, ok := grip_bone_rotation(current, name)
		old, old_ok := grip_bone_rotation(previous, name)
		if !ok && !old_ok { continue }
		if !ok { q = old }
		if !old_ok { old = q }
		engine.pose_set_local_rotation(&p.pose, i, rl.QuaternionSlerp(old, q, state_weight), weight)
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
		if item != nil && item.prefab != nil &&
			core.prefab_grip_socket(item.prefab, hand == .Left) != nil {
			p.grip_prefab[hand] = item.prefab
			want = 1
		}
		w := p.grip_weight[hand]
		step := dt / config.GRIP_BLEND_TIME
		if w < want { w = min(want, w+step) }
		if w > want { w = max(want, w-step) }
		p.grip_weight[hand] = w
		grip_apply_mask(p, hand, p.grip_prefab[hand], w)
		if w <= 0 { p.grip_prefab[hand] = nil }
	}
	// Primary hand stays authoritative. Solve only the secondary arm;
	// otherwise two mutually constrained hands would form a transform cycle.
	for primary in HANDS {
		item := player_hand_item(p, primary)
		if item == nil || !core.prefab_two_handed(item.prefab) || p.arm[primary].wrist < 0 { continue }
		support := other_hand(primary)
		marker := core.prefab_grip_socket(item.prefab, support == .Left)
		item_pose := core.transform_compose(grip_wrist_pose(p, primary), item.transform)
		target := core.transform_compose(item_pose, marker.transform)
		a := p.arm[support]
		engine.pose_arm_ik(&p.pose, a.upper, a.lower, a.wrist, target.position, target.rotation, p.grip_weight[support])
	}
}

player_sync_anchors :: proc(p: ^Player) {
	p.anchor.transform = core.transform_from_yaw(p.position, p.yaw)
	// The hand's model-space pose must use the exact yaw offset and scale that
	// player_draw uses for the skinned mesh.
	model_local := core.transform_from_yaw({}, config.PLAYER_MODEL_YAW, config.PLAYER_SCALE)
	for hand in HANDS {
		p.hand_anchor[hand].transform = core.transform_compose(model_local, grip_wrist_pose(p, hand))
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
