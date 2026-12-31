"""Mission data for the simulator: real path lengths and bends, plus each mission's scripted objective waves.

The wave contents are the game's own terror events and run through the game's own terror-event manager. When they fire is
level-flow data that is not readable offline. ARENAS: (guessed path fraction, seconds of objective work, events); the real place comes from the
events' own spawners where they are known. The seconds are guessed too, but for what runs on a clock in the game's
objective templates: Silo Cluster's lift takes 118 s.
Names are the game's: random groups pick one of their events, as the level flow does.
"""
import base64, json, math, os, zlib
from functools import lru_cache
from . import paths

ARENAS = {
 'cm_archives': [(.45, 170, ['event_archives_basement_guards_a', 'cm_archives_basement_wave_1', 'cm_archives_basement_wave_2', 'cm_archives_basement_wave_3']), (.93, 230, ['cm_archives_absconditum_wave_1', 'cm_archives_absconditum_wave_1', 'cm_archives_absconditum_wave_2', 'event_scan_absconditum_final_escape'])],
 'cm_habs': [(.42, 190, ['cm_habs_scan_1', 'cm_habs_scan_1']), (.70, 40, ['cm_habs_hab_lobby_surprise']), (.90, 200, ['cm_habs_scan_2', 'cm_habs_scan_2', 'event_habs_escape'])],
 'cm_raid': [(.45, 170, ['event_raid_obscura_den_guards_left', 'cm_raid_wave_1', 'cm_raid_wave_2', 'cm_raid_wave_4']), (.92, 260, ['event_raid_endevent_guards_first_floor', 'cm_raid_endevent_floor_1', 'cm_raid_endevent_floor_2', 'cm_raid_endevent_floor_3', 'event_escape_guidance'])],
 'dm_forge': [(.45, 170, ['event_workers_hub_guards', 'dm_forge_survive_trickle', 'dm_forge_survive_trickle']), (.93, 260, ['dm_forge_demolition_corruptor_a', 'dm_forge_demolition_corruptor_b', 'dm_forge_demolition_corruptor_c', 'dm_forge_demolition_corruptor_d', 'event_foundry_finale'])],
 'dm_propaganda': [(.45, 180, ['event_dunes_start', 'event_dunes_wave_1', 'event_dunes_wave_2']), (.93, 240, ['dm_propaganda_demo_wave_1', 'dm_propaganda_demo_wave_2', 'event_demo_final'])],
 'dm_rise': [(.40, 170, ['dm_rise_lugging_a', 'dm_rise_lugging_a']), (.65, 100, ['dm_rise_hacking_a', 'dm_rise_hacking_b']), (.93, 220, ['dm_rise_demo_survival_a', 'demo_trickle_start_side_a', 'demo_trickle_end_side_a', 'escape_trickle_a_1'])],
 'dm_stockpile': [(.45, 118, ['dm_stockpile_mid_event_1', 'dm_stockpile_mid_event_2']), (.93, 240, ['dm_stockpile_demo_wave_1', 'dm_stockpile_demo_wave_2', 'event_demo_stockpile_horde_escape'])],
 'fm_armoury': [(.45, 170, ['event_gauntlet_armoury_guard', 'fm_armoury_gauntlet_wave_main', 'fm_armoury_gauntlet_wave_final']), (.93, 260, ['fm_armoury_fortification_wave_1', 'fm_armoury_fortification_wave_final'])],
 'fm_cargo': [(.45, 170, ['fm_cargo_hacking_wave_1', 'fm_cargo_hacking_wave_2']), (.93, 270, ['event_fortification_guard_a', 'fm_cargo_fortification_wave_1', 'fm_cargo_fortification_wave_1', 'fm_cargo_fortification_monsters', 'fm_cargo_fortification_wave_1'])],
 'fm_resurgence': [(.45, 190, ['fm_resurgence_wave_1', 'fm_resurgence_wave_2', 'fm_resurgence_wave_3', 'event_luggable_finale']), (.93, 270, ['event_traitor_base_guards', 'fm_resurgence_fort_wave_1', 'fm_resurgence_fort_wave_2', 'fm_resurgence_fort_wave_3', 'event_fort_finale'])],
 'hm_cartel': [(.45, 170, ['hm_cartel_scanning', 'hm_cartel_scanning', 'event_scanning_elevator_ambush']), (.93, 240, ['event_data_center_outside_guards', 'hm_cartel_hacking_first_protocol', 'event_data_center_reinforcements', 'hm_cartel_hacking_second_protocol', 'event_data_center_escape'])],
 'hm_complex': [(.45, 170, ['event_complex_midevent_guard', 'hm_complex_wave_1', 'hm_complex_wave_2', 'hm_complex_wave_2']), (.93, 240, ['event_complex_endevent_guard', 'hm_complex_hacking_wave_1', 'hm_complex_hacking_wave_1', 'hm_complex_hacking_wave_1'])],
 'hm_strain': [(.45, 170, ['event_surveillance_guards', 'hm_strain_survival_left', 'hm_strain_survival_right', 'event_survival_surveillance_elevator']), (.93, 240, ['event_fuel_depot_outside_guards', 'hm_strain_hacking_1', 'hm_strain_hacking_2', 'event_fuel_depot_escape'])],
 'km_enforcer': [(.45, 190, ['km_enforcer_wave_1', 'event_ascender_trickle_c']), (.95, 210, ['km_enforcer_kill_target'])],
 'km_station': [(.45, 180, ['event_hacking_transit_guard', 'km_station_hacking_wave_1', 'km_station_hacking_wave_2', 'km_station_hacking_wave_3']), (.95, 210, ['km_station_kill_target'])],
 'km_heresy': [(.45, 210, ['event_survive_heresy_trickle_a', 'fm_heresy_fort_wave_1', 'fm_heresy_fort_wave_3', 'fm_heresy_fort_wave_2']), (.95, 210, ['km_heresy_passive_guards', 'km_heresy_kill_target'])],
 'lm_cooling': [(.45, 180, ['event_hacking_cooling_outside_guards', 'lm_cooling_wave_1', 'lm_cooling_wave_2', 'lm_cooling_wave_3']), (.93, 250, ['event_reactor_outside_guards', 'lm_cooling_reactor_1', 'lm_cooling_reactor_2', 'lm_cooling_reactor_3', 'event_reactor_finale'])],
 'lm_rails': [(.45, 170, ['lm_rails_hacking_trickle_a', 'lm_rails_hacking_trickle_b', 'lm_rails_hacking_trickle_c']), (.93, 260, ['event_luggable_rails_outside_guards', 'lm_rails_luggable_wave_1', 'lm_rails_luggable_wave_2', 'lm_rails_luggable_wave_3'])],
 'lm_scavenge': [(.45, 180, ['event_elevator_scavenge', 'lm_scavenge_hacking_wave_1', 'lm_scavenge_hacking_wave_2']), (.93, 260, ['lm_scavenge_luggable_guards', 'lm_scavenge_luggable_wave_1', 'event_scavenge_escape_1', 'event_scavenge_escape_2'])],
 'core_research': [(.40, 180, ['core_research_mid_event_1', 'core_research_mid_event_2']), (.65, 120, ['core_research_ice_guards', 'core_research_ice_event']), (.93, 240, ['core_research_end_event_1', 'core_research_end_event_2', 'core_research_end_event_aux_gen'])],
}
HAVOC_MAPS = sorted(ARENAS)

