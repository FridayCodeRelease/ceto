"""Append first-pass in-place stance clips to the existing Mixamo rig, without
re-exporting or touching its mesh, skin or existing mocap clips.

blender -b --python tools/blender/build_player_stances.py -- input.glb output.glb
The Blender mathutils module supplies the quaternion / two-bone IK math.
All coordinates in this tool are engine/glTF space (+Y up, +Z forward).
"""
import json, math, struct, sys
from pathlib import Path
from mathutils import Vector, Quaternion

FPS = 30
NEW_CLIPS = ("crouch_idle", "crouch_walk", "prone_idle", "prone_crawl")
X, Y, Z = Vector((1,0,0)), Vector((0,1,0)), Vector((0,0,1))
QID = Quaternion((1,0,0,0))
def rx(deg): return Quaternion(X, math.radians(deg))
def rz(deg): return Quaternion(Z, math.radians(deg))
def v(x,y,z): return Vector((x,y,z))
def quat(a): return Quaternion((a[3], *a[:3]))
def xyzw(q): return (q.x,q.y,q.z,q.w)
def smooth(t): return t*t*(3-2*t)

class Rig:
    def __init__(self, doc, binary):
        self.doc, self.binary = doc, binary
        self.nodes = doc["nodes"]
        self.ids = {self.nodes[i]["name"].split(":")[-1]:i for i in doc["skins"][0]["joints"]}
        self.order = list(doc["skins"][0]["joints"])
        self.parent = {c:i for i,n in enumerate(self.nodes) for c in n.get("children",[])}
        self.rest_t = [Vector(n.get("translation", (0,0,0))) for n in self.nodes]
        self.rest_q = [quat(n.get("rotation", (0,0,0,1))) for n in self.nodes]
        self.rest_s = [Vector(n.get("scale",(1,1,1))) for n in self.nodes]
        self.reset()
        self.rest_world = {i:self.world(i)[1].copy() for i in self.order}
        # Reuse the actual asset's relaxed finger pose instead of the T-pose hand.
        self.fingers = {}
        idle = next(a for a in doc["animations"] if a["name"] == "idle")
        for ch in idle["channels"]:
            i = ch["target"]["node"]
            if "Hand" not in self.nodes[i].get("name","") or self.nodes[i]["name"].endswith("Hand"):
                continue
            if ch["target"]["path"] != "rotation": continue
            s = idle["samplers"][ch["sampler"]]
            ac = doc["accessors"][s["output"]]
            bv = doc["bufferViews"][ac["bufferView"]]
            off = bv.get("byteOffset",0)+ac.get("byteOffset",0)
            self.fingers[i] = quat(struct.unpack_from("<4f",binary,off))

    def reset(self):
        self.t = [a.copy() for a in self.rest_t]
        self.q = [a.copy() for a in self.rest_q]
        self.cache = {}
    def world(self, i):
        if i in self.cache: return self.cache[i]
        if i in self.parent:
            p,r=self.world(self.parent[i])
            a,b = p+r@self.t[i], r@self.q[i]
        else: a,b=self.t[i],self.q[i]
        self.cache[i]=(a,b)
        return a,b
    def pos(self,name): return self.world(self.ids[name])[0]
    def rot(self,name): return self.world(self.ids[name])[1]
    def set_rot(self,name,q):
        i=self.ids[name]
        pq=self.world(self.parent[i])[1] if i in self.parent else QID
        self.q[i]=(pq.inverted()@q).normalized()
        self.cache.clear()
    def orient(self,name,offset):
        self.set_rot(name,offset@self.rest_world[self.ids[name]])
    def root(self,p,angle):
        i=self.ids["Hips"]; self.t[i]=p; self.cache.clear()
        self.orient("Hips",rx(angle))
    def aim(self, name, child, target):
        p,r=self.world(self.ids[name])
        direction=self.pos(child)-p
        goal=target-p
        if direction.length > 1e-6 and goal.length > 1e-6:
            self.set_rot(name,direction.normalized().rotation_difference(goal.normalized())@r)
    def limb(self, a,b,c,target,pole):
        p=self.pos(a)
        l1=self.rest_t[self.ids[b]].length
        l2=self.rest_t[self.ids[c]].length
        delta=target-p
        axis=delta.normalized()
        d=max(abs(l1-l2)+0.0001,min(l1+l2-0.0001,delta.length))
        along=(l1*l1-l2*l2+d*d)/(2*d)
        perp=pole-axis*pole.dot(axis)
        if perp.length < 0.001: perp=axis.cross(X)
        elbow=p+axis*along+perp.normalized()*math.sqrt(max(0,l1*l1-along*along))
        self.aim(a,b,elbow)
        self.aim(b,c,p+axis*d)
    def apply_fingers(self):
        for i,q in self.fingers.items(): self.q[i]=q.copy()
        self.cache.clear()

