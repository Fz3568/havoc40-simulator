# where do the players' seconds go while there is something to fight?   ta.py jobs maxt cfgjson
import sys,json,collections; sys.path.insert(0,'.'); sys.stdout.reconfigure(encoding='utf-8')
from h40 import sim,calib,runtime
rt=sim.new(); g=rt.globals(); J=calib.jobs(60,1); cfg=json.loads(sys.argv[3])
rt.execute('''TA={} TM={} TW={} TD={} TE={} local function c(T,k,v) T[k]=(T[k] or 0)+v end
M.probe_every=2
function TAP(t,x,th,near)
 if math.floor(t*10+.5)%100==0 then for i=1,4 do local s=W.players[i].stat TW[#TW+1]={i,t,s.damage,s.kills,s.melee_hits or 0,s.ranged_hits or 0,s.melee_damage,s.ranged_damage,s.swings,W.players[i].gone and 1 or 0} end end
 if th<6 then c(TA,"calm",0.4) return end
 for i=1,4 do local u=W.players[i]
  local wa=u.ud:read_component("weapon_action").current_action_name
  local st=u.gone and "dead" or u.downed and "downed" or u.disabled and "caught" or (u.busy_until or 0)>t and "busy" or u.cs.state_name~="walking" and u.cs.state_name or u.using and "using" or u.casting and "casting" or u.in_cover and "cover" or u.reloading and "reload" or u.vent and "vent" or u.blocking and "block"
   or u.slot=="slot_primary" and (u.close==0 and u.nearest_d>3.6 and "melee, nobody in reach" or wa=="none" and "melee, idle hands" or "melee, swinging") or u.slot=="slot_secondary" and (wa=="none" and (u.target and "gun, idle hands" or "gun, no target") or "gun, "..(u.nearest_d<4 and "near" or "far")) or "other"
  c(TA,st,0.1) local d=u.stat.damage c(TD,st,d-(u.ta_d or 0)) u.ta_d=d
 end
 for i=1,4 do local u=W.players[i] if not u.gone and u.slot=="slot_primary" and u.cs.state_name=="walking" and u.close>0 then local a,b,q2=0,0,0 for j=1,#W.enemies do local e=W.enemies[j] if HEALTH_ALIVE[e] then local d=E.dist(u,e) if d<3 then a=a+1 end if d<5 then b=b+1 end if d<8 then q2=q2+1 end end end c(TM,"n",1) c(TM,"within 3 m",a) c(TM,"within 5 m",b) c(TM,"within 8 m",q2) end end
 local n3,n8,n20,hid=0,0,0,0
 for i=1,#W.enemies do local e=W.enemies[i] if HEALTH_ALIVE[e] and e.bb.perception.aggro_state=="aggroed" then local bd=99 for j=1,4 do local u=W.players[j] if not u.gone then bd=math.min(bd,E.dist(u,e)) end end
  local k=(e.gun and "gun " or e.breed.tags.special and "special " or e.breed.tags.elite and "elite " or e.breed.tags.monster and "monster " or "lesser ")..(bd<3 and "<3" or bd<8 and "3-8" or bd<20 and "8-20" or "20+") c(TE,k,0.1) end end
 c(TE,"t",0.1)
end''')
for k in [int(x) for x in sys.argv[1].split(',')]:
    j=J[k]; r=sim.run(rt,j['team'],j['order'],j['seed'],cfg=cfg,maxt=float(sys.argv[2]),probe=g.TAP); print(k,r['result'],round(r['time']),end=' ',flush=True)
A=dict(g.TA.items()); D=dict(g.TD.items()); T=sum(v for k,v in A.items() if k!='calm')
print('\ncalm %.0f s of %.0f'%(A.get('calm',0)/4,(T+A.get('calm',0))/4))
for k,v in sorted(A.items(),key=lambda x:-x[1]): 
    if k!='calm': print('  %-26s %4.0f%% of time  %6.0f dmg/min there  %4.0f%% of damage'%(k,100*v/T,D.get(k,0)/max(v,.1)*60,100*D.get(k,0)/max(1,sum(D.values()))))
E=dict(g.TE.items()); t=E.pop('t'); print('awake enemies on average:',', '.join('%s %.1f'%(k,v/t) for k,v in sorted(E.items())))

m=dict(g.TM.items()); print('while in melee:',{k:round(v/m['n'],1) for k,v in m.items() if k!='n'})
rows=[runtime.py(x) for x in g.TW.values()]; prev={}; d=[];k=[];mh=mdm=rh=rdm=sw=tt=0
for r in rows:
    p=prev.get(r[0]); prev[r[0]]=r
    if p and r[1]>p[1] and not r[9]: d.append((r[2]-p[2])*6); k.append((r[3]-p[3])*6); mh+=r[4]-p[4]; rh+=r[5]-p[5]; mdm+=r[6]-p[6]; rdm+=r[7]-p[7]; sw+=r[8]-p[8]; tt+=1
q=lambda v,f: sorted(v)[min(len(v)-1,int(len(v)*f))]
print('10 s windows: kills/min 25/50/75/90/97',[round(q(k,x)) for x in (.25,.5,.75,.9,.97)],'mean %.0f'%(sum(k)/len(k)),' dmg/min',[round(q(d,x)) for x in (.25,.5,.75,.9,.97)],'mean %.0f'%(sum(d)/len(d)))
print('melee hits/min %.0f at %.0f dmg, %.1f hits per press; ranged hits/min %.0f at %.0f'%(mh/tt*6,mdm/max(1,mh),mh/max(1,sw),rh/tt*6,rdm/max(1,rh)))
