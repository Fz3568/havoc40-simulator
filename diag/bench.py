"""Benches community builds of a weapon and prints the best patterns; every job takes the next weapon of the list.
   diag/bench.py jobs secs {"ranged": ["forcestaff_p2_m1"], "n": 2}   with "by": "melee" the list names blades"""
import sys, json; sys.path.insert(0, '.')
from h40 import sim, policy, community, builds
o = json.loads(sys.argv[3]); rt = sim.new(); policy.bench_world(rt); n = 0; k = int(sys.argv[1].split(',')[0]); W = o['ranged'][k % len(o['ranged'])]
for m in community.havoc40(300):
    for p in m['players']:
        if p[o.get('by', 'ranged')] == W and builds.usable(p) and n < o.get('n', 2):
            n += 1; b = builds.from_community(p); d = policy.bench(rt, b, use_cache=False); print('##', p['class'], p['melee'], p['ranged'])
            for g in ('melee', 'ranged'):
                for r in d[g]: print('  ', g, '%-62s' % r['name'][:62], ' '.join('%s %5.0f' % (c[:12], v[0]) for c, v in sorted(r['class'].items()) if c in ('near_horde', 'horde', 'special', 'flak', 'monster', 'near_monster', 'carapace', 'rager')), 'heat/s %.2f' % max(v[5] for v in r['class'].values()))
            print('   errors', d['errors'][:3])
