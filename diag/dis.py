"""Specials: how many the game wants to send, how often a disabler is swapped for something else, how long each kind lives and where it spends that time.
   diag/dis.py jobs maxt cfg-json   prints one line "DIS {...}" per call; python diag/dis.py sum <report file> adds the lines up"""
import sys, os, json, collections, re; sys.path.insert(0, '.'); sys.stdout.reconfigure(encoding='utf-8')
if sys.argv[1] == 'sum':
    C = collections.Counter()
    for l in open(sys.argv[2], encoding='utf-8'):
        if l.startswith('DIS '): C.update(json.loads(l[4:]))
    T = C['minutes']; print('%d missions, %.0f minutes; average specials in slots %.1f, disablers active %.1f (cap 4)' % (C['missions'], T, C['alive']/C['ticks'], C['active']/C['ticks']))
    print('checks for a disabler %.2f a minute, swapped %.2f a minute' % (C['checked']/T, C['swapped']/T))
    a = sum(v for k, v in C.items() if k.startswith('act ')) or 1; print('active disablers are: ' + ', '.join('%s %.0f%%' % (k[4:], 100 * v / a) for k, v in C.most_common() if k.startswith('act ')))
    for w, n in (('open ', 'placed in the open'), ('door ', 'through a doorway'), ('fail ', 'could not be placed')): print('%s, a minute: ' % n + ', '.join('%s %.2f' % (k[5:], v / T) for k, v in C.most_common() if k.startswith(w)))
    for b in sorted({k[5:] for k in C if k.startswith('born ')}, key=lambda b: -C['born ' + b]):
        n = C['dead ' + b] or 1; life = C['life ' + b] or 1; print('%-28s born %.2f a minute, died %.2f, lived %.0f s; far %.0f%% mid %.0f%% close %.0f%% unaware %.0f%%' % (b, C['born ' + b]/T, C['dead ' + b]/T, C['life ' + b]/n, *(100*C['%s %s' % (k, b)]/max(1, sum(C['%s %s' % (x, b)] for x in ('far', 'mid', 'close'))) for k in ('far', 'mid', 'close', 'sleep'))))
    sys.exit()
from h40 import sim, calib
LUA = '''FD={} M.probe_every=2 local function c(k,v) FD[k]=(FD[k] or 0)+(v or 1) end
local SP=require("scripts/managers/pacing/specials_pacing/specials_pacing") local o=SP._check_disabler_override
SP._check_disabler_override=function(s,t,id,slot) local b=s:_get_special_slot_breed_name(slot) local dis=b and require("scripts/settings/breed/breeds")[b].tags.disabler if dis and not slot.disabler_is_active then c("checked") end local r=o(s,t,id,slot) if r then c("swapped") end return r end
local sp0=SP._spawn_special SP._spawn_special=function(s,slot,...) local b=s:_get_special_slot_breed_name(slot) local ok,a,q,sp=sp0(s,slot,...) c((ok and (q and "door " or "open ") or "fail ")..b) return ok,a,q,sp end
function TAP(t,x,th,near) c("ticks") local sp=Managers.state.pacing._specials_pacing local sl=sp and sp._specials_slots
 if sl then for i=1,#sl do if sl[i].disabler_is_active then c("active") c("act "..(sl[i].spawned and "on the field" or sl[i].spawner_queue_id and "waiting in a doorway" or (sl[i].spawn_timer or 0)<=0 and "due, not placed" or "announced, timer "..(sl[i].spawn_timer<5.1 and "<5" or sl[i].spawn_timer<20 and "5-20" or ">20"))) end if sl[i].spawned_unit then c("alive") end end end
 for i=1,#W.enemies do local e=W.enemies[i] local n=e.breed.name if e.breed.tags.special and HEALTH_ALIVE[e] then if not e.dis_t then e.dis_t=t c("born "..n) end e.dis_l=t local d=999 for j=1,4 do local p=W.players[j] if not p.gone then d=math.min(d,E.dist(p,e)) end end c((d>25 and "far " or d>8 and "mid " or "close ")..n) if e.bb.perception.aggro_state~="aggroed" then c("sleep "..n) end SEEN[e]=n end end
 for e,n in pairs(SEEN) do if not HEALTH_ALIVE[e] then c("dead "..n) c("life "..n,e.dis_l-e.dis_t) SEEN[e]=nil end end end SEEN={}'''
cfg = json.loads(sys.argv[3]); J = calib.jobs(60, 1, skill={'mean': 0, 'sd': 1}, coordination={'mean': 0, 'sd': 1}); T = collections.Counter(); rt = None
for k in [int(x) for x in sys.argv[1].split(',')]:
    if rt is None: rt = sim.new(); rt.execute(LUA)
    rt.execute('FD={} SEEN={}'); j = J[k]
    try: r = sim.run(rt, j['team'], j['order'], j['seed'], j.get('coordination', 0.), cfg=cfg, maxt=float(sys.argv[2]), probe=rt.globals().TAP)
    except Exception as e: print('ERR', str(e).split('\n')[:3]); rt = None; continue
    for a, b in rt.globals().FD.items(): T[a] += b
    T['missions'] += 1; T['minutes'] += r['time'] / 60
print('DIS ' + json.dumps(T))
