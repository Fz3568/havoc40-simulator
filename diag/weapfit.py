"""Damage by class and weapon against real players: finds weapons the simulated players use wrongly.
   python -E diag/weapfit.py <folder>[@configuration] ...      groups with at least 10 simulated and 5 real runs, worst first"""
import sys, json, glob, collections; sys.path.insert(0, '.'); sys.stdout.reconfigure(encoding='utf-8')
from h40 import targets, community
q = lambda v, f=.5: sorted(v)[min(len(v) - 1, int(len(v) * f))] if v else float('nan'); num = lambda x: isinstance(x, (int, float))
R = [r for d in sys.argv[1:] for f in glob.glob(d.split('@')[0] + '/**/part_*.json', recursive=True) for r in json.load(open(f)) if 'error' not in r and r['time'] > 300 and ('@' not in d or r['tag'].get('config', 0) == int(d.split('@')[1]))]; ms = {m['n']: m for m in community.havoc40(0)}
for slot in ('melee', 'ranged'):
    S = collections.defaultdict(list); T = collections.defaultdict(list); rows = []
    for r in R:
        for p, c in zip(r['players'], ms[r['tag']['match']]['players']): S[c['class'], c[slot]].append((p, r['time'] / 60, (r['tag']['match'], c['slot'])))
    for m, p, mi in targets.rows():
        if num(p.get('all_damage')): T[p['class'], p[slot]].append((p, mi))
    f = lambda L, k: q([p[k] / mi for p, mi in L if num(p.get(k))]) / 1e3
    for k, L in S.items():
        X = [(p, mi) for p, mi, _ in L]
        if len(X) >= 10 and len(T[k]) >= 5: rows.append((f(X, 'damage') / f(T[k], 'all_damage') - 1, k, len(X), len({w for *_, w in L}), [(f(X, a), f(T[k], b)) for a, b in (('damage', 'all_damage'), ('melee_damage', 'melee_damage'), ('ranged_damage', 'ranged_damage'))]))
    print('by %s weapon: average miss %.0f%% over %d groups; sim/real thousand a minute: all | melee | ranged' % (slot, 100 * sum(abs(x[0]) * x[2] for x in rows) / max(1, sum(x[2] for x in rows)), len(rows)))
    for e, k, n, w, v in sorted(rows, key=lambda x: -abs(x[0]))[:14]: print('  %+4.0f%%  %-9s %-36s runs %3d of %2d builds  %s' % (100 * e, *k, n, w, ' | '.join('%5.1f/%5.1f' % x for x in v)))
