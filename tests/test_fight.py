"""Checks of the fight layer. Each one guards against a mistake that was really made and found.   python -E tests/test_fight.py [name ...]"""
import os, sys, time; sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__)))); sys.stdout.reconfigure(encoding='utf-8')
from h40 import sim, calib, runtime, policy, compare, missions, havoc, builds
bad = 0
def check(name, ok, detail=''):
    global bad; bad += not ok; print('%s  %s %s' % ('ok  ' if ok else 'FAIL', name, detail), flush=True)
_rt = None
def arena(front=None):
    """one community veteran and ogryn on an empty stretch of map; front: a build that takes the first place"""
    global _rt
    if _rt is None: _rt = sim.new()
    j = calib.jobs(1, 3)[0]; team = sim.prepare(_rt, ([dict(b, skill=0.) for b in ([] if not front else front if isinstance(front, list) else [front])] + j['team'])[:4]); o = havoc.parse(j['order']); spec = dict(seed=5, cfg=dict(sim.CFG, press=None, bypass=None, clutter=0), level=missions.level(o['mission']), havoc_data=j['order'], mission=o['mission'], challenge=5, resistance=5, arenas=[], players=team, coordination=0)
    g = _rt.globals(); g.W.new_mission(runtime.lua(_rt, spec)); g.M.setup(); return _rt, g
STEP = '''function STEP(secs, think) local t0 = W.t W.dt = 0.05 while W.t - t0 < secs do W.t = math.floor((W.t + 0.05) * 20 + 0.5) / 20 if think then for i = 1, #W.players do A.think(W.players[i], 0.05, W.t) end end for i = 1, #W.players do PL.frame(W.players[i], 0.05, W.t) end E.update(0.05, W.t) T.update(0.05, W.t) W.sweep() end end
function FOE(breed, dx, dy) for i = 1, #W.players do local p = W.players[i] p.pos.x, p.pos.y = 60 + i * 0.01, i * 30 - 30 if i > 1 then p.gone = true end end return Managers.state.minion_spawn:spawn_minion(breed, Vector3(60 + dx, dy or 0, 0), Quaternion.identity(), 2, { optional_aggro_state = "aggroed", optional_target_unit = W.players[1] }) end'''
def t_reach():
    """enemies were frozen between 5 and 7 m from their target"""
    rt, g = arena(); rt.execute(STEP); r = rt.eval('function() local out = {} for i, d in ipairs({ 5.2, 6, 6.8, 9, 15 }) do local e = FOE("chaos_armored_infected", d) STEP(d > 10 and 14 or 6) out[i] = E.dist(e, W.players[1]) W.kill(e) W.sweep() end return unpack(out) end')()
    check('a horde enemy walks up from any distance', all(x < 3.2 for x in r), str([round(x, 1) for x in r]))
def t_suppressed():
    """suppressed shooters beyond 30 m never recovered and stayed awake for the rest of the mission"""
    rt, g = arena(); rt.execute(STEP); r = rt.eval('function() local e = FOE("renegade_gunner", 45) e.bb.suppression.suppress_value, e.bb.suppression.is_suppressed = 20, true STEP(25) return e.bb.suppression.is_suppressed, E.dist(e, W.players[1]) end')()
    check('a suppressed gunner far away recovers and comes back', not r[0] and r[1] < 45, str(r))
def t_twins():
    """twin captains turned untouchable at a quarter of their health but never left"""
    rt, g = arena(); rt.execute(STEP); r = rt.eval('function() local e = FOE("renegade_twin_captain", 8) e.bb.behavior.should_disappear = true e.health:set_invulnerable(true) STEP(3) return HEALTH_ALIVE[e] == nil, W.players[1].stat.kills end')()
    check('a beaten twin captain leaves, and is nobody\'s kill', r[0] and r[1] == 0, str(r))
def t_shield():
    """the twins' shield could never be broken, so their health could not be touched"""
    rt, g = arena(); rt.execute(STEP); r = rt.eval('function() local e = FOE("renegade_twin_captain", 25) local T = e.toughness T:set_toughness_damage(0) T:add_damage(1e6, nil, nil, { name = "x" }, "melee", Vector3(1, 0, 0)) local held = T:current_toughness_percent() > 0 STEP(1) return held, T:current_toughness_percent() end')()
    check('a twin captain\'s shield breaks', r[1] <= 0, str(r))
def t_kill():
    """killing blows gave no toughness and set off no kill talents"""
    rt, g = arena(); rt.execute(STEP); r = rt.eval('''function() local u = W.players[1] local e = FOE("chaos_newly_infected", 1.8) u.tough._toughness_damage = u.tough:max_toughness() * 0.9 local before = u.tough:remaining_toughness() local deaths = 0
      local add = u.buffs.add_proc_event u.buffs.add_proc_event = function(s, ev, p) if p and p.dying_unit == e then deaths = deaths + 1 end return add(s, ev, p) end
      local acts, names = u.weapon_ext._weapons.slot_primary.weapon_template.actions, {} for n, a in pairs(acts) do if a.kind == "sweep" and a.damage_profile then names[#names + 1] = n end end table.sort(names)
      require("scripts/utilities/attack/attack").execute(e, acts[names[1]].damage_profile, "power_level", 60000, "hit_world_position", e.pos, "attack_direction", Vector3(1, 0, 0), "attack_type", "melee", "attacking_unit", u, "hit_zone_name", "torso", "damage_type", "metal_slashing_light")
      return HEALTH_ALIVE[e] == nil, u.tough:remaining_toughness() - before, deaths end''')()
    check('a melee kill restores toughness', r[0] and r[1] > 0, 'dead %s, +%.1f' % (r[0], r[1])); check('the kill reaches the players\' talents', r[2] >= 1, '%d notices' % r[2])
def t_slide():
    """sliding and sideways sprinting did not count as avoiding fire"""
    rt, g = arena(); r = rt.eval('function() local D = require("scripts/extension_systems/character_state_machine/character_states/utilities/dodge") local u = W.players[1] u.target = nil u.slide_until = W.t + 1 A.think(u, 0.05, W.t) local a = D.is_dodging(u, "ranged") return a and true or false, D.is_dodging(u, "melee") and true or false, u.mv.method end')()
    check('a slide avoids bullets, not blades', r[0] and not r[1], str(r))
