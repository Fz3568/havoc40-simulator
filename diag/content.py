"""What a whole mission holds and how long each part of it takes: enemies by where they came from, minutes by what the group is doing.
   diag/content.py jobs maxt cfg-json   prints "CON {...}" per finished mission; python -E diag/content.py sum <report file>"""
import sys, json, collections; sys.path.insert(0, '.'); sys.stdout.reconfigure(encoding='utf-8')
if sys.argv[1] == 'sum':
    L = [json.loads(l[4:]) for l in open(sys.argv[2], encoding='utf-8') if l.startswith('CON ')]; W = [r for r in L if r['result'] == 'won']; print('%d missions, %d won; the won ones:' % (len(L), len(W))); n = len(W) or 1
    C = collections.Counter()
    for r in W: C.update({k: v for k, v in r.items() if isinstance(v, (int, float))})
    print('minutes %.1f: ' % (C['minutes'] / n) + ', '.join('%s %.1f' % (k[6:], v / n) for k, v in C.most_common() if k.startswith('phase ')))
    print('killed %.0f (real 3407): ' % (C['killed'] / n) + ', '.join('%s %.0f' % (k[5:], v / n) for k, v in C.most_common() if k.startswith('kill ')))
    print('by kind: ' + ', '.join('%s %.0f' % (k[5:], v / n) for k, v in C.most_common() if k.startswith('kind '))); print('real kinds: lesser 2520, elite 555, special 356')
    print('killed a minute in each phase: ' + ', '.join('%s %.0f' % (k[6:], C['during ' + k[6:]] / max(.01, v)) for k, v in C.most_common() if k.startswith('phase ')))
    sys.exit()
from h40 import sim, calib
LUA = '''M.probe_every=2 FD={} local function c(k,v) FD[k]=(FD[k] or 0)+(v or 1) end PH="walking"
local o=M.attack_result
M.attack_result=function(a,p,target,...) local was=target and target.credited local r=o(a,p,target,...) if target and target.credited and not was then local b=target.breed.tags c("killed") c("kill "..tostring(target.source or "hordes, events, specials")) c("kind "..((b.monster or target.kind=="captain") and "boss" or b.special and "special" or b.elite and "elite" or "lesser")) c("during "..PH) end return r end
function TAP(t,x,threat,near) PH=W.arena and "objective" or threat<5 and "walking" or threat<28 and "light fight" or threat<60 and "fight" or "heavy fight" c("phase "..PH,0.1/60) end'''
cfg = json.loads(sys.argv[3]); J = calib.jobs(60, 1, skill=1., coordination=1.); rt = None
for k in [int(x) for x in sys.argv[1].split(',')]:
    if rt is None: rt = sim.new(); rt.execute(LUA)
    rt.execute('FD={}'); j = J[k]
    try: r = sim.run(rt, j['team'], j['order'], j['seed'], j.get('coordination', 0.), cfg=cfg, maxt=float(sys.argv[2]), probe=rt.globals().TAP)
    except Exception as e: print('ERR', str(e).split('\n')[:3]); rt = None; continue
    print('CON ' + json.dumps(dict(dict(rt.globals().FD.items()), result=r['result'], minutes=r['time'] / 60)), flush=True)
