"""Visual authoring workshop for a single item and Ceto character.

Create:
  blender -b --python tools/blender/grip_workshop.py -- create assets/item/flag/flag.prefab.json flag_grip.blend
Open the .blend in Blender. Pose the armature in Pose Mode; the item follows its
primary wrist. Move ceto.item relative to the wrist in Object Mode, then pose
the other hand (if two-handed). The socket empties are visual guides.
Save, then export:
  blender -b flag_grip.blend --python tools/blender/grip_workshop.py -- export assets/item/flag/flag.prefab.json
Optional final argument "prone" authors the prone override instead of the normal one.
Standing export captures the actual wrist frames in item space; prone export
keeps those same sockets and stores only the alternate arm pose.
Existing mesh/animation GLB is not overwritten by this tool.
"""
import json, math, sys
from pathlib import Path
import bpy
from mathutils import Matrix, Vector, Quaternion
ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(Path(__file__).resolve().parent))
from build_grips import read_glb, Rig, clip, pose_records, branch, compose, inverse, wrist, marker
from build_player_stances import quat, xyzw
PLAYER=ROOT/'assets/characters/player/player.glb'
C=Matrix.Rotation(-math.pi/2,4,'X') # Blender Z-up -> glTF Y-up
CI=C.inverted()

def tr(t):return Matrix.Translation(t[0])@t[1].to_matrix().to_4x4()
def extract(m):return m.to_translation(),m.to_quaternion().normalized()
def rest_global(r,i):
    # Rig may currently hold an animated pose: compute rest from stored locals.
    q=r.rest_q[i];t=r.rest_t[i]
    if i in r.parent:
        return rest_global(r,r.parent[i])@tr((t,q))
    return tr((t,q))

def socket_transform(data,side):
    for s in data.get('sockets',[]):
        if s['name']=='socket.grip.'+side.lower():
            return Vector(s['position']),quat(s['rotation'])
    return None

def apply_profile(r,data,state,phase):
    c=clip(r,state);c.sample(r,c.duration*phase)
    primary='Left' if data.get('params',{}).get('hand')=='left' else 'Right'
    support='Left' if primary=='Right' else 'Right'
    two=data.get('params',{}).get('two_handed')=='true' and socket_transform(data,support) is not None
    profile=data.get('grip_prone_pose') if state.startswith('prone') else None
    for b in profile or data.get('grip_pose',[]):
        # The generated sample profiles contain only the active arm(s).
        key=b['name'].split(':')[-1]
        if key in r.ids:r.q[r.ids[key]]=quat(b['rotation'])
    r.cache.clear()
    sock=socket_transform(data,primary)
    if sock is None:return None,0.
    item=compose(wrist(r,primary),inverse(sock))
    err=0.0
    if two:
        sec=socket_transform(data,support)
        assert sec is not None
        target=compose(item,sec)
        elbow=r.pos(support+'ForeArm')-r.pos(support+'Arm')
        r.limb(support+'Arm',support+'ForeArm',support+'Hand',target[0],elbow)
        r.set_rot(support+'Hand',target[1])
        err=(r.pos(support+'Hand')-target[0]).length
    return item,err

def import_character():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene=bpy.context.scene;scene.render.fps=30
    bpy.ops.import_scene.gltf(filepath=str(PLAYER))
    arm=next(o for o in bpy.data.objects if o.type=='ARMATURE')
    arm.animation_data_clear()
    return arm

def set_blender_pose(arm,r):
    # Blender importer can change bone axes for display. Map each bone by its
    # rest-frame delta, not by assuming Blender's bone basis matches glTF's.
    world=arm.matrix_world
    matrices={}
    for i in r.order:
        name=r.nodes[i]['name'];pb=arm.pose.bones.get(name)
        if pb is None:continue
        g=tr(r.world(i));gr=rest_global(r,i)
        rest_b=world@pb.bone.matrix_local
        matrices[name]=world.inverted()@CI@g@gr.inverted()@C@rest_b
    for name,m in matrices.items():
        pb=arm.pose.bones[name]
        if pb.parent and pb.parent.name in matrices:
            local=matrices[pb.parent.name].inverted()@m
            rest=pb.parent.bone.matrix_local.inverted()@pb.bone.matrix_local
        else:
            local=m;rest=pb.bone.matrix_local
        pb.matrix_basis=rest.inverted()@local
    bpy.context.view_layer.update()

def import_item(prefab_path,data):
    before=set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=str(prefab_path.parent/data['mesh']))
    objects=[o for o in bpy.data.objects if o not in before]
    root=bpy.data.objects.new('ceto.item',None);bpy.context.scene.collection.objects.link(root)
    for o in objects:
        if o.parent is None:
            m=o.matrix_world.copy();o.parent=root;o.matrix_world=m
    for s in data.get('sockets',[]):
        if not s['name'].startswith('socket.grip.'):continue
        o=bpy.data.objects.new(s['name'],None);bpy.context.scene.collection.objects.link(o)
        o.empty_display_type='ARROWS';o.empty_display_size=.12
        o.parent=root
        o.matrix_local=CI@tr((Vector(s['position']),quat(s['rotation'])))@C
    return root

