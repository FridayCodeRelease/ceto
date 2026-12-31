# build_player_glb.py — assemble assets/models/player.glb from the Mixamo
# "Sword and Shield" binary-FBX pack.
#
# Why this exists
# ---------------
# raylib cannot read FBX/DAE, so the character must be shipped as glTF. The pack
# stores the MESH only in the base file (Paladin J Nordstrom.fbx); every clip
# file is skeleton + one animation with NO mesh. This script:
#   1. imports the base mesh + rig,
#   2. imports the idle/walk/run/jump clip files and keeps their actions,
#   3. joins body + helmet into one skinned mesh,
#   4. bakes out Mixamo's 0.01 armature-node scale (raylib explodes skinned
#      meshes that carry a scaled skeleton node), rescaling the bone-local
#      translation F-curves to match so the character stays on the ground,
#   5. exports a single GLB with clips named to match game/player's state machine.
#
# Root motion is stripped (Hips location detrended) so clips loop in place; game code
# moves the object at the clips' natural speeds. Re-run tools/blender/bake_inplace.py on an
# existing player.glb to strip root motion and print the natural speeds.
#
# Run headless:
#   blender -b --python tools/build_player_glb.py -- \
#       "/mnt/ssd_store02/game_assets/Sword and Shield Pack" \
#       "assets/models/player.glb"
#
# Requires Blender (tested with 5.2 LTS). No Python deps beyond bpy.

import bpy, os, sys

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
ASSET_DIR = argv[0] if len(argv) > 0 else "/mnt/ssd_store02/game_assets/Sword and Shield Pack"
OUT = argv[1] if len(argv) > 1 else "assets/models/player.glb"

BASE = os.path.join(ASSET_DIR, "Paladin J Nordstrom.fbx")
CLIPS = [
    ("idle", "sword and shield idle.fbx"),
    ("walk", "sword and shield walk.fbx"),
    ("run",  "sword and shield run.fbx"),
    ("jump", "sword and shield jump.fbx"),
]
# The armature object's scale on import; baked out below and applied to the
# bone-local translation keys so the pose stays physically the same size.
BAKE_SCALE = 0.01

bpy.ops.wm.read_factory_settings(use_empty=True)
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
    bpy.ops.import_scene.fbx(filepath=os.path.join(ASSET_DIR, fname))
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


# Rescale bone-local locations so the animation matches the baked-out scale.
for act in collected:
    for fc in fcurves_of(act):
        if fc.data_path.endswith('.location'):
            for kp in fc.keyframe_points:
                kp.co[1] *= BAKE_SCALE
                kp.handle_left[1] *= BAKE_SCALE
                kp.handle_right[1] *= BAKE_SCALE
            fc.update()

# Strip root motion: Mixamo locomotion clips translate the Hips forward each cycle, but
# raylib does not consume root motion (posing bones only), so the mesh would drift inside
# the object and snap back at the loop. Detrend the Hips location curves so first==last
# (clips loop in place); the game moves the object at the measured natural speed instead.
# (Also available standalone: tools/blender/bake_inplace.py, which prints the speeds.)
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
ad = arm.animation_data_create()
for act in collected:
    ad.action = act
    try:
        ad.action_slot = act.slots[0]
    except Exception:
        pass

bpy.ops.export_scene.gltf(
    filepath=os.path.abspath(OUT),
    export_format='GLB',
    export_animations=True,
    export_animation_mode='ACTIONS',
    export_apply=False,
    use_selection=False,
)
print("EXPORTED", os.path.abspath(OUT), os.path.getsize(OUT))
