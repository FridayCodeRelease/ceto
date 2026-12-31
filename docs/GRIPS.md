# Held-item animation: grip sockets and masked poses

> **Two-handed weapons no longer use the arm part of `grip_pose`.** `weapon.odin` places the
> weapon from a table of holds and solves both arms onto `socket.grip.right/left`; only finger
> rotations are read from the sidecar, and there is no `grip_prone_pose`. Everything below
> still applies to one-handed items and to sockets. See `docs/ANIMATION.md`.

This is the small late-2000s-style animation stack for Ceto. The item is an ordinary
prefab instance, not geometry embedded in the player mesh. Blender is the pose editor;
Odin evaluates the rig and raylib skins it. No separate animation assets are required
for every weapon × locomotion state combination.

## Try it in the testbed

```sh
make run-testbed
# with socket/bone markers:
CETO_LEVEL=testbed CETO_GRIP_DEBUG=1 ./ceto
```

- The Paladin starts unarmed with neutral-arm locomotion. The original sword-and-shield
  clips remain in the GLB; new `free_*` variants are selected by the player.
- Walk to the flag and press **F**. The flag attaches to the right animated wrist.
  Walk, run (Shift), jump (Space), crouch (C), and prone (Z). **G** drops it and
  blends back to unarmed.
- The AK-47 is just to the right of the flag. Drop the flag first; pick up
  the training prop and repeat. The right hand owns it; the left follows the secondary
  socket. Tab shows which hand is supporting the item. Neither slot can equip another
  object while both hands are reserved.
- Yellow spheres are evaluated wrist origins, cyan the primary grip, magenta the support
  grip. Wrist and marker should overlap in fully blended, reachable poses.

## The order of operations

1. Sample and cross-fade base locomotion clips (`free_idle/walk/run/jump`,
   `free_crouch_idle/walk`, `prone_idle/crawl`).
2. Apply the equipped item's parent-local rotation mask to the matching upper-arm
   subtree: shoulder/upper arm, forearm, wrist, finger joints. The rest of the rig
   remains animated. Blend the mask in/out over `GRIP_BLEND_TIME`; optional
   prone profiles blend with the stance change.
3. Compute the primary wrist and the item transform. The item's grip socket is
   a *wrist frame in item-local space*, not the center of the palm or a world-space
   position. For unit-scale sockets:
   `item = wrist * scale(hold_scale) * inverse(primary_socket)`.
4. For a two-handed item, determine the secondary marker from the item's final
   transform. Solve the support upper arm and forearm analytically, using the
   authored elbow as the preferred bend plane. Clamp unreachable targets rather
   than changing bone lengths. Orient the secondary wrist to its socket.
5. Submit the evaluated model-space skeleton for skinning once, then update both
   hand anchors from those **same bones** (including player model scale/yaw). Both
   render passes reuse it; there is no per-pass advancement of animation.

The primary hand is the authoritative parent. Never parent one item to two
hands; that would introduce a transform cycle. Do not simply set a secondary
wrist position without solving the elbow and shoulder.

## Author a new item

Weapon sight params (used by `game/ui_reticle.odin` and the ADS camera):
- `sight` = `iron` (default) | `dot` | `holo` | `scope` — which reticle overlay is drawn
  when the player taps RMB into full ADS. Iron keeps the 3D gun as the reticle; optics hide
  the world player/weapon and draw the screen-space overlay instead.
- `sight_x/y/z` — the eye point in item space (the camera sits here at full ADS). For iron
  sights this is the line through the rear notch and front post. `build_weapon.py` derives
  `sight_y` from the front-sight tip and `sight_z` just behind it from the mesh bounds.

1. Make the item in Blender, export a glTF/GLB mesh in its own prefab folder
   (`assets/item/my_item/my_item.glb`), create a `my_item.prefab.json` sidecar
   with `classname: item.pickup`; set `params.hand` to `right` or `left`.
   For a two-handed item, set `params.two_handed` to the string `"true"`.
   The neutral pose is used until you author a grip.
2. From the repo root create a temporary workshop. For example:

   ```sh
   blender -b --python-exit-code 1 --python tools/blender/grip_workshop.py -- create assets/item/ak47/ak47.prefab.json ak47-workshop.blend
   ```