def t_fast():
    """the fast buff summing gives exactly what the game's own routine gives"""
    rt, g = arena(); j = calib.jobs(6, 8)[2]; rt.execute('''FD_N, FD_BAD = 0, "" local old = FAST.rebuild local cls = { require("scripts/extension_systems/buff/player_unit_buff_extension"), require("scripts/extension_systems/buff/minion_buff_extension") } local k = 0
      for _, C in ipairs(cls) do local mine = C._update_stat_buffs_and_keywords C._update_stat_buffs_and_keywords = function(self, t, r) k = k + 1 if k % 199 ~= 0 then return mine(self, t, r) end
        -- some buffs move a little with every evaluation, so the fast sum must lie between the game's own sums taken before and after it
        local function sums(f) f(self, t, r) local a = {} for key in pairs(self._stat_buffs._modified_stats) do a[key] = self._stat_buffs[key] end return a end
        local a, b, c = sums(FAST.original), sums(mine), sums(FAST.original) FD_N = FD_N + 1
        for key, y in pairs(c) do local lo, hi = a[key], y if type(y) == "number" and type(lo) == "number" then if lo > hi then lo, hi = hi, lo end local e = 1e-6 * math.max(1, math.abs(y)) local x = b[key] or 0 if x < lo - e or x > hi + e then FD_BAD = key .. " " .. tostring(x) .. " not in " .. lo .. ".." .. hi end end end end end''')
    sim.run(rt, j['team'], j['order'], j['seed'], maxt=150.); check('fast buff sums equal the game\'s', g.FD_BAD == '' and g.FD_N > 50, '%d comparisons %s' % (g.FD_N, g.FD_BAD)); global _rt; _rt = None
def t_missions():
    """whole missions run without errors and stay within bounds"""
    global _rt; rt = sim.new(); _rt = rt
    for k, j in enumerate(calib.jobs(4, 11)):
        r = sim.run(rt, j['team'], j['order'], j['seed'], maxt=240.); P = r['players']; hp = [rt.globals().W.players[i].health for i in range(1, 5)]
        ok = r['time'] > 30 and all(p['damage'] >= 0 and p['damage'] == p['damage'] and p['kills'] >= 0 for p in P) and all(0 <= h.current_health(h) <= h.max_health(h) + 1e-6 for h in hp) and 0 <= r['x'] <= r['length'] + 1
        check('mission %d' % k, ok, '%s after %.0f s, %d kills' % (r['result'], r['time'], sum(p['kills'] for p in P)))
def t_targets():
    """what is close comes first; up close ragers, maulers, crushers, trappers, mutants and bursters before the horde and before far away specials"""
    rt, g = arena(); rt.execute(STEP); rt.execute('''function PICK(...) for i = #W.enemies, 1, -1 do W.kill(W.enemies[i]) end W.sweep() local u = W.players[1] local L = {} for i, f in ipairs({ ... }) do local e = FOE(f[1], f[2], f[3]) e.bb.perception.aggro_state = "aggroed" L[i] = e end
      A.look(u, W.t) local m = A.melee_target(u) local best = u.best return best and best.breed.name or "none", m and m.breed.name or "none" end''')
    P = lambda s: rt.eval('function() return PICK(%s) end' % s)()
    a = P('{ "renegade_sniper", 32, 0 }, { "chaos_ogryn_executor", 5, 1 }'); check('a crusher at 5 m before a sniper at 32 m', a[0] == 'chaos_ogryn_executor', str(a))
    a = P('{ "renegade_gunner", 25, 0 }, { "renegade_berzerker", 6, 1 }'); check('a rager at 6 m before a gunner at 25 m', a[0] == 'renegade_berzerker', str(a))
    a = P('{ "renegade_sniper", 32, 0 }'); check('a lone sniper is still a target', a[0] == 'renegade_sniper', str(a))
    a = P('{ "renegade_executor", 3.2, 0 }, { "chaos_newly_infected", 1.6, 0.8 }, { "chaos_newly_infected", 1.7, -0.8 }, { "chaos_newly_infected", 1.8, 1.2 }, { "chaos_newly_infected", 2, -1.3 }'); check('a mauler among groaners is struck first', a[1] == 'renegade_executor', str(a))
def t_roles():
    """in a drilled group the vet leaves a burster alone while its blast would hit a mate and prefers trappers to mutants, the psyker takes the horde, the boss hunter the boss"""
    rt, g = arena(); rt.execute(STEP); rt.execute('''function ROLE(duty, r, near, ...) for i = #W.enemies, 1, -1 do W.kill(W.enemies[i]) end W.sweep() local u = W.players[1] for _, f in ipairs({ ... }) do local e = FOE(f[1], f[2], f[3]) e.bb.perception.aggro_state = "aggroed" end
      local p = W.players[2] p.gone = nil p.pos.x, p.pos.y = near and 72 or 60, near and 2 or 12 u.duty, u.co.roles = duty, r A.look(u, W.t) local b = u.best p.gone = true u.duty, u.co.roles = nil, 0.1 return b and b.breed.name or "none" end''')
    P = lambda s: rt.eval('function() return ROLE(%s) end' % s)()
    B = '{ "chaos_poxwalker_bomber", 12, 0 }, { "renegade_rifleman", 13, 1 }'
    a, b, c = P('"sniper", 1, true, ' + B), P('"sniper", 1, false, ' + B), P('"boss", 0, true, ' + B); check('the vet shoots a burster only clear of the team', (a, b, c) == ('renegade_rifleman', 'chaos_poxwalker_bomber', 'chaos_poxwalker_bomber'), str((a, b, c)))
    M = '{ "cultist_mutant", 9, 0 }, { "renegade_gunner", 16, 1 }'; a, b = P('"sniper", 1, false, ' + M), P('"sniper", 0, false, ' + M); check('the vet leaves the mutant for the gunner, others do not', (a, b) == ('renegade_gunner', 'cultist_mutant'), str((a, b)))
    H = '{ "chaos_newly_infected", 6, 0 }, { "renegade_gunner", 18, 1 }'; a, b = P('"horde", 1, false, ' + H), P('"horde", 0, false, ' + H); check('the psyker thins the horde', (a, b) == ('chaos_newly_infected', 'renegade_gunner'), str((a, b)))
    K = '{ "chaos_plague_ogryn", 12, 0 }, { "renegade_netgunner", 14, 1 }'; a, b = P('"boss", 1, false, ' + K), P('"sniper", 1, false, ' + K); check('the fourth takes the boss, the vet the trapper', (a, b) == ('chaos_plague_ogryn', 'renegade_netgunner'), str((a, b)))
