"""Reads the player's own logs: AnotherScoreboard history (team results, kills per enemy type, loadouts) and CombatStats
(per-enemy engagements, buff uptimes). Read-only. Names and account ids are not kept."""
import glob, json, os, re, struct, zlib
from . import paths
ROWS = {'flamer': 'special_flamer_killed', 'bomber': 'special_bomber_killed', 'trapper': 'special_trapper_killed', 'burster': 'special_poxburster_killed', 'mutant': 'special_mutant_killed',
        'hound': 'special_pox_hound_killed', 'sniper': 'special_sniper_killed', 'spewer': 'special_spewer_killed', 'gunner': 'elite_gunner_killed', 'shotgunner': 'elite_shotgunner_killed',
        'mauler': 'elite_mauler_killed', 'rager': 'elite_rager_killed', 'reaper': 'elite_reaper_killed', 'bulwark': 'elite_bulwark_killed', 'crusher': 'elite_crusher_killed', 'plasma': 'elite_plasma_gunner_killed',
        'lesser_melee': 'melee_lesser_enemies_killed', 'lesser_ranged': 'ranged_lesser_enemies_killed'}
BREEDS = {'flamer': ['renegade_flamer', 'renegade_flamer_mutator', 'cultist_flamer'], 'bomber': ['renegade_grenadier', 'cultist_grenadier'], 'trapper': ['renegade_netgunner'], 'burster': ['chaos_poxwalker_bomber'],
          'mutant': ['cultist_mutant', 'cultist_mutant_mutator'], 'hound': ['chaos_hound', 'chaos_hound_mutator', 'chaos_armored_hound'], 'sniper': ['renegade_sniper'], 'spewer': ['chaos_poxwalker_spewer'],
          'gunner': ['cultist_gunner', 'renegade_gunner'], 'shotgunner': ['cultist_shocktrooper', 'renegade_shocktrooper'], 'mauler': ['renegade_executor'], 'rager': ['cultist_berzerker', 'renegade_berzerker'],
          'reaper': ['chaos_ogryn_gunner'], 'bulwark': ['chaos_ogryn_bulwark'], 'crusher': ['chaos_ogryn_executor'], 'plasma': ['renegade_plasma_gunner'],
          'lesser_melee': ['chaos_newly_infected', 'chaos_poxwalker', 'chaos_mutated_poxwalker', 'chaos_lesser_mutated_poxwalker', 'chaos_armored_infected', 'cultist_melee', 'renegade_melee', 'cultist_vanguard', 'renegade_vanguard'],
          'lesser_ranged': ['cultist_assault', 'renegade_assault', 'renegade_rifleman']}
SPECIALS = ['flamer', 'bomber', 'trapper', 'burster', 'mutant', 'hound', 'sniper', 'spewer']
ELITES = ['gunner', 'shotgunner', 'mauler', 'rager', 'reaper', 'bulwark', 'crusher', 'plasma']
OF = {b: c for c, bs in BREEDS.items() for b in bs}

def _me():
    """the local player's row: the account that appears in every run"""
    return None

def scoreboards():
    """every saved scoreboard as plain data; players keep only slot, class, loadout and stats"""
    from lupa import luajit21
    from .runtime import py
    rt = luajit21.LuaRuntime(unpack_returned_tuples=True, encoding='utf-8'); raw = []
    for f in sorted(glob.glob(paths.USER + '/AnotherScoreboard_history/*.lua')):
        if 'index' in os.path.basename(f): continue
        raw.append((re.sub(r'\D', '', os.path.basename(f)), py(rt.execute(open(f, encoding='utf-8').read()), maxdepth=14)))
    ids = [{p['account_id'] for p in _vals(r['players'])} for _, r in raw]
    me = set.intersection(*ids) if ids else set()
    out = []
    for rid, r in raw:
        stats = {}
        for s in _vals(r['sections']):
            for row in _vals(s['rows']):
                for acc, v in (row.get('values') or {}).items() if isinstance(row.get('values'), dict) else ():
                    stats.setdefault(acc, {})[row['id']] = v.get('score', 0) if isinstance(v, dict) else v
        players = [dict(me=p['account_id'] in me, archetype=(p.get('loadout_snapshot') or {}).get('archetype'), loadout=p.get('loadout_snapshot'), stats=stats.get(p['account_id'], {})) for p in _vals(r['players']) if p['account_id'] in stats]
        out.append(dict(id=rid, duration=r['duration'], outcome=r['mission']['outcome'], havoc=r['mission'].get('havoc_data') or None, players=players))
    return out
def _vals(t): return list(t.values()) if isinstance(t, dict) else t

def team_kills(run): return {c: sum(p['stats'].get(row, 0) or 0 for p in run['players']) for c, row in ROWS.items()}
