"""Checks of the fight layer. Each one guards against a mistake that was really made and found.   python -E tests/test_fight.py [name ...]"""
import os, sys, time; sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__)))); sys.stdout.reconfigure(encoding='utf-8')
from h40 import sim, calib, runtime, policy, compare, missions, havoc, builds
bad = 0
def check(name, ok, detail=''):
    global bad; bad += not ok; print('%s  %s %s' % ('ok  ' if ok else 'FAIL', name, detail), flush=True)
_rt = None
def _open(L): far = [70] * len(L['sight_fwd']); return dict(L, sight_fwd=far, sight_back=far)     # whatever map the team really played: the view must not depend on its bends
def arena(front=None):
    """one community veteran and ogryn on an empty, straight stretch without bends; front: a build that takes the first place"""
    global _rt
    if _rt is None: _rt = sim.new()
    j = calib.jobs(1, 3)[0]; team = sim.prepare(_rt, ([dict(b, skill=0.) for b in ([] if not front else front if isinstance(front, list) else [front])] + j['team'])[:4]); order = havoc.order('hm_cartel', 'renegade', ('chaos_rituals', 'poxwalker_spewers')); o = havoc.parse(order);      # an order of its own: armoured infected would turn the trash of these tests into something tougher
    spec = dict(seed=5, cfg=dict(sim.CFG, press=None, bypass=None, clutter=0), level=_open(missions.level(o['mission'])), havoc_data=order, mission=o['mission'], challenge=5, resistance=5, arenas=[], players=team, coordination=0)
    g = _rt.globals(); g.W.new_mission(runtime.lua(_rt, spec)); g.M.setup(); return _rt, g
STEP = '''function STEP(secs, think) local t0 = W.t W.dt = 0.05 while W.t - t0 < secs do W.breathe() W.t = math.floor((W.t + 0.05) * 20 + 0.5) / 20 W.side_system:pre_update(nil, 0.05, W.t) if think then for i = 1, #W.players do A.think(W.players[i], 0.05, W.t) end end for i = 1, #W.players do PL.frame(W.players[i], 0.05, W.t) end E.update(0.05, W.t) T.update(0.05, W.t) W.sweep() end end
function FOE(breed, dx, dy) for i = 1, #W.players do local p = W.players[i] p.pos.x, p.pos.y = 60 + i * 0.01, i * 30 - 30 if i > 1 then p.gone = true end end return Managers.state.minion_spawn:spawn_minion(breed, Vector3(60 + dx, dy or 0, 0), Quaternion.identity(), 2, { optional_aggro_state = "aggroed", optional_target_unit = W.players[1] }) end'''
def t_crowd_step():
    """each neighbour added another step before the enemy even started walking"""
    rt, g = arena(); rt.execute(STEP); r = rt.execute("""local pack, fastest, error = {}, 0, 0
    for i = 1, 16 do pack[i] = FOE("chaos_poxwalker", 14 + i * .01) end
    for tick = 1, 4 do
        for _, e in ipairs(pack) do e.x0, e.y0 = e.pos.x, e.pos.y end
        W.dt, W.t = .05, tick * .05 E.update(W.dt, W.t)
        for _, e in ipairs(pack) do
            local v = math.sqrt((e.pos.x-e.x0)^2 + (e.pos.y-e.y0)^2) / W.dt
            fastest, error = math.max(fastest, v), math.max(error, math.abs(v - e.speed_now))
        end
    end
    return fastest, pack[1].speed, error, E.dist(pack[1], pack[#pack])""")
    check('crowd steps stay within pace and report actual travel', 0 < r[0] <= r[1]+1e-6 and r[2] < 1e-6 and r[3] > .5, '%.2f / %.2f m/s' % r[:2])
def t_crowd_order():
    """the next pair saw the displacement of the last pair and identical centres drew random directions"""
    rt, g = arena(); rt.execute(STEP); r = rt.execute("""local pack = {}
    SL.update(.05, 0)
    for i = 1, 6 do pack[i] = FOE("chaos_poxwalker", 14) SL.enemy(pack[i]) end
    local function step(reverse)
        for i, e in ipairs(pack) do
            W.enemies[reverse and 7-i or i] = e
            e.pos.x, e.pos.y = 74, i < 3 and 0 or i/20
            e.walk_x, e.walk_y, e.stride, e.avoid_x, e.avoid_y = -.15, 0, .15, 0, 0
        end
        SL.apart(.05)
    end
    step(false)
    for _, e in ipairs(pack) do e.x0, e.y0 = e.pos.x, e.pos.y end
    step(true)
    for _, e in ipairs(pack) do if math.abs(e.pos.x-e.x0) + math.abs(e.pos.y-e.y0) > 1e-6 then return false end end
    return E.dist(pack[1], pack[2]) > 0""")
    check('reversing a crowd gives each walker the same step', r)
def t_crowd_motion():
    """last tick's walking speed let the crowd move a staggered enemy again"""
    rt, g = arena(); rt.execute(STEP); r = rt.execute("""local a, b, c = FOE("chaos_poxwalker", 8), FOE("chaos_poxwalker", 8.1), FOE("chaos_poxwalker", 8.2)
    W.dt, W.t = .05, .05 E.update(W.dt, W.t)
    local x, y = a.pos.x, b.pos.x
    local st = a.bb.stagger
    st.num_triggered_staggers, st.duration, st.length = 1, 1, 1
    st.direction:store(0, 1, 0)
    E.start_attack(b, b.moves.move[1], W.players[1], W.t)
    W.t = .1 E.update(W.dt, W.t)
    local knock = a.pos.y
    local separate = a.motion == "stagger" and a.speed_now == 0 and b.motion == "lunge"
    local speed, wanted = (y - b.pos.x)/W.dt, b.attack.a.move_speed
    W.t = .15 E.update(W.dt, W.t)
    return separate and a.pos.x == x and knock > 0 and a.pos.y == knock, speed, wanted""")
    check('one knockback and a lunge at its own pace', r[0] and abs(r[1]-r[2]) < 1e-6, str(r))
def t_impact():
    """a blow set sight to true even after its target passed behind a wall"""
    out = []
    for wall in (False, True):
        rt, g = arena(); rt.execute(STEP)
        try:
            out.append(rt.execute("""local wall = ...
            local u, e = W.players[1], FOE("chaos_poxwalker", 2)
            e.target, e.bb.perception.target_unit = u, u
            E.start_attack(e, e.moves.stand[1], u, 0)
            if wall then
                local h = string.rep(string.char(128),121*5)..string.rep(string.char(0),3*5)..string.rep(string.char(128),117*5)
                FL.load(241, 5, h, string.rep(string.char(2), #h))
            end
            W.dt, W.t = .05, e.attack.times[1] + .01 E.update(W.dt, W.t)
            return u.stat.toughness_taken""", wall))
        finally: g.FL.off()
    check('a wall stops a blow at impact', out[0] > 0 and out[1] == 0, str(out))
def t_dodge_window():
    """a dodge already underway when the window opened was remembered through impact"""
    out = []
    for when in ('early', 'inside', 'impact'):
        rt, g = arena(); rt.execute(STEP)
        out.append(rt.execute("""local when = ...
        local u, e = W.players[1], FOE("chaos_poxwalker", 2.75)
        e.target, e.bb.perception.target_unit = u, u
        E.start_attack(e, e.moves.stand[1], u, 0)
        local at, sp = e.attack.times[1], e.attack.sp
        local function sample(t, phase)
            W.dt, W.t, u.mv.is_dodging = .05, at + t, phase == when
            E.update(W.dt, W.t)
        end
        sample(-.49, "early") sample(-.3, "inside") sample(.01, "impact")
        return u.stat.toughness_taken > 0, sp.successful_dodge or false""", when))
    check('early, timed and still dodging at impact', out == [(True, False), (False, True), (False, True)], str(out))
def t_mixed_blows():
    """all animations of a mixed attack used the same arc and remembered a dodge"""
    rt, g = arena(); rt.execute(STEP); r = rt.execute("""local e, u = FOE("chaos_ogryn_bulwark", 3), W.players[1]
    for _, m in ipairs(e.moves.stand) do if m.name == "melee_attack" then
        local function event(ev)
            E.start_attack(e, setmetatable({ events = { ev } }, { __index = m }), u, 0)
            local k = e.attack E.end_attack(e) return k
        end
        local arc, reach = event("attack_01"), event("attack_reach_up")
        return arc.sweep and not arc.sp.dodge_window and not reach.sweep and reach.sp.dodge_window ~= nil
    end end""")
    check('only the ordinary blow remembers a dodge', r)