def t_abilities():
    """the Chordclaw was never drawn and the syringe with the dash talent hung in its aim: neither ever went off"""
    from h40 import community, builds
    P = [p for m in community.havoc40(300) for p in m['players'] if builds.usable(p)]; j = calib.jobs(1, 3)[0]
    for name, want in (('Chordclaw', 'cryptic_chordclaw'), ('syringe with dash', 'dauntless_ability_syringe_dash')):
        b = [builds.from_community(p) for p in P if want in p['build']['talents']][:4]
        if len(b) < 4: check(name, False, 'no such builds'); continue
        for x in b: x['skill'] = 1.
        r = sim.run(sim.new(), b, j['order'], j['seed'], maxt=150.); n = [p['abilities'] / (r['time'] / 60) for p in r['players']]
        check('%s goes off, and not more often than it can' % name, sum(n) / 4 > 0.3 and max(n) < 9, 'uses a minute %s' % [round(x, 1) for x in n])
def t_hang():
    """one mission that never ended cost everything its machine had played"""
    import multiprocessing
    from h40 import batch
    if multiprocessing.get_start_method() != 'fork': check('a mission that never ends is given up', True, 'only checked on GitHub'); return
    def _job(j): time.sleep(j['s']); return dict(tag=j['tag'], result='won')
    _job.__module__, _job.__qualname__ = 'h40.batch', '_job'; old, batch._job = batch._job, _job; t = time.time()
    try: R = batch.play([dict(s=.1, tag=0), dict(s=600, tag=1), dict(s=.1, tag=2)], workers=2, budget=2, grace=1)
    finally: batch._job = old
    check('a mission that never ends is given up', len(R) == 3 and sum('error' in r for r in R) == 1 and time.time() - t < 60, str(R))
def t_rescue():
    """every rescue took the Havoc order's 35% of maximum health away once more, until people stood with less than none"""
    rt, g = arena(); rt.execute(STEP); r = rt.eval('''function() local u = W.players[1] for i = 2, #W.players do W.players[i].gone = true end STEP(0.2) local before = u.health:max_health() local out = {}
      for i = 1, 3 do PL.die(u, W.t) u.hogtied = true PL.rescue(u, W.players[2], W.t) STEP(0.2) out[i] = u.health:max_health() end return before, out[1], out[3], u.health:current_health() end''')()
    check('a rescue leaves the maximum health alone and gives half of it back', r[0] == r[1] == r[2] and abs(r[3] - r[0] / 2) <= 2, str(r))
def every(part, of=4):
    """every ability and blitz real players bring is played once: builds with shock mines ended every mission they were in and were silently left out"""
    from h40 import community, builds
    P = [p for m in community.havoc40(300) for p in m['players'] if builds.usable(p)]; want = {(k, p['class'], p[k]) for p in P for k in ('ability', 'blitz') if p.get(k)}; team = []
    has = lambda p: {(k, p['class'], p[k]) for k in ('ability', 'blitz') if p.get(k)}
    while want:
        p = max(P, key=lambda p: len(has(p) & want)); want -= has(p); team.append(p)
    team = team[part::of]; j = calib.jobs(1, 3)[0]; idle = []; dud = []
    for i in range(0, len(team), 4):
        four = (team[i:i + 4] + team[:4])[:4]; b = [builds.from_community(p) for p in four]
        for x in b: x['skill'] = 1.5
        names = ', '.join('%s/%s' % (p.get('ability'), p.get('blitz')) for p in four)
        try: r = sim.run(sim.new(), b, j['order'], j['seed'], maxt=170.)
        except Exception as e: check('plays through: ' + names, False, ' / '.join(str(e).split('\n')[:3])[:300]); continue
        check('plays through: ' + names, True); idle += [p['ability'] for p, q in zip(four, r['players']) if p.get('ability') and q['abilities'] == 0]
        dud += [p['blitz'] for p, q in zip(four, r['players']) if p.get('blitz') and q['blitzes'] and not q['blitz_spent'] and p['class'] != 'psyker' and p['blitz'] != 'dauntless_ability_whip']
    for a in list(idle):                                     # some only come out in trouble: one more, longer try
        p = next(p for p in team if p.get('ability') == a); b = [dict(builds.from_community(p), skill=1.5) for _ in range(4)]; r = sim.run(sim.new(), b, calib.jobs(2, 9)[1]['order'], 77, maxt=300.)
        if any(q['abilities'] for q in r['players']): idle.remove(a)
    for a in list(dud):                                      # one use can come to nothing (the target died meanwhile): four of them, longer
        p = next(p for p in team if p.get('blitz') == a); b = [dict(builds.from_community(p), skill=1.5) for _ in range(4)]; r = sim.run(sim.new(), b, j['order'], j['seed'] + 1, maxt=170.)
        if sum(q['blitz_spent'] for q in r['players']) * 2 > sum(q['blitzes'] for q in r['players']): dud.remove(a)
    check('every ability goes off at least once', not idle, 'never: %s' % idle)
    check('a blitz that is used costs a charge', not dud, 'used for nothing: %s' % dud)