def step_path(t, stride, lift, duty=0.60):
    # World-locked stance portion at constant backwards velocity, smooth return.
    t%=1
    if t < duty:
        return stride*(0.5-t/duty),0
    s=(t-duty)/(1-duty)
    return stride*(-0.5+smooth(s)), lift*math.sin(math.pi*s)**2

def pose_crouch(r,t,moving):
    theta=2*math.pi*t
    bob=(0.012*math.cos(2*theta) if moving else 0.006*math.sin(theta))
    r.root(v(0,0.59+bob,-0.12),16)
    r.orient("Spine",rx(30))
    r.orient("Spine1",rx(32))
    r.orient("Spine2",rx(32))
    r.orient("Neck",rx(12))
    r.orient("Head",rx(1))
    for name,side,phase in (("Left",1,t),("Right",-1,t+0.5)):
        z,lift=step_path(phase,0.49,0.078) if moving else (0.045*side,0)
        ankle=v(0.137*side,0.112+lift,z)
        r.limb(name+"UpLeg",name+"Leg",name+"Foot",ankle,Z)
        r.orient(name+"Foot",rx(0 if lift==0 else -12*lift/0.078))
        r.orient(name+"ToeBase",QID)
        swing=math.sin(theta+(math.pi if side<0 else 0)) if moving else 0
        shoulder=r.pos(name+"Arm")
        wrist=shoulder+v(side*0.11,-0.295,0.19-0.09*swing)
        r.limb(name+"Arm",name+"ForeArm",name+"Hand",wrist,v(side*.35,-1,-.55))
    r.apply_fingers()

def pose_prone(r,t,moving):
    theta=2*math.pi*t
    wiggle=(0.012*math.sin(theta) if moving else 0)
    r.root(v(wiggle,0.205+0.005*math.sin(2*theta),-0.17),78)
    r.orient("Spine",rx(82)@rz(-3*math.sin(theta) if moving else 0))
    r.orient("Spine1",rx(82))
    r.orient("Spine2",rx(73))
    r.orient("Neck",rx(35))
    r.orient("Head",rx(12))
    for name,side,phase in (("Left",1,t),("Right",-1,t+0.5)):
        z,lift=step_path(phase,0.115,0.022,0.62) if moving else (0,0)
        # Knees bend out and down; toes trail behind the hips.
        ankle=v(side*.145,0.105+lift,-0.99+z)
        r.limb(name+"UpLeg",name+"Leg",name+"Foot",ankle,v(side*1,-0.15,0))
        r.orient(name+"Foot",rx(165))
        wristz,wristlift=step_path(phase+0.50,0.24,0.045,0.62) if moving else (side*.035,0)
        shoulder=r.pos(name+"Arm")
        wrist=v(side*.265,0.115+wristlift,shoulder.z+0.34+wristz)
        r.limb(name+"Arm",name+"ForeArm",name+"Hand",wrist,v(side*.55,-1,-.3))
        # A downward-facing palm. Align the hand with the forearm's forward direction
        # via the inherited wrist orientation; preserve the established finger curl.
    r.apply_fingers()

def add_accessor(doc, binary, rows, kind):
    rows=list(rows); width=len(rows[0])
    while len(binary)%4: binary.append(0)
    offset=len(binary)
    binary.extend(struct.pack("<"+"f"*(len(rows)*width),*(x for row in rows for x in row)))
    bvid=len(doc["bufferViews"])
    doc["bufferViews"].append({"buffer":0,"byteOffset":offset,"byteLength":len(rows)*width*4})
    ac={"bufferView":bvid,"componentType":5126,"count":len(rows),"type":kind}
    if kind=="SCALAR": ac.update(min=[rows[0][0]],max=[rows[-1][0]])
    doc["accessors"].append(ac)
    return len(doc["accessors"])-1

