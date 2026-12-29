"""Catches players who stand with less than no health.  diag/neg.py jobs maxt cfg-json"""
import sys, json; sys.path.insert(0, '.'); sys.stdout.reconfigure(encoding='utf-8')
from h40 import sim, calib
LUA = '''M.probe_every=1 SAY={} local n=0 local function say(s) if n<14 then n=n+1 SAY[#SAY+1]=s end end
local function st(u) local h=u.health local b=u.buffs:stat_buffs() return string.format("max %.0f cur %.0f dmg %s perm %s kd %s temp %s mult %.2f mod %.2f extra %.0f state %s",h:max_health(),h:current_health(),tostring(h._damage),tostring(h._permanent_damage),tostring(h._is_knocked_down),tostring(h._temporary_max_health),b.max_health_multiplier or 1,b.max_health_modifier or 1,b.max_health or 0,u.cs.state_name) end
for _,f in ipairs({"down","get_up","die","rescue"}) do local o=PL[f] PL[f]=function(u,...) local a=st(u) local r=o(u,...) u.lastev=f.." at "..string.format("%.1f",W.t).." before: "..a.." after: "..st(u) return r end end
function TAP(t) for i=1,4 do local u=W.players[i] if not u.gone and not u.downed and u.health:current_health()<-0.5 and not u.saidneg then u.saidneg=true say(string.format("t %.1f %s NEG %s | last: %s",t,u.build.archetype,st(u),tostring(u.lastev))) elseif u.health:current_health()>=0 then u.saidneg=nil end end end'''
cfg = json.loads(sys.argv[3]); J = calib.jobs(63, 3, skill={'mean': 0, 'sd': 1}, coordination={'mean': 0, 'sd': 1})
for k in [int(x) for x in sys.argv[1].split(',')]:
    rt = sim.new(); rt.execute(LUA); j = J[k]
    try: r = sim.run(rt, j['team'], j['order'], j['seed'], j.get('coordination', 0.), cfg=cfg, maxt=float(sys.argv[2]), probe=rt.globals().TAP); print('job', k, r['result'], [round(p['damage_taken']) for p in r['players']])
    except Exception as e: print('ERR', str(e)[:300])
    for s in rt.globals().SAY.values(): print('  ', s)
