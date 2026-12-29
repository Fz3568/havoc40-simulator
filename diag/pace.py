"""What holds the group up: share of time by reason, and speed.  diag/pace.py jobs maxt cfg"""
import sys,json,collections; sys.path.insert(0,'.'); sys.stdout.reconfigure(encoding='utf-8')
from h40 import sim,calib,runtime
rt=sim.new(); g=rt.globals(); cfg=json.loads(sys.argv[3]); kw={k:cfg.pop(k) for k in ('skill','coordination') if k in cfg}; J=calib.jobs(60,1,**kw)
rt.execute('''PC={} local function c(k,v) PC[k]=(PC[k] or 0)+(v or 1) end M.probe_every=4 local lx=0
function TAP(t,x,th,near) local a=W.anchor local help=false for i=1,4 do local u=W.players[i] if u.downed or u.disabled then help=true end end
 local w=help and "somebody down or held" or a.fall_back and "fallen back" or W.arena and "objective" or th<5 and "free to move" or W.push_to and "pushing at shooters" or "fighting (threat "..(th<10 and "5-10" or th<20 and "10-20" or th<45 and "20-45" or "45+")..")"
 c("t "..w,0.2) c("dx "..w,x-lx) lx=x c("time",0.2) local m,gn,sp,mo,z=0,0,0,0,0 for i=1,#W.enemies do local e=W.enemies[i] if HEALTH_ALIVE[e] and e.kind~="passive" and math.abs(e.pos.x-x)<26 then local v=(e.breed.challenge_rating or 1) if e.bb.perception.aggro_state~="aggroed" then z=z+v elseif e.breed.tags.monster then mo=mo+v elseif e.gun then gn=gn+v elseif e.breed.tags.special then sp=sp+v else m=m+v end end end
 if th>=5 then c("w melee",m) c("w guns",gn) c("w specials",sp) c("w monsters",mo) c("w asleep",z) end end
function NEWM() lx=0 end''')
res=collections.Counter(); mins=0
for k in [int(x) for x in sys.argv[1].split(',')]:
    j=J[k]; rt.execute('NEWM()')
    try: r=sim.run(rt,j['team'],j['order'],j['seed'],j.get('coordination',0.),cfg=cfg,maxt=float(sys.argv[2]),probe=g.TAP); res[r['result']]+=1
    except Exception as e: print(str(e).split('\n')[0]); break
D=dict(g.PC.items()); T=D['time']; print(dict(res),'minutes %.0f, %.1f m a minute'%(T/60,sum(v for k,v in D.items() if k.startswith('dx '))/T*60)); W=sum(v for k,v in D.items() if k.startswith('w ')) or 1
for k,v in sorted(((k[2:],v) for k,v in D.items() if k.startswith('t ')),key=lambda x:-x[1]): print('  %-26s %4.0f%% of time  %5.1f m a minute'%(k,100*v/T,D['dx '+k]/v*60))
print('  what is in the way:',', '.join('%s %.0f%%'%(k[2:],100*v/W) for k,v in D.items() if k.startswith('w ')))
