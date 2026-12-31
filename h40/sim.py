"""Runs whole Havoc 40 missions: four builds, three dials per player (handling, awareness, listening), an order, a seed."""
import time
from . import runtime, missions, havoc, policy
FILES = ('floor.lua', 'world.lua', 'player.lua', 'combat.lua', 'fast.lua', 'driver.lua', 'things.lua', 'slots.lua', 'enemies.lua', 'players.lua', 'policy.lua', 'agent.lua', 'areas.lua', 'uses.lua', 'mission.lua')
CFG = dict(dt=.05, side_room_share=.5, event_spawners=[3, 6], event_spawner_dist=[8, 22], spawner_spacing=14, spawner_density=.6, monster_sections=6, aggro_range=22,
           travel_speed=4.2, push_speed=3.6, opening_skill=0., opening_coord=0., hold_threat=12, work_threat=1e9, supply_found=.8, ammo_found=.45, station_charges=1.75, clutter=.65, clutter_floor=.2, floor=True, step_up=True, bypass=[.1, .2], press=dict(boss=.12, ranged=.25, sniper=.085, hazard=.13, grab=.4, blast=.2))
def new(): return runtime.new(*FILES)
def prepare(rt, builds):
    """adds the bench results (which attacks work best) to every build"""
    ready = False; out = []
    for b in builds:
        if 'policy' not in b:
            b = dict(b)
            f = policy.path(b)
            if not policy.cached(b) and not ready: policy.bench_world(rt); ready = True
            b['policy'] = policy.bench(rt, b)
        out.append(b)
    return out
def ground(g, mission, cfg):
    """the map's real floor (h40/floors.py). There is no way round it: a map without one is not played. cfg floor=False is an empty field, for tests only"""
    if not cfg.get('floor'): g.FL.off(); return
    d = missions.floor(mission)
    if not d: raise RuntimeError('the floor of %s has not been read: python -m h40.floors %s' % (mission, mission))
    g.FL.load(*d)
def run(rt, team, order, seed, coordination=0., cfg=None, maxt=3600., probe=None):
    """team: four builds, each optionally with 'handling', 'awareness' and 'listening' (standard scores). 'skill' sets the first two at once and
    coordination the third for everybody. Returns the scoreboard."""
    o = havoc.parse(order); c = dict(CFG, **(cfg or {})); rt.globals().FL.off(); team = prepare(rt, team); t0 = time.time()
    spec = dict(seed=seed, cfg=c, level=missions.level(o['mission']), havoc_data=order, mission=o['mission'], challenge=o['challenge'], resistance=o['resistance'], arenas=missions.arenas(o['mission']), players=team, coordination=coordination)
    g = rt.globals(); ground(g, o['mission'], c); g.W.new_mission(runtime.lua(rt, spec)); g.M.run(maxt, probe); g.FL.off()
    r = runtime.py(g.W.result); r['players'] = []
    for i in range(1, len(team) + 1):
        u = g.W.players[i]; s = runtime.py(u.stat); s['cls'] = team[i - 1]['archetype']; s['ammo'] = g.A.ammo_left(u)[0]; s['down_log'] = runtime.py(u.down_log); s['taken_by'] = runtime.py(u.taken_by); r['players'].append(s)
    r['spawned'] = runtime.py(g.W.spawned); sk = runtime.py(g.W.skipped); r['skipped'] = sum(sk.values()) if isinstance(sk, dict) else 0; r['ammo_taken'] = g.W.ammo_taken or 0; r['spawned'] = {k: v - (sk.get(k, 0) if isinstance(sk, dict) else 0) for k, v in r['spawned'].items()} if isinstance(r['spawned'], dict) else {}; r['killed'] = runtime.py(g.W.killed); r['events'] = runtime.py(g.E.stats); r['disables'] = runtime.py(g.PL.log_disable); r['coverage'] = runtime.py(g.COVERAGE); r['wall'] = time.time() - t0
    return r
