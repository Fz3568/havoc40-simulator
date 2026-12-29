"""Regression checks. Each block is independent:  py -3.13 -E tests/test_core.py [orders|spawner|builds|damage]   (no argument = all)"""
import os, sys, time
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__)))); sys.stdout.reconfigure(encoding='utf-8')
from h40 import builds, community, havoc, missions, playdata, runtime, spawntest
# stand-ins that are known to have no effect on results (sound, stats reporting, presentation)
HARMLESS = ('Color', 'player_fx', 'fx_system', 'component_system', 'Script.id_string_32', 'system:', 'outline_system', 'action_input', 'visual_loadout:equip', 'visual_loadout:unequip', 'visual_loadout:send_slot', 'Wwise.set_state', 'interactor', 'Actor.set_', 'minion_buff_owner', 'RuleDatabase',
            'Managers.state.unit_spawner.set_deletion_state', 'companion:despawn', 'attack_report', 'attack_intensity:set_damage_dealt', 'Unit.animation_find_variable', 'Managers.account')
bad = 0
def check(name, ok, detail=''):
    global bad
    bad += not ok; print('%-4s %s %s' % ('ok' if ok else 'FAIL', name, detail if not ok else ''))
def clean(rt, name):
    g = rt.globals()
    s = {k: v for k, v in g.STUBS.items() if not k.startswith(HARMLESS)}; check(name + ': no unexpected native stand-in used', not s, s)
    f = {x for x in g.FAILS.values() if 'impact_fx' not in x and 'same identifier' not in x}; check(name + ': no script errors logged', not f, f)
def spec(mission, data, seed, players=None):
    o = havoc.parse(data); d = dict(seed=seed, cfg=spawntest.CFG, level=missions.level(mission), havoc_data=data, mission=mission, challenge=5, resistance=5, arenas=missions.arenas(mission))
    if players is not None: d['players'] = players
    return d
def t_orders():
    rt = runtime.new(); L = rt.eval('NetworkLookup').havoc_modifiers; lv = {L[int(a)]: int(b) for a, b in (x.split('.') for x in havoc.MODIFIERS_40.split(':'))}
    want = dict(rt.eval('require("scripts/settings/havoc/havoc_modifier_config")')[40].items()); check('rank-40 modifier string equals the game\'s own rank-40 table', lv == want, (lv, want))
    logged = {havoc.parse(r['havoc'])['modifiers'] for r in playdata.scoreboards() if r['havoc']}; check('logged orders carry the same modifiers', all(sorted(x.split(':')) == sorted(havoc.MODIFIERS_40.split(':')) for x in logged))
def t_spawner():
    rt = runtime.new('world.lua', 'team_lite.lua'); mu = list(havoc.MUTATORS); a = None
    for i, m in enumerate(missions.HAVOC_MAPS):
        d = havoc.order(m, havoc.FACTIONS[i % 3], sorted({mu[i % 9], mu[(i * 2 + 4) % 9]}))
        try: r = spawntest.run(rt, d, i, maxt=1200.); ok = sum(r['spawned'].values()) > 500
        except Exception as e: ok, r = False, str(e)[:300]
        check('mission runs: ' + m, ok, r)
    d = havoc.order('hm_cartel', 'renegade', ['rotten_armor']); a, b = (spawntest.run(rt, d, 5, maxt=900.) for _ in range(2)); check('same seed gives the same mission', a['spawned'] == b['spawned'] and a['duration'] == b['duration'])
    c = spawntest.run(rt, d, 6, maxt=900.); check('another seed differs', a['spawned'] != c['spawned']); clean(rt, 'spawner')
