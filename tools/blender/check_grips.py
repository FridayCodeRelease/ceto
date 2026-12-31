"""Offline geometry sweep of the actual shipped model and the demo profiles.

blender -b --python tools/blender/check_grips.py

This validates the authoring data / equivalent analytic solve, not compiled Odin.
"""
from pathlib import Path
import sys, json, math
sys.path.insert(0,str(Path(__file__).resolve().parent))
from grip_workshop import *
from build_grips import BASE_CLIPS, NEW_CLIPS
r=Rig(*read_glb(PLAYER))
states=NEW_CLIPS+('prone_idle','prone_crawl')
animations={a['name']:a for a in r.doc['animations']}
# Confirm all non-arm rotations AND all translations refer to the original samplers.
mask=set(branch(r,'LeftArm')+branch(r,'RightArm'))
for old,new in zip(BASE_CLIPS,NEW_CLIPS):
    a,b=animations[old],animations[new]
    for x,y in zip(a['channels'],b['channels']):
        assert x['target']==y['target']
        if x['target']['node'] not in mask or x['target']['path']!='rotation':
            assert a['samplers'][x['sampler']]==b['samplers'][y['sampler']]
print('Neutral clip masks: PASS')
# Two-handed weapons are solved at run time: `make animtest` measures their grips.
for name in ('flag',):
    data=json.loads((ROOT/'assets/item'/name/(name+'.prefab.json')).read_text())
    for field in ('grip_pose','grip_prone_pose'):
        for b in data.get(field,[]):
            assert b['name'].split(':')[-1] in r.ids
            assert abs(quat(b['rotation']).magnitude-1)<1e-5
    max_primary=max_support=0
    for state in states:
        ep=es=0.
        for n in range(61):
            t,e=apply_profile(r,data,state,n/60)
            target=compose(t,socket_transform(data,'Right'))
            ep=max(ep,(target[0]-r.pos('RightHand')).length)
            es=max(es,e)
        print(f'{name:8} {state:18}: primary {ep*1000:.3f} mm | support {es*1000:.3f} mm')
        max_primary=max(max_primary,ep);max_support=max(max_support,es)
    assert max_primary < .001
    if data['params'].get('two_handed')=='true':
        assert max_support < .035, f'Support target unreachable by {max_support:.3f} m'
print('Grip socket alignment / support reach: PASS')
