import sys,os,collections; sys.path.insert(0,'.'); sys.stdout.reconfigure(encoding='utf-8')
from h40 import sim,calib,runtime
rt=sim.new(); g=rt.globals(); sk=float(sys.argv[2]); J=calib.jobs(60,1,skill=sk)
# every loss of health or toughness while standing: what the player was doing, and whether the attack had been announced / answered
rt.execute('''WHY={} local function c(k,v) WHY[k]=(WHY[k] or 0)+v end
local ps=PL.setup PL.setup=function(u) ps(u) local h,t=u.health,u.tough local a1,a2=h.add_damage,t.add_damage
 local function note(v,by,ty,prof) if u.downed or u.gone then return end local n=by and by.breed and by.breed.name or "none"
  local k=by and by.attack local how=ty~="melee" and (ty or "?") or k and k.target~=u and "melee meant for another" or k and k.answered and "melee answered" or k and k.kind and "melee seen,missed" or "melee UNSEEN"
  local st=u.disabled and "disabled" or u.cs.state_name~="walking" and u.cs.state_name or (u.busy_until or 0)>W.t and "busy" or u.using and "using" or u.in_cover and "cover" or u.casting and "casting" or u.reloading and "reloading" or "free"
  c("how: "..how,v) c("state: "..st,v) c("src: "..n.." "..(ty or "?"),v) c("close: "..math.min(9,u.close),v) c("slot: "..u.slot,v) if ty=="ranged" and by then c("range: "..math.floor(E.dist(u,by)/5)*5,v) end c("prof: "..(prof and prof.name or "?"),v) c("big: "..(v>60 and ">60" or v>25 and "25-60" or v>10 and "10-25" or "<10"),v) c("hp: "..(t:remaining_toughness()>0 and "toughness up" or "toughness gone"),v) end
 h.add_damage=function(s,am,pe,act,prof,ty,dir,by,...) local b=s:current_health() local r={a1(s,am,pe,act,prof,ty,dir,by,...)} note(b-s:current_health(),by,ty,prof) return unpack(r) end end''')
tot=0; n=0
for k in [int(x) for x in sys.argv[1].split(',')]:
    j=J[k]; r=sim.run(rt,j['team'],j['order'],j['seed'],cfg=dict(clutter=.65),maxt=240.); tot+=r['time']; n+=1; print(k,r['result'],round(r['time']),end=' ',flush=True)
W={k:v for k,v in g.WHY.items()}; T=sum(v for k,v in W.items() if k.startswith('how')); print('\nhealth lost %.0f, per player-min %.0f'%(T,T/(tot*4/60)))
for p in ('how','state','src','close','slot','range','big','hp'):
    print(p,', '.join('%s %.0f%%'%(k[len(p)+2:],100*v/T) for k,v in sorted(((k,v) for k,v in W.items() if k.startswith(p+':')),key=lambda x:-x[1])[:12]))
