"""What rank-40 players really go through, from the community runs: how often each thing catches them, for how long, what downs them.
   python -m h40.targets"""
import collections
from . import community
def rows(min_s=300): return [(m, p, m['duration_s'] / 60) for m in community.havoc40(min_s) for p in m['players']]
def caught():
    R = [(p['caught'], mi) for m, p, mi in rows() if isinstance(p.get('caught'), list)]; mins = sum(mi for _, mi in R); n = collections.Counter(); d = collections.defaultdict(list); how = collections.Counter()
    for c, _ in R:
        for k, breed, t, dur, end in c: n[k] += 1; d[k].append(dur); how[k, end] += 1
    return mins, n, d, how
GROUPS = dict(bullets=('gunner', 'rifleman', 'assault', 'shocktrooper', 'sniper', 'plasma_gunner'), fire=('grenadier', 'flamer'), horde=('infected', 'poxwalker', 'vanguard', '_melee'), elite_melee=('executor', 'berzerker', 'bulwark'), bosses=('captain', 'plague_ogryn', 'beast_of_nurgle', 'chaos_spawn', 'daemonhost', 'houndmaster'), disablers=('hound', 'mutant', 'netgunner'), bomber=('poxwalker_bomber',), spewer=('spewer',))
def group(breed):
    for g in ('bomber', 'spewer', 'bosses', 'disablers', 'fire', 'elite_melee', 'bullets', 'horde'):
        if any(x in breed for x in GROUPS[g]): return g
    return 'other'
def lethal():
    n = collections.Counter(); b = collections.Counter(); prof = collections.Counter()
    for m, p, mi in rows():
        for h in p.get('lethal_hits') or []:
            if h[1]: n[group(h[1])] += 1; b[h[1]] += 1
            else: prof[h[0]] += 1
    return n, b, prof
if __name__ == '__main__':
    mins, n, d, how = caught(); q = lambda v, f: sorted(v)[int(len(v) * f)]
    print('caught, over %.0f player-minutes' % mins)
    for k, v in n.most_common(): print('  %-16s %.4f a minute; held s 25/50/75/90: %s; ends: %s' % (k, v / mins, [q(d[k], f) for f in (.25, .5, .75, .9)], {e: c for (kk, e), c in how.items() if kk == k}))
    g, b, prof = lethal(); t = sum(g.values()); print('downing hits with a known enemy: %d' % t, {k: '%.0f%%' % (100 * v / t) for k, v in g.most_common()}); print('  ', [(k, '%.1f%%' % (100 * v / t)) for k, v in b.most_common(26)]); print('  no enemy named:', prof.most_common(8))
