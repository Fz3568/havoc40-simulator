import sys,collections; sys.path.insert(0,'.'); sys.stdout.reconfigure(encoding='utf-8')
from h40 import sim,policy,community,builds,runtime
rt=sim.new(); policy.bench_world(rt); g=rt.globals()
P=[p for m in community.havoc40() for p in m['players'] if builds.usable(p)]
f=rt.eval('''function(b,pat,breed) local u=P.new(1,b,Vector3(20,0,0)) u.skill={melee_weakspot=.46,ranged_weakspot=.26,cleave_weakspot=.95,hits_shield=.3,melee_whiff=.03,aim_error=.02} B.note_full(u)
 local S=require("scripts/extension_systems/weapon/actions/action_sweep") local swings,cand,hits,dmg=0,0,0,0
 local o=S._run_sweeps S._run_sweeps=function(s,...) local r,n=o(s,...) if n>0 then swings=swings+1 cand=cand+n end return r,n end
 local A=require("scripts/utilities/attack/attack") local x=A.execute A.execute=function(tg,prof,...) local r={x(tg,prof,...)} local a={...} for i=1,#a-1,2 do if a[i]=="attack_type" and a[i+1]=="melee" then hits=hits+1 dmg=dmg+(r[1] or 0) end end return unpack(r) end
 local d=B.try(u,"slot_primary",{},pat=="L" and {"start_attack","light_attack"} or {"start_attack","heavy_attack"},{breed,10,1.85,0.55},8) S._run_sweeps=o A.execute=x return d,swings/8,cand/math.max(1,swings),hits/math.max(1,swings),dmg/math.max(1,hits) end''')
seen=collections.Counter()
for p in P:
    if p['melee'] in seen or sum(seen.values())>=16: continue
    seen[p['melee']]+=1; b=builds.from_community(p)
    try:
        L=f(runtime.lua(rt,b),'L','chaos_armored_infected'); H=f(runtime.lua(rt,b),'H','chaos_armored_infected'); print('%-9s %-34s L: dps %5.0f swings/s %.2f in arc %.1f hit %.1f dmg/hit %4.0f | H: dps %5.0f swings/s %.2f in arc %.1f hit %.1f dmg/hit %4.0f'%((p['class'],p['melee'])+tuple(L)+tuple(H)))
    except Exception as e: print(p['melee'],str(e)[:200])
