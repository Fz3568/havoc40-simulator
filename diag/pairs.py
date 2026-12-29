"""Two configurations of one calibration run, mission by mission: average, difference and its 90% range, for the team and for each class.
   python -E diag/pairs.py <folder with parts>      the first configuration is measured against the second"""
import sys, glob, json, collections; sys.path.insert(0, '.'); sys.stdout.reconfigure(encoding='utf-8')
from h40.compare import _boot
R = [r for f in glob.glob(sys.argv[1] + '/**/part_*.json', recursive=True) for r in json.load(open(f)) if 'error' not in r]; D = collections.defaultdict(dict)
for r in R: D[r['tag']['k']][r['tag']['config']] = r
P = [(v[0], v[1]) for v in D.values() if len(v) == 2]; mi = lambda r: max(.5, r['time'] / 60); S = lambda r, k: sum(p.get(k, 0) for p in r['players'])
def show(name, f, scale=1, rows=P):
    a, b = ([scale * f(p[i]) for p in rows] for i in (0, 1)); d = [x - y for x, y in zip(a, b)]; lo, hi = _boot(d); print('%-34s %8.2f against %8.2f   %+.2f [%+.2f, %+.2f]%s' % (name, sum(a) / len(a), sum(b) / len(b), sum(d) / len(d), lo, hi, '' if lo > 0 or hi < 0 else '  too close to call'))
print(len(P), 'missions played both ways'); show('share of the mission, %', lambda r: min(1., r['x'] / r['length']), 100); show('won, %', lambda r: r['result'] == 'won', 100); show('minutes', mi)
for k, n in (('kills', 'team kills a minute'), ('elites', 'elites a minute'), ('specials', 'specials a minute'), ('on_monsters', 'boss damage a minute'), ('damage_taken', 'health lost a minute'), ('downed', 'downs per 10 minutes'), ('disabled', 'caught per 10 minutes')): show(n, lambda r: S(r, k) / mi(r), 10 if 'per 10' in n else 1)
for c in ('veteran', 'psyker', 'ogryn'):
    rows = [p for p in P if any(q['cls'] == c for q in p[0]['players'])]
    if len(rows) < 8: continue
    for k, n in (('on_elites', 'elites'), ('on_specials', 'specials'), ('on_lesser', 'horde'), ('on_monsters', 'bosses')):
        show('%s: share of damage on %s' % (c, n), lambda r: sum(q.get(k, 0) for q in r['players'] if q['cls'] == c) / max(1, sum(q['damage'] for q in r['players'] if q['cls'] == c)), 100, rows)
