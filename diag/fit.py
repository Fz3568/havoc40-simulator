"""One scorecard per configuration: whole won runs, rates per player, damage by class, all against real rank-40 players with the same definitions.
   python -E diag/fit.py <folder with parts>"""
import sys, json, glob, collections; sys.path.insert(0, '.'); sys.stdout.reconfigure(encoding='utf-8')
from h40 import targets, community
q = lambda v, f=.5: sorted(v)[min(len(v) - 1, int(len(v) * f))] if v else float('nan'); num = lambda x: isinstance(x, (int, float)); S = lambda P, k: sum(p.get(k) or 0 for p in P)
A = [r for f in glob.glob(sys.argv[1] + '/**/part_*.json', recursive=True) for r in json.load(open(f))]; real = community.havoc40(300)
W = [m for m in real if m['result'] == 'won' and len(m['players']) == 4 and not (m['joined_s'] or 0) > 30 and all(num(p.get('total_kills')) for p in m['players'])]; T = [(p, mi) for m, p, mi in targets.rows()]
for c in sorted({r['tag'].get('config', 0) for r in A}):
    R = [r for r in A if r['tag'].get('config', 0) == c and 'error' not in r]; L = [r for r in R if r['time'] >= 300]; won = [r for r in L if r['result'] == 'won']; print('== setting %d: %d missions, %d errors' % (c, len(R), sum('error' in r and r['tag'].get('config', 0) == c for r in A)))
    print('won %.0f%% (33)  minutes won %.1f (%.1f) lost %.1f (13.6)' % (100 * len(won) / max(1, len(L)), q([r['time'] / 60 for r in won]), q([m['duration_s'] / 60 for m in W]), q([r['time'] / 60 for r in L if r['result'] != 'won'])))
    print('a won run holds: ' + ', '.join('%s %.0f (%.0f)' % (n, q([S(r['players'], a) for r in won]), q([S(m['players'], b) for m in W])) for n, a, b in (('kills', 'kills', 'total_kills'), ('lesser', 'lesser', 'lesser_kills'), ('elites', 'elites', 'elite_kills'), ('specials', 'specials', 'special_kills'))))
    P = [(p, r['time'] / 60) for r in L for p in r['players']]
    for n, a, b, k in (('health lost', 'damage_taken', 'damage_taken', 1), ('kills', 'kills', 'total_kills', 1), ('all damage k', 'damage', 'all_damage', 1e3), ('melee k', 'melee_damage', 'melee_damage', 1e3), ('ranged k', 'ranged_damage', 'ranged_damage', 1e3), ('deaths', 'deaths', 'deaths', .1)):
        print('  %-13s %s   real %s' % (n, ' '.join('%6.1f' % q([p[a] / mi / k for p, mi in P], f) for f in (.1, .25, .5, .75, .9)), ' '.join('%6.1f' % q([p[b] / mi / k for p, mi in T if num(p.get(b))], f) for f in (.1, .25, .5, .75, .9))))
    miss = []
    for cl in sorted({p['class'] for p, _ in T}):
        x = [(p, mi) for p, mi in P if p['cls'] == cl]; y = [(p, mi) for p, mi in T if p['class'] == cl]
        if len(x) < 4: continue
        z = [(q([p[a] / mi for p, mi in x]) / 1e3, q([p[b] / mi for p, mi in y if num(p.get(b))]) / 1e3) for a, b in (('damage', 'all_damage'), ('melee_damage', 'melee_damage'), ('ranged_damage', 'ranged_damage'))]; miss.append((abs(z[0][0] / z[0][1] - 1), len(x)))
        print('  %-9s n %2d  all %4.1f/%4.1f %+3.0f%%  melee %4.1f/%4.1f  ranged %4.1f/%4.1f  health lost %2.0f/%2.0f' % (cl, len(x), *z[0], 100 * (z[0][0] / z[0][1] - 1), *z[1], *z[2], q([p['damage_taken'] / mi for p, mi in x]), q([p['damage_taken'] / mi for p, mi in y if num(p.get('damage_taken'))])))
    print('  average miss on damage by class %.0f%%' % (100 * sum(a * n for a, n in miss) / sum(n for _, n in miss)))
