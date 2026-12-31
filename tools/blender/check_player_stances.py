"""Sample the four stance clips at 30 fps and check mesh floor clearance.

blender -b --python tools/blender/check_player_stances.py -- path/to/player.glb

This checks flat-ground geometry only, not how Ceto/raylib plays transitions.
"""
import bpy, math, sys
from pathlib import Path

args=sys.argv[sys.argv.index("--")+1:]
if len(args)!=1: raise SystemExit("usage: ... -- player.glb")
bpy.ops.wm.read_factory_settings(use_empty=True)
scene=bpy.context.scene
scene.render.fps=30
bpy.ops.import_scene.gltf(filepath=str(Path(args[0]).resolve()))
arm=next(o for o in bpy.data.objects if o.type=="ARMATURE")
meshes=[o for o in bpy.data.objects if o.type=="MESH" and any(m.type=="ARMATURE" and m.object==arm for m in o.modifiers)]
assert meshes, "No skinned mesh found"
for track in list(arm.animation_data.nla_tracks):
    arm.animation_data.nla_tracks.remove(track)
failed=False
for name in ("crouch_idle","crouch_walk","prone_idle","prone_crawl"):
    action=next((a for a in bpy.data.actions if a.name==name or a.name.startswith(name+"_")),None)
    assert action is not None, "Missing clip: "+name
    arm.animation_data.action=action
    if hasattr(action,"slots") and action.slots:
        arm.animation_data.action_slot=action.slots[0]
    lo,hi=action.frame_range
    lowest,highest=math.inf,-math.inf
    for f in range(round(lo),round(hi)+1):
        scene.frame_set(f)
        dg=bpy.context.evaluated_depsgraph_get()
        for obj in meshes:
            ev=obj.evaluated_get(dg)
            mesh=ev.to_mesh()
            for vertex in mesh.vertices:
                z=(ev.matrix_world@vertex.co).z
                assert math.isfinite(z)
                lowest=min(lowest,z)
                highest=max(highest,z)
            ev.to_mesh_clear()
    print(f"{name:13s}: floor clearance {lowest:+.4f} m, maximum height {highest:.4f} m")
    failed |= lowest < -0.01
if failed: raise SystemExit("FAIL: mesh goes more than 1 cm below a flat floor")
print("PASS: all four stance clips clear the flat floor (1 cm tolerance)")
