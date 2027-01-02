# build_player_glb.py — assemble assets/characters/player/player.glb from the downloaded
# 60 fps Mixamo clips (assets/download/animations/*.fbx).
#
# raylib cannot read FBX, so the character ships as glTF. This script:
#   1. imports the base mesh + rig (Paladin J Nordstrom.fbx),
#   2. imports each clip FBX (skeleton + one animation, no mesh) at 60 fps and keeps its
#      action under the canonical clip name the game uses,
#   3. joins body + helmet into one skinned mesh,
#   4. bakes out Mixamo's 0.01 armature-node scale (raylib explodes skinned meshes with a
#      scaled skeleton node), rescaling bone-local translation F-curves to match,
#   5. strips root motion (detrends the Hips location curves) and prints each clip's
#      natural ground speed so config ANIM_REF_* can be tuned,
#   6. exports one GLB with the canonical clip names.
#
# Run headless from the repo root:
#   blender -b --python tools/blender/build_player_glb.py
# Then append the procedural stance clips and neutral-arm variants:
#   blender -b --python tools/blender/build_player_stances.py -- assets/characters/player/player.glb /tmp/p.glb
#   mv /tmp/p.glb assets/characters/player/player.glb
#   blender -b --python tools/blender/build_grips.py
#
# Requires Blender (tested 5.2 LTS). No Python deps beyond bpy.

import bpy, os, sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
ANIM_DIR = os.path.join(ROOT, "assets", "download", "animations")
OUT = os.path.join(ROOT, "assets", "characters", "player", "player.glb")
FPS = 60

BASE = os.path.join(ANIM_DIR, "Paladin J Nordstrom.fbx")

# canonical clip name -> source fbx (all 60 fps)
CLIPS = [
    ("idle", "idle.fbx"),
    ("walk", "walking.fbx"),
    ("run", "standard run.fbx"),
    ("jump", "jump.fbx"),
    ("strafe_walk_left", "left strafe walking.fbx"),
    ("strafe_walk_right", "right strafe walking.fbx"),
    ("strafe_run_left", "left strafe.fbx"),
    ("strafe_run_right", "right strafe.fbx"),
    ("impact", "Impact.fbx"),
    ("punch", "Punching.fbx"),
    ("fire", "firing rifle.fbx"),
    ("reload", "reloading.fbx"),
    ("climb_ledge", "Climbing_Ledge.fbx"),
    ("swim", "Swimming.fbx"),
    ("tread", "Treading Water.fbx"),
    ("swim_edge", "Swimming To Edge.fbx"),
    ("drive", "Driving.fbx"),
]

# The armature object's scale on import; baked out below and applied to the bone-local
# translation keys so the pose stays physically the same size.
BAKE_SCALE = 0.01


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


def bind_action(ad, act):
    ad.action = act
    try:
        ad.action_slot = act.slots[0]
    except Exception:
        pass


bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.context.scene.render.fps = FPS
bpy.ops.import_scene.fbx(filepath=BASE)
arm = next(o for o in bpy.data.objects if o.type == 'ARMATURE')
arm.animation_data_clear()
for a in list(bpy.data.actions):
    bpy.data.actions.remove(a)

# ---- import each clip, keep its action, discard its temp scene objects ----
collected = []
for name, fname in CLIPS:
    before_obj = set(o.name for o in bpy.data.objects)
    before_act = set(a.name for a in bpy.data.actions)
    bpy.ops.import_scene.fbx(filepath=os.path.join(ANIM_DIR, fname))
    act = [a for a in bpy.data.actions if a.name not in before_act][0]
    act.name = name
    act.use_fake_user = True
    collected.append(act)
    for ob in [o for o in bpy.data.objects if o.name not in before_obj]:
        bpy.data.objects.remove(ob, do_unlink=True)
keep = set(a.name for a in collected)
for a in list(bpy.data.actions):
    if a.name not in keep:
        bpy.data.actions.remove(a)

# ---- join body + helmet into a single skinned mesh ----
bpy.ops.object.select_all(action='DESELECT')
meshes = [o for o in bpy.data.objects if o.type == 'MESH']
body = [m for m in meshes if not m.name.endswith('Helmet')][0]
bpy.context.view_layer.objects.active = body
for m in meshes:
    m.select_set(True)
bpy.ops.object.join()
mesh = bpy.context.view_layer.objects.active

# ---- bake out the armature scale (unparent to avoid the parent-inverse shift) ----
bpy.ops.object.select_all(action='DESELECT')
mesh.select_set(True)
bpy.context.view_layer.objects.active = mesh
bpy.ops.object.parent_clear(type='CLEAR_KEEP_TRANSFORM')
bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

bpy.ops.object.select_all(action='DESELECT')
arm.select_set(True)
bpy.context.view_layer.objects.active = arm
bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

mesh.parent = arm
mesh.matrix_parent_inverse = arm.matrix_world.inverted()

# Rescale bone-local locations so the animation matches the baked-out scale.
for act in collected:
    for fc in fcurves_of(act):
        if fc.data_path.endswith('.location'):
            for kp in fc.keyframe_points:
                kp.co[1] *= BAKE_SCALE
                kp.handle_left[1] *= BAKE_SCALE
                kp.handle_right[1] *= BAKE_SCALE
            fc.update()

# ---- measure natural ground speed (before stripping root motion) ----
ad = arm.animation_data_create()
hips = "mixamorig:Hips"
for act in collected:
    bind_action(ad, act)
    r0, r1 = act.frame_range
    pts = []
    for f in (int(round(r0)), int(round(r1))):
        bpy.context.scene.frame_set(f)
        m = arm.matrix_world @ arm.pose.bones[hips].matrix
        pts.append(m.translation.copy())
    dur = (r1 - r0) / FPS
    dist = (pts[1] - pts[0]).length
    print("NATURAL %-18s dur=%.3fs dist=%.2f speed=%.2f m/s" % (act.name, dur, dist, dist / dur if dur > 0 else 0))

# ---- strip root motion: detrend Hips location curves so clips loop in place ----
for act in collected:
    for fc in fcurves_of(act):
        if not (fc.data_path.endswith('.location') and 'Hips' in fc.data_path):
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

# ---- bind actions so the exporter has a target, then export ----
for act in collected:
    bind_action(ad, act)

bpy.ops.export_scene.gltf(
    filepath=os.path.abspath(OUT),
    export_format='GLB',
    export_animations=True,
    export_animation_mode='ACTIONS',
    export_apply=False,
    use_selection=False,
)
print("EXPORTED", os.path.abspath(OUT), os.path.getsize(OUT))