def t_every1(): every(0)
def t_every2(): every(1)
def t_every3(): every(2)
def t_every4(): every(3)
def skull(what):
    """runs Lua with u = a real Skitarius who carries both the Purgator and the Medicae skull"""
    from h40 import community, builds
    p = next(p for m in community.havoc40(300) for p in m['players'] if builds.usable(p) and p['class'] == 'cryptic' and {'cryptic_flamethrower', 'cryptic_servo_skull_inject_ally'} <= set(p['build']['talents']))
    rt, g = arena(builds.from_community(p)); rt.execute(STEP); return rt.eval('function() local u = W.players[1] u.health:set_unkillable(true) u.pos.x, u.pos.y = 60, 0 for i = 2, #W.players do W.players[i].gone = true end %s end' % what)()
def t_flame_skull():
    """an order for the Purgator skull did nothing at all: no fire, no charge spent, for every Skitarius who carried it"""
    r = skull('STEP(1, true) local E0 = {} for i = 1, 16 do E0[i] = FOE("chaos_newly_infected", 8 + (i % 4) * 0.6, (i % 4) - 1.5) E0[i].bb.perception.aggro_state = "aggroed" end u.target = E0[3] A.fire(u, u.blitz, W.t) STEP(6, true) return u.stat.blitz_spent >= 1 and 1 or 0, u.stat.kills, u.stat.damage')
    check('the flame skull burns a horde and costs a charge', r[0] == 1 and r[1] >= 5, str(r))
CLAIMS = '''function(claims) local function P(c, a, gone) return { build = { archetype = c }, a = a, gone = gone } end local function left(p) return p.a end local function who(size, ...) local p = claims({ ... }, size, left) return p and p.build.archetype or "nobody" end
  return who(0.06, P("cryptic", 0.1), P("veteran", 0.5), P("ogryn", 0.3)), who(0.06, P("cryptic", 0.1), P("veteran", 0.1), P("ogryn", 0.3)), who(0.06, P("cryptic", 0.4), P("veteran", 0.97), P("ogryn", 0.3)), who(0.2, P("cryptic", 0.4), P("veteran", 0.85), P("psyker", 1)),
    who(0.06, P("cryptic", 0.4), P("veteran", 0.1, true), P("ogryn", 0.6)), who(0.06, P("cryptic", 1), P("veteran", 0.97), P("psyker", 1)), who(0.06, P("cryptic", 1), P("psyker", 1)) end'''
def t_ammo():
    """ammunition went to whoever was lowest; in real groups the Veteran has the first claim"""
    rt, g = arena(); r = rt.eval(CLAIMS)(g.M.claims); check('the Veteran comes first, others take what is left over', tuple(r) == ('veteran', 'veteran', 'ogryn', 'cryptic', 'cryptic', 'veteran', 'nobody'), str(r))
CRATE = '''function(M, refills, hunch, huge, hold, coming, throws, had, ...) local P = {} for i, r in ipairs({ ... }) do P[i] = { build = { archetype = r[1] }, a = r[2], c = r[3], f = r[4], s = r[1] ~= "psyker" } end
  local left, frag, charges, shoots = function(p) return p.a end, function(p) return p.f and true or false end, function(p) return p.c end, function(p) return p.s end
  local why = M.crate_wanted(P, left, frag, charges, shoots, hunch, huge) local used, out, most = {}, {}, had and {} or M.crate_limits(P, frag, charges)
  for _ = 1, M.CRATE_CHARGES do local u = M.crate_next(P, used, left, frag, charges, refills, hold, 0.4, coming, most) if not u then break end used[u] = (used[u] or 0) + 1 out[#out + 1] = u.build.archetype u.a = math.min(1, u.a + 0.4) if refills then u.c = (hold or coming or throws) and u.f and 0 or 1 end end return why or "no", table.concat(out, " ") end'''
V, O, S, PSY = '{"veteran",%s,%s}', '{"ogryn",%s,%s,true}', '{"cryptic",%s,%s}', '{"psyker",1,1}'
CRATE_CASES = [                                             # refills, hunch, huge, hold, team -> why it is put down, who takes in which order
    ((True, False, False, False, V % (.1, 0), O % (.2, 0), S % (.2, 1), PSY), ('empty', 'ogryn veteran veteran cryptic')),        # everybody at a fifth, grenades gone
    ((True, False, False, False, V % (.1, 1), O % (.2, 0), S % (.2, 0), PSY), ('no', 'ogryn veteran veteran cryptic')),           # the Veteran still has a grenade
    ((True, False, False, False, V % (.1, 0), O % (.5, 0), S % (.2, 0), PSY), ('no', 'ogryn veteran veteran cryptic')),           # one of them has ammunition left
    ((True, False, False, False, V % (.05, 1), O % (.6, 1), S % (.6, 1), PSY), ('no', 'veteran veteran cryptic ogryn')),          # nearly dry, but nothing is expected
    ((True, True, False, True, V % (.05, 1), O % (.6, 1), S % (.1, 0), PSY), ('hunch', 'veteran veteran')),                       # nearly dry and something is coming: the others hold off
    ((True, True, False, True, V % (.3, 1), O % (.6, 0), S % (.1, 0), PSY), ('no', 'ogryn ogryn ogryn veteran')),                 # something is coming, but there is ammunition
    ((True, False, True, True, V % (.7, 1), O % (.6, 0), S % (.1, 0), PSY), ('huge', 'ogryn ogryn ogryn')),                       # a huge fight: the Ogryn three times, since he had none to begin with; the Veteran could not use a whole charge yet
    ((True, False, True, True, V % (.3, 1), O % (.6, 1), S % (.1, 0), PSY), ('huge', 'veteran')),
    ((False, False, False, False, V % (.1, 0), O % (.2, 0), S % (.2, 0), PSY), ('empty', 'veteran veteran cryptic ogryn')),       # no Field Improvisation: no frag from a crate
    ((True, False, False, False, V % (.9, 1), O % (.9, 0), S % (1, 1), PSY, 'coming', 'had'), ('no', 'ogryn ogryn veteran')),     # he has thrown his frag and elites keep coming: one to throw, one just in case
    ((True, False, False, False, V % (.9, 1), O % (.9, 0), S % (1, 1), PSY, 'coming'), ('no', 'ogryn ogryn ogryn veteran')),      # he had none to begin with: one more
    ((True, False, False, False, V % (.9, 1), O % (.9, 0), S % (1, 1), PSY), ('no', 'ogryn veteran')),                            # nothing more is coming and he keeps what he got: one is enough
    ((True, False, False, False, V % (.9, 1), O % (.9, 0), S % (1, 1), PSY, 'throws', 'had'), ('no', 'ogryn ogryn veteran')),     # nothing more is coming, he is out again and the Veteran has plenty: another one
    ((True, False, False, False, V % (.45, 1), O % (.9, 0), S % (1, 1), PSY, 'throws'), ('no', 'ogryn veteran ogryn ogryn')),   # the Veteran is below half: first him, then the second one
    ((True, False, False, False, V % (.9, 1), O % (.9, 0), S % (1, 0), PSY, 'throws', 'had'), ('no', 'ogryn ogryn veteran cryptic')),    # the same with a Skitarius who is out of charges: only the Veteran's ammunition holds the Ogryn back
    ((True, False, False, False, V % (.05, 0), O % (.9, 0), S % (.5, 0), PSY, 'throws'), ('no', 'ogryn veteran veteran ogryn')),      # the Veteran is nearly dry: both of his first
    ((True, True, False, False, O % (.05, 1), S % (.5, 1), PSY), ('hunch', 'cryptic ogryn ogryn'))]                               # no Veteran in the team
