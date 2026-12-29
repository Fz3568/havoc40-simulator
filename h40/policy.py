"""Bench results per build (what its weapons can do), cached on disk because every mission with the build needs them."""
import hashlib, json, os
from . import runtime, missions, havoc, paths
CACHE = paths.POLICY
FILES = ('world.lua', 'player.lua', 'combat.lua', 'fast.lua', 'driver.lua', 'things.lua', 'enemies.lua', 'players.lua', 'policy.lua')
BENCH = 10                                                # raise when a change alters what weapons do in the bench
def version(): return 'v%d' % BENCH
def key(b): return hashlib.sha1(json.dumps({k: b.get(k) for k in ('archetype', 'talents', 'melee', 'ranged', 'curios', 'skill_values')}, sort_keys=True).encode()).hexdigest()[:16]
CFG = dict(side_room_share=.5, event_spawners=[3, 6], event_spawner_dist=[8, 22], spawner_spacing=1e9, spawner_density=0, monster_sections=1, aggro_range=22)
def bench_world(rt):
    o = 'hm_cartel'
    rt.globals().W.new_mission(runtime.lua(rt, dict(seed=7, cfg=CFG, level=missions.level(o), havoc_data=havoc.order(o), mission=o, challenge=5, resistance=5, arenas=[], players=[])))
def path(b): return f'{CACHE}/{key(b)}_{version()}.json'
def cached(b): return os.path.exists(path(b))
def bench(rt, build, use_cache=True):
    f = path(build)
    if use_cache and os.path.exists(f): return json.load(open(f))
    r = runtime.py(rt.globals().B.bench(runtime.lua(rt, build)))
    for g in ('melee', 'ranged', 'errors'):
        if not isinstance(r.get(g), list): r[g] = []
        for row in r[g]:
            if isinstance(row, dict):
                for k in ('prefix', 'loop'):
                    if not isinstance(row[k], list): row[k] = []
    if use_cache:
        os.makedirs(CACHE, exist_ok=True); json.dump(r, open(f + '.tmp%d' % os.getpid(), 'w')); os.replace(f + '.tmp%d' % os.getpid(), f)
    return r