LOAD = '''function(b)
  for _, u in ipairs(W.players) do ScriptUnit.remove_unit(u) end
  local u = P.new(1, b, Vector3(2, 0, 0))
  for i = 1, 3 do W.t = W.t + 0.1 C.tick_player(u, 0.1, W.t) end
  return u.health:max_health(), u.tough:max_toughness()
end'''
def t_builds():
    rt = runtime.new('world.lua', 'player.lua', 'combat.lua'); g = rt.globals(); s = runtime.lua(rt, spec('hm_cartel', havoc.order('hm_cartel'), 1, [])); g.W.new_mission(s); f = rt.eval(LOAD)
    P = [p for m in community.havoc40() for p in m['players'] if builds.usable(p)]; err = {}
    for p in P:
        try: f(runtime.lua(rt, builds.from_community(p)))
        except Exception as e: err.setdefault((p['class'], str(e).split('\n')[0][:140]), []).append(1)
    n = sum(map(len, err.values())); check('community builds load and tick: %d of %d' % (len(P) - n, len(P)), not n, {k: len(v) for k, v in err.items()})
    un = [k for k in g.UNKNOWN_ITEMS.keys() if 'items/weapons' not in k]; check('every talent, perk, blessing and curio id is known', not un, un[:10])
    tier = rt.eval('''function(b) local u = P.new(1, b, Vector3(2, 0, 0)) local n, z = 0, {} for _, x in ipairs(u.buffs._buffs) do local k = x:template_name() if k:find("weapon_trait") then n = n + 1 if not next(x._template_override_data) then z[#z + 1] = k end end end return n, table.concat(z, " ") end''')
    R = [tier(runtime.lua(rt, builds.from_community(p))) for p in P[:150]]; check('every blessing and perk carries its tier values', all(n > 0 and not z for n, z in R), [z for _, z in R if z][:3])
    q = next(builds.from_community(p) for p in P if p['class'] == 'ogryn' and builds.from_community(p)['curios']); on, off = (f(runtime.lua(rt, dict(q, curios=c)))[1] for c in (q['curios'], [])); check('curios change health or toughness', on != off or f(runtime.lua(rt, q))[0] != f(runtime.lua(rt, dict(q, curios=[])))[0], (on, off))
    hp, _ = f(runtime.lua(rt, dict(archetype='psyker', talents={}, melee=dict(template='forcesword_p1_m1'), ranged=dict(template='laspistol_p1_m1'), curios=[]))); check('bare human health at rank 40 is 98', round(hp) == 98, hp); clean(rt, 'builds')
def t_damage():
    rt = runtime.new('world.lua', 'player.lua', 'combat.lua'); g = rt.globals(); b = dict(archetype='cryptic', talents={}, melee=dict(template='powersword_p3_m1'), ranged=dict(template='phosphor_pistol_p1_m1'), curios=[])
    g.W.new_mission(runtime.lua(rt, spec('hm_cartel', havoc.order('hm_cartel', 'renegade'), 1, [b])))
    f = rt.eval('''function(breed, zone, crit) local u = W.players[1]
      local m = Managers.state.minion_spawn:spawn_minion(breed, Vector3(6,0,0), Quaternion.identity(), 2, { optional_aggro_state = "aggroed", optional_target_unit = u })
      local a = u.weapon_ext._weapons.slot_primary.weapon_template.actions.action_heavy_1
      u.action, u.action_name = a, "action_heavy_1"
      local h = m.health:max_health() local d = C.hit(u, m, a.damage_profile, { zone = zone, crit = crit }) return h, d, m.health:hit_mass() end''')
    for br, h in (('renegade_berzerker', 3750), ('chaos_ogryn_executor', 9750), ('renegade_executor', 5550), ('chaos_poxwalker', 487.5), ('chaos_armored_infected', 812.5)): check('rank-40 health of ' + br, abs(f(br, 'torso', False)[0] - h) < 1, f(br, 'torso', False)[0])
    check('poxwalker hit mass 4.05 (1.5 x 2.7)', abs(f('chaos_poxwalker', 'torso', False)[2] - 4.05) < .01); a, b, c = (f('renegade_berzerker', *x)[1] for x in (('torso', False), ('head', False), ('head', True))); check('torso < head < head crit', a < b < c, (a, b, c)); clean(rt, 'damage')
if __name__ == '__main__':
    t = time.time(); T = dict(orders=t_orders, spawner=t_spawner, builds=t_builds, damage=t_damage)
    for n in sys.argv[1:] or T: T[n]()
    print('%s in %.0f s' % ('%d FAILED' % bad if bad else 'all passed', time.time() - t)); sys.exit(bool(bad))
