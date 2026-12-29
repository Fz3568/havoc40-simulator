# arrivals and kills per minute of mission time
import sys,json,collections; sys.path.insert(0,'.'); sys.stdout.reconfigure(encoding='utf-8')
from h40 import sim,calib,runtime
rt=sim.new(); g=rt.globals(); J=calib.jobs(60,1); cfg=json.loads(sys.argv[3])
rt.execute('''M.probe_every=200 ARR={} local h=W.on_spawn
local function kind(b) return b.tags.monster and "monster" or b.tags.special and "special" or b.tags.elite and "elite" or "lesser" end
function W.on_spawn(e) h(e) if e.minion then local m=math.floor(W.t/60) ARR[m]=ARR[m] or {} local k=kind(e.breed) ARR[m][k]=(ARR[m][k] or 0)+1 end end
function TAP(t,x) local m=math.floor(t/60) ARR[m]=ARR[m] or {} ARR[m].x=x local k=0 for i=1,4 do k=k+W.players[i].stat.kills end ARR[m].kills=k local a,s=0,0 for i=1,#W.enemies do local e=W.enemies[i] if HEALTH_ALIVE[e] then if e.bb.perception.aggro_state=="aggroed" then a=a+1 else s=s+1 end end end ARR[m].awake=a ARR[m].asleep=s end''')
for k in [int(x) for x in sys.argv[1].split(',')]:
    j=J[k]; rt.execute('ARR={}')
    r=sim.run(rt,j['team'],j['order'],j['seed'],cfg=cfg,maxt=float(sys.argv[2]),probe=g.TAP); A=runtime.py(g.ARR); it=A.items() if isinstance(A,dict) else enumerate(A)
    print('job',k,r['result'],round(r['time'])); pk=0
    for m,v in sorted(it,key=lambda x:int(x[0])): print('  min',m,'x %.0f'%v.get('x',0),{q:v.get(q,0) for q in ('lesser','elite','special','monster')},'killed',v.get('kills',0)-pk,'awake',v.get('awake'),'asleep',v.get('asleep')); pk=v.get('kills',0)
