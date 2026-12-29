"""Out-of-sample spawner check: community rank-40 wins, none of which were used for tuning.  py -3.13 -E -m h40.spawncheck_community [seeds]"""
import random, statistics as st, sys, time
from concurrent.futures import ProcessPoolExecutor
from . import community, havoc, missions, playdata
from .spawncheck import _job
def cases():
    out = []
    for m in community.havoc40(900):
        c = m['havoc_circumstances']
        if m['result'] != 'won' or not c or (m['joined_s'] or 0) > 30 or m['mission'] not in missions.ARENAS or len(m['players']) < 4: continue
        mu = [x for x in c if 'difficulty' not in x]
        if all(x.startswith('mutator_havoc') or x == 'bolstering_minions_01' for x in mu): out.append((m, mu))
    return out
def main(seeds=2, cfg=None, workers=5):
    C = cases(); r = random.Random(4); jobs = []
    for i, (m, mu) in enumerate(C):
        for s in range(seeds): jobs.append((havoc.order(m['mission'], r.choice(havoc.FACTIONS), mu), 1000 + i * 10 + s, cfg, 3600.))   # the dump does not record the faction
    with ProcessPoolExecutor(workers) as ex: R = list(ex.map(_job, jobs, chunksize=4))
    print(len(C), 'missions,', len(R), 'simulations')
    def line(name, real, sim):
        a = [real(m) for m, _ in C]; b = [st.mean(sim(x) for x in R[i * seeds:(i + 1) * seeds]) for i in range(len(C))]
        ma, mb = st.mean(a), st.mean(b); cov = sum((x - ma) * (y - mb) for x, y in zip(a, b)); sa, sb = st.pstdev(a), st.pstdev(b); n = len(a)
        print('%-22s real %7.2f (sd %5.2f)   sim %7.2f (sd %5.2f)   x%.2f   correlation across missions %+.2f' % (name, ma, sa, mb, sb, mb / ma, cov / n / (sa * sb)))
    P = lambda k: lambda m: sum(p.get(k, 0) for p in m['players']) / m['duration_s'] * 60
    S = lambda cs: lambda x: sum(x['kills'][c] for c in cs) / x['duration'] * 60
    line('minutes', lambda m: m['duration_s'] / 60, lambda x: x['duration'] / 60)
    line('elites per minute', P('elite_kills'), S(playdata.ELITES)); line('specials per minute', P('special_kills'), S(playdata.SPECIALS)); line('lesser per minute', P('lesser_kills'), S(['lesser_melee', 'lesser_ranged']))
    print('failures:', {f for x in R for f in x['fails']})
if __name__ == '__main__':
    t = time.time(); main(int(sys.argv[1]) if len(sys.argv) > 1 else 2); print('%.0f s' % (time.time() - t))
