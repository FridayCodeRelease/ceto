"""Build neutral-arm locomotion variants and example grip profiles on Ceto's rig.

blender -b --python tools/blender/build_grips.py -- demos
The existing player mesh, original motion clips, and stance clips are preserved.
Only upper-arm subtree rotation channels are replaced in the free_* variants.
The sample props are visual placeholders for testing, not functional weapons.
"""
import bisect, copy, json, math, struct, sys
from pathlib import Path
from mathutils import Vector, Quaternion, Matrix
import bpy

ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(Path(__file__).resolve().parent))
from build_player_stances import Rig, v, X,Y,Z, QID, rx, xyzw, quat, add_accessor

PLAYER=ROOT/'assets/characters/player/player.glb'
BASE_CLIPS=('idle','walk','run','jump','crouch_idle','crouch_walk')
NEW_CLIPS=tuple('free_'+a for a in BASE_CLIPS)

def read_glb(path):
    raw=Path(path).read_bytes()
    magic,ver,length=struct.unpack_from('<4sII',raw)
    assert magic==b'glTF' and ver==2 and length==len(raw)
    n,t=struct.unpack_from('<II',raw,12);assert t==0x4e4f534a
    d=json.loads(raw[20:20+n]);off=20+n
    m,t=struct.unpack_from('<II',raw,off);assert t==0x004e4942
    return d,bytearray(raw[off+8:off+8+m])

def write_glb(path,doc,binary):
    doc['buffers'][0]['byteLength']=len(binary)
    s=json.dumps(doc,separators=(',',':')).encode();s+=b' '*((-len(s))%4)
    data=struct.pack('<4sII',b'glTF',2,12+8+len(s)+8+len(binary))
    data+=struct.pack('<II',len(s),0x4e4f534a)+s+struct.pack('<II',len(binary),0x004e4942)+binary
    Path(path).write_bytes(data)

def ac_read(d,b,i):
    a=d['accessors'][i];bv=d['bufferViews'][a['bufferView']]
    assert a['componentType']==5126
    n={'SCALAR':1,'VEC3':3,'VEC4':4}[a['type']]
    off=bv.get('byteOffset',0)+a.get('byteOffset',0)
    stride=bv.get('byteStride',4*n)
    return [struct.unpack_from('<'+'f'*n,b,off+j*stride) for j in range(a['count'])]

class Clip:
    def __init__(self,rig,anim):
        self.channels=[]
        for ch in anim['channels']:
            sm=anim['samplers'][ch['sampler']]
            times=[x[0] for x in ac_read(rig.doc,rig.binary,sm['input'])]
            vals=ac_read(rig.doc,rig.binary,sm['output'])
            assert sm.get('interpolation','LINEAR') in ('LINEAR','STEP')
            self.channels.append((ch['target']['node'],ch['target']['path'],times,vals,sm.get('interpolation')=='STEP'))
        self.duration=max(c[2][-1] for c in self.channels)
    def sample(self,r,t):
        r.reset()
        for i,path,times,vals,step in self.channels:
            a=max(0,min(len(times)-1,bisect.bisect_right(times,t)-1))
            b=min(a+1,len(times)-1)
            w=0 if step or a==b else max(0,min(1,(t-times[a])/(times[b]-times[a])))
            if path=='rotation': r.q[i]=quat(vals[a]).slerp(quat(vals[b]),w)
            elif path=='translation': r.t[i]=Vector(vals[a]).lerp(Vector(vals[b]),w)
        r.cache.clear()

def clip(r,name):
    return Clip(r,next(a for a in r.doc['animations'] if a['name']==name))

def branch(r,root):
    root=r.ids[root]
    def desc(i):
        while i in r.parent:
            if i==root:return True
            i=r.parent[i]
        return i==root
    return [i for i in r.order if desc(i)]

def neutral_arm(r,name,side,phase,state):
    theta=phase*2*math.pi+(math.pi if side<0 else 0)
    # Arms relaxed in idle; opposite-leg swing in walking; bent elbows when running.
    swing=max(-.18,min(.18,(r.pos(('Right' if side>0 else 'Left')+'Foot').z-r.pos(name+'Foot').z)*.45))
    for i in branch(r,name+'Arm'):r.q[i]=r.rest_q[i].copy()
    r.cache.clear()
    if state=='idle': local=v(side*.065,-.445,.045+.012*math.sin(theta))
    elif state=='walk': local=v(side*.075,-.405,swing+.055)
    elif state=='run': local=v(side*.085,-.26,.14+swing)
    elif state=='jump':
        lift=math.sin(math.pi*phase)
        local=v(side*(.08+.12*lift),-.36+.09*lift,.13+.08*lift)
    elif state=='crouch_walk': local=v(side*.105,-.32,.10-.065*math.cos(theta))
    else:local=v(side*.105,-.35,.16)
    r.limb(name+'Arm',name+'ForeArm',name+'Hand',r.pos(name+'Arm')+local,v(side*.35,-.28,-1))
    # Preserve a relaxed version of the actual rig's existing finger curl.
    for i in branch(r,name+'Hand'):
        if i in r.fingers:r.q[i]=r.rest_q[i].slerp(r.fingers[i],.34)
    r.cache.clear()

