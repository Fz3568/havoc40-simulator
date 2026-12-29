"""Runs the spawner with the stage-1 team and compares spawn counts with logged runs."""
import sys, time, json, glob, os
from . import runtime, missions, havoc, paths
CFG = dict(dt=.1, side_room_share=.5, event_spawners=[3, 6], event_spawner_dist=[8, 22], spawner_spacing=14, spawner_density=.6, monster_sections=6,
           team_dps=3700, aggro_range=22, travel_speed=2.2, hold_threat=6, work_threat=1e9)
def run(rt, data, seed, cfg=None, maxt=3600.):
    o = havoc.parse(data); c = dict(CFG, **(cfg or {}))
    spec = dict(seed=seed, cfg=c, level=missions.level(o['mission']), havoc_data=data, mission=o['mission'], challenge=o['challenge'], resistance=o['resistance'], arenas=missions.arenas(o['mission']))
    W = rt.globals().W
    W.new_mission(runtime.lua(rt, spec)); t = W.run_lite(maxt)
    return dict(duration=t, spawned=runtime.py(W.spawned), killed=runtime.py(W.killed), by_source=runtime.py(W.by_source))
