"""Does one down snowball? Health lost a minute by number of players standing; what follows a down; what the helpers do.  diag/casc.py jobs maxt cfg"""
import sys,json,collections; sys.path.insert(0,'.'); sys.stdout.reconfigure(encoding='utf-8')
from h40 import sim,calib,runtime
rt=sim.new(); g=rt.globals(); cfg=json.loads(sys.argv[3]); kw={k:cfg.pop(k) for k in ('skill','coordination') if k in cfg}; J=calib.jobs(60,1,**kw)
rt.execute('''CC={} EV={} local function c(k,v) CC[k]=(CC[k] or 0)+(v or 1) end M.probe_every=2
local function up() local n=0 for i=1,4 do local u=W.players[i] if not u.gone and not u.downed then n=n+1 end end return n end
local ps=PL.setup PL.setup=function(u) ps(u) local h=u.health local a1=h.add_damage h.add_damage=function(s,...) local d=u.downed or u.gone local n=d and 0 or up() local b=s:current_health() local r={a1(s,...)} if not d then c("hp "..n,math.max(0,b-s:current_health())) end return unpack(r) end end
local gd=PL.go_down PL.go_down=function(u,t,...) local by=u.last_hit_by local n=by and by.breed and by.breed.name or "?" local st=u.disabled and ("held "..u.disabled) or (u.busy_until or 0)>W.t and "getting up" or u.cs.state_name~="walking" and u.cs.state_name or u.using and "using" or u.casting and "casting" or "free" local c={} for i=1,#W.enemies do local e=W.enemies[i] if HEALTH_ALIVE[e] and e.kind~="passive" and E.dist(u,e)<12 then local k=e.breed.tags.monster and "monster" or e.kind=="captain" and "captain" or e.breed.tags.special and "special" or e.gun and "gun" or e.breed.tags.elite and "elite" or "lesser" c[k]=(c[k] or 0)+1 end end local x="" for k,v in pairs(c) do x=x..k..v.." " end EV[#EV+1]={"down",W.t,up(),u.index,u.close,TH or 0,n,st,x} return gd(u,t,...) end
local gu=PL.get_up PL.get_up=function(u,t,...) if u.downed then EV[#EV+1]={"up",W.t,up(),u.index} end return gu(u,t,...) end
local dd=PL.die PL.die=function(u,t,...) EV[#EV+1]={"die",W.t,up(),u.index} return dd(u,t,...) end
function TAP(t,x,th) TH=th local n=up() c("t "..n,0.1) local dn=0 for i=1,4 do local u=W.players[i] if u.downed and not u.gone then dn=dn+1 end end
 if dn>0 and n>0 then c("down exists",0.1) local h=0 for i=1,4 do local u=W.players[i] if u.helping then h=h+1 end if u.using and u.using.who then c("reviving",0.1) end end if h>0 then c("somebody helps",0.1) end end end''')
S=collections.Counter()
for k in [int(x) for x in sys.argv[1].split(',')]:
    j=J[k]; rt.execute('EV={}')
    try: r=sim.run(rt,j['team'],j['order'],j['seed'],j.get('coordination',0.),cfg=cfg,maxt=float(sys.argv[2]),probe=g.TAP)
    except Exception as e: print(str(e).split('\n')[0]); break
    ev=[tuple(e.values()) for e in g.EV.values()]; print(k,r['result'],round(r['time']),'x %.0f\n      '%r['x']+'\n      '.join('%s%d@%.0f(%d up%s)'%(e[0],e[3],e[1],e[2],' %s %s | %s| threat %.0f'%(e[6].split('_',1)[-1],e[7],e[8],e[5]) if e[0]=='down' else '') for e in ev[-9:]))
D=dict(g.CC.items())
for n in (4,3,2,1): print('standing %d: %4.0f s, health lost per standing player-minute %.0f'%(n,D.get('t %d'%n,0),D.get('hp %d'%n,0)/max(.1,D.get('t %d'%n,0)*n)*60))
print('while somebody is down: help on its way %.0f%% of the time, reviving %.0f%%'%(100*D.get('somebody helps',0)/max(1,D.get('down exists',1)),100*D.get('reviving',0)/max(1,D.get('down exists',1))))