def append_neutral(path):
    d,b=read_glb(path)
    ex=d['asset'].setdefault('extras',{});marker=ex.get('ceto_free_append')
    if marker:
        a0,b0,n0=marker
        d['animations']=[a for a in d['animations'] if a['name'] not in NEW_CLIPS]
        if any(s[k]>=a0 for a in d['animations'] for s in a['samplers'] for k in ('input','output')):
            raise ValueError('Non-free clips reference generated data; rebuild from source')
        del d['accessors'][a0:];del d['bufferViews'][b0:];del b[n0:]
    elif any(a['name'] in NEW_CLIPS for a in d['animations']):
        raise ValueError('Unexpected existing free_* clips; refusing to overwrite')
    ex['ceto_free_append']=[len(d['accessors']),len(d['bufferViews']),len(b)]
    r=Rig(d,b);nodes=set(branch(r,'RightArm')+branch(r,'LeftArm'))
    for name in BASE_CLIPS:
        base=next(a for a in d['animations'] if a['name']==name)
        c=Clip(r,base);count=max(2,math.ceil(c.duration*30)+1)
        times=[c.duration*i/(count-1) for i in range(count)]
        samples={i:[] for i in nodes}
        for t in times:
            c.sample(r,t)
            for side,label in ((1,'Left'),(-1,'Right')):
                neutral_arm(r,label,side,t/c.duration,name)
            for i in nodes:
                q=r.q[i].normalized()
                if samples[i] and quat(samples[i][-1]).dot(q)<0:q.negate()
                samples[i].append(xyzw(q))
        new=copy.deepcopy(base);new['name']='free_'+name
        ta=add_accessor(d,b,[(t,) for t in times],'SCALAR')
        # Replace only the rotation channel samplers for the masked bones.
        for ch in new['channels']:
            i=ch['target']['node']
            if ch['target']['path']=='rotation' and i in nodes:
                ac=add_accessor(d,b,samples[i],'VEC4')
                ch['sampler']=len(new['samplers'])
                new['samplers'].append({'input':ta,'output':ac,'interpolation':'LINEAR'})
        d['animations'].append(new)
        print(new['name'],flush=True)
    write_glb(path,d,b)
    return Rig(d,b)

def pose_records(r,arms):
    ids=set(i for name in arms for i in branch(r,name+'Arm'))
    return [{'name':r.nodes[i]['name'],'rotation':[round(x,8) for x in xyzw(r.q[i].normalized())]} for i in r.order if i in ids]

def transform(p,q=QID):
    return (p.copy(),q.copy())
def compose(a,b):return (a[0]+a[1]@b[0],(a[1]@b[1]).normalized())
def inverse(t):
    q=t[1].inverted();return(q@(-t[0]),q)
def wrist(r,name):return transform(r.pos(name+'Hand'),r.rot(name+'Hand'))
def palm(r,name):
    # Center of the power grip: just behind the base of the middle finger.
    a=r.pos(name+'Hand');b=r.pos(name+'HandMiddle1')
    return a+(b-a)*.78
def grip_axis(r,name):
    a=r.pos(name+'HandIndex1')-r.pos(name+'HandPinky1')
    if a.y<0:a=-a
    return a.normalized()
def upright_to_axis(axis):
    return Y.rotation_difference(axis)
def marker(name,t):
    return {'name':'socket.grip.'+name.lower(),'position':[round(x,7) for x in t[0]],'rotation':[round(x,8) for x in xyzw(t[1])],'scale':1.0}

def set_arm(r,name,target,rotation=None,pole=None):
    side=1 if name=='Left' else -1
    for i in branch(r,name+'Arm'):
        r.q[i]=r.rest_q[i].copy()
    r.cache.clear()
    r.limb(name+'Arm',name+'ForeArm',name+'Hand',target,pole or v(side*.4,-1,-.30))
    if rotation is not None:r.set_rot(name+'Hand',rotation)
    for i in branch(r,name+'Hand'):
        if i in r.fingers:r.q[i]=r.fingers[i].copy()
    r.cache.clear()

def flag_profile(r,flag):
    clip(r,'idle').sample(r,.30)
    # Reuse the real mocap sword hand's fist and elbow as the initial flag carry.
    # Place the pole through the palm, with its long axis along the fist's grip.
    q=upright_to_axis(grip_axis(r,'Right'))
    item=(palm(r,'Right')-q@v(0,.65,0),q)
    primary=compose(inverse(item),wrist(r,'Right'))
    flag['sockets']=[marker('Right',primary)]
    flag['grip_pose']=pose_records(r,['Right'])
    # For prone keep the pole along the body, not pointing into the terrain.
    clip(r,'prone_idle').sample(r,.15)
    qpr=rx(90)
    s=r.pos('RightArm')
    set_arm(r,'Right',s+v(-.13,-.105,.24),qpr@primary[1],v(-.7,-1,0))
    flag['grip_prone_pose']=pose_records(r,['Right'])

