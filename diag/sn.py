# every grab attempt: what the target was doing, whether it answered, how it ended.   gr.py jobs maxt cfg
import sys,json,collections; sys.path.insert(0,'.'); sys.stdout.reconfigure(encoding='utf-8')
from h40 import sim,calib,runtime
rt=sim.new(); g=rt.globals(); cfg=json.loads(sys.argv[3]); J=calib.jobs(60,1,skill=cfg.pop('skill',0))
rt.execute('''GL={} GA={} M.probe_every=1
local od=PL.dodge PL.dodge=function(u,...) local ok=od(u,...) u.gd_t=W.t u.gd_ok=ok and "ok" or ("refused:"..(u.cs.state_name~="walking" and u.cs.state_name or W.t<(u.ud:read_component("dodge_character_state").cooldown or 0) and "cooldown" or (u.busy_until or 0)>W.t and "busy" or "sticky")) return ok end
local ps=PL.setup PL.setup=function(u) ps(u) for _,h in ipairs{u.health,u.tough} do local a1=h.add_damage h.add_damage=function(s,...) for i=1,select("#",...) do local v=select(i,...) if type(v)=="table" and v.breed and v.breed.name=="renegade_sniper" then u.gr_t=W.t end end return a1(s,...) end end end
function TAP(t) for i=1,4 do local u=W.players[i]
 for j=1,#(u.incoming or {}) do local a=u.incoming[j] if a.sniper and not a.lg then a.lg=true GA[#GA+1]={a=a,u=u,t=t,n=a.e.breed.name,lead=a.at-t,st=(u.downed and "downed" or u.disabled and "caught" or (u.busy_until or 0)>t and "busy" or u.cs.state_name~="walking" and u.cs.state_name or u.using and "using" or u.casting and "casting" or "free"),close=u.close} end end end
 for _,r in ipairs(GA) do local a,u=r.a,r.u if not r.fin then if a.done and r.ans==nil then r.ans=a.act and "answers" or "misses it" r.anst=a.at-t end if a.act==nil and a.done and r.ans=="answers" and not r.dg then r.dg=(u.gd_t and t-u.gd_t<0.11 and u.gd_ok) or "none" r.dgt=a.at-t end if u.gr_t and u.gr_t>=r.t and u.gr_t<=a.at+0.6 then r.fin="SHOT" r.late=u.gr_t-a.at elseif t>a.at+0.7 then r.fin="free" end end end end''')
for k in [int(x) for x in sys.argv[1].split(',')]:
    j=J[k]; r=sim.run(rt,j['team'],j['order'],j['seed'],cfg=cfg,maxt=float(sys.argv[2]),probe=g.TAP)
C=collections.Counter()
for r in g.GA.values(): C[(r.n,'state '+r.st,r.ans or 'never looked','dodge '+str(r.dg) if r.dg else '-',r.fin or '?')]+=1
L=collections.defaultdict(list)
for r in g.GA.values(): L[r.n].append(r.lead)
print({k:'warning %.2f s median, n %d'%(sorted(v)[len(v)//2],len(v)) for k,v in L.items()})
print("shots",len(list(g.GA.values())),"hit",sum(1 for r in g.GA.values() if r.fin=="SHOT")); [print(v,k) for k,v in C.most_common(40) if "SHOT" in str(k)]
print('late',sorted(round(r.late,2) for r in g.GA.values() if r.late))
from h40 import cool; print(cool.status())
