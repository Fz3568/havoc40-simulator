"""Toughness: how much is lost and regained, by what, and how full it is.  diag/tough.py jobs maxt cfg"""
import sys,json,collections; sys.path.insert(0,'.'); sys.stdout.reconfigure(encoding='utf-8')
from h40 import sim,calib,runtime
rt=sim.new(); g=rt.globals(); cfg=json.loads(sys.argv[3]); J=calib.jobs(60,1,skill=cfg.pop('skill',0))
rt.execute('''TG={} local function c(k,v) TG[k]=(TG[k] or 0)+v end M.probe_every=2
local ps=PL.setup PL.setup=function(u) ps(u) local t=u.tough local h=t._handle_procs t._handle_procs=function(s,w,r,why,...) c(u.build.archetype.." gain "..tostring(why),r) return h(s,w,r,why,...) end
 local a=t.add_damage t.add_damage=function(s,am,res,act,prof,ty,...) local b=s:remaining_toughness() local r=a(s,am,res,act,prof,ty,...) c(u.build.archetype.." loss "..tostring(ty),b-s:remaining_toughness()) c(u.build.archetype.." hits "..tostring(ty),1) if b>0 and s:remaining_toughness()<=0 then c(u.build.archetype.." broken",1) end return r end end
function TAP(t,x,th) for i=1,4 do local u=W.players[i] if not u.gone and not u.downed then local k=u.build.archetype c(k.." time",0.1) local p=u.tough:current_toughness_percent() c(k.." full "..(p<=0 and "0" or p<0.5 and "<50" or p<0.99 and "<99" or "100"),0.1) c(k.." max",u.tough:max_toughness()*0.1) c(k.." slots0",u.slots.num_occupied_slots==0 and 0.1 or 0) c(k.." coh",u.coherency:num_units_in_coherency()*0.1) c(k.." hpmax",u.health:max_health()*0.1) end end end''')
for k in [int(x) for x in sys.argv[1].split(',')]:
    j=J[k]
    try: sim.run(rt,j['team'],j['order'],j['seed'],cfg=cfg,maxt=float(sys.argv[2]),probe=g.TAP)
    except Exception as e: print(str(e).split('\n')[0]); break
D=dict(g.TG.items())
for c in sorted({k.split()[0] for k in D}):
    T=D.get(c+' time',0)
    if T<30: continue
    f=lambda p:{k[len(c)+1+len(p):]:v for k,v in D.items() if k.startswith(c+' '+p)}
    print('%-9s min %.1f max toughness %.0f health %.0f coherency %.1f no melee slots %.0f%% | at 0: %.0f%% <50: %.0f%% <99: %.0f%% full %.0f%% | broken %.1f a min'%(c,T/60,D[c+' max']/T,D[c+' hpmax']/T,D[c+' coh']/T,100*D[c+' slots0']/T,*[100*D.get(c+' full '+x,0)/T for x in ('0','<50','<99','100')],D.get(c+' broken',0)/T*60))
    print('     gains/min:',', '.join('%s %.0f'%(k,v/T*60) for k,v in sorted(f('gain ').items(),key=lambda x:-x[1])[:9])); print('     losses/min:',', '.join('%s %.0f'%(k,v/T*60) for k,v in sorted(f('loss ').items(),key=lambda x:-x[1])),'| hits/min',', '.join('%s %.1f'%(k,v/T*60) for k,v in f('hits ').items()))
