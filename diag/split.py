"""Where each class's damage comes from, and how often each ability is used, against real players (only uploads that record the split).
   python -E diag/split.py <folder with parts> [configuration]"""
import sys, json, glob, collections; sys.path.insert(0, '.'); sys.stdout.reconfigure(encoding='utf-8')
from h40 import targets, community
q = lambda v, f=.5: sorted(v)[int(len(v) * f)] if v else float('nan'); num = lambda x: isinstance(x, (int, float)); want = int(sys.argv[2]) if len(sys.argv) > 2 else 0
R = [r for f in glob.glob(sys.argv[1] + '/**/part_*.json', recursive=True) for r in json.load(open(f)) if 'error' not in r and r['tag'].get('config', 0) == want and r['time'] > 120]; ms = {m['n']: m for m in community.havoc40(0)}
S, T, A, B = (collections.defaultdict(list) for _ in range(4))
for r in R:
    for p, c in zip(r['players'], ms[r['tag']['match']]['players']): S[p['cls']].append((p, r['time'] / 60)); A[c['class'], c.get('ability')].append(p['abilities'] / (r['time'] / 60))
for m, p, mi in targets.rows():
    if num(p.get('melee_damage')) and num(p.get('ranged_damage')): T[p['class']].append((p, mi))
    if num(p.get('ability_uses')): B[p['class'], p.get('ability')].append(p['ability_uses'] / mi)
print('thousand damage a minute, medians, sim / real; other = abilities, blitz, dots, companions')
for c in sorted(S):
    f = lambda L, g: q([g(p) / mi / 1e3 for p, mi in L]); real = ('melee_damage', 'ranged_damage', None, 'total_damage')
    row = [(n, f(S[c], lambda p: p[k]), f(T[c], (lambda p: p['total_damage'] - p['melee_damage'] - p['ranged_damage']) if o is None else (lambda p: p[o]))) for n, k, o in zip(('melee', 'ranged', 'other', 'all'), ('melee_damage', 'ranged_damage', 'other_damage', 'damage'), real)]
    print('%-9s n %2d/%2d  ' % (c, len(S[c]), len(T[c])) + ' | '.join('%s %5.1f/%5.1f' % x for x in row))
print('ability uses a minute, sim / real')
for k in sorted(A, key=str):
    if len(B[k]) >= 4 and len(A[k]) >= 3: print('  %-10s %-48s %.2f / %.2f  x%.1f (n %d/%d)' % (*k, q(A[k]), q(B[k]), q(A[k]) / q(B[k]), len(A[k]), len(B[k])))