def _dist(a, b): return math.dist(a, b)

@lru_cache(None)
def level(name):
    d = json.load(open(f'{paths.DATA}/levels/{name}.json'))
    segs = [s for s in d['main_path_segments'] if s.get('road_id') in (None, 1)]
    pts, segments = [], []
    for s in segs:                                       # resample each real segment every 2 m
        n = s['nodes']; run = [n[0]]; carry = 0.; length = 0.
        for a, b in zip(n, n[1:]):
            l = _dist(a, b); length += l
            if l <= 0: continue
            t = 2. - carry
            while t <= l:
                run.append([a[i] + (b[i] - a[i]) * t / l for i in range(3)]); t += 2.
            carry = (carry + l) % 2.
        segments.append(length); pts += [(p, len(segments)) for p in run[:-1] or run]
    total = sum(segments); m = int(total / 2) + 2; fwd = []
    pts = (pts + [pts[-1]] * m)[:m]
    for i in range(m):                                   # how far ahead the real path stays in view: chord leaves the path by < 4 m
        reach = 0
        for j in range(i + 1, min(m, i + 36)):
            if pts[j][1] != pts[i][1]: break
            a, b = pts[i][0], pts[j][0]; ab = [b[k] - a[k] for k in range(3)]; l2 = sum(x * x for x in ab) or 1e-9; ok = True
            for q in range(i + 1, j):
                p = pts[q][0]; u = max(0, min(1, sum((p[k] - a[k]) * ab[k] for k in range(3)) / l2))
                if _dist(p, [a[k] + ab[k] * u for k in range(3)]) > 4.: ok = False; break
            if not ok: break
            reach = (j - i) * 2
        fwd.append(reach)
    return dict(mission=name, length=total, segments=segments, sight_fwd=fwd, sight_back=fwd, points=[list(p) for p, _ in pts], stations=d.get('stations', []), beacons=d.get('beacons', []), spawners=d.get('spawners', {}), bosses=d.get('bosses', []), daemonhosts=d.get('daemonhosts', []), doors=d.get('doors', []), arenas=d.get('arenas', []))

@lru_cache(None)
def played():
    """the maps whose real floor has been read; only these are played"""
    return [m for m in HAVOC_MAPS if os.path.exists(f'{paths.DATA}/floors/{m}.json')]
@lru_cache(8)
def floor(name):
    """columns, rows, heights, info of the real floor (h40/floors.py), or None"""
    f = f'{paths.DATA}/floors/{name}.json'
    if not os.path.exists(f): return None
    d = json.load(open(f)); un = lambda k: zlib.decompress(base64.b64decode(d[k])); return d['n'], d['rows'], un('height'), un('info')
def arenas(name):
    """the objectives: where the spawners of their waves stand (h40.levels places), or the guessed share of the way for those without"""
    L = level(name); at = [x / L['length'] if x and x > .08 * L['length'] else a for x, (a, _, _) in zip(L['arenas'] or [None] * 9, ARENAS[name])]
    order = sorted(zip(at, ARENAS[name]), key=lambda t: t[0])   # as they come along the path
    return [dict(at=min(.97, a), duration=d, events=e, name='%s_%d' % (name, i + 1)) for i, (a, (_, d, e)) in enumerate(order)]