def long_profile(r,data):
    clip(r,'free_idle').sample(r,0)
    # Position primary wrist in front of the torso. The item has its own
    # model-space forward axis; the support wrist is a second independent frame.
    s=r.pos('RightArm')
    set_arm(r,'Right',s+v(.035,-.22,.31))
    q=upright_to_axis(grip_axis(r,'Right'))
    # Keep long-object forward along +Z while aligning the pitch/roll of the fist.
    # Orient the handle axis from the authored wrist, not an arbitrary global wrist snap.
    palm_right=palm(r,'Right')
    item=(palm_right-q@v(0,.12,.08),q)
    primary=compose(inverse(item),wrist(r,'Right'))
    # Left wrist naturally bends below the front contact point.
    left_point=item[0]+item[1]@v(0,.17,.35)
    set_arm(r,'Left',left_point+v(.055,-.015,-.035),pole=v(.75,-1,-.2))
    support=compose(inverse(item),wrist(r,'Left'))
    data['sockets']=[marker('Right',primary),marker('Left',support)]
    data['grip_pose']=pose_records(r,['Right','Left'])
    clip(r,'prone_idle').sample(r,.15)
    # Prone rifle carried forward close to the ground. The support solver will
    # enforce the same socket pair; pose both elbows as the preferred bend plane.
    qpr=QID
    s=r.pos('RightArm')
    set_arm(r,'Right',s+v(.15,-.115,.085),qpr@primary[1],v(-.7,-1,0))
    item=compose(wrist(r,'Right'),inverse(primary))
    sw=compose(item,support)
    set_arm(r,'Left',sw[0],sw[1],v(.8,-1,0))
    data['grip_prone_pose']=pose_records(r,['Right','Left'])

def mat(name,color):
    m=bpy.data.materials.new(name);m.diffuse_color=(*color,1)
    m.use_nodes=True;m.node_tree.nodes['Principled BSDF'].inputs['Base Color'].default_value=(*color,1)
    return m

def cube(name,center,dims,material):
    x,y,z=center;dx,dy,dz=dims
    bpy.ops.mesh.primitive_cube_add(size=1,location=(x,-z,y))
    o=bpy.context.object;o.name=name;o.dimensions=(dx,dz,dy)
    bpy.ops.object.transform_apply(location=False,rotation=False,scale=True)
    o.data.materials.append(material)
    return o

def build_long_mesh(path):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    body=mat('test.body',(.20,.26,.31));grip=mat('test.grip',(.57,.40,.16));tip=mat('test.marker',(.24,.50,.60))
    # Abstract long-gun silhouette, explicitly a non-functional animation test asset.
    parts=[cube('body',(0,.19,.18),(.085,.11,.48),body),
           cube('rear_grip',(0,.09,.08),(.060,.17,.06),grip),
           cube('front_grip',(0,.14,.35),(.075,.075,.13),grip),
           cube('front_stub',(0,.20,.49),(.045,.045,.18),tip),
           cube('stock',(0,.19,-.15),(.075,.10,.19),body)]
    for o in bpy.data.objects:o.select_set(o in parts)
    bpy.context.view_layer.objects.active=parts[0];bpy.ops.object.join()
    o=bpy.context.object;o.name='mesh.long_gun'
    bpy.ops.object.transform_apply(location=True,rotation=True,scale=True)
    bpy.ops.export_scene.gltf(filepath=str(path),export_format='GLB',use_selection=True,export_yup=True,export_animations=False)

def build():
    r=append_neutral(PLAYER)
    if '--' not in sys.argv or 'demos' not in sys.argv[sys.argv.index('--')+1:]:
        print('Rebuilt neutral locomotion only; existing grip profiles preserved.')
        return
    f=ROOT/'assets/item/flag/flag.prefab.json'
    flag=json.loads(f.read_text())
    flag_profile(r,flag)
    for k in ('hold_x','hold_y','hold_z','hold_yaw_deg'):flag['params'].pop(k,None)
    f.write_text(json.dumps(flag,indent=2)+'\n')
    out=ROOT/'assets/item/long_gun';out.mkdir(parents=True,exist_ok=True)
    long={'name':'item.long_gun','classname':'item.pickup','mesh':'long_gun.glb','params':{
        'item_name':'TRAINING LONG GUN','hand':'right','two_handed':'true','replicated':'true',
        'interact_range':'2.5','prompt_height':'0.8','hold_scale':'1.0'}}
    long_profile(r,long);build_long_mesh(out/'long_gun.glb')
    (out/'long_gun.prefab.json').write_text(json.dumps(long,indent=2)+'\n')
    print('Built neutral variants, flag grip and two-handed training prop.')

if __name__=='__main__':build()
