"""Per class and weapon: simulated medians next to the real ones.  diag/weapons.py <folder with part_*.json> class [ranged|melee]"""
import sys, glob, json, collections; sys.path.insert(0, '.')
from h40 import community, targets
q = lambda v, f=.5: sorted(v)[int(len(v) * f)] if v else float('nan')
cls, by = sys.argv[2], sys.argv[3] if len(sys.argv) > 3 else 'ranged'; ms = {m['n']: m for m in community.havoc40(0)}; S = collections.defaultdict(list); R = collections.defaultdict(list)
for f in glob.glob(sys.argv[1] + '/**/part_*.json', recursive=True):
    for r in json.load(open(f)):
        if 'error' in r or r['time'] < 60: continue
        for p, c in zip(r['players'], ms[r['tag']['match']]['players']):
            if p['cls'] == cls: S[c[by]].append((p, r['time'] / 60, c))
for m, p, mi in targets.rows():
    if p['class'] == cls: R[p[by]].append((p, mi))
for k in sorted(R, key=lambda k: -len(R[k])):
    g = lambda rows, key: q([(x[0].get(key) or 0) / x[1] for x in rows]); a, b = S.get(k, []), R[k]
    print('%-34s sim n %2d real n %3d | dmg %5.0f / %5.0f | melee %5.0f / %5.0f | ranged %5.0f / %5.0f | other %5.0f / dot %5.0f | lesser %4.1f / %4.1f | elites %3.1f / %3.1f' % (k, len(a), len(b), g(a, 'damage'), g(b, 'total_damage'), g(a, 'melee_damage'), g(b, 'melee_damage'), g(a, 'ranged_damage'), g(b, 'ranged_damage'), g(a, 'other_damage'), g(b, 'dot_damage'), g(a, 'lesser'), g(b, 'lesser_kills'), g(a, 'elites'), g(b, 'elite_kills')))
