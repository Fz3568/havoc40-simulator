import sys,json,collections; sys.path.insert(0,'.'); sys.stdout.reconfigure(encoding='utf-8')
from h40 import sim,calib,runtime
rt=sim.new(); g=rt.globals(); cfg=json.loads(sys.argv[3]); J=calib.jobs(60,1,skill=cfg.pop('skill',0))
rt.execute('''WT={} local function c(k,v) WT[k]=(WT[k] or 0)+(v or 1) end M.probe_every=10
function TAP(t) for i=1,#W.enemies do local e=W.enemies[i] if HEALTH_ALIVE[e] and e.kind=="melee" and not e.breed.tags.special and e.bb.perception.aggro_state=="aggroed" and e.target then
 local bd,bp=99 for j=1,4 do local u=W.players[j] if not u.gone and not u.downed then local d=E.dist(u,e) if d<bd then bd,bp=d,u end end end
 if bd>3 and bd<8 then local tg=e.target local d=E.dist(e,tg)
  local w=e.staggered_until and "staggered" or e.state=="attack" and "attacking" or e.slot_of and "has slot" or d<7 and "queueing" or "walking"
  c("n") c("doing "..w) c("own target at "..(d<3 and "<3" or d<5 and "3-5" or d<8 and "5-8" or "8+")) c("target is "..(tg.gone and "gone" or tg.downed and "down" or tg.disabled and "held" or tg==bp and "the nearest" or "another"))
  c("target move "..tostring(tg.mv.method)) c("speed "..math.floor((e.speed_now or 0)+.5)) c("target arc "..(tg.arc and (tg.arc<3 and "wall" or "open") or "none")) c("queue len "..math.min(20,math.floor((tg.queue_n or 0)/4)*4)) if w=="has slot" then local a=e.slot_ang local gap=math.sqrt((tg.pos.x+math.cos(a)*1.85-e.pos.x)^2+(tg.pos.y+math.sin(a)*1.85-e.pos.y)^2) c("slot gap "..math.floor(gap)) end end end end end''')
for k in [int(x) for x in sys.argv[1].split(',')]:
    j=J[k]; r=sim.run(rt,j['team'],j['order'],j['seed'],cfg=cfg,maxt=float(sys.argv[2]),probe=g.TAP)
d=dict(g.WT.items()); n=d.pop('n'); by=collections.defaultdict(list)
for k,v in d.items(): p=k.rsplit(' ',1)[0] if not k.startswith(('doing','target is','own')) else ' '.join(k.split()[:2 if k.startswith('target') else 1]); by[p].append((k[len(p)+1:],v))
for p,v in by.items(): print(p,'|',', '.join('%s %.0f%%'%(a,100*b/n) for a,b in sorted(v,key=lambda x:-x[1])[:9]))
