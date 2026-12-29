"""Spawner check: simulate the player's logged Havoc 40 orders and compare kills per enemy type. py -3.13 -E -m h40.spawncheck [seeds]"""
import json, os, statistics as st, sys, time
from concurrent.futures import ProcessPoolExecutor
from . import havoc, playdata, runtime, spawntest
_rt = None
def _job(a):
    global _rt
    data, seed, cfg, maxt = a
    if _rt is None: _rt = runtime.new('world.lua', 'team_lite.lua')
    r = spawntest.run(_rt, data, seed, cfg, maxt)
    c = {k: 0 for k in playdata.BREEDS}
    for b, n in (r['killed'] or {}).items():
        if b in playdata.OF: c[playdata.OF[b]] += n
    src = {}
    for s, d in r['by_source'].items(): src[s] = sum(d.values())
    return dict(duration=r['duration'], kills=c, other={b: n for b, n in r['killed'].items() if b not in playdata.OF}, src=src, stubs=runtime.py(_rt.globals().STUBS), fails=[x for x in runtime.py(_rt.globals().FAILS) or [] if 'impact_fx' not in x])
def compare(seeds=6, cfg=None, workers=5, quiet=False):
    runs = [r for r in playdata.scoreboards() if r['havoc'] and r['duration'] > 900]
    jobs = [(r['havoc'], 100 + s, cfg, 3600. if r['outcome'] == 'won' else r['duration']) for r in runs for s in range(seeds)]
    with ProcessPoolExecutor(workers) as ex: res = list(ex.map(_job, jobs, chunksize=2))
    cats = list(playdata.BREEDS); tab = []
    for i, r in enumerate(runs): tab.append((r, playdata.team_kills(r), res[i * seeds:(i + 1) * seeds]))
    if not quiet:
        print('%-13s' % 'per minute', *['%11s' % (r['id'][-6:] + r['outcome'][0]) for r, _, _ in tab], '   mean real / sim')
        def row(name, f_real, f_sim):
            a, b = [], []
            for r, k, s in tab:
                a.append(f_real(r, k)); b.append(st.mean(f_sim(x) for x in s))
            print('%-13s' % name, *['%5.1f/%5.1f' % z for z in zip(a, b)], '   %6.2f / %6.2f  x%.2f' % (st.mean(a), st.mean(b), st.mean(b) / max(1e-9, st.mean(a))))
        row('minutes', lambda r, k: r['duration'] / 60, lambda x: x['duration'] / 60)
        for n, g in [('specials', playdata.SPECIALS), ('elites', playdata.ELITES)] + [(c, [c]) for c in cats]:
            row(n, lambda r, k: sum(k[c] for c in g) / r['duration'] * 60, lambda x: sum(x['kills'][c] for c in g) / x['duration'] * 60)
        print('other:', {b: round(st.mean(x['other'].get(b, 0) for x in res), 2) for b in sorted({b for x in res for b in x['other']})})
        print('sources:', {s: round(st.mean(x['src'].get(s, 0) for x in res)) for s in sorted({s for x in res for s in x['src']})})
        print('stand-ins touched:', {k: v for x in res[:3] for k, v in (x['stubs'] or {}).items() if not k.startswith('Color')}); print('failures:', {f for x in res for f in x['fails']})
    return tab
if __name__ == '__main__':
    t = time.time(); compare(int(sys.argv[1]) if len(sys.argv) > 1 else 4); print('%.0f s' % (time.time() - t))
