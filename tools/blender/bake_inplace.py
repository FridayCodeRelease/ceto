# bake_inplace.py — strip root motion from a rig's animation clips (make them in-place).
#
#   blender -b --python tools/blender/bake_inplace.py -- <in.glb> <out.glb>
#
# Why: Mixamo locomotion clips carry root motion (the Hips bone translates forward each
# cycle). raylib poses bones but does not consume root motion, so the mesh drifts forward
# inside the object and snaps back when the loop wraps. We bake the net forward drift out
# of the Hips location curves so the clips loop in place; the game code then moves the
# object at the clip's natural ground speed (printed below).
#
# Detrend: for every Hips `.location` F-curve, subtract the straight line from its first to
# its last keyframe, so first == last (no net drift) while keeping cyclic bob/sway.

import bpy, sys

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
if len(argv) < 2:
    print("usage: blender -b --python bake_inplace.py -- <in.glb> <out.glb>")
    sys.exit(1)
SRC, OUT = argv[0], argv[1]


def fcurves_of(action):
    fcs = list(action.fcurves) if hasattr(action, "fcurves") else []
    if fcs:
        return fcs
    out = []
    for layer in action.layers:
        for strip in layer.strips:
            for cb in strip.channelbags:
                out.extend(cb.fcurves)
    return out


bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=SRC)

arm = next(o for o in bpy.data.objects if o.type == 'ARMATURE')
scene = bpy.context.scene
fps = scene.render.fps
if arm.animation_data is None:
    arm.animation_data_create()

hips = next((b.name for b in arm.data.bones if b.name.endswith("Hips") or "Hips" in b.name), None)
print("armature:", arm.name, "| hips:", hips, "| fps:", fps)

# ---- report natural ground speed (before detrend) --------------------------
for act in bpy.data.actions:
    arm.animation_data.action = act
    r0, r1 = act.frame_range
    p0 = p1 = None
    for f, tag in ((int(round(r0)), 0), (int(round(r1)), 1)):
        scene.frame_set(f)
        m = arm.matrix_world @ arm.pose.bones[hips].matrix
        if tag == 0: p0 = m.translation.copy()
        else: p1 = m.translation.copy()
    dur = (r1 - r0) / fps
    dist = (p1 - p0).length
    print("  %-6s dur=%.3fs net_move=%.3f m  natural_speed=%.2f m/s" % (
        act.name, dur, dist, dist / dur if dur > 0 else 0))

# ---- detrend the Hips location curves --------------------------------------
for act in bpy.data.actions:
    for fc in fcurves_of(act):
        if not fc.data_path.endswith('.location') or ("\"%s\"" % hips) not in fc.data_path:
            continue
        kps = fc.keyframe_points
        if len(kps) < 2:
            continue
        f0, v0 = kps[0].co
        f1, v1 = kps[-1].co
        if f1 == f0:
            continue
        dv = v1 - v0
        for kp in kps:
            t = (kp.co[0] - f0) / (f1 - f0)
            kp.co[1] -= dv * t
            kp.handle_left[1] -= dv * t
            kp.handle_right[1] -= dv * t
        fc.update()

# ---- bind actions, export --------------------------------------------------
for act in bpy.data.actions:
    arm.animation_data.action = act
    try:
        arm.animation_data.action_slot = act.slots[0]
    except Exception:
        pass

bpy.ops.export_scene.gltf(
    filepath=OUT,
    export_format='GLB',
    export_yup=True,
    export_apply=False,
    export_animations=True,
    export_animation_mode='ACTIONS',
    use_selection=False,
)
print("BAKED in-place ->", OUT)