def crate_cases(rt, M):
    for (refills, hunch, huge, hold, *team), want in CRATE_CASES:
        coming, throws, had = 'coming' in team, 'throws' in team, 'had' in team; r = rt.eval(CRATE)(M, refills, hunch, huge, hold, coming, throws, had, *[rt.eval(x) for x in team if x[0] == '{']); yield tuple(r) == want, '%s wanted %s' % (tuple(r), want)
    for args, want in (((11, 0, 0, 0), False), ((12, 0, 0, 0), True), ((8, 1, 0, 0), True), ((7, 3, 0, 0), False), ((8, 0, 2, 3), True), ((8, 0, 2, 2), False), ((8, 0, 1, 4), False), ((7, 0, 3, 6), False)): yield bool(M.is_huge(*args)) == want, 'huge with %d elites, %d bosses, %d bombers throwing among %d specials: %s' % (*args, want)
    for n, want in ((8, True), (7, False)): yield bool(M.keeps_coming(n)) == want, 'keeps coming with %d elites: %s' % (n, want)
def t_crate():
    """a crate filled everybody equally as soon as a gun ran low; it has four charges, a time to be put down and an order"""
    rt, g = arena()
    for ok, info in crate_cases(rt, g.M): check('a crate is put down and shared out as it should', ok, info)
def t_crate_fight():
    """the crate in a fight: twelve elites, the Veteran and the Ogryn take from it, the Skitarius waits until it is over"""
    from h40 import community, builds
    P = [p for m in community.havoc40(300) for p in m['players'] if builds.usable(p)]; find = lambda c, *t: next(p for p in P if p['class'] == c and set(t) <= set(p['build']['talents']) and 'staff' not in p['ranged'])
    team = [find('veteran', 'veteran_better_deployables'), find('ogryn', 'ogryn_grenade_frag'), find('cryptic', 'cryptic_flamethrower')]; rt, g = arena([builds.from_community(p) for p in team]); rt.execute(STEP)
    r = rt.eval('''function() local function give_all(u) local c = u.ud:write_component("slot_secondary") c.current_ammunition_reserve = c.max_ammunition_reserve u.ability:set_ability_charges("grenade_ability", u.ability:max_ability_charges("grenade_ability")) end local v, o, s = W.players[1], W.players[2], W.players[3] W.players[4].gone = true M.setup() STEP(1) local E12 = {} for i = 1, 12 do E12[i] = Managers.state.minion_spawn:spawn_minion("renegade_berzerker", Vector3(W.anchor.x + 22, i - 6, 0), Quaternion.identity(), 2, { optional_aggro_state = "aggroed" }) end
      for i = 1, 3 do local u = W.players[i] u.co.share = 1 u.pos.x, u.pos.y, u.close = W.anchor.x, 0, 0 local c = u.ud:write_component("slot_secondary") c.current_ammunition_reserve = 0 u.ability:set_ability_charges("grenade_ability", 0) end
      W.bag.ammo_cache_pocketable = 1 local n = 0 local function pass(secs) for i = 1, secs * 2 do W.t = W.t + 0.5 for k = 1, 3 do local u = W.players[k] u.pos.x, u.close, u.busy_until = W.anchor.x, 0, nil end M.crates(W.t) end end
      pass(20) local a, b, c = v.stat.crate, o.stat.crate, s.stat.crate for i = 1, 12 do W.kill(E12[i]) end W.sweep() W.hunch_until = nil pass(2) local still = s.stat.crate pass(14) local waited = s.stat.crate
      -- does the group see what is coming? thirty poxwalkers are not worth a second frag, nine ragers are
      local real, seen = M.crate_next, nil M.crate_next = function(p, used, left, frag, ch, ref, hold, size, coming) seen = coming return real(p, used, left, frag, ch, ref, hold, size, coming) end
      local function again(breed, n) for i = 1, #W.enemies do W.kill(W.enemies[i]) end W.sweep() for i = 1, n do Managers.state.minion_spawn:spawn_minion(breed, Vector3(W.anchor.x + 20, (i % 9) - 4, 0), Quaternion.identity(), 2, { optional_aggro_state = "aggroed" }) end
        give_all(s) give_all(v) v.ud:write_component("slot_secondary").current_ammunition_reserve = 0 W.bag.ammo_cache_pocketable, W.crates, W.huge_since, W.huge_at = 0, { { x = W.anchor.x, left = 4, used = { [v] = 2 }, fight = false, next = 0 } }, nil, nil
        local before = o.stat.crate for i = 1, 3 do o.ability:set_ability_charges("grenade_ability", 0) pass(3) end return seen, o.stat.crate - before end
      local plain, n1 = again("chaos_poxwalker", 30) local elites, n2 = again("renegade_berzerker", 9) local shot, n3 = again("renegade_shocktrooper", 12) local quiet, n4 = again("renegade_gunner", 12) M.crate_next = real return a, b, c, still, waited, plain or shot or quiet, elites, math.max(n1, n2, n3, n4) end''')()
    check('in a huge fight only the Veteran and the Ogryn take from it', r[0] == 2 and 1 <= r[1] <= 2 and r[2] == 0, str(r)); check('the Skitarius waits until it is over', r[3] == 0 and (r[4] == 1 or r[0] + r[1] == 4), str(r)); check('elites keep coming; poxwalkers, shotgunners and gunners who hold their fire do not count; two charges for an Ogryn who had a frag', r[5] is False and r[6] is True and r[7] == 2, str(r))
