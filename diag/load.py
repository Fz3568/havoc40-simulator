"""What one full load of a gun is worth: damage, hits and shots per ammunition spent, against one enemy, a boss and a horde.
   diag/load.py jobs maxt {"ranged": [templates], "class": "dauntless"}"""
import sys, json; sys.path.insert(0, '.'); sys.stdout.reconfigure(encoding='utf-8')
from h40 import sim, policy, community, builds
o = json.loads(sys.argv[3]); rt = sim.new(); policy.bench_world(rt); g = rt.globals(); W = o['ranged'][int(sys.argv[1].split(',')[0]) % len(o['ranged'])]
b = next(builds.from_community(p) for m in community.havoc40(300) for p in m['players'] if p['ranged'] == W and builds.usable(p) and p['class'] == o.get('class', p['class']))
rt.execute('''HN,HD,SH=0,0,0 local o=M and M.attack_result local Attack=require("scripts/utilities/attack/attack") local e=Attack.execute
Attack.execute=function(t,p,...) if t and t.minion then HN=HN+1 LP=p and p.name end return e(t,p,...) end
local AM=require("scripts/utilities/ammo") USED=0 for _,n in ipairs({"remove_from_all_clips","remove_from_clip","remove_ammo_from_clip"}) do local f=AM[n] if f then AM[n]=function(c,a,...) USED=USED+(type(a)=="number" and a or 0) return f(c,a,...) end end end
local bt=B.try B.try=function(u,slot,pre,loop,spec,secs) if slot~="slot_secondary" then return bt(u,slot,pre,loop,spec,secs) end HN=0 USED=0 local s0=u.ud:read_component("slot_secondary") local a,b,c,d,e,f=bt(u,slot,pre,loop,spec,secs) LINES=LINES or {} LINES[#LINES+1]={table.concat(pre,">").."|"..table.concat(loop,">"),tostring(spec[1]).." x"..tostring(spec[2]),a*e,HN,d*e,s0.max_ammunition_reserve or 0,e} return a,b,c,d,e,f end''')
policy.bench(rt, b, use_cache=False); print('##', b['archetype'], W)
for l in list(g.LINES.values())[-60:]:
    n, spec, dmg, hits, frac, res, secs = [l[i] for i in range(1, 8)]
    if secs > 5 and frac > .02 and any(x in spec for x in ('plague', 'infected', 'executor')): print('  %-52s %-32s damage %6.0f, hits %3d, load used %.2f in %4.1f s -> one load: %6.0fk damage, %4d hits (reserve %d)' % (n[:52], spec, dmg, hits, frac, secs, dmg / frac / 1e3, hits / frac, res))
