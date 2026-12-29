"""What each class's damage is made of: attack type and damage profile, thousand a minute.
   diag/src.py jobs maxt cfg-json   prints "SRC {...}"; python -E diag/src.py sum <report file> [class ...]
   cfg "only": a class every team must have; "split": talents, a class is then listed once for each of them"""
import sys, json, collections; sys.path.insert(0, '.'); sys.stdout.reconfigure(encoding='utf-8')
if sys.argv[1] == 'sum':
    C = collections.Counter()
    for l in open(sys.argv[2], encoding='utf-8'):
        if l.startswith('SRC '): C.update(json.loads(l[4:]))
    for c in sys.argv[3:] or sorted({k.split('|')[1] for k in C if k.startswith('min|')}):
        t = C['min|' + c]; L = sorted(((k.split('|')[2:], v) for k, v in C.items() if k.startswith('dmg|' + c + '|')), key=lambda x: -x[1]); a = sum(v for _, v in L)
        print('%s: %.1fk a minute over %.0f player-minutes' % (c, a / t / 1e3, t)); print('   ' + ' | '.join('%s %s %.1fk (%.0f hits)' % (k[0], k[1][:52], v / t / 1e3, C['hit|%s|%s|%s' % (c, *k)] / t) for k, v in L[:16]))
    sys.exit()
from h40 import sim, calib
LUA = '''FD={} M.probe_every=20 local function c(k,v) FD[k]=(FD[k] or 0)+v end local o=M.attack_result
M.attack_result=function(a,profile,target,attacker,b1,b2,weak,damage,result,ty,...) local u=attacker and attacker.player and attacker.player.player_unit local b=u and u.stat and u.stat.damage local r=o(a,profile,target,attacker,b1,b2,weak,damage,result,ty,...)
 if b then local d=u.stat.damage-b local k=(u.build.label or u.build.archetype).."|"..tostring(ty).."|"..tostring(profile and profile.name) c("dmg|"..k,d) c("hit|"..k,1) end return r end
function TAP() for i=1,4 do local u=W.players[i] if not u.gone and not u.downed then c("min|"..(u.build.label or u.build.archetype),1/60) end end end'''
cfg = json.loads(sys.argv[3]); split = cfg.pop('split', []); J = calib.jobs(60, 1, skill={'mean': 0, 'sd': 1}, coordination={'mean': 0, 'sd': 1}, only=cfg.pop('only', None))
for j in J:
    for b in j['team']: b['label'] = b['archetype'] + ''.join('+' + t for t in split if any(x.startswith(t) for x in b['talents']))
T = collections.Counter(); rt = None
for k in [int(x) for x in sys.argv[1].split(',')]:
    if rt is None: rt = sim.new(); rt.execute(LUA)
    rt.execute('FD={}'); j = J[k]
    try: sim.run(rt, j['team'], j['order'], j['seed'], j.get('coordination', 0.), cfg=cfg, maxt=float(sys.argv[2]), probe=rt.globals().TAP)
    except Exception as e: print('ERR', str(e).split('\n')[:3]); rt = None; continue
    for a, b in rt.globals().FD.items(): T[a] += b
print('SRC ' + json.dumps(T))