def t_reach():
    """enemies were frozen between 5 and 7 m from their target"""
    rt, g = arena(); rt.execute(STEP); r = rt.eval('function() local out = {} for i, d in ipairs({ 5.2, 6, 6.8, 9, 15 }) do W.cfg.press = { melee = 0 } local e = FOE("chaos_armored_infected", d) STEP(d > 10 and 14 or 6) out[i] = E.dist(e, W.players[1]) W.kill(e) W.sweep() end return unpack(out) end')()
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
    r = rt.eval('''function() local function give_all(u) local c = u.ud:write_component("slot_secondary") c.current_ammunition_reserve = c.max_ammunition_reserve u.ability:set_ability_charges("grenade_ability", u.ability:max_ability_charges("grenade_ability")) end local v, o, s = W.players[1], W.players[2], W.players[3] W.players[4].gone = true M.setup() W.team_co.share = 1 STEP(1) local E12 = {} for i = 1, 12 do E12[i] = Managers.state.minion_spawn:spawn_minion("renegade_berzerker", Vector3(W.anchor.x + 22, i - 6, 0), Quaternion.identity(), 2, { optional_aggro_state = "aggroed" }) end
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
    r = rt.eval('''function() local u = W.players[1] u.health:set_unkillable(true) u.sk.ability_think = 0.1 for i = 2, #W.players do W.players[i].gone = true end local e = FOE("chaos_plague_ogryn", 3) u.pos.x, u.pos.y = W.anchor.x, 0 e.pos.x = u.pos.x + 3
      local n = u.stat.abilities STEP(12, true) local used = u.stat.abilities - n W.kill(e) W.sweep() local big = FOE("chaos_ogryn_executor", 4) FOE("chaos_newly_infected", 1.5) u.pos.x, u.pos.y = W.anchor.x, 0 big.pos.x = u.pos.x + 4 return used, A.prey(u, 5) == big end''')()
    check('the Chordclaw is for the boss and the Crusher', r[0] >= 2 and r[1], str(r))
def t_medicae():
    """the Medicae skull healed people who stood, and lifted nobody out of a net"""
    r = skull('local p = W.players[2] p.gone = false u.pos.x, p.pos.x, p.pos.y = W.anchor.x, W.anchor.x + 9, 0 local before = u.stat.blitzes PL.go_down(p, W.t) STEP(6, true) local alone = p.downed local e = Managers.state.minion_spawn:spawn_minion("chaos_ogryn_bulwark", Vector3(W.anchor.x + 24, 0, 0), Quaternion.identity(), 2, { optional_aggro_state = "aggroed" }) e.speed = 0 e.health.health_depleted = function () return false end STEP(12, true) local up = not p.downed PL.disable(p, "netted", nil) STEP(12, true) return up, not p.disabled, u.stat.blitzes - before, alone')
    check('the Medicae skull gets up whoever is down or netted, but not where a hand does as well', r[0] and r[1] and r[2] >= 2 and r[3], str(r))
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
          STEP(1) PL.go_down(p, W.t) local t0, up = W.t, nil u.sk.ability_think = 1e6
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
    play = rt.eval("""function(who) W.anchor.x = 80 W.cfg.press = { melee = 0, elite = 0 } for i = 1, #W.players do W.players[i].gone = i ~= who HEALTH_ALIVE[W.players[i]] = i == who and true or nil end local u = W.players[who] u.sk.position = 0 u.pos.x, u.pos.y, u.arc = 80, 0, nil
      local function pack(n, d) for i = #W.enemies, 1, -1 do W.kill(W.enemies[i]) end W.sweep() for i = 1, n do local a = i * 6.28 / n local e = Managers.state.minion_spawn:spawn_minion("chaos_ogryn_executor", Vector3(u.pos.x + d * math.cos(a), u.pos.y + d * math.sin(a), 0), Quaternion.identity(), 2, { optional_aggro_state = "aggroed" }) e.speed = 3 end end
      pack(6, 4) local way, n, d0 = 0, 0, u.stat.dodges for i = 1, 60 do u.health:_set_damage(0) u.health:_set_permanent_damage(0) local x, y = u.pos.x, u.pos.y STEP(0.1, true) if u.downed or u.gone or u.disabled then break end way, n = way + math.sqrt((u.pos.x - x) ^ 2 + (u.pos.y - y) ^ 2), n + 1 end
      local speed, hops = way / (n * 0.1), (u.stat.dodges - d0) * 600 / n
      u.downed = false pack(6, 1) for i, e in ipairs(W.enemies) do e.pos.x, e.pos.y, e.speed = u.pos.x + 7.5, u.pos.y + i - 3, 0 end W.anchor.x = u.pos.x local d = E.dist(u, W.enemies[1]) u.hop_t = 1e9 STEP(1.5, true) return speed, hops, u.pos.x - W.anchor.x, n, u.build.archetype .. (u.caster and " with a staff" or "") end""")
    R = [play(i) for i in (1, 2, 3, 4)]; mean = sum(r[0] for r in R) / 4                   # good players: 3.3 m/s with three to five of them within 5 m, 2.9 with more
    check('players keep moving in a crowd', 2.4 < mean < 4 and all(r[3] == 60 for r in R) and 8 <= sum(r[1] for r in R) / 4 <= 60, ', '.join('%s %.1f m/s, %.0f dodges a minute' % (r[4], r[0], r[1]) for r in R)); check('nobody walks up to a pack', max(r[2] for r in R if r[4] not in ('ogryn', 'zealot', 'dauntless')) < 2.5, str([round(r[2], 1) for r in R]))
def t_smoke():
    """smoke hid only whoever stood in it: now nobody sees through a cloud either, except those the game lets, and from inside it one sees out"""
    rt, g = arena(); rt.execute(STEP)
    r = rt.eval("""function() local u = W.players[1] local out = {} local function put(x) for i = #T.list, 1, -1 do T.list[i] = nil end T.smokes = {} if x then T.special.smoke_fog(Vector3(x, 0, 0), nil, nil, nil, u, { outer_radius = 5.5, inner_radius = 4.5, duration = 15, block_line_of_sight = true }) end STEP(0.5) end
      local function look(breed, d, x) local e = FOE(breed, d) e.speed = 0 put(x) u.pos.x, u.pos.y, e.pos.x, e.pos.y, e.hidden, u.in_cover, e.hidden_t = 60, 0, 60 + d, 0, false, nil, 1e9 out[#out + 1] = E.sees(e, u, E.dist(e, u)) and "sees" or "blind" W.kill(e) W.sweep() end
      look("renegade_gunner", 14, nil) look("renegade_gunner", 14, 67) look("renegade_gunner", 14, 74) look("renegade_gunner", 6.5, 60) look("renegade_gunner", 2.5, 60) look("renegade_captain", 14, 67) look("renegade_sniper", 14, 74) look("renegade_gunner", 14, 50) return table.concat(out, " ") end""")()
    check('smoke blocks sight as in the game', r == 'sees blind sees blind sees sees blind sees', r)
def saver(cls, *talents): return next(b for b in (builds.from_community(p) for m in calib.teams() for p in m['players'] if p['class'] == cls) if all(x in b['talents'] for x in talents))
def t_dome():
    """the Psyker's dome gave no toughness, never broke and was put on the nearest enemy"""
    rt, g = arena(saver('psyker', 'psyker_combat_ability_force_field', 'psyker_sphere_shield', 'psyker_boost_allies_in_sphere')); rt.execute(STEP)
    r = rt.eval("""function() for i = 3, #W.players do W.players[i].gone = true end local u, p = W.players[1], W.players[2] local function near() u.pos.x, u.pos.y, p.pos.x, p.pos.y = 60, 0, 63, 0 end near()
      local a = T.special.psyker_force_field(Vector3(60, 0, 0), nil, nil, nil, u, "sphere") STEP(0.3) p.tough._toughness_damage = p.tough:max_toughness() local t0 = p.tough:remaining_toughness() STEP(2) local got = (p.tough:remaining_toughness() - t0) / p.tough:max_toughness()
      W.cfg.press = { ranged = 0 } local e = FOE("renegade_rifleman", 20) near() e.speed = 0 local n = 0 while a.ends > W.t and n < 60 do n = n + 1 E.shooter = e local h = require("scripts/utilities/attack/hit_scan").raycast(nil, e.pos, Vector3(-1, 0, 0), 60) E.shooter = nil STEP(0.35) near() end W.kill(e) return got, n end""")()
    check('the dome gives toughness', r[0] > 0.12, '%.0f%% in 2 s' % (100 * r[0])); check('the dome breaks after 20 hits', 18 <= r[1] <= 22, '%d' % r[1])
def t_saves():
    """shout, dome and smoke were kept for one's own trouble: a drilled group uses them before a friend goes down"""
    out = []
    for b in (shouter(), saver('psyker', 'psyker_combat_ability_force_field', 'psyker_sphere_shield')):
        for save in (1, 0):
            rt, g = arena(b); rt.execute(STEP)
            out.append(rt.eval("""function(save) for i = 3, #W.players do W.players[i].gone = true end local u, p = W.players[1], W.players[2] u.co.save, u.sk.ability_think = save, 0.1 W.cfg.press = { melee = 0, elite = 0, ranged = 0 } p.health:set_unkillable(true)
              STEP(0.5) p.health:remove_wounds(p.health:num_wounds() - 1) for i = 1, 1 do local e = Managers.state.minion_spawn:spawn_minion("chaos_newly_infected", Vector3(W.anchor.x + 11, 0, 0), Quaternion.identity(), 2, { optional_aggro_state = "aggroed" }) e.speed = 0 end
              for i = 1, 25 do u.pos.x, u.pos.y, p.pos.x, p.pos.y = W.anchor.x, 0, W.anchor.x + 5.5, 0 u.tough._toughness_damage, p.tough._toughness_damage = 0, p.tough:max_toughness() p.fired_on = W.t STEP(0.2, true) if u.stat.abilities > 0 then local a for j = 1, #T.list do if T.list[j].thing == "area" then a = T.list[j] end end return i * 0.2, a and math.sqrt((a.pos.x - p.pos.x) ^ 2 + (a.pos.y - p.pos.y) ^ 2) or -1 end end return -1, -1 end""")(save))
    check('the shout comes before a friend falls', out[0][0] > 0 and out[1][0] < 0, str(out[:2])); check('the dome goes up over a friend', out[2][0] > 0 and out[3][0] < 0 and 0 <= out[2][1] < 5, str(out[2:]))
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
    check('nobody gets a discount on enemy strikes', not any(k.startswith('opening') or k == 'press' for k in sim.CFG))
def t_bypass():
    """the rule for packs a group walks past looked for the wrong label, so every pack on the map was fought"""
    j = calib.jobs(4, 11)[1]; one = lambda share: sim.run(sim.new(), j['team'], havoc.order('hm_cartel', 'renegade', calib.orders()[0]), 7, cfg=dict(bypass=[share, share]), maxt=20.)
    a, b = one(1.), one(0.); met = sum(a['spawned'].values()); check('packs off the path can be left alone, those on it never are', a['skipped'] > 5 and met > 20 and b['skipped'] == 0, '%d left alone and %d met when all outer ones are, %d when none' % (a['skipped'], met, b['skipped']))
def t_rhythm():
    """players swung without a pause, twice as often as real ones"""
    rt, g = arena(); rt.execute(STEP); r = rt.eval('''function() local u = W.players[1] u.policy = { melee = u.policy.melee, ranged = {} } u.role = "melee" u.health:set_unkillable(true) for i = 1, 2 do FOE("chaos_armored_infected", 1.6, i - 1.5) end local s, rest = 0, 0
      for i = 1, 3000 do if u.rest_until and W.t < u.rest_until then rest = rest + 1 end local alive = 0 for j = 1, #W.enemies do if HEALTH_ALIVE[W.enemies[j]] then alive = alive + 1 end end if alive < 2 then FOE("chaos_armored_infected", 1.6, 0.5) end STEP(0.05, true) end return u.stat.swings / 5, rest / 3000 end''')()
    check('melee comes in bursts', r[0] > 10 and 0.12 < r[1] < 0.85, 'swings %d in 30 s, resting %.0f%% of 150 s' % (r[0], 100 * r[1]))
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
def t_boss_shout():
    """a shout staggers bosses for the 2.5 s the game forces on whoever its blow does not move"""
    rt, g = arena(shouter()); rt.execute(STEP)
    r = rt.eval("""function() for i = 2, #W.players do W.players[i].gone = true end local u, o = W.players[1], {} u.health:set_unkillable(true)
      for i, b in ipairs({ "chaos_plague_ogryn", "chaos_beast_of_nurgle" }) do local e = FOE(b, 5) e.speed = 0 u.ability:set_ability_charges("combat_ability", 1) A.fire(u, u.combat, W.t) local best = 0
        for k = 1, 20 do u.pos.x, u.pos.y, e.pos.x, e.pos.y = 60, 0, 65, 0 STEP(0.1, true) if e.staggered_until then best = math.max(best, e.staggered_until - W.t) end end o[i] = best W.kill(e) W.sweep() end return o[1], o[2] end""")()
    check('the shout staggers bosses', min(r) > 1.8, '%.1f and %.1f s' % r)
def t_taunt():
    """shouts and taunts found no enemy at all: none was on the game's list of targets"""
    b = next(builds.from_community(p) for m in calib.teams() for p in m['players'] if p['class'] == 'ogryn' and 'ogryn_taunt_shout' in builds.from_community(p)['talents'])
    rt, g = arena(b); rt.execute(STEP)
    r = rt.eval("""function() for i = 3, #W.players do W.players[i].gone = true end local u, p = W.players[1], W.players[2] u.health:set_unkillable(true) p.health:set_unkillable(true) local L = {} local function near() u.pos.x, u.pos.y, p.pos.x, p.pos.y = 60, 0, 66, 0 end near()
      for i = 1, 6 do L[i] = Managers.state.minion_spawn:spawn_minion("chaos_ogryn_bulwark", Vector3(68, i - 3.5, 0), Quaternion.identity(), 2, { optional_aggro_state = "aggroed" }) end for i = 1, 20 do near() STEP(0.1) end
      local function on(q) local n = 0 for i = 1, 6 do if L[i].target == q then n = n + 1 end end return n end local before = on(u) u.ability:set_ability_charges("combat_ability", 1) A.fire(u, u.combat, W.t) for i = 1, 20 do near() STEP(0.1, true) end return before, on(u), L[1].buffs:has_buff_id("taunted") and 1 or 0 end""")()
    check('a taunt pulls enemies off a friend', r[1] >= 4 and r[1] > r[0], '%d of 6 on the Ogryn before, %d after' % (r[0], r[1]))
def t_heal_order():
    """the station went to whoever had lost the most health; now to the last segment first, then to those who can take the least"""
    r = sim.new().eval("""function() local function P(c, hp, seg) return { build = { archetype = c }, health = { current_health_percent = function () return hp end, num_wounds = function () return seg end, max_wounds = function () return 3 end } } end
      local function who(...) local p, why = M.next_patient({ ... }) return p and p.build.archetype or "nobody" end
      return who(P("psyker", .5, 2), P("ogryn", 1, 1)), who(P("veteran", .3, 1), P("psyker", .9, 1)), who(P("ogryn", .2, 2), P("cryptic", .6, 2), P("veteran", .65, 2)), who(P("psyker", .9, 2), P("ogryn", .3, 2), P("adamant", .45, 2)), who(P("psyker", .8, 3), P("veteran", .9, 2), P("ogryn", .6, 3)) end""")()
    check('stations go by who needs it most', r == ('ogryn', 'psyker', 'veteran', 'adamant', 'nobody'), str(r))
def t_field_stops():
    """nets, flames and vomit went straight through the Psyker's dome"""
    rt, g = arena(); rt.execute(STEP)
    r = rt.eval("""function() for i = 2, #W.players do W.players[i].gone = true end local u = W.players[1] u.health:set_unkillable(true) local e = FOE("renegade_netgunner", 12) local open = E.field_edge(e, u) local a = T.special.psyker_force_field(Vector3(60, 0, 0), nil, nil, nil, u, "sphere") STEP(0.2) u.pos.x, u.pos.y, e.pos.x, e.pos.y = 60, 0, 72, 0
      local shut = E.field_edge(e, u) e.pos.x = 64 return open == nil, shut or -1, E.field_edge(e, u) == nil end""")()
    check('a dome stops what comes from outside, not from inside', r[0] and 5 < r[1] < 7 and r[2], str(r))
def t_leave():
    """a group left with a horde in tow; now only an ordinary trickle horde may follow"""
    rt, g = arena(); rt.execute(STEP)
    r = rt.eval("""function() local o = {} local function with(...) for i = 1, #W.enemies do W.kill(W.enemies[i]) end W.sweep() for _, b in ipairs({ ... }) do for i = 1, b[2] do Managers.state.minion_spawn:spawn_minion(b[1], Vector3(W.anchor.x - 6, i % 5 - 2, 0), Quaternion.identity(), 2, { optional_aggro_state = "aggroed" }) end end return M.safe_to_leave(W.anchor.x) and "go" or "stay" end
      return with({ "chaos_poxwalker", 8 }, { "chaos_ogryn_executor", 2 }), with({ "chaos_poxwalker", 20 }), with({ "chaos_poxwalker", 6 }, { "renegade_berzerker", 4 }), with({ "chaos_poxwalker", 6 }, { "renegade_gunner", 2 }), with({ "chaos_plague_ogryn", 1 }), with({ "renegade_netgunner", 1 }) end""")()
    check('only a trickle horde is left behind', r == ('go', 'stay', 'stay', 'go', 'stay', 'stay'), str(r))
def t_rounds():
    """med crate, a station left behind, the rescue point and the objective, staged one after the other in half a minute of a real mission"""
    j = calib.jobs(1, 3, coordination=3.)[0]; rt = sim.new()
    rt.execute("""M.probe_every, SEEN = 20, {} function STAGE(t, x) local P = W.players local function hurt(p, k) p.health:_set_permanent_damage(0) p.health:_set_damage(p.health:max_health() * k) end
      for i = 1, #P do if not P[i].gone then P[i].health:set_unkillable(true) end end
      if SEEN.back and not SEEN.dead then for i = #W.enemies, 1, -1 do W.kill(W.enemies[i]) end end      -- nobody walks back with enemies about: that is not what is asked here
      if not SEEN.crate then SEEN.crate = t W.hunch_until = t + 3 W.bag.medical_crate_pocketable = 1 hurt(P[1], .6) hurt(P[2], .6)
      elseif t > SEEN.crate + 4 and not SEEN.back then SEEN.had_crate, SEEN.healed = W.med ~= nil, P[1].stat.heal + P[2].stat.heal W.med = nil for i = 1, #P do hurt(P[i], 0) end for i = 1, #W.stations do W.stations[i].charges = 0 end
        SEEN.back, SEEN.x, W.stations[1].x, W.stations[1].charges, W.stations[1].order = t, x, math.max(1, x - 34), 1, true for i = 1, #P do if M.HEAL_ORDER[P[i].build.archetype] <= 4 then hurt(P[i], .6) SEEN.weak = true end end if not SEEN.weak then P[1].health:remove_wounds(P[1].health:num_wounds() - 1) end
      elseif SEEN.back and t > SEEN.back + 14 and not SEEN.dead then SEEN.used = W.stations[1].charges == 0 SEEN.dead = t W.level.beacons = { x + 10, x + 60, x + 200 } PL.die(P[4], t) P[4].respawn_at = t
      elseif SEEN.dead and t > SEEN.dead + 1 and not SEEN.work then SEEN.waits, SEEN.work = P[4].hogtied and P[4].pos.x - x or -1, t local a = W.arenas[W.next_arena] a.x = x W.start_arena(a)
      elseif SEEN.work and W.worker then SEEN.busy = true end end""")
    r = sim.run(rt, j['team'], j['order'], j['seed'], 3., maxt=32., probe=rt.globals().STAGE); s = rt.globals().SEEN
    check('a med crate heals who stands by it', s.had_crate and s.healed > 0, '%s, %.0f health' % (s.had_crate, s.healed or 0)); check('the group goes back for a charge', bool(s.used), str(s.used))
    check('the dead wait at the first rescue point more than 25 m ahead', 40 < (s.waits or 0) < 70, '%.0f m' % (s.waits or 0)); check('somebody is busy at the objective', bool(s.busy))
def t_ways():
    """on the real floor everybody gets round the walls to whomever he is after, and never leaves the ground"""
    rt = sim.new(); L = missions.level('hm_cartel'); rt.execute('W.level.length = %f' % L['length']); rt.globals().FL.load(*missions.floor('hm_cartel'))
    r = rt.eval("""function() math.randomseed(3) local got, off = 0, 0 for k = 1, 150 do local gx, gy = FL.near(20 + math.random() * (W.level.length - 40), (math.random() - .5) * 8) local x, y repeat x, y = gx + (math.random() - .5) * 60, (math.random() - .5) * 46 until x > 0 and x < W.level.length and FL.ok(x, y)
      local goal, o = { pos = { x = gx, y = gy } }, { pos = { x = x, y = y } } W.t = k * 100 for i = 1, 600 do W.t = W.t + 0.05 local p = o.pos local d = math.sqrt((p.x - gx) ^ 2 + (p.y - gy) ^ 2) if d < 1 then got = got + 1 break end
        local wx, wy = FL.way(o, gx, gy, goal) local l = math.max(.05, math.sqrt((wx - p.x) ^ 2 + (wy - p.y) ^ 2)) FL.put(p, p.x + (wx - p.x) / l * .2, p.y + (wy - p.y) / l * .2, 13) if not FL.ok(p.x, p.y) then off = off + 1 end end end FL.off() return got, off end""")()
    check('everybody finds the way round the walls', r[0] == 150 and r[1] == 0, '%d of 150, %d steps off the floor' % r)
def t_floor_fight():
    """on the real floor a horde gets to somebody in a room, finds its places round him and strikes"""
    rt, g = arena(); rt.execute(STEP); rt.execute('W.level.length = %f' % missions.level('hm_cartel')['length']); g.FL.load(*missions.floor('hm_cartel'))
    r = rt.eval("""function() local u = W.players[1] for i = 2, #W.players do W.players[i].gone = true end u.health:set_unkillable(true) local px, py = FL.near(160, 0) local L = {} local function hold() u.pos.x, u.pos.y = px, py end hold()
      for i = 1, 10 do local a = i / 10 * 6.283 L[i] = Managers.state.minion_spawn:spawn_minion("chaos_poxwalker", Vector3(px + math.cos(a) * 16, py + math.sin(a) * 16, 0), Quaternion.identity(), 2, { optional_aggro_state = "aggroed" }) end
      for k = 1, 120 do hold() STEP(0.1) end local n, off = 0, 0 for i = 1, 10 do if E.dist(L[i], u) < 2.6 then n = n + 1 end if not FL.ok(L[i].pos.x, L[i].pos.y) then off = off + 1 end end FL.off() return n, off, E.stats["landed unanswered unseen"] or 0 end""")()
    check('a horde fights on the real floor', r[0] >= 6 and r[1] == 0 and r[2] >= 20, '%d of 10 at him after 12 s, %d in a wall, %d blows' % r)
def t_real_floor():
    """a stretch of a mission on the real floor of three maps: the group fights its way on and nobody stands in a wall"""
    for m in ('hm_cartel', 'dm_stockpile', 'core_research'): _on_floor(m)
def _on_floor(m):
    j = calib.jobs(1, 3)[0]; rt = sim.new(); rt.execute("""M.probe_every, SEEN = 10, { off = 0, n = 0, idle = 0, longest = 0, best = 0, near = 0 } function STAGE(t, x) local function see(p, who) SEEN.n = SEEN.n + 1 if not FL.ok(p.x, p.y) then SEEN.off, SEEN.who = SEEN.off + 1, who .. string.format(" %.1f %.1f", p.x, p.y) end end
      for i = 1, #W.players do local p = W.players[i] if not p.gone then p.health:set_unkillable(true) see(p.pos, "player") end end for i = 1, #W.enemies do local e = W.enemies[i] if HEALTH_ALIVE[e] then see(e.pos, e.breed.name) if e.bb.perception.aggro_state == "aggroed" and math.abs(e.pos.x - x) < 20 then SEEN.near = t end end end
      if x > SEEN.best + 1 or t - SEEN.near < 1 then SEEN.best, SEEN.since = math.max(SEEN.best, x), t end SEEN.longest = math.max(SEEN.longest, t - (SEEN.since or t)) SEEN.x = x end""")
    r = sim.run(rt, j['team'], havoc.order(m, 'renegade', calib.orders()[0]), 5, maxt=130., probe=rt.globals().STAGE); s = rt.globals().SEEN; kills = sum(p['kills'] for p in r['players'])
    check(m + ': nobody stands in a wall', s.off == 0, '%d of %d, %s' % (s.off, s.n, s.who)); check(m + ': the group fights its way on', kills > 10 and s.x > 15 and s.longest < 25, '%d kills, %.0f m in 130 s, %.0f s at most without a step forward or an enemy near' % (kills, s.x, s.longest))      # how far depends on the hordes that come; standing about with nothing to fight does not
def t_friend():
    """whoever had just given a team-mate the syringe still had him as a target and struck at him"""
    rt, g = arena(); rt.execute(STEP); r = rt.eval("""function() local u, p = W.players[1], W.players[2] for i = 1, 2 do local e = FOE("chaos_newly_infected", 1.5 + i) e.health:set_unkillable(true) end p.gone = false p.pos.x, p.pos.y = 61, 1 P.wield(u, "slot_primary", W.t) STEP(1, true)
      local before, row = p.stat.damage_taken, u.row ~= nil for i = 1, 30 do u.target = p STEP(0.05, true) end return row, p.stat.damage_taken - before, u.stat.swings or 0 end""")()
    check('nobody strikes at the friend he has just helped', r[0] and r[1] == 0, str(r))
def t_fresh():
    """the three seconds of swinging went on counting between two fights: whoever met the next enemy struck once and took a break"""
    rt, g = arena(); rt.execute(STEP); r = rt.eval("""function() local u, short, rests = W.players[1], 0, 0 u.policy = { melee = u.policy.melee, ranged = {} } u.role = "melee" u.health:set_unkillable(true)
      for k = 1, 12 do u.burst, u.rest_until = nil, nil local first = FOE("chaos_ogryn_executor", 1.6) first.health:set_unkillable(true) for i = 1, 60 do STEP(0.05, true) if u.burst then break end end W.kill(first) W.sweep() STEP(5, true)      -- over after one blow
        local e = FOE("chaos_ogryn_executor", 1.6) e.health:set_unkillable(true) local n = u.stat.swings u.rest_until = nil local from = nil for i = 1, 160 do STEP(0.05, true) if not from and u.stat.swings > n then from = W.t end if from and u.rest_until and u.rest_until > W.t then rests = rests + 1 short = short + W.t - from break end end
        W.kill(e) W.sweep() STEP(1, true) end return short, rests end""")()
    check('a new fight starts with a fresh burst', r[1] >= 4 and r[0] / r[1] > 1.9, 'the first break after %.1f s of swinging on average, %d fights' % (r[0] / max(1, r[1]), r[1]))
def t_steps_up():
    """enemies without a place wait 4.5 m off and players backed off from any crowd, so both sides stood apart and only the Ogryn fought"""
    rt, g = arena(); rt.execute(STEP); r = rt.eval("""function() local u, l = W.players[1], W.players[2] local e = FOE("chaos_newly_infected", 4) l.gone, l.duty, l.side = false, "guard", 1 l.pos.x, l.pos.y = 61, 1 P.wield(u, "slot_primary", W.t)
      u.frail, u.in_cover, u.nearest, u.nearest_d, u.rest_until, W.anchor.fall_back = nil, nil, e, 4, nil, nil local was = u.build.archetype u.build.archetype = "veteran" local out = {}
      out[1] = A.steps_up(u, W.t) u.rest_until = W.t + 1 out[2] = A.steps_up(u, W.t) u.rest_until = nil l.pos.x = 45 out[3] = A.steps_up(u, W.t) u.build.archetype = "zealot" out[4] = A.steps_up(u, W.t) u.build.archetype = was return unpack(out) end""")()
    check('one steps up beside the front man, not past him, and not in a break', tuple(map(bool, r)) == (True, False, False, True), str(r))
def t_threat():
    """enemies did not care who hurt them, so every elite went for whoever stood nearest: the Ogryn got ten times the blows of the others"""
    rt, g = arena(); rt.execute(STEP); r = rt.eval("""function() local e = FOE("renegade_executor", 4) local a, b = W.players[1], W.players[2] b.gone = false a.pos.x, a.pos.y, b.pos.x, b.pos.y = 60, 0, 58, 3 e.speed = 0 e.bb.perception.lock_target = false for i = 1, 2 do W.players[i].health:set_unkillable(true) end
      local function who() return e.target == a and "near" or e.target == b and "far" or "nobody" end STEP(1) local first = who() local hurt = require("scripts/utilities/threat")
      local top = 0 for i = 1, 200 do e.perception:add_threat(b, 150, "ranged") top = math.max(top, e.perception:threat(b)) STEP(0.05) end local then_ = who() local before = e.perception:threat(b) STEP(1) return first, then_, top, before - e.perception:threat(b) end""")()
    check('an elite goes for whoever hurts it', r[0] == 'near' and r[1] == 'far' and r[2] == 10 and 4 < r[3] < 6, str(r))
def t_rings():
    """sleeping packs of the outer rings (25 to 75 m of walking) were put 8 to 24 m from the path, all of them on top of the group"""
    rt = sim.new(); L = missions.level('hm_cartel'); rt.execute('W.level.length = %f' % L['length']); rt.globals().FL.load(*missions.floor('hm_cartel'))
    r = rt.eval("""function() local n = { 0, 0, 0 } local bad = 0 for g = 1, 100 do for sub = 1, 3 do local c = GwNavSpawnPoints.get_triangle_count(nil, g, sub) if c > 0 then n[sub] = n[sub] + 1 local _, p = GwNavSpawnPoints.get_spawn_point_position(nil, nil, g, sub) if FL.sub(p.x, p.y) ~= sub then bad = bad + 1 end end end end return n[1], n[2], n[3], bad end""")()
    check('packs stand in the ring the game drew for them', r[0] > 90 and r[1] < r[0] and r[2] < r[1] and r[3] <= 6, str(r))
def t_grab_spread():
    """two hounds could go for the same player at once; in the game the second one looks for somebody else for a while"""
    rt, g = arena(); rt.execute(STEP); r = rt.eval("""function() for i = 2, #W.players do W.players[i].gone = true end local a, b = W.players[1], W.players[2] local I = a.ai_ext STEP(0.2) local before = I:attack_allowed("disabling") local e = FOE("chaos_hound", 20) b.gone = false STEP(0.6) return before, I:attack_allowed("disabling"), e.target == a end""")()
    check('a hound keeps the next grabber off its target', r[0] and r[2] and not r[1], str(r))
def t_back():
    """whoever was rescued still had his grenades"""
    rt, g = arena(); rt.execute(STEP); r = rt.eval("""function() local u, by for i = 1, #W.players do local p = W.players[i] if p.ability:uses_ability_charges("grenade_ability") and p.ability:max_ability_charges("grenade_ability") > 0 then u = p end end for i = 1, #W.players do if W.players[i] ~= u then by = W.players[i] end end
      STEP(0.2) PL.die(u, W.t) u.hogtied = true PL.rescue(u, by, W.t) return u.ability:remaining_ability_charges("grenade_ability") end""")()
    check('a rescued player has no grenades', r == 0, str(r))
def t_acts():
    """guns, snipers, grabbers and throwers rolled dice whether to act; in the game they act whenever their conditions hold"""
    for breed, d, what, least, most in (('renegade_sniper', 30, 'shot sniper', 4, 8), ('renegade_gunner', 15, 'shot renegade_gunner', 120, 400), ('renegade_grenadier', 18, 'grenade renegade_grenadier', 2, 6), ('cultist_grenadier', 18, 'grenade cultist_grenadier', 1, 3),
                                        ('cultist_flamer', 14, 'sprayed', 8, 60), ('renegade_netgunner', 12, 'net', 1, 2), ('chaos_hound', 14, 'pounce', 1, 3), ('cultist_mutant', 14, 'mutant grab', 2, 6), ('chaos_beast_of_nurgle', 9, 'sprayed', 5, 80), ('chaos_spawn', 8, 'spawn grab', 1, 3)):
        rt, g = arena(); rt.execute(STEP); n = rt.eval("""function(b, d, what) local s0 = E.stats[what] or 0 local e = FOE(b, d) e.health:set_unkillable(true) W.players[1].health:set_unkillable(true) STEP(20) return (E.stats[what] or 0) - s0 end""")(breed, d, what)
        check(breed + ' acts by the game\'s conditions', least <= n <= most, '%s %d times in 20 s' % (what, n))
def t_blade():
    """every weapon reached 2.1 m and its arc was guessed from the name of the animation; the game has the path of every swing on file"""
    rt, g = arena(); rt.execute(STEP); r = rt.eval("""function() local WT, u = require("scripts/settings/equipment/weapon_templates/weapon_templates"), W.players[1] local out = {}
      local function far(name, id, eye) return D.blade(WT[name], WT[name].actions[id], 1, -2, eye).far end
      out[1], out[2], out[3] = far("combatknife_p1_m1", "action_right_heavy", 1.65), far("powermaul_2h_p1_m1", "action_right_heavy", 1.65), far("ogryn_club_p1_m1", "action_right_light", 2.2)
      local s = D.blade(WT.powersword_p1_m1, WT.powersword_p1_m1.actions.action_right_heavy, 1, -2, 1.65) local side, back, second = 0, 0, 0
      for deg = -180, 175, 5 do local a = math.rad(deg) if D.touch(s, 2.2 * math.sin(a), 2.2 * math.cos(a), 0.25, 1.7) then if math.abs(deg) > 120 then back = back + 1 else side = side + 1 end end if D.touch(s, 4.6 * math.sin(a), 4.6 * math.cos(a), 0.25, 1.7) then second = second + 1 end end
      return out[1], out[2], out[3], side, back, second end""")()
    check('a knife reaches less far than a maul, an Ogryn furthest', 2.3 < r[0] < r[1] < r[2] < 5, str([round(x, 2) for x in r[:3]])); check('a wide swing takes what is ahead, not behind, and nothing out of reach', r[3] >= 20 and r[4] <= 6 and r[5] == 0, str(r[3:]))
def t_sections():
    """six made-up sections let four or five bosses and two patrols into a mission; the maps have three, with one boss each at most"""
    rt = _rt or sim.new(); g = rt.globals(); out = []
    for m in missions.played():
        L = missions.level(m); s = len({b[0] for b in L['bosses']}); spec = dict(seed=9, cfg=dict(sim.CFG), level=L, havoc_data=havoc.order(m, 'renegade', ('chaos_rituals', 'poxwalker_spewers')), mission=m, challenge=5, resistance=5, arenas=missions.arenas(m), players=[], coordination=0)
        sim.ground(g, m, spec['cfg']); g.W.new_mission(runtime.lua(rt, spec)); r = rt.eval('function() local mp, n = Managers.state.pacing._monster_pacing, 0 for _, x in ipairs(mp._monsters) do if x.spawn_type == "monsters" then n = n + 1 end end return n, #(mp._boss_patrols or {}), #W.spawners end')(); out.append((m, s, *r, len(L['doors'])))
    g.FL.off(); check('one boss a section at most, patrols only in what is left, real doors', all(b + p <= s and d == n and n > 20 for _, s, b, p, d, n in out), str(out))
def t_pool():
    """fire and gas had the wrong size and went through walls: Dreg gas 4.5 m instead of 7"""
    rt, g = arena(); m = 'hm_cartel'; sim.ground(g, m, sim.CFG)
    r = rt.eval("""function() local T1 = require("scripts/settings/liquid_area/liquid_area_templates") local out = {} for _, n in ipairs({ "renegade_grenadier_fire_grenade", "cultist_grenadier_gas" }) do local l = T.spawn_liquid(Vector3(400, 0, 0), T1[n], nil, nil) out[#out + 1] = l.radius out[#out + 1] = l.n / 4 local far, walled = 0, true for c in pairs(l.rank) do local x, y = FL.place(c) if not FL.ok(x, y) then walled = false end end out[#out + 1] = walled out[#out + 1] = T.in_pool(l, l.pos, W.t) out[#out + 1] = l.fills end return unpack(out) end""")(); g.FL.off()
    check('fire and gas as large as in the game, on floor only', abs(r[0] - 4.28) < .05 and abs(r[1] - 57.6) < 1 and abs(r[5] - 7.04) < .05 and abs(r[6] - 155.9) < 1 and r[2] and r[7] and r[3] and .4 < r[4] < .8, str([round(x, 2) for x in r]))
def t_grenade():
    """a grenadier's fire followed whoever it was meant for until it left his hand; the game settles the place before the wind-up, beside him"""
    rt, g = arena(); rt.execute(STEP); r = rt.eval("""function() local e = FOE("renegade_grenadier", 16) local u, at, far, n = W.players[1], nil, 0, 0 u.health:set_unkillable(true) local x0
      for i = 1, 400 do STEP(0.05) if e.state == "throw" and not at then at, x0 = e.throw_at, { u.pos.x, u.pos.y } u.pos.y = u.pos.y + 9 end if at then for _, l in ipairs(T.list) do if l.thing == "liquid" then return math.sqrt((at.x - x0[1]) ^ 2 + (at.y - x0[2]) ^ 2), math.sqrt((l.pos.x - at.x) ^ 2 + (l.pos.y - at.y) ^ 2), T.in_pool(l, u.pos, W.t) end end end end return -1, -1, true end""")()
    check('a grenade lands where it was aimed before the wind-up, beside the target', .9 <= r[0] <= 2.7 and 0 <= r[1] < .3 and not r[2], str(r))
def t_pickups():
    """a grenade box gave one grenade and a healing stimm no health at all"""
    rt, g = arena(); rt.execute(STEP); r = rt.eval("""function() FOE("chaos_armored_infected", 90) for i = 1, #W.players do W.players[i].gone = false end local u for i = 1, #W.players do local p = W.players[i] if p.blitz and p.ability:max_ability_charges("grenade_ability") > 1 then u = u or p end end if not u then return true, 1, 1 end
      for i = 1, #W.players do if W.players[i] ~= u then W.players[i].gone = true end end u.ability:set_ability_charges("grenade_ability", 0) W.bag, W.next_supply, W.anchor.x = { syringe_corruption_pocketable = 1 }, 1, u.pos.x W.supplies, W.stations = { { x = u.pos.x, name = "small_grenade", found = true } }, {}
      u.health:_set_damage(u.health:max_health() * 0.8) local before = u.health:current_health_percent() M.supplies(W.t, true) STEP(1) return u.ability:remaining_ability_charges("grenade_ability") == u.ability:max_ability_charges("grenade_ability"), before, u.health:current_health_percent() end""")()
    check('a grenade box fills up, a healing stimm heals half', r[0] and (r[1] == 1 or r[2] >= .5), str(r))
def t_moves_on():
    """a group that keeps its places well stood still for good once nothing was near: the Ogryn went by the others and the others by him"""
    t = next(m for m in calib.teams() if {'ogryn', 'psyker', 'veteran'} <= {p['class'] for p in m['players']}); out = []
    for z in (0., 1.5):
        team = [dict(builds.from_community(p), handling=0., awareness=0., listening=z) for p in t['players']]; rt = sim.new()
        rt.execute("M.probe_every = 2 function STAGE(t, x) for i = 1, #W.enemies do local e = W.enemies[i] if HEALTH_ALIVE[e] then e.blown = true W.kill(e) end end W.sweep() T.list = {} end")
        r = sim.run(rt, team, havoc.order('cm_habs', 'renegade', calib.orders()[0]), 5, coordination=z, maxt=40., probe=rt.globals().STAGE); out.append(round(r['x']))
    check('a group walks on when nothing is near, also one that keeps its places', min(out) > 100, '%s m in 40 s' % out)
def t_legs():
    """several wishes to walk added up to three times walking speed; going backwards and swinging cost no speed"""
    rt, g = arena(); rt.execute(STEP)
    r = rt.eval("""function() local e = FOE("chaos_plague_ogryn", 12) local u = W.players[1] e.kind = "passive" u.policy = nil STEP(1) local real, top, n, far = A.think, 0, 0, 0
      local old for i = 1, 120 do W.t = W.t + 0.05 u.strafe_until, u.strafe_side, u.target, u.nearest, u.nearest_d = W.t + 1, 1, e, e, 3 u.pos.x, u.pos.y = 60, 0 u.cs.state_name, u.busy_until, u.in_fire, u.flee, u.cover_until, u.boss = "walking", 0, nil, nil, nil, nil
        A.move(u, W.t, 0.05) local v = math.sqrt((u.pos.x - 60) ^ 2 + u.pos.y ^ 2) / 0.05 top = math.max(top, v) end
      u.face_x, u.face_y = 1, 0 u.mx, u.my, u.top = -1, 0, 4 A.legs(u, W.t, 0.05, false, 4) local free = math.sqrt(u.mx ^ 2 + u.my ^ 2) / 0.05 u.blocking, u.mx, u.my = W.t + 1, -1, 0 A.legs(u, W.t, 0.05, false, 4) local back = math.sqrt(u.mx ^ 2 + u.my ^ 2) / 0.05 u.mx, u.my = 1, 0 A.legs(u, W.t, 0.05, false, 4) return top, back, math.sqrt(u.mx ^ 2 + u.my ^ 2) / 0.05, free end""")()
    check('nobody walks faster than they can, and only half as fast backwards', r[0] < 7 and abs(r[1] / r[2] - .5) < .02 and r[3] == 4, 'top %.1f m/s, backwards %.1f, ahead %.1f, turned round %.1f' % tuple(r))
def t_hands():
    """a button held down was pressed again and ignored, for 1.7 s at a time and over and over: a Veteran lost 40% of his time at the lasgun to it"""
    j = calib.jobs(60, 131, skill=.5, coordination=.5, maps=['hm_cartel', 'dm_stockpile', 'core_research'])[1]; rt = sim.new()
    rt.execute("""LOST, ALL = 0, 0 M.probe_every = 1 local st = {} function STAGE(t) for i = 1, 4 do local u = W.players[i] if not (u.gone or u.downed or u.disabled) then ALL = ALL + 0.05 local q = u.input.q.weapon_action local s = st[u] or {} st[u] = s
      if q and q == s.q and u.pressed_at == s.p then s.n = s.n + 1 if s.n > 32 then LOST = LOST + 0.05 * (s.n == 33 and 33 or 1) end else s.q, s.p, s.n = q, u.pressed_at, 0 end end end end""")
    sim.run(rt, j['team'], j['order'], j['seed'], coordination=.5, maxt=30., probe=rt.globals().STAGE); lost, whole = rt.globals().LOST, rt.globals().ALL
    check('no button is held against a weapon that ignores it', lost < .05 * whole, '%.1f of %.0f s' % (lost, whole))
def t_own_eyes():
    """the distance to an enemy was kept on the enemy: another player's look at it changed whom one struck, though nobody had moved (found by Codex)"""
    rt, g = arena(); rt.execute(STEP)
    r = rt.eval("""function() local e = FOE("chaos_poxwalker", 2) e.speed = 0 local u, o = W.players[1], W.players[2] e.bb.perception.aggro_state = "aggroed" u.slot = "slot_primary" A.look(u, W.t) local before = A.melee_target(u) == e o.gone = nil HEALTH_ALIVE[o] = true o.pos.x, o.pos.y = 60 + 2 + 5.5, 0 A.look(o, W.t) return before, A.melee_target(u) == e, A.melee_target(o) == nil end""")()
    check('everybody goes by his own distances', all(r), str(tuple(r)))
def t_lets_go():
    """a revive once begun went on from 20 metres away (found by Codex)"""
    rt, g = arena(); rt.execute(STEP)
    r = rt.eval("""function() W.cfg.press = { melee = 0 } local out = {} for _, far in ipairs({ 0, 20 }) do local u, p = W.players[1], W.players[2] for i = 1, 4 do W.players[i].gone = i > 2 end u.pos.x, u.pos.y, p.pos.x, p.pos.y = 60, 0, 61, 0 u.combat, u.lifts = nil, false
      p.ud:write_component("knocked_down_state_input").knock_down = true STEP(0.1) u.helping, u.goal = p, p u.using = { kind = "revive", who = p, ends = W.t + 3 } u.pos.x = 60 - far M.help(0.05, W.t, true) out[#out + 1] = u.using ~= nil u.using, u.helping = nil, nil if p.downed then PL.get_up(p, W.t) end STEP(0.2) end return out end""")()
    check('a revive ends when one walks away', r[1] is True and r[2] is False, str(list(r.values())))
def t_out_of_fire():
    """somebody in the very middle of a pool never took the first step out of it, and one who was helping stayed in it (both found by Codex)"""
    rt, g = arena(); rt.execute(STEP)
    r = rt.eval("""function() local out = {} local L = require("scripts/settings/liquid_area/liquid_area_templates") for _, help in ipairs({ false, true }) do local u, p = W.players[1], W.players[2] for i = 1, 4 do W.players[i].gone = i > 2 or i == 2 and not help or nil end T.list = {} u.pos.x, u.pos.y, p.pos.x, p.pos.y = 60, 0, 61, 0 u.combat, u.lifts = nil, false
      if help then p.ud:write_component("knocked_down_state_input").knock_down = true end T.spawn_liquid(Vector3(60, 0, 0), L.renegade_grenadier_fire_grenade, nil, nil, 40) STEP(2) u.health:_set_damage(0) u.pos.x, u.pos.y = 60, 0
      if help then u.helping, u.goal, u.using = p, p, { kind = "revive", who = p, ends = W.t + 9 } end local n = 0 for i = 1, 40 do u.in_fire = T.fire_at(u.pos) if not u.in_fire then break end n = i A.move(u, W.t, 0.05) W.t = W.t + 0.05 end out[#out + 1] = n * 0.05 if p.downed then PL.get_up(p, W.t) end u.helping, u.using = nil, nil end return out end""".replace("STEP(2)", "W.t = W.t + 4"))()
    check('everybody finds the way out of a fire', max(r.values()) < 1.8, '%s s' % [round(x, 2) for x in r.values()])
def t_dropped_order():
    """a gun whose target was given up went on firing at whoever was looked at next; a sprint refused every shot (both found by Codex)"""
    rt, g = arena(); rt.execute(STEP)
    r = rt.eval("""function() local u for i = 1, 4 do local p = W.players[i] if p.build.archetype == "veteran" then u = p end end for i = 1, 4 do W.players[i].gone = W.players[i] ~= u HEALTH_ALIVE[W.players[i]] = W.players[i] == u and true or nil end u.pos.x, u.pos.y = 60, 0
      local e = Managers.state.minion_spawn:spawn_minion("renegade_gunner", Vector3(90, 0, 0), Quaternion.identity(), 2, { optional_aggro_state = "aggroed" }) e.speed, e.gun = 0, nil local n = u.stat.shots STEP(6, true) return u.stat.shots - n, u.build.ranged.template end""")()
    check('one who runs at a gunner still shoots', r[0] >= 2, '%d shots in 6 s, %s' % tuple(r))
def t_fire_for_all():
    """gunmen's fire spared the horde walking through it, and whoever struck a burnt enemy next got the credit for the burns (both found by Codex)"""
    rt, g = arena(); rt.execute(STEP)
    r = rt.eval("""function() local L = require("scripts/settings/liquid_area/liquid_area_templates") local Attack = require("scripts/utilities/attack/attack") T.list = {} local u = W.players[1] u.pos.x, u.pos.y = 40, 0
      local by = FOE("renegade_grenadier", 30) local a, b = FOE("chaos_newly_infected", 0), FOE("chaos_newly_infected", 12) for _, e in ipairs({ by, a, b }) do e.speed, e.kind = 0, "passive" end u.pos.x = 40 T.spawn_liquid(Vector3(a.pos.x, a.pos.y, 0), L.renegade_grenadier_fire_grenade, nil, by, 55)
      STEP(1.2) local burnt, other = a.health:max_health() - a.health:current_health(), b.health:max_health() - b.health:current_health() local seen = a.hp_seen == a.health:current_health() T.list = {} T.spawn_liquid(Vector3(u.pos.x, 0, 0), L.renegade_grenadier_fire_grenade, nil, by, 55) W.t = W.t + 3
      W.systems.liquid_area_system:externally_clear_liquid(Vector3(u.pos.x + 3, 0, 0), 1, 0, W.side_system.side_by_unit[u], { "enemy" }) local out = { burnt, other, seen, T.fire_at({ x = u.pos.x + 3, y = 0 }) == nil, T.fire_at({ x = u.pos.x, y = 0 }) ~= nil } T.list = {} return out end""")()
    check('fire burns whoever stands in it, and its harm is nobody else\'s merit', r[1] > 0 and r[2] == 0 and r[3], str(list(r.values())[:3])); check('clearing a pool clears only what it reaches', r[4] and r[5])
def t_out_of_breath():
    """stamina came back in the middle of a sprint once it had run out, a shove went on after the gun had been drawn, and a way out of one fire ended in the next (all found by Codex)"""
    rt, g = arena(); rt.execute(STEP)
    r = rt.eval("""function() local u = W.players[1] for i = 2, 4 do W.players[i].gone = true end u.pos.x, u.pos.y, W.anchor.x = 60, 0, 60 u.policy, u.target, u.nearest = nil, nil, nil local far = { x = 200, y = 0 } local st = u.ud:write_component("stamina") local low, first, last = 1, nil, nil
      for i = 1, 300 do W.t = W.t + 0.05 u.flee, u.flee_from, u.near, u.nnear, u.nearest_d, u.close = W.t + 1, { x = u.pos.x - 5, y = 0 }, {}, 0, 99, 0 local x = u.pos.x A.move(u, W.t, 0.05) require("scripts/utilities/attack/stamina").update(W.t, 0.05, st, u.archetype.stamina, u, 0) local v = (u.pos.x - x) / 0.05 first = math.max(first or 0, v) last = v if i > 200 then low = math.min(low, st.current_fraction) end u.pos.x, u.pos.y = 60, 0 end
      return first, last, st.current_fraction, u.ud:read_component("sprint_character_state").is_sprinting end""")()
    check('who is out of breath runs slower and gets no stamina back', r[0] > r[1] > 4 and r[2] <= 0 and r[3], '%.1f m/s, then %.1f, stamina %.2f' % r[:3])
def t_answers():
    """a dodge made just to keep moving closed the window of the overhead that followed, and a sidestep stayed within a flurry: half of all health lost went to Crushers, though the blow had been seen"""
    rt, g = arena(); rt.execute(STEP)
    duel = rt.eval("""function(who, breed, secs) for i = 1, 4 do W.players[i].gone = i ~= who HEALTH_ALIVE[W.players[i]] = i == who and true or nil end for i = #W.enemies, 1, -1 do W.kill(W.enemies[i]) end W.sweep() T.list = {} local u = W.players[who] u.sk.position, u.pos.x, u.pos.y, u.arc, W.anchor.x = 0, 60, 0, nil, 60
      local e = Managers.state.minion_spawn:spawn_minion(breed, Vector3(64, 0, 0), Quaternion.identity(), 2, { optional_aggro_state = "aggroed", optional_target_unit = u }) e.health:set_unkillable(true) E.stats = {}
      for i = 1, secs * 20 do u.health:_set_damage(0) u.health:_set_permanent_damage(0) STEP(0.05, true) if u.downed then PL.get_up(u, W.t) end end W.kill(e) W.sweep() local l, n = 0, 0 for k, v in pairs(E.stats) do if k:find("^landed answered") then l = l + v n = n + v elseif k:find("^avoided answered") then n = n + v end end return l, n end""")
    out = {}
    for breed in ('chaos_ogryn_executor', 'cultist_berzerker', 'chaos_ogryn_bulwark'):
        R = [duel(w, breed, 25.) for w in (1, 2, 3)]; out[breed] = (sum(r[0] for r in R), sum(r[1] for r in R))
    check('a blow that was answered seldom lands', all(n > 8 and l <= (.5 if b == 'cultist_berzerker' else .15) * n for b, (l, n) in out.items())      , str(out))      # a Rager who cannot be killed wears out everybody's dodges
def t_shelter():
    """cover made one invisible to shooters wherever one stood, in the open too: on real floor it is a place behind a wall, or there is none"""
    rt, g = arena(); rt.execute(STEP); out = []
    for wall in (False, True):
        try:
            # 121 x 41 cells of half a metre; the wall: one metre thick and six wide, eight metres in front of the shooter
            cells = [[0 if wall and 84 <= i <= 86 and 14 <= j <= 26 else 128 for j in range(41)] for i in range(301)]; kind = [[2 if c == 0 else 40 for c in row] for row in cells]
            g.FL.load(301, 41, bytes(c for row in cells for c in row), bytes(c for row in kind for c in row))
            out.append(rt.eval("""function() for i = 1, 4 do W.players[i].gone = i > 1 end local u = W.players[1] u.pos.x, u.pos.y = 40, 0 local e = Managers.state.minion_spawn:spawn_minion("renegade_gunner", Vector3(55, 0, 0), Quaternion.identity(), 2, { optional_aggro_state = "aggroed" }) e.pos.x, e.pos.y = 55, 0 e.target = u local s = A.shelter(u, e) if not s then return false end return FL.sight(e.pos.x, e.pos.y, s.x, s.y) == false and math.sqrt((s.x - 40) ^ 2 + s.y ^ 2) or -1 end""")())
        finally: g.FL.off()
    check('cover is a place behind a wall', out[0] is False and out[1] and 0 < out[1] <= 6, str(out))
def t_bystander():
    """an overhead strikes everybody in its way, but only the one it was meant for saw it: a third of all lost health was taken by whoever stood next to him"""
    rt, g = arena(); rt.execute(STEP)
    r = rt.eval("""function() local function put() for i = 1, 4 do W.players[i].gone = i > 2 or nil W.players[i].incoming = {} end local u, p = W.players[1], W.players[2] u.pos.x, u.pos.y, p.pos.x, p.pos.y = 60, 0, 60.3, 0.8 return u, p end
      local u, p = put() local e = Managers.state.minion_spawn:spawn_minion("chaos_ogryn_executor", Vector3(62.5, 0, 0), Quaternion.identity(), 2, { optional_aggro_state = "aggroed" }) e.target = u local m for _, x in ipairs(e.moves.stand) do if x.name == "melee_attack_cleave" then m = x end end
      E.start_attack(e, m, u, W.t) local warned = #p.incoming local behind = W.players[3] behind.gone, behind.pos.x, behind.pos.y, behind.incoming = nil, 66, 0, {} E.end_attack(e) E.start_attack(e, m, u, W.t) return #u.incoming > 0, warned, #behind.incoming end""")()
    check('whoever stands beside the target sees an overhead coming', r[0] and r[1] == 1 and r[2] == 0, str(tuple(r)))
def t_burster():
    """with a gun in his hands nobody ever shoved a burster, and it is faster than anybody runs: nearly every one of them hit somebody"""
    rt, g = arena(); rt.execute(STEP)
    r = rt.eval("""function() local hit, n = 0, 0 for round = 1, 12 do for i = 1, 4 do W.players[i].gone = i > 1 or nil end for i = #W.enemies, 1, -1 do W.enemies[i].blown = true W.kill(W.enemies[i]) end W.sweep() T.list = {} local u = W.players[1] u.health:_set_damage(0) u.health:_set_permanent_damage(0) if u.downed then PL.get_up(u, W.t) end STEP(3)
      u.pos.x, u.pos.y, W.anchor.x, u.sk.avoid_blast, u.stat.shots = 60, 0, 60, 1, 0 P.wield(u, "slot_secondary", W.t) u.row, u.flee, u.incoming = nil, nil, {} u.ud:write_component("stamina").current_fraction = 1 local b4 = u.stat.damage_taken + u.stat.toughness_taken
      local e = Managers.state.minion_spawn:spawn_minion("chaos_poxwalker_bomber", Vector3(68, 0, 0), Quaternion.identity(), 2, { optional_aggro_state = "aggroed", optional_target_unit = u }) e.target = u e.health:set_unkillable(true) for i = 1, 120 do STEP(0.05, true) if e.blown then break end end n = n + 1 if u.stat.damage_taken + u.stat.toughness_taken > b4 + 40 then hit = hit + 1 end end return hit, n, E.stats["burster shoved"] or 0 end""")()
    check('one who is after him is shoved, also by somebody with a gun', r[2] >= 6 and r[0] <= 4, '%d of %d hit him hard, %d shoved' % tuple(r))
def t_off_the_boss():
    """a Psyker with his staff and a Veteran with his gun stood two metres in front of a boss"""
    rt, g = arena(); rt.execute(STEP)
    r = rt.eval("""function() local out = {} for w = 1, 4 do local u = W.players[w] if u.caster then for i = 1, 4 do W.players[i].gone = i ~= w or nil HEALTH_ALIVE[W.players[i]] = i == w and true or nil end for i = #W.enemies, 1, -1 do W.kill(W.enemies[i]) end W.sweep() u.pos.x, u.pos.y, W.anchor.x = 60, 0, 60
      local e = Managers.state.minion_spawn:spawn_minion("chaos_plague_ogryn", Vector3(63, 0, 0), Quaternion.identity(), 2, { optional_aggro_state = "aggroed" }) e.speed, e.charge_ready = 0, math.huge e.health:set_unkillable(true) P.wield(u, "slot_secondary", W.t) local near = 0 for i = 1, 160 do u.health:_set_damage(0) u.health:_set_permanent_damage(0) STEP(0.05, true) if i > 60 and E.dist(u, e) < 4.5 then near = near + 1 end end out[#out + 1] = near / 100 out[#out + 1] = E.dist(u, e) end end return out end""")()
    check('a staff keeps its distance from a boss', r[1] < .15, '%.0f%% of the time within 4.5 m, %.1f m in the end' % (100 * r[1], r[2]))
def t_pairs():
    """both builds of a comparison play the same missions with the same team-mates"""
    b = calib.jobs(1, 1)[0]['team'][0]; J = compare.jobs([b, dict(b, name='other')], 6, seed=3); A, B = J[::2], J[1::2]
    check('comparisons are paired', all(x['order'] == y['order'] and x['seed'] == y['seed'] and x['team'][1:] == y['team'][1:] for x, y in zip(A, B)) and len({x['seed'] for x in A}) == 6)
    M = {p['archetype']: p for m in calib.teams()[:80] for p in map(builds.from_community, m['players'])}; z, v, p = M['zealot'], M['veteran'], M['psyker']      # builds of different classes used to get different team-mates (found by Codex)
    J = compare.jobs([z, v], 40, seed=1); A, B = J[::2], J[1::2]; K = compare.jobs([z, v], 2, seed=1, mates=[z, v, p])
    check('also when the builds are of different classes', all(x['team'][1:] == y['team'][1:] for x, y in zip(A, B)) and all([q['archetype'] for q in x['team'][1:]] == ['zealot', 'veteran', 'psyker'] for x in K))
if __name__ == '__main__':
    t0 = time.time(); T = {k[2:]: v for k, v in globals().items() if k.startswith('t_')}
    for n in sys.argv[1:] or T:
        try: T[n]()
        except Exception as e: check(n, False, 'ERROR ' + ' / '.join(str(e).split('\n')[:4])[:500])
    print('%d failed, %.0f s' % (bad, time.time() - t0)); sys.exit(bool(bad))