def t_chordclaw():
    """the Chordclaw stayed in the pocket on a boss, and struck whatever stood nearest instead of the elite beside it"""
    from h40 import community, builds
    p = next(p for m in community.havoc40(300) for p in m['players'] if builds.usable(p) and 'cryptic_chordclaw' in p['build']['talents']); rt, g = arena(builds.from_community(p)); rt.execute(STEP)
    r = rt.eval('''function() local u = W.players[1] u.health:set_unkillable(true) u.sk.ability_sense, u.sk.ability_delay = 1, 0.1 for i = 2, #W.players do W.players[i].gone = true end local e = FOE("chaos_plague_ogryn", 3) u.pos.x, u.pos.y = W.anchor.x, 0 e.pos.x = u.pos.x + 3
      local n = u.stat.abilities STEP(12, true) local used = u.stat.abilities - n W.kill(e) W.sweep() local big = FOE("chaos_ogryn_executor", 4) FOE("chaos_newly_infected", 1.5) u.pos.x, u.pos.y = W.anchor.x, 0 big.pos.x = u.pos.x + 4 return used, A.prey(u, 5) == big end''')()
    check('the Chordclaw is for the boss and the Crusher', r[0] >= 2 and r[1], str(r))
def t_medicae():
    """the Medicae skull healed people who stood, and lifted nobody out of a net"""
    r = skull('local p = W.players[2] p.gone = false u.pos.x, p.pos.x, p.pos.y = W.anchor.x, W.anchor.x + 9, 0 local before = u.stat.blitzes PL.go_down(p, W.t) STEP(12, true) local up = not p.downed PL.disable(p, "netted", nil) STEP(12, true) return up, not p.disabled, u.stat.blitzes - before')
    check('the Medicae skull gets up whoever is down or netted', r[0] and r[1] and r[2] >= 2, str(r))
LIFT = 'veteran_combat_ability_revive_nearby_allies'
def shouter(lift=True):
    """a community Veteran with the shout, with or without the talent that gets people up"""
    for m in calib.teams():
        for p in m['players']:
            if p['class'] == 'veteran':
                b = builds.from_community(p); t = dict(b['talents']) if isinstance(b['talents'], dict) else {x: 1 for x in b['talents']}
                if 'veteran_combat_ability_stagger_nearby_enemies' in t:
                    t.pop(LIFT, None)
                    if lift: t[LIFT] = 1
                    return dict(b, talents=t if isinstance(b['talents'], dict) else list(t))
def t_lift():
    """a shout with 'Only In Death Does Duty End' gets up whoever is down within its 9 m, after 1.5 s"""
    out = []
    for lift, dist in ((True, 4), (True, 12), (False, 4)):
        rt, g = arena(shouter(lift)); rt.execute(STEP)
        out.append(rt.eval("""function(dist) for i = 3, #W.players do W.players[i].gone = true end local u, p = W.players[1], W.players[2] u.pos.x, u.pos.y, p.pos.x, p.pos.y = W.anchor.x, 0, W.anchor.x + dist, 0
          STEP(1) PL.go_down(p, W.t) local t0, up = W.t, nil u.sk.ability_hold = 1e6
          for i = 1, 30 do u.pos.x = W.anchor.x STEP(0.2, true) if not p.downed and not up then up = W.t - t0 end end
          return u.lifts and true or false, A.lift_reach(u) or 0, up or -1 end""")(dist))
    (a, ra, ta), (b, rb, tb), (c, rc, tc) = out
    check('the shout gets the fallen up within its reach only', a and ra == 9 and 1.5 <= ta <= 5 and tb == -1 and not c and tc == -1, str(out))
def t_runs_to_shout():
    """the Veteran whose shout is ready goes to a far friend, stops within earshot and shouts instead of kneeling"""
    rt, g = arena(shouter()); rt.execute(STEP)
    r = rt.eval("""function() local min = math.min for i = 3, #W.players do W.players[i].gone = true end local u, p = W.players[1], W.players[2] u.pos.x, u.pos.y, p.pos.x, p.pos.y = W.anchor.x, 0, W.anchor.x + 14, 0 STEP(1) PL.go_down(p, W.t) local t0, near = W.t, 99
      for i = 1, 60 do M.help(0.2, W.t, true) STEP(0.2, true) if not p.downed then return W.t - t0, near, u.stat.revives end near = min(near, E.dist(u, p)) end return -1, near, u.stat.revives end""")()
    check('he shouts from afar instead of kneeling', 1.5 <= r[0] <= 9 and r[1] > 2.5 and r[2] == 0, str(r))
def t_syringe():
    """the Sister's syringe gets up whoever is down and frees whoever is netted"""
    b = next((builds.from_community(p) for m in calib.teams() for p in m['players'] if p['class'] == 'dauntless' and 'dauntless_ability_syringe' in builds.from_community(p)['talents']), None)
    rt, g = arena(b); rt.execute(STEP)
    r = rt.eval("""function() for i = 3, #W.players do W.players[i].gone = true end local u, p = W.players[1], W.players[2] local n = u.combat and u.combat.name local function near() u.pos.x, u.pos.y, p.pos.x, p.pos.y = W.anchor.x, 0, W.anchor.x + 3, 0 end
      near() STEP(1) PL.go_down(p, W.t) for i = 1, 60 do near() STEP(0.2, true) if not p.downed then break end end local a = not p.downed
      for i = 1, 100 do near() STEP(0.2) end PL.disable(p, "netted", nil) for i = 1, 60 do near() STEP(0.2, true) if not p.disabled then break end end return n or "none", a, not p.disabled end""")()
    check('the syringe lifts the fallen and the netted', r[0] == 'dauntless_syringe' and r[1] and r[2], str(r))
