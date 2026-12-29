"""Imports the Havoc guide's public run dump (https://havoc-guide.tadeasfort.dev/stats/, "Download all runs").

Character names are dropped here and never stored.  py -3.13 -E -m h40.community <havoc-guide-runs-DATE.json>
"""
import gzip, json, sys
from functools import lru_cache
from . import paths
FILE = paths.DATA + '/runs/community.json.gz'
KEEP_M = ('id', 'mission', 'challenge', 'resistance', 'circumstance', 'havoc_rank', 'havoc_modifiers', 'havoc_circumstances', 'result', 'duration_s', 'joined_s', 'game_patch', 'patch_source')
def build(src):
    d = json.load(open(src, encoding='utf-8')); by = {}
    for p in d['players']:
        q = {k: v for k, v in p.items() if k not in ('name', 'match_id', 'melee_blessings', 'ranged_blessings') and v is not None}
        by.setdefault(p['match_id'], []).append(q)
    ms = []
    for i, m in enumerate(d['matches']):
        r = {k: m.get(k) for k in KEEP_M if k != 'id'}; r['n'] = i; r['players'] = by.get(m['id'], []); ms.append(r)
    out = dict(source='https://havoc-guide.tadeasfort.dev/stats/', generated_at=d.get('generated_at'), matches=ms)
    with gzip.open(FILE, 'wt', encoding='utf-8') as f: json.dump(out, f, separators=(',', ':'), ensure_ascii=False)
    return out
@lru_cache(None)
def load():
    """the dump, plus all_damage: its total_damage leaves out bosses, while melee_damage and ranged_damage include them"""
    d = json.load(gzip.open(FILE, 'rt', encoding='utf-8')); num = lambda x: isinstance(x, (int, float))
    for m in d['matches']:
        for p in m['players']:
            if num(p.get('total_damage')): p['all_damage'] = p['total_damage'] + (p['boss_damage'] if num(p.get('boss_damage')) else 0)
    return d
def havoc40(min_s=0): return [m for m in load()['matches'] if m['havoc_rank'] == 40 and m['duration_s'] >= min_s]
if __name__ == '__main__':
    o = build(sys.argv[1]); print(len(o['matches']), 'matches', sum(len(m['players']) for m in o['matches']), 'player-runs; names stored:', any('name' in p for m in o['matches'] for p in m['players']))
