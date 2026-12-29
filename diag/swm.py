# swings inside missions: how many happen, what is in front of them, what they hit; per player
import sys,json,collections; sys.path.insert(0,'.'); sys.stdout.reconfigure(encoding='utf-8')
from h40 import sim,calib,runtime
rt=sim.new(); g=rt.globals(); J=calib.jobs(60,1); cfg=json.loads(sys.argv[3])
rt.execute('''local S=require("scripts/extension_systems/weapon/actions/action_sweep") local o=S._run_sweeps
S._run_sweeps=function(s,...) local u=s._player_unit local fresh=not(u.sweep_action==s and u.sweep_t==s._weapon_action_component.start_t) local r,n=o(s,...) if fresh and u.stat then local w=u.sws or {n=0,c=0,all=0,z=0,behind=0} u.sws=w w.n=w.n+1 w.c=w.c+n if n==0 then w.z=w.z+1 end
 for i=1,#W.enemies do local e=W.enemies[i] if HEALTH_ALIVE[e] and E.dist(u,e)<3 then w.all=w.all+1 if (e.pos.x-u.pos.x)*u.face_x+(e.pos.y-u.pos.y)*u.face_y<0 then w.behind=w.behind+1 end end end end return r,n end
M.probe_every=2 function TAP() for i=1,4 do local u=W.players[i] if not u.gone and u.slot=="slot_primary" and u.close>0 then u.inm=(u.inm or 0)+0.1 local a=u.ud:read_component("weapon_action").current_action_name u.acts=u.acts or {} u.acts[a]=(u.acts[a] or 0)+0.1 end end end''')
for k in [int(x) for x in sys.argv[1].split(',')]:
    j=J[k]; r=sim.run(rt,j['team'],j['order'],j['seed'],cfg=cfg,maxt=float(sys.argv[2]),probe=g.TAP)
    for i in range(1,5):
        u=g.W.players[i]; w=u.sws
        if w and (u.inm or 0)>8: print('%-34s in melee %3.0f s  swings/s %.2f presses/s %.2f | within 3 m %.1f (behind %.1f) in arc %.1f empty %.0f%% | hits/swing %.2f dmg/hit %4.0f | %s'%(u.build.melee.template,u.inm,w.n/u.inm,u.stat.swings/u.inm,w.all/w.n,w.behind/w.n,w.c/w.n,100*w.z/w.n,(u.stat.melee_hits or 0)/w.n,u.stat.melee_damage/max(1,u.stat.melee_hits or 1),', '.join('%s %.0f%%'%(a.replace('action_',''),100*b/u.inm) for a,b in sorted(u.acts.items(),key=lambda x:-x[1])[:5])))