def t_front():
    """an Ogryn avoids fewer blows than a Veteran of the same skill"""
    rt, g = arena(); f = rt.eval('A.FRONT'); check('the front line gets hit more', f['ogryn'] > f['cryptic'] > 0 and f['veteran'] is None and f['psyker'] is None)
def t_guard():
    """the guard stood behind everybody: now he is in front of the others, on the side most of them come from"""
    rt, g = arena(); rt.execute(STEP)
    r = rt.eval("""function() local out = {} W.anchor.x = 80 for side = 1, -1, -2 do
      for i = #W.enemies, 1, -1 do W.kill(W.enemies[i]) end W.sweep()
      for i, p in ipairs(W.players) do p.pos.x, p.pos.y = 77, i * 1.5 - 4 p.side = nil end STEP(0.2, true)
      for i = 1, 8 do local e = Managers.state.minion_spawn:spawn_minion("chaos_ogryn_executor", Vector3(77 + side * 20, i - 4, 0), Quaternion.identity(), 2, { optional_aggro_state = "aggroed" }) e.speed = 0 end
      STEP(2.5, true) local u, x, n = nil, 0, 0 for _, p in ipairs(W.players) do if p.duty == "guard" then u = p else x, n = x + p.pos.x, n + 1 end end out[#out + 1] = u and (u.pos.x - x / n) * side or -99 end return out[1], out[2] end""")()
    check('the guard stands in front, whichever side they come from', r[0] > 1 and r[1] > 1, str(r))
def t_sniper_gun():
    """with one groaner at him the Veteran of a drilled group still shoots the trapper; in an ordinary group he draws the blade"""
    rt, g = arena(shouter()); rt.execute(STEP)
    f = rt.eval("""function(roles) for i = #W.enemies, 1, -1 do W.kill(W.enemies[i]) end W.sweep() local u, gun, n = W.players[1], 0, 0
      local a, b = FOE("renegade_netgunner", 13, 0), FOE("chaos_newly_infected", 2, 0) a.speed, b.speed = 0, 0 u.duty, u.co.roles, u.sk.priority = "sniper", roles, 1 STEP(0.5)
      for i = 1, 20 do u.pos.x, u.pos.y = 60, 0 STEP(0.1, true) n = n + 1 if u.target == a and u.slot == "slot_secondary" then gun = gun + 1 end if not HEALTH_ALIVE[a] then break end end return gun / n end""")
    a, b = f(.62), f(.1); check('a drilled Veteran shoots on with somebody at him', a > 0.3 and a > b + 0.2, '%.2f against %.2f' % (a, b))
def t_kite():
    """players stood still in a crowd: now they keep moving, dodge as often as real ones, and do not walk up to a pack"""
    rt, g = arena(); rt.execute(STEP)
    r = rt.eval("""function() W.anchor.x = 80 W.cfg.press = { melee = 0, elite = 0 } local u = W.players[1] for i = 2, #W.players do W.players[i].gone = true end u.pos.x, u.pos.y, u.arc = 80, 0, nil
      local function pack(n, d) for i = #W.enemies, 1, -1 do W.kill(W.enemies[i]) end W.sweep() for i = 1, n do local a = i * 6.28 / n local e = Managers.state.minion_spawn:spawn_minion("chaos_ogryn_executor", Vector3(u.pos.x + d * math.cos(a), u.pos.y + d * math.sin(a), 0), Quaternion.identity(), 2, { optional_aggro_state = "aggroed" }) e.speed = 3 end end
      pack(6, 4) local way, n, d0 = 0, 0, u.stat.dodges for i = 1, 60 do u.health:_set_damage(0) u.health:_set_permanent_damage(0) local x, y = u.pos.x, u.pos.y STEP(0.1, true) if u.downed or u.gone or u.disabled then break end way, n = way + math.sqrt((u.pos.x - x) ^ 2 + (u.pos.y - y) ^ 2), n + 1 end
      local speed, hops = way / (n * 0.1), (u.stat.dodges - d0) * 600 / n
      u.downed = false pack(6, 1) for i, e in ipairs(W.enemies) do e.pos.x, e.pos.y, e.speed = u.pos.x + 7.5, u.pos.y + i - 3, 0 end W.anchor.x = u.pos.x local d = E.dist(u, W.enemies[1]) u.hop_t = 1e9 STEP(1.5, true) return speed, hops, u.pos.x - W.anchor.x, n end""")()
    check('players keep moving in a crowd', r[0] > 2.6 and 10 <= r[1] <= 60 and r[3] == 60, '%.1f m/s, %.0f dodges a minute, %d steps' % (r[0], r[1], r[3])); check('nobody walks up to a pack', r[2] < 2.5, '%.1f m' % r[2])
