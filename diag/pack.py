"""Mixed hordes: one player against packs of horde enemies with elites among them. How long until the horde, the elites and all of it are
gone, and what it cost.   diag/pack.py jobs maxt {"builds": [..], "packs": 8, "horde": 24, "elites": 4, "skill": 1}
   every job is one build and one faction; prints "PK {...}"; python -E diag/pack.py sum <report file> adds up"""
import sys, json, collections; sys.path.insert(0, '.'); sys.stdout.reconfigure(encoding='utf-8')
if sys.argv[1] == 'sum':
    D = collections.defaultdict(list)
    for l in open(sys.argv[2], encoding='utf-8'):
        if l.startswith('PK '): r = json.loads(l[3:]); D[r['name']] += r['packs']
    m = lambda L, i: sum(x[i] for x in L) / len(L)
    print('%-18s %5s | %6s %6s %6s | %6s %6s %6s | %5s' % ('build', 'packs', 'horde', 'elites', 'all', 'health', 'tough', 'downs', 'left'))
    for n, L in sorted(D.items(), key=lambda x: m(x[1], 2)): print('%-18s %5d | %6.1f %6.1f %6.1f | %6.1f %6.0f %6.2f | %5.1f' % (n, len(L), *[m(L, i) for i in range(7)]))
    sys.exit()
from h40 import sim, runtime, calib, missions, havoc
LUA = '''function PACK(horde, elites, cap, seed)
  local u = W.players[1] for i = 2, #W.players do W.players[i].gone = true end
  local function step() W.dt = 0.05 W.t = math.floor((W.t + 0.05) * 20 + 0.5) / 20 if not u.downed then A.think(u, 0.05, W.t) end PL.frame(u, 0.05, W.t) E.update(0.05, W.t) T.update(0.05, W.t) W.sweep() end
  for i = 1, 500 do step() if W.t > 0 and i > 60 and u.tough:current_toughness_percent() > 0.95 and i > 300 then break end end      -- a breather, as between two hordes
  u.health:add_heal(9999, "x") u.pos.x, u.pos.y = W.anchor.x, 0
  local H, L, n = {}, {}, #HORDE
  local function spawn(name, i, of) local e = Managers.state.minion_spawn:spawn_minion(name, Vector3(u.pos.x + 13 + (i % 6) * 1.1, ((i * 7) % 9) - 4, 0), Quaternion.identity(), 2, { optional_aggro_state = "aggroed", optional_target_unit = u }) return e end
  for i = 1, horde do H[i] = spawn(HORDE[(i + seed) % n + 1], i) end
  for i = 1, elites do L[i] = spawn(ELITE[(i + seed) % #ELITE + 1], i * 5) end
  local t0, d0, s0, w0, th, tl = W.t, u.stat.damage_taken, u.stat.toughness_taken, u.stat.downed
  while W.t - t0 < cap do
    step()
    if u.downed then PL.get_up(u, W.t) u.health:add_heal(9999, "x") end      -- counted; somebody would pick one up
    local h, l = 0, 0 for i = 1, horde do if HEALTH_ALIVE[H[i]] then h = h + 1 end end for i = 1, elites do if HEALTH_ALIVE[L[i]] then l = l + 1 end end
    if h == 0 and not th then th = W.t - t0 end if l == 0 and not tl then tl = W.t - t0 end
    if th and tl then break end
  end
  local left = 0 for _, q in ipairs({ H, L }) do for i = 1, #q do if HEALTH_ALIVE[q[i]] then left = left + 1 W.kill(q[i]) end end end W.sweep()
  return th or cap, tl or cap, math.max(th or cap, tl or cap), u.stat.damage_taken - d0, u.stat.toughness_taken - s0, u.stat.downed - w0, left
end'''
SETS = dict(renegade=(['chaos_newly_infected', 'chaos_armored_infected', 'renegade_melee', 'chaos_newly_infected', 'renegade_assault'], ['renegade_executor', 'chaos_ogryn_executor', 'renegade_berzerker', 'chaos_ogryn_bulwark', 'renegade_executor']),
            cultist=(['chaos_newly_infected', 'chaos_poxwalker', 'cultist_melee', 'chaos_armored_infected', 'cultist_assault'], ['cultist_berzerker', 'chaos_ogryn_executor', 'cultist_berzerker', 'renegade_executor', 'cultist_shocktrooper']))
o = json.loads(sys.argv[3]); rt = None; J = calib.jobs(1, 3)[0]
for k in [int(x) for x in sys.argv[1].split(',')]:
    b = o['builds'][k // 2 % len(o['builds'])]; f = list(SETS)[k % 2]
    if rt is None: rt = sim.new(); rt.execute(LUA)
    team = sim.prepare(rt, [dict(b, skill=o.get('skill', 1.))] + J['team'][:3]); h = havoc.parse(J['order'])
    spec = dict(seed=5 + k // (2 * len(o['builds'])), cfg=dict(sim.CFG, bypass=None, clutter=0), level=missions.level(h['mission']), havoc_data=J['order'], mission=h['mission'], challenge=5, resistance=5, arenas=[], players=team, coordination=0)
    g = rt.globals(); g.W.new_mission(runtime.lua(rt, spec)); g.M.setup(); g.HORDE, g.ELITE = (rt.table_from(x) for x in SETS[f]); out = []
    try:
        for i in range(o.get('packs', 8)): out.append([round(float(x), 2) for x in g.PACK(o.get('horde', 24), o.get('elites', 4), o.get('cap', 90), i)])
    except Exception as e: print('ERR', b['name'], str(e).split('\n')[:4]); rt = None
    if out: print('PK ' + json.dumps(dict(name=b['name'], faction=f, packs=out)), flush=True)