3. Open that .blend. On the Paladin armature, in Pose Mode, adjust the primary
   upper arm/forearm/wrist and finger curls. The prop (`ceto.item` empty) is parented
   to the primary hand bone. In Object Mode move/rotate that empty relative to
   the primary wrist to align the mesh to its palm. If two-handed, pose the
   other arm so its hand wraps around the desired support point.
   Do not change bone rest transforms or scale; edit **rotations**, not limb lengths.
   Existing `socket.grip.*` empties are guides, not the source for the export.
4. Save the blend and export the normal pose plus current wrist frames:

   ```sh
   blender -b ak47-workshop.blend --python-exit-code 1 --python tools/blender/grip_workshop.py -- export assets/item/ak47/ak47.prefab.json
   ```

   The exporter writes parent-local glTF quaternions (xyzw) into the sidecar and
   captures the wrist transforms relative to `ceto.item`. No manual coordinate
   conversion; no change to the player GLB. It preserves other sockets and metadata.
5. To author an exception, create the workshop with a final `prone` argument.
   Pose the arms to keep the item in a sensible carry position. When you export
   this workshop, only `grip_prone_pose` is written: item-local sockets stay the
   same. An optional pose is useful because the spine orientation differs greatly
   from standing; the normal carry profile otherwise follows the animated torso.
6. Add a world instance to the testbed manifest. Run and check all states. Use
   debug markers to check contact; edit and export again as needed.

A basic one-handed sidecar (illustrative values, not a hand-authored grip):

```json
{
  "name": "item.my_item",
  "classname": "item.pickup",
  "mesh": "my_item.glb",
  "params": { "hand": "right", "two_handed": "false", "hold_scale": "1.0" },
  "sockets": [
    { "name": "socket.grip.right", "position": [0, 0, 0], "rotation": [0, 0, 0, 1], "scale": 1 }
  ],
  "grip_pose": []
}
```

Normally the workshop writes the actual socket position, rotation and arm mask.
For dual one-handed items each side can own its own independent profile. Existing
pickup prefabs without named grip sockets keep the previous root-relative carry
behavior. Sockets have unit scale; do not scale marker empties.

## Rebuilding and testing

```sh
# Regenerate only the neutral locomotion variants, preserving authored item profiles
blender -b --python-exit-code 1 --python tools/blender/build_grips.py
# Explicitly replace the demo profiles + long-gun mock mesh as well
blender -b --python-exit-code 1 --python tools/blender/build_grips.py -- demos
# Offline authoring regression test: masks, sockets, reach, 61 samples per state
blender -b --python-exit-code 1 --python tools/blender/check_grips.py
```

If rebuilding the original character, regenerate original motion clips, then the
stance clips (`build_player_stances.py`) from that clean player GLB, then the
neutral variants. Do not run the stance builder on an already grip-augmented GLB.
The demo generator replaces the demo item sockets/profiles; don't run it on
hand-tuned versions unless you intend to reset them.

## Scope and follow-ups

- Neutral clips are procedural first passes. Grip poses are data on this Paladin's
  skeleton, reusable by meshes sharing compatible bone names/rest frames.
  A substantially different skeleton needs its own pose profile, or a retargeting
  layer. Existing chest/hip movement remains; the masked arms use the carry pose
  rather than the unarmed swing.
- The two equipped slots are not a full backpack. An inventory can later own
  many items while these slots reference only the active ones. Equip/unequip would
  change those slots and parent links, not recreate the rig or locomotion graph.
- Firing, swings, recoil, reloads, aiming, two-handed prone crawling and item/terrain
  collision are future polish; a held item can limit natural arm motion. The
  current prone profile is a holding pose, not an authentic weapon crawl.
- The server's existing entity holder/hand protocol remains unchanged; the client
  reconstructs visual carry state. Live multiplayer races and authoritative
  two-hand slot validation need a future server-side gameplay test.
- The shipped Blender geometry tests and authoring round trip passed. The Odin
  compiler was unavailable in the editing environment, so build/run and networking
  must be verified in the project environment before merge.