def t_hang_back():
    """whoever had just been picked up went straight back into the thick of it and died: on the last segment Veterans and Psykers now stay behind the others"""
    rt, g = arena(); rt.execute(STEP)
    f = rt.eval("""function(hurt) for i = #W.enemies, 1, -1 do W.kill(W.enemies[i]) end W.sweep() W.anchor.x = 80 W.cfg.press = { melee = 0, elite = 0, ranged = 0 } local u
      for i, p in ipairs(W.players) do p.gone, p.downed, p.frail_at, p.frail, p.mid = false, false, nil, nil, nil p.pos.x, p.pos.y = 80, i * 1.5 - 3 p.health:_set_permanent_damage(0) p.health:_set_damage(0) if p.build.archetype == "veteran" then u = p end end
      u.sk.careful, u.role, u.policy = 1, "melee", { melee = u.policy.melee, ranged = {} } if hurt then u.health:remove_wounds(u.health:num_wounds() - 1) end
      for i = 1, 2 do local e = Managers.state.minion_spawn:spawn_minion("chaos_ogryn_executor", Vector3(87, i * 2 - 3, 0), Quaternion.identity(), 2, { optional_aggro_state = "aggroed" }) e.speed = 0 e.health.health_depleted = function () return false end end
      local ahead, n = 0, 0 for i = 1, 60 do STEP(0.1, true) for k, p in ipairs(W.players) do if p ~= u then p.pos.x, p.pos.y = 80, k * 1.5 - 3 end end if i > 30 then ahead, n = ahead + u.pos.x - 80, n + 1 end end
      return ahead / n, u.frail and 1 or 0 end""")
    a, b = f(True), f(False); check('on the last segment a Veteran stays behind the others', a[1] == 1 and a[0] < -2 and b[0] > 1, '%.1f m from them, healthy %.1f m' % (a[0], b[0])); check('a healed one goes back to his place', b[1] == 0)
    r = rt.eval("""function() local o = {} for i, p in ipairs(W.players) do p.gone, p.downed, p.disabled = false, false, nil p.health:_set_permanent_damage(0) p.health:remove_wounds(p.health:num_wounds() - 1) p.sk.careful, p.frail_at = 1, nil A.frail(p, W.t) o[#o + 1] = p.build.archetype .. (p.frail and " yes" or " no") end for i, p in ipairs(W.players) do if p.build.archetype ~= "veteran" then p.gone = true end end for i, p in ipairs(W.players) do if p.build.archetype == "veteran" then A.frail(p, W.t) o[#o + 1] = "alone" .. (p.frail and " yes" or " no") end end return table.concat(o, ", ") end""")()
    check('the front line does not hang back, nor the last one standing', 'veteran yes' in r and 'ogryn no' in r and 'alone no' in r, r)
def t_openings():
    """playing together well does not make enemies strike less"""
    check('teamwork gives no discount on enemy strikes', sim.CFG['opening_coord'] == 0)
def t_bypass():
    """the rule for packs a group walks past looked for the wrong label, so every pack on the map was fought"""
    j = calib.jobs(4, 11)[1]; r = sim.run(sim.new(), j['team'], j['order'], j['seed'], maxt=240.); check('some packs off the path are left alone', r['skipped'] > 2, '%d enemies' % r['skipped'])
def t_rhythm():
    """players swung without a pause, twice as often as real ones"""
    rt, g = arena(); rt.execute(STEP); r = rt.eval('''function() local u = W.players[1] u.policy = { melee = u.policy.melee, ranged = {} } u.role = "melee" u.health:set_unkillable(true) for i = 1, 2 do FOE("chaos_armored_infected", 1.6, i - 1.5) end local s, rest = 0, 0
      for i = 1, 3000 do if u.rest_until and W.t < u.rest_until then rest = rest + 1 end local alive = 0 for j = 1, #W.enemies do if HEALTH_ALIVE[W.enemies[j]] then alive = alive + 1 end end if alive < 2 then FOE("chaos_armored_infected", 1.6, 0.5) end STEP(0.05, true) end return u.stat.swings / 5, rest / 3000 end''')()
    check('melee comes in bursts', r[0] > 10 and 0.2 < r[1] < 0.85, 'swings %d in 30 s, resting %.0f%% of 150 s' % (r[0], 100 * r[1]))
def t_switches():
    """a power mode that was on got pressed again and went off, and guns already raised waited for an aim button nobody answered"""
    rt, g = arena(); r = rt.eval('''function() local u = W.players[1] local a = u.ud:write_component("alternate_fire") local p = u.ud:write_component("slot_primary") local was = u.slot local out = {}
      u.slot = "slot_secondary" a.is_active = false out[1] = B.powered(u, "zoom") a.is_active = true out[2] = B.powered(u, "zoom") out[3] = B.powered(u, "zoom_shoot") a.is_active = false
      u.slot = "slot_primary" p.special_active = false out[4] = B.powered(u, "special_action") p.special_active = true out[5] = B.powered(u, "special_action") out[6] = B.powered(u, "start_attack") p.special_active = false u.slot = was return unpack(out) end''')()
    check('what is already on is not pressed again', tuple(bool(x) for x in r) == (False, True, False, False, True, False), str(r))
def t_supplies():
    """the Havoc order's extra ammunition was laid out instead of the usual packs, not on top of them: a third of what a real map holds"""
    j = calib.jobs(1, 3)[0]; rt = sim.new(); sim.run(rt, j['team'], j['order'], j['seed'], maxt=2.); n = dict(rt.globals().W.supply_counts.items())
    check('a map holds the packs the game lays out', n.get('small_clip') == 38 and n.get('large_clip') == 22 and n.get('ammo_cache_pocketable', 0) >= 1, str(n))
def t_ritualist():
    """ritualists asked for the list of ritual shields and got nothing, which ended the mission"""
    rt, g = arena(); rt.execute(STEP); r = rt.eval('function() local e = FOE("cultist_ritualist", 12) e.bb.perception.aggro_state = "aggroed" STEP(4) return e.pos ~= nil end')()
    check('a ritualist without a shield does not stop the mission', r)
def t_pairs():
    """both builds of a comparison play the same missions with the same team-mates"""
    b = calib.jobs(1, 1)[0]['team'][0]; J = compare.jobs([b, dict(b, name='other')], 6, seed=3); A, B = J[::2], J[1::2]
    check('comparisons are paired', all(x['order'] == y['order'] and x['seed'] == y['seed'] and x['team'][1:] == y['team'][1:] for x, y in zip(A, B)) and len({x['seed'] for x in A}) == 6)
if __name__ == '__main__':
    t0 = time.time(); T = {k[2:]: v for k, v in globals().items() if k.startswith('t_')}
    for n in sys.argv[1:] or T:
        try: T[n]()
        except Exception as e: check(n, False, 'ERROR ' + ' / '.join(str(e).split('\n')[:4])[:500])
    print('%d failed, %.0f s' % (bad, time.time() - t0)); sys.exit(bool(bad))
