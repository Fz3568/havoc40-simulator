# bullets: fired, evaded, landed - and what the player was doing.   rg.py jobs maxt cfg
import sys,json,collections; sys.path.insert(0,'.'); sys.stdout.reconfigure(encoding='utf-8')
from h40 import sim,calib,runtime
rt=sim.new(); g=rt.globals(); cfg=json.loads(sys.argv[3]); J=calib.jobs(60,1,skill=cfg.pop('skill',0))
rt.execute('''RG={} RT={} local function c(k,v) RG[k]=(RG[k] or 0)+(v or 1) end
local MA=require("scripts/utilities/minion_attack") local os=MA.start_shooting MA.start_shooting=function(e,sp,...) e.b_t=W.t c("bursts "..e.breed.name) return os(e,sp,...) end
local ps=PL.setup PL.setup=function(u) ps(u) local h,t=u.health,u.tough local a1,a2=h.add_damage,t.add_damage
 local function st(by) local b=by and by.b_t and W.t-by.b_t or 9 local w=u.downed and "downed" or u.disabled and "caught" or (u.busy_until or 0)>W.t and "busy" or u.cs.state_name~="walking" and u.cs.state_name or u.using and "using" or u.casting and "casting" or u.in_cover and "in cover" or u.reloading and "reloading" or u.close>0 and "melee" or u.slot=="slot_secondary" and "shooting" or "walking"
  return w,(b<0.35 and "first 0.35 s" or b<1 and "to 1 s" or b<2 and "to 2 s" or "later"),(by and by.target==u) and "aimed" or "stray" end
 local function note(am,ty,by,k) if ty~="ranged" or u.downed then return end local w,b,q=st(by) c("n "..k) c(k.." when "..w,am) c(k.." burst "..b,am) c(k.." "..q,am) c(k.." move "..tostring(u.mv.method),am) if by then c(k.." from "..by.breed.name,am) c(k.." d"..math.floor(E.dist(u,by)/5)*5,am) end end
 h.add_damage=function(s,am,pe,act,prof,ty,dir,by,...) local b=s:current_health() local r={a1(s,am,pe,act,prof,ty,dir,by,...)} if b-s:current_health()>0 then note(b-s:current_health(),ty,by,"HP") end return unpack(r) end end
 M.probe_every=2 function TAP(t) for i=1,4 do local u=W.players[i] if not u.gone and not u.downed then c("time",0.1) local n=0 for j=1,#W.enemies do local e=W.enemies[j] if HEALTH_ALIVE[e] and e.state=="shoot" and e.target==u then n=n+1 end end c("shooters on me "..math.min(n,5),0.1) if u.in_cover then c("cover time",0.1) end end end end''')
tot=0
for k in [int(x) for x in sys.argv[1].split(',')]:
    j=J[k]; r=sim.run(rt,j['team'],j['order'],j['seed'],cfg=cfg,maxt=float(sys.argv[2]),probe=g.TAP)
d=dict(g.RG.items()); T=d.pop('time'); mi=T/60
print('player-min %.1f; bursts/min %.1f; HP lost to bullets/min %.1f; in cover %.0f%% of time; shooters firing at me: %s'%(mi,sum(v for k,v in d.items() if k.startswith('bursts'))/mi,sum(v for k,v in d.items() if k.startswith('HP when'))/mi,100*d.get('cover time',0)/T,{k[-1]:'%.0f%%'%(100*v/T) for k,v in sorted(d.items()) if k.startswith('shooters')}))
for p in ('HP when','HP burst','HP move','HP d','HP from'):
    s=[(k[len(p):],v) for k,v in d.items() if k.startswith(p)]; t=sum(v for _,v in s) or 1; print('  ',p,', '.join('%s %.0f%%'%(k,100*v/t) for k,v in sorted(s,key=lambda x:-x[1])[:9]))
print('   aimed %.0f stray %.0f'%(d.get('HP aimed',0),d.get('HP stray',0)))
