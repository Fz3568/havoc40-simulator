"""Which build does better at Havoc 40?  Plays the same missions with each build in the same seat and compares the outcomes pairwise.

   python -m h40.compare A.json B.json [C.json ...] [-n 60] [--skill 0] [--team-skill 0] [--coordination 0] [--drilled] [--team mates.json]
                         [--faction renegade|cultist|mixed] [--mutators rotten_armor,poxwalker_spewers] [--shards 6] [--local]

A build is a JSON file (format: h40/builds.py), `mine` (the last logged run), `mine:<run id>`, or `community:<match>:<slot>`.
Every mission draws a real rank-40 map, faction, mutator pair and three real team-mates (from community runs), unless given. All builds
play mission k with the same order, team-mates and seed, so luck of the draw cancels out. Runs on GitHub's machines unless --local."""
import json, math, os, random, sys
from . import builds, calib, community, havoc, missions
METRICS = (('progress', 'share of the mission completed', 1, 100), ('minutes', 'minutes survived', 1, 1), ('won', 'missions won', 1, 100), ('team_kills', 'team kills a minute', 1, 1), ('damage', 'own damage a minute', 1, 1), ('kills', 'own kills a minute', 1, 1), ('elites', 'own elite kills a minute', 1, 1),
           ('specials', 'own special kills a minute', 1, 1), ('taken', 'own health lost a minute', -1, 1), ('downs', 'own downs per 10 minutes', -1, 10), ('team_downs', 'team downs per 10 minutes', -1, 10))
def load(ref):
    if ref.endswith('.json'): b = json.load(open(ref, encoding='utf-8')); b.setdefault('name', os.path.splitext(os.path.basename(ref))[0]); return b
    if ref.startswith('community:'):
        _, m, s = ref.split(':'); p = next(p for x in community.load()['matches'] if x['n'] == int(m) for p in x['players'] if int(p['slot']) == int(s)); b = builds.from_community(p); b['name'] = ref; return b
    if ref.startswith('mine'): b = builds.from_log(ref.partition(':')[2] or None); b['name'] = ref; return b
    raise SystemExit('unknown build ' + ref)
def jobs(B, n, seed=1, skill=0., team_skill=0., coordination=0., me=None, others=None, mates=None, faction=None, mutators=None, maxt=3600., cfg=None, maps=None):
    """n missions for every build; mission k is the same for all of them. A build may bring its own "cfg" on top of the common one.
    me, others: {handling, awareness, listening} of the seat under test and of the three team-mates, instead of the two skills and coordination"""
    r = random.Random(seed); T = calib.lineup(); O = calib.orders(); out = []
    for k in range(n):
        m = r.choice(T); mission = r.choice(maps or missions.played()); order = havoc.order(mission, faction or r.choice(havoc.FACTIONS), tuple(mutators) if mutators else r.choice(O))
        # the same three team-mates in the same seats for every build: picked once, before looking at the builds, or the builds would be tested in different teams
        pool = [dict(b) for b in mates][:3] if mates else [builds.from_community(p) for p in r.sample(m['players'], 4)]
        if not mates: tested = {b['archetype'] for b in B} - {'psyker', 'veteran', 'dauntless', 'ogryn'}; pool = sorted(pool, key=lambda x: x['archetype'] in tested)[:3]      # a class that seldom comes twice: nobody else of it, for none of the builds
        for b in pool: b.update(others or dict(skill=team_skill))
        for i, b in enumerate(B):
            mine = dict(b, **(me or dict(skill=skill))); own = mine.pop('cfg', None)
            out.append(dict(team=[mine] + [dict(x) for x in pool], order=order, seed=5000 + seed * 1000 + k, coordination=coordination, maxt=maxt, cfg=dict(cfg or {}, **own) if own else cfg, tag=dict(config=i, k=k, match=-1)))
    return out
def row(r):
    p, mi = r['players'][0], max(.5, r['time'] / 60); S = lambda k: sum(q.get(k, 0) for q in r['players'])
    return dict(progress=min(1., r['x'] / r['length']), minutes=mi, won=float(r['result'] == 'won'), team_kills=S('kills') / mi, damage=p['damage'] / mi, kills=p['kills'] / mi, elites=p['elites'] / mi, specials=p['specials'] / mi, taken=p['damage_taken'] / mi, downs=p['downed'] / mi, team_downs=S('downed') / mi)
def _boot(d, reps=2000):
    r = random.Random(7); n = len(d); s = sorted(sum(d[r.randrange(n)] for _ in range(n)) / n for _ in range(reps)); return s[int(.05 * reps)], s[int(.95 * reps)]
def report(R, names):
    ok = {}; bad = 0; cov = [dict() for _ in names]
    for r in R:
        if 'error' in r: bad += 1; continue
        ok.setdefault(r['tag']['k'], {})[r['tag']['config']] = row(r)
        for k, v in (r['coverage'] if isinstance(r.get('coverage'), dict) else {}).items(): cov[r['tag']['config']][k] = cov[r['tag']['config']].get(k, 0) + v
    pairs = [v for v in ok.values() if len(v) == len(names)]; n = len(pairs)
    if not n: print('no complete missions', bad, 'errors'); return
    print('%d missions played with every build (%d runs failed). Differences are against "%s"; [..] is where the true difference lies with 90%% confidence.' % (n, bad, names[0]))
    for key, label, sign, scale in METRICS:
        a = [p[0][key] * scale for p in pairs]; line = '%-34s %s %8.2f' % (label, names[0][:14], sum(a) / n)
        for i in range(1, len(names)):
            d = [p[i][key] * scale - x for p, x in zip(pairs, a)]; lo, hi = _boot(d); mean = sum(d) / n; clear = lo > 0 or hi < 0
            line += '  |  %s %+.2f [%+.2f, %+.2f] %s' % (names[i][:14], mean, lo, hi, 'better' if clear and mean * sign > 0 else 'worse' if clear else 'too close to call')
        print(line)
    for i, name in enumerate(names):
        if cov[i]: print('parts used but not simulated in runs with "%s": %s' % (name, ', '.join(sorted(cov[i], key=lambda k: -cov[i][k])[:6])))
def main(argv):
    A = [a for a in argv if not a.startswith('-')]; opt = {}; B = []; it = iter(argv)
    for a in it:
        if a in ('--local', '--drilled'): opt[a[2:]] = True
        elif a.startswith('-'): opt[a.lstrip('-').replace('-', '_')] = next(it)
        else: B.append(load(a))
    if len(B) < 2: raise SystemExit(__doc__)
    names = [b['name'] for b in B]; spec = dict(compare=B, names=names, n=int(opt.get('n', 60)), seed=int(opt.get('seed', 1)), skill=float(opt.get('skill', 0)), team_skill=float(opt.get('team_skill', 0)), coordination=float(opt.get('coordination', 0)))
    if opt.get('drilled'): spec['me'] = spec['others'] = calib.DRILLED
    if opt.get('team'): spec['mates'] = json.load(open(opt['team'], encoding='utf-8'))
    if opt.get('faction'): spec['faction'] = opt['faction']
    if opt.get('mutators'): spec['mutators'] = opt['mutators'].split(',')
    if opt.get('local'):
        from . import batch
        report(batch.play(jobs(B, **{k: v for k, v in spec.items() if k not in ('compare', 'names')})), names)
    else:
        from . import cloud
        print(cloud.dispatch(spec, shards=int(opt.get('shards', min(12, max(2, spec['n'] * len(B) // 16))))))
if __name__ == '__main__': main(sys.argv[1:])
