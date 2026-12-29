"""Your own logged rank-40 runs against the same builds in the simulator.
   python -E diag/mine.py spec [missions per build] > spec.json      python -E diag/mine.py show <folder with parts>"""
import sys, json, glob; sys.path.insert(0, '.'); sys.stdout.reconfigure(encoding='utf-8')
from h40 import playdata, builds
q = lambda v: sorted(v)[len(v) // 2] if v else float('nan'); RUNS = [(r, p) for r in playdata.scoreboards() if r['havoc'] and r['duration'] > 900 for p in r['players'] if p.get('me')]
if sys.argv[1] == 'spec':
    B = [dict(builds.from_log(r['id']), name=str(r['id'])) for r, _ in RUNS]; print(json.dumps(dict(compare=B, names=[b['name'] for b in B], n=int(sys.argv[2]) if len(sys.argv) > 2 else 12, seed=4, skill=1., team_skill=0., coordination=0.))); sys.exit()
R = [r for f in glob.glob(sys.argv[2] + '/**/part_*.json', recursive=True) for r in json.load(open(f)) if 'error' not in r and r['time'] > 300]; tot = {}
print('%-58s %s' % ('thousand a minute, sim / yours', ' '.join('%13s' % x for x in ('all', 'melee', 'ranged', 'rest', 'bosses', 'abilities'))))
for i, (r, p) in enumerate(RUNS):
    s, mi, b = p['stats'], r['duration'] / 60, builds.from_log(r['id']); L = [(x['players'][0], x['time'] / 60) for x in R if x['tag']['config'] == i]; f = lambda k: q([(a.get(k) or 0) / m for a, m in L]); g = lambda k: (s.get(k) or 0) / mi
    rows = [(f('damage') / 1e3, g('damage_dealt') / 1e3), (f('melee_damage') / 1e3, g('melee_damage') / 1e3), (f('ranged_damage') / 1e3, g('ranged_damage') / 1e3), (f('other_damage') / 1e3, g('other_damage') / 1e3), (f('on_monsters') / 1e3, g('damage_to_bosses') / 1e3), (f('abilities'), g('combat_ability_uses'))]
    print('%-9s %-26s %-20s' % (b['archetype'], b['melee']['template'][:26], b['ranged']['template'][:20]), ' '.join('%6.1f/%6.1f' % x for x in rows), '%+4.0f%%  (%d missions)' % (100 * (rows[0][0] / rows[0][1] - 1), len(L)))
    for n, x in zip(('all', 'melee', 'ranged', 'rest', 'bosses'), rows): tot.setdefault(n, []).append(x)
print('average miss: ' + ', '.join('%s %.1fk' % (n, sum(abs(a - b) for a, b in v) / len(v)) for n, v in tot.items()))
