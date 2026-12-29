"""Abilities: how often the player model reaches for one, how often it really goes off (the game takes the charge), against real players.
   diag/abil.py jobs maxt cfg-json   prints "AB {...}"; python -E diag/abil.py sum <report file> adds up and compares"""
import sys, os, json, collections; sys.path.insert(0, '.'); sys.stdout.reconfigure(encoding='utf-8')
if sys.argv[1] == 'sum':
    from h40 import targets
    q = lambda v: sorted(v)[len(v) // 2] if v else float('nan'); C = collections.Counter(); B = collections.defaultdict(list)
    for l in open(sys.argv[2], encoding='utf-8'):
        if l.startswith('AB '): C.update(json.loads(l[3:]))
    for m, p, mi in targets.rows():
        if isinstance(p.get('ability_uses'), (int, float)): B[p['class'] + ' ' + str(p.get('ability'))].append(p['ability_uses'] / mi)
    print('%-66s %8s %8s %8s %8s  ready %%' % ('a minute', 'reached', 'went off', 'real', 'minutes'))
    for k in sorted(x[4:] for x in C if x.startswith('min ')):
        t = C['min ' + k]; print('%-66s %8.2f %8.2f %8.2f %8.1f  %.0f' % (k, C['fire ' + k] / t, C['spent ' + k] / t, q(B[k]), t, 100 * C['ready ' + k] / max(1, C['look ' + k])))
    print('why nothing happened:', ', '.join('%s %d' % (k[4:], v) for k, v in C.most_common() if k.startswith('why '))); sys.exit()
from h40 import sim, calib, community
LUA = '''FD={} WHO={} M.probe_every=2 local function c(k,v) FD[k]=(FD[k] or 0)+(v or 1) end
local AE=require("scripts/extension_systems/ability/player_unit_ability_extension") local o=AE.consume_ability_usage_cost
AE.consume_ability_usage_cost=function(s,ty,...) local u=s._unit if ty=="combat_ability" and WHO[u] then c("spent "..WHO[u]) if u.casting then u.casting.paid=true end u.last_paid=W.t end return o(s,ty,...) end
local f=A.fire A.fire=function(u,plan,t) if plan.kind=="combat_ability" and WHO[u] then c("fire "..WHO[u]) u.fired_at=t end return f(u,plan,t) end
function TAP(t,x,th,near) for i=1,4 do local u=W.players[i] if not WHO[u] then WHO[u]=NAMES[i] end
  if not u.gone and not u.downed then c("min "..WHO[u],STEP_T/60) if u.combat then c("look "..WHO[u]) if A.ready(u,u.combat) then c("ready "..WHO[u]) end end end
  if TRACE and u.fired_at and WHO[u]:find(TRACE) then local n=t-u.fired_at local wa=u.ud:read_component("weapon_action") u.tr=(u.tr or "")..(math.abs(n%0.2)<0.05 and (" "..string.format("%.1f",n).." "..tostring(u.slot):gsub("slot_","").."/"..tostring(wa.current_action_name):gsub("action_","").."/"..tostring(u.ud:read_component("combat_ability_action").current_action_name):gsub("action_","")..(u.casting and "*" or "")) or "") if n>2.5 and not u.trd then u.trd=true TRN=(TRN or 0)+1 if TRN<=14 then LINES[#LINES+1]=WHO[u].." paid "..tostring((u.last_paid or -9)>=u.fired_at-0.1)..u.tr end end elseif TRACE then u.tr,u.trd=nil,nil end
  if u.fired_at and t-u.fired_at>4 then if (u.last_paid or -9)<u.fired_at-0.1 then c("why "..WHO[u].." "..tostring(u.combat.press and "pressed" or u.combat.slot and "from the hand" or "quick").." "..u.cs.state_name) end u.fired_at=nil end end end'''
cfg = json.loads(sys.argv[3]); trace = cfg.pop('trace', None); J = calib.jobs(60, 1, skill={'mean': 0, 'sd': 1}, coordination={'mean': 0, 'sd': 1}, only=cfg.pop('only', None)); T = collections.Counter(); rt = None; ms = {m['n']: m for m in community.havoc40(0)}
for k in [int(x) for x in sys.argv[1].split(',')]:
    if rt is None: rt = sim.new(); rt.execute(LUA)
    j = J[k]; rt.execute('FD={} WHO={} STEP_T=0.1'); rt.globals().TRACE = trace; rt.execute('LINES={} TRN=0'); rt.globals().NAMES = rt.table_from([p['class'] + ' ' + str(p.get('ability')) for p in ms[j['tag']['match']]['players']])
    try: r = sim.run(rt, j['team'], j['order'], j['seed'], j.get('coordination', 0.), cfg=cfg, maxt=float(sys.argv[2]), probe=rt.globals().TAP)
    except Exception as e: print('ERR', str(e).split('\n')[:3]); rt = None; continue
    for a, b in rt.globals().FD.items(): T[a] += b
    for l in rt.globals().LINES.values(): print('TR', l[:900])
    T['missions'] += 1; T['minutes'] += r['time'] / 60
print('AB ' + json.dumps(T))