def build(src,out):
    raw=Path(src).read_bytes()
    n,typ=struct.unpack_from("<II",raw,12)
    assert typ==0x4e4f534a
    d=json.loads(raw[20:20+n]); off=20+n
    bn,bt=struct.unpack_from("<II",raw,off); assert bt==0x004e4942
    binary=bytearray(raw[off+8:off+8+bn])
    # Rebuild our own appended data in place without orphaning buffers on every
    # iteration. Never silently replace similarly named actions from another tool.
    extras=d["asset"].setdefault("extras", {})
    marker=extras.get("ceto_stance_append")
    if marker:
        ac0,bv0,bin0=(marker[k] for k in ("accessors","bufferViews","binary"))
        if not (0 < ac0 <= len(d["accessors"]) and 0 < bv0 <= len(d["bufferViews"]) and 0 < bin0 <= len(binary)):
            raise ValueError("Invalid Ceto stance data marker")
        d["animations"]=[a for a in d["animations"] if a["name"] not in NEW_CLIPS]
        if any(s[k]>=ac0 for a in d["animations"] for s in a["samplers"] for k in ("input","output")):
            raise ValueError("Existing animations reference appended data; use the original player GLB")
        del d["accessors"][ac0:]
        del d["bufferViews"][bv0:]
        del binary[bin0:]
    elif any(a["name"] in NEW_CLIPS for a in d["animations"]):
        raise ValueError("Source already contains stance clips from another author; use the original GLB")
    extras["ceto_stance_append"]={"accessors":len(d["accessors"]), "bufferViews":len(d["bufferViews"]), "binary":len(binary)}
    r=Rig(d,binary)
    for name,frames,fn,moving in (
      ("crouch_idle",60,pose_crouch,False),("crouch_walk",29,pose_crouch,True),
      ("prone_idle",60,pose_prone,False),("prone_crawl",37,pose_prone,True)):
        samples=[]
        for f in range(frames+1):
            r.reset(); fn(r,(f%frames)/frames,moving)
            samples.append((r.t,r.q))
        time=add_accessor(d,binary,[(f/FPS,) for f in range(frames+1)],"SCALAR")
        anim={"name":name,"channels":[],"samplers":[]}
        def channel(i,path,rows,kind,constant=False):
            if constant:
                # glTF animates constant values at both endpoints for loader compatibility.
                rows=[rows[0],rows[-1]]
                inp=consttime
            else: inp=time
            ac=add_accessor(d,binary,rows,kind)
            anim["channels"].append({"sampler":len(anim["samplers"]),"target":{"node":i,"path":path}})
            anim["samplers"].append({"input":inp,"interpolation":"LINEAR","output":ac})
        consttime=add_accessor(d,binary,[(0.0,),(frames/FPS,)],"SCALAR")
        for i in r.order:
            rows=[tuple(t[i]) for t,q in samples]
            channel(i,"translation",rows,"VEC3", i!=r.ids["Hips"])
            rows=[]; prev=None
            for t,q in samples:
                q=q[i].normalized()
                if prev is not None and prev.dot(q)<0: q.negate()
                rows.append(xyzw(q));prev=q
            channel(i,"rotation",rows,"VEC4")
            channel(i,"scale",[tuple(r.rest_s[i])]*2,"VEC3",True)
        d["animations"].append(anim)
        print(name,frames/FPS,"seconds",len(anim["channels"]),"channels")
    d["buffers"][0]["byteLength"]=len(binary)
    js=json.dumps(d,separators=(",",":")).encode()
    js+=b" "*((-len(js))%4)
    binary+=b"\0"*((-len(binary))%4)
    Path(out).write_bytes(struct.pack("<4sII",b"glTF",2,12+8+len(js)+8+len(binary))+struct.pack("<II",len(js),0x4e4f534a)+js+struct.pack("<II",len(binary),0x004e4942)+binary)
    print("Wrote",out)

if __name__=="__main__":
    args=sys.argv[sys.argv.index("--")+1:]
    if len(args)!=2: raise SystemExit("usage: ... -- input.glb output.glb")
    build(*args)
