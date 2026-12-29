"""How many enemies one chain lightning cast reaches, by how long it was held.  diag/chain.py jobs maxt {"n": builds}"""
import sys, json, collections; sys.path.insert(0, '.'); sys.stdout.reconfigure(encoding='utf-8')
from h40 import sim, policy, community, builds
o = json.loads(sys.argv[3]); rt = sim.new(); policy.bench_world(rt); n = 0; g = rt.globals()
rt.execute('''CH={} local A=require("scripts/extension_systems/weapon/actions/action_chain_lightning") local d=A._deal_damage
A._deal_damage=function(s,t,ti,...) local r=d(s,t,ti,...) local k=string.format("%s | %.1f s | %d targets",tostring(BN),ti,#s._temp_targets) CH[k]=(CH[k] or 0)+1 return r end
local J=require("scripts/utilities/action/chain_lightning") JN={calls=0,found=0} local j=J.jump J.jump=function(t,pw,src,hit,...) JN.calls=JN.calls+1 local a=0 for _ in pairs(hit) do a=a+1 end local r=j(t,pw,src,hit,...) local b=0 for _ in pairs(hit) do b=b+1 end if b>a then JN.found=JN.found+b-a end return r end
local bt=B.try B.try=function(u,slot,pre,loop,spec,secs) BN=table.concat(pre,">").."|"..table.concat(loop,">").." vs "..tostring(spec[1]).." x"..tostring(spec[2]) return bt(u,slot,pre,loop,spec,secs) end''')
for m in community.havoc40(300):
    for p in m['players']:
        if p['ranged'] == 'forcestaff_p3_m1' and builds.usable(p) and n < o.get('n', 2):
            n += 1; b = builds.from_community(p); rt.execute('CH={} JN.calls,JN.found=0,0'); policy.bench(rt, b, use_cache=False)
            print('##', [x[0].split('/')[-1] for x in p['build']['gear']['ranged']['blessings']], 'jumps tried', g.JN.calls, 'new targets', g.JN.found)
            C = dict(g.CH.items())
            for k, v in sorted(C.items(), key=lambda x: -x[1])[:26]: print('  %4d  %s' % (v, k))
