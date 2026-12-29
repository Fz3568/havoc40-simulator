"""Blasts and fire: who is caught, how far away, doing what, for how long.  diag/haz.py jobs maxt cfg"""
import sys,json,collections; sys.path.insert(0,'.'); sys.stdout.reconfigure(encoding='utf-8')
from h40 import sim,calib,runtime
rt=sim.new(); g=rt.globals(); cfg=json.loads(sys.argv[3]); J=calib.jobs(60,1,skill=cfg.pop('skill',0))
rt.execute('''HZ={} EXP={} local function c(k,v) HZ[k]=(HZ[k] or 0)+(v or 1) end HC=c M.probe_every=1
local function state(u) return u.disabled and "held" or (u.busy_until or 0)>W.t and "getting up" or u.cs.state_name~="walking" and u.cs.state_name or u.using and "using" or u.casting and "casting" or u.in_cover and "cover" or u.reloading and "reloading" or u.close>=1 and "melee" or "moving" end
local eb=E.blow E.blow=function(e,tpl) if not e.blown then BL_E=e BL_D={} for i=1,4 do BL_D[i]=E.dist(e,W.players[i]) end c("blasts "..e.breed.name.." "..(HEALTH_ALIVE[e] and e.state=="fuse" and "went off" or "killed")) end return eb(e,tpl) end
local ps=PL.setup PL.setup=function(u) ps(u) local h=u.health local a1=h.add_damage
 h.add_damage=function(s,am,pe,act,prof,ty,dir,by,...) local down=u.downed or u.gone local b=s:current_health() local st=state(u) local r={a1(s,am,pe,act,prof,ty,dir,by,...)} local v=b-s:current_health()
  if v>0 and not down then
   if ty=="explosion" and by and by.kind=="bomber" then local d=math.floor(E.dist(by,u)) local flee=u.flee and u.flee>W.t and "fleeing" or "not fleeing" c("blast hp",v) c("blast n") c("blast at "..math.min(d,8).." m",v) c("blast "..st.." "..flee,v) c("blast "..(by.state=="fuse" and "its fuse" or "shot dead"),v)
   elseif ty==nil then local n=by and by.breed and by.breed.name or "?" c("fire hp "..n,v) c("fire state "..st,v) c("fire prof "..tostring(prof and prof.name),v) end end return unpack(r) end end
function TAP(t) for i=1,4 do local u=W.players[i] if not u.gone and not u.downed then c("time",0.05) local f=T.fire_at(u.pos) if f then c("in fire",0.05) if not u.fs then u.fs=t u.fst=state(u) end elseif u.fs then local d=t-u.fs EXP[#EXP+1]={d,u.fst} u.fs=nil end end end end''')
for k in [int(x) for x in sys.argv[1].split(',')]:
    j=J[k]
    try: sim.run(rt,j['team'],j['order'],j['seed'],cfg=cfg,maxt=float(sys.argv[2]),probe=g.TAP)
    except Exception as e: print(str(e).split('\n')[0]); break
D=dict(g.HZ.items()); T=D['time']/60; X=[(e[1],e[2]) for e in g.EXP.values()]; q=lambda v,f: sorted(v)[int(len(v)*f)] if v else 0
print('player-min %.0f'%T,{k:round(v/T,2) for k,v in D.items() if k.startswith('blasts')},'| blast hp/min %.1f, hits/min %.2f'%(D.get('blast hp',0)/T,D.get('blast n',0)/T))
for p in ('blast at','blast ','fire hp','fire state','fire prof'):
    s=[(k,v) for k,v in D.items() if k.startswith(p) and k not in ('blast hp','blast n') and not k.startswith('blasts') and not (p=='blast ' and k.startswith('blast at'))]; t=sum(v for _,v in s) or 1; print('  ',p,'%.1f/min'%(t/T),', '.join('%s %.0f%%'%(k[len(p):].strip(),100*v/t) for k,v in sorted(s,key=lambda x:-x[1])[:9]))
E_=[d for d,_ in X]; print('  in fire %.1f%% of time, %.2f times a minute, seconds 25/50/75/90: %s; by state at start: %s'%(100*D.get('in fire',0)/D['time'],len(X)/T,[round(q(E_,f),1) for f in (.25,.5,.75,.9)],{s:'%d x %.1f s'%(len(v),sum(v)/len(v)) for s in {s for _,s in X} for v in [[d for d,z in X if z==s]]}))