def create(prefab_path,output,mode):
    data=json.loads(prefab_path.read_text());d,b=read_glb(PLAYER);r=Rig(d,b)
    arm=import_character()
    state='prone_idle' if mode=='prone' else 'free_idle'
    item,err=apply_profile(r,data,state,.15)
    primary='Left' if data.get('params',{}).get('hand')=='left' else 'Right'
    if item is None:item=wrist(r,primary)
    set_blender_pose(arm,r)
    root=import_item(prefab_path,data);root.matrix_world=CI@tr(item)@C
    primary='Left' if data.get('params',{}).get('hand')=='left' else 'Right'
    # Parent to the actual Blender pose bone while preserving world placement.
    world=root.matrix_world.copy();root.parent=arm;root.parent_type='BONE';root.parent_bone='mixamorig:'+primary+'Hand'
    bpy.context.view_layer.update()
    root.matrix_world=world
    root['ceto_prefab']=str(prefab_path.relative_to(ROOT)) if prefab_path.is_relative_to(ROOT) else str(prefab_path)
    bpy.context.scene['ceto_grip_mode']=mode
    arm.show_in_front=True
    # Make the authored pose easy to inspect on opening the workshop.
    for screen in bpy.data.screens:
        for area in screen.areas:
            if area.type=='VIEW_3D':
                space=area.spaces.active
                space.region_3d.view_location=(0,0,.8 if mode!='prone' else .35)
                space.region_3d.view_distance=3.5
                space.region_3d.view_rotation=Vector((-4,-3,1.6)).to_track_quat('Z','Y')
                space.shading.type='SOLID'
                space.shading.color_type='TEXTURE'
    bpy.ops.file.pack_all()
    bpy.ops.object.select_all(action='DESELECT');arm.select_set(True);bpy.context.view_layer.objects.active=arm
    bpy.ops.object.mode_set(mode='POSE')
    bpy.ops.wm.save_as_mainfile(filepath=str(output.resolve()))
    print('Workshop saved; support error',err)

def export(prefab_path,mode):
    data=json.loads(prefab_path.read_text());d,b=read_glb(PLAYER);r=Rig(d,b)
    arm=next(o for o in bpy.data.objects if o.type=='ARMATURE');root=bpy.data.objects['ceto.item']
    if bpy.context.object and bpy.context.object.mode!='OBJECT':bpy.ops.object.mode_set(mode='OBJECT')
    bpy.context.view_layer.update()
    # Invert the same rest-frame bridge used by create.
    global_q={}
    global_m={}
    for i in r.order:
        name=r.nodes[i]['name'];pb=arm.pose.bones.get(name)
        if pb is None:continue
        rest_b=arm.matrix_world@pb.bone.matrix_local
        pose_b=arm.matrix_world@pb.matrix
        g=C@pose_b@rest_b.inverted()@CI@rest_global(r,i)
        global_q[i]=g.to_quaternion().normalized()
        global_m[i]=g
    primary='Left' if data.get('params',{}).get('hand')=='left' else 'Right'
    arms=[primary]
    if data.get('params',{}).get('two_handed')=='true':arms=['Left','Right']
    for i,q in global_q.items():
        parent=r.parent.get(i)
        r.q[i]=(global_q[parent].inverted()@q).normalized() if parent in global_q else q
    field='grip_prone_pose' if mode=='prone' else 'grip_pose'
    data[field]=pose_records(r,arms)
    # Capture the actual wrist frames in item space, so moving the attached
    # item in Blender changes the runtime attachment. One set of sockets is
    # shared across stances; the prone export changes only the bone pose.
    if mode != 'prone':
        sockets=[s for s in data.get('sockets',[]) if not s['name'].startswith('socket.grip.')]
        item=C@root.matrix_world@CI
        for side in arms:
            gl=item.inverted()@global_m[r.ids[side+'Hand']]
            sockets.append(marker(side,extract(gl)))
        data['sockets']=sockets
    prefab_path.write_text(json.dumps(data,indent=2)+'\n')
    print('Exported',field,'(and sockets)' if mode!='prone' else '(sockets unchanged)','->',prefab_path)

if __name__=='__main__':
    args=sys.argv[sys.argv.index('--')+1:]
    if args[0]=='create':create(Path(args[1]).resolve(),Path(args[2]),args[3] if len(args)>3 else 'standing')
    elif args[0]=='export':export(Path(args[1]).resolve(),args[2] if len(args)>2 else bpy.context.scene.get('ceto_grip_mode','standing'))
    else:raise SystemExit('create <prefab> <blend> [prone] | export <prefab> [prone]')
