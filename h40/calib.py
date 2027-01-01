"""Compares simulated missions of real community teams with what Havoc 40 players actually did.
   python -m h40.calib [number of missions] [time budget s] [json: cfg / skill / coordination overrides]"""
import json, random, sys, time, collections
from . import community, builds, havoc, batch, missions, paths
def q(v, f): v = sorted(v); return v[min(len(v) - 1, int(len(v) * f))] if v else float('nan')
MUT = {'armored_infected', 'rotten_armor', 'chaos_rituals', 'poxwalker_spewers'}
def orders():
    """real rank-40 mutator pairs, as often as they occur"""
    return [('armored_infected', 'rotten_armor')] * 71 + [('armored_infected', 'poxwalker_spewers')] * 38 + [('poxwalker_spewers', 'rotten_armor')] * 28 + [('chaos_rituals', 'poxwalker_spewers')] * 25 + [('armored_infected', 'chaos_rituals')] * 23 + [('chaos_rituals', 'rotten_armor')] * 15
def teams():
    return [m for m in community.havoc40(300) if len(m['players']) == 4 and all(builds.usable(p) for p in m['players'])]
CLASSES = ('veteran', 'zealot', 'ogryn', 'psyker')       # who plays for now: the four classes of the base game, one of each. None: the uploaded teams as they were
def lineup():
    """the teams to play: with CLASSES one of each, every one with a build that somebody really played at rank 40"""
    T = teams()
    if not CLASSES: return T
    r = random.Random(40); P = {c: [(m, p) for m in T for p in m['players'] if p['class'] == c] for c in CLASSES}
    for L in P.values(): r.shuffle(L)
    return [dict(P[CLASSES[0]][i % len(P[CLASSES[0]])][0], n=-1 - i, result=None, players=[P[c][i % len(P[c])][1] for c in CLASSES]) for i in range(max(map(len, P.values())))]
def jobs(n, seed=1, skill=None, coordination=0., only=None, maps=None, **kw):
    """skill: one value for everybody, or {'mean': m, 'sd': s} to draw each player's; only: a class every team must have; maps: play these, each
    equally often, whatever map a team really had. Otherwise a team plays its own map if its floor has been read, or any that has"""
    r = random.Random(seed); ms = [m for m in (lineup() if not only or only in (CLASSES or ()) else teams()) if not only or any(p['class'] == only for p in m['players'])]; O = orders(); out = []
    for i in range(n):
        m = r.choice(ms); mis = maps[i % len(maps)] if maps else m['mission'] if m['mission'] in missions.played() else r.choice(missions.played())
        team = [builds.from_community(p) for p in m['players']]
        co = r.gauss(coordination['mean'], coordination['sd']) if isinstance(coordination, dict) else coordination
        for b in team:                                       # good hands and a good eye go together about half the way
            if isinstance(skill, dict): h, a = r.gauss(0, 1), r.gauss(0, 1); b['handling'], b['awareness'] = skill['mean'] + skill['sd'] * h, skill['mean'] + skill['sd'] * (.5 * h + .75 ** .5 * a)
            else: b['handling'] = b['awareness'] = skill or 0.
            b['listening'] = co
        out.append(dict(team=team, order=havoc.order(mis, r.choice(havoc.FACTIONS), r.choice(O)), seed=1000 + i, tag=dict(match=m['n'], result=m['result'], mission=mis, skill=[b['handling'] for b in team]), coordination=co, **kw))
    return out
DRILLED = dict(handling=.1, awareness=.65, listening=1.5)     # everybody in a group that shares its knowledge and listens: ordinary hands, a better eye
KEYS = ('damage', 'on_elites', 'on_specials', 'on_lesser', 'on_monsters', 'melee_damage', 'ranged_damage', 'other_damage', 'kills', 'elites', 'specials', 'lesser', 'damage_taken', 'downed', 'deaths', 'disabled', 'abilities', 'blitzes', 'dodges', 'hits_taken')
REAL = {'damage': 'all_damage', 'on_elites': 'elite_damage', 'on_specials': 'special_damage', 'on_lesser': 'lesser_damage', 'on_monsters': 'boss_damage', 'melee_damage': 'melee_damage', 'ranged_damage': 'ranged_damage', 'kills': 'total_kills', 'elites': 'elite_kills', 'specials': 'special_kills', 'lesser': 'lesser_kills', 'damage_taken': 'damage_taken', 'downed': 'downed', 'deaths': 'deaths', 'abilities': 'ability_uses'}
def real_rows():
    for m in community.havoc40(300):
        for p in m['players']:
            mi = (m['duration_s'] - (p.get('joined_s') or 0)) / 60 if isinstance(p.get('joined_s'), (int, float)) else m['duration_s'] / 60
            if mi > 3: yield m, p, mi
def line(R, name=''):
    """one row per configuration, for sweeps"""
    ok = [r for r in R if 'error' not in r]; n = len(ok) or 1; pm = sum(r['time'] / 60 * 4 for r in ok) or 1; S = lambda k: sum(p[k] for r in ok for p in r['players']) / pm
    print('%-34s n %3d err %d won %3.0f%% median min %5.1f path %.2f | per player-min: dmg %6.0f kills %5.1f el %4.1f sp %4.1f taken %5.1f downs %.2f deaths %.2f caught %.2f heal %.1f stations %.3f rescued %.2f m/min %.0f' % (name, len(ok), len(R) - len(ok), 100 * sum(r['result'] == 'won' for r in ok) / n, q([r['time'] / 60 for r in ok], .5), sum(r['x'] / r['length'] for r in ok) / n, S('damage'), S('kills'), S('elites'), S('specials'), S('damage_taken'), S('downed'), S('deaths'), S('disabled'), S('heal'), sum(p.get('stations', 0) for r in ok for p in r['players']) / pm, S('rescues') / max(1e-9, S('deaths')), sum(r['x'] for r in ok) / (sum(r['time'] for r in ok) / 60 or 1)), flush=True)
    for k, v in collections.Counter(' / '.join(r['error'].split('\n')[:11])[:900] for r in R if 'error' in r).most_common(2): print('     error x%d: %s' % (v, k), flush=True)
def report(R):
    ok = [r for r in R if 'error' not in r]; bad = [r for r in R if 'error' in r]
    if bad: print(len(bad), 'errors:', collections.Counter(r['error'].split('\n')[0][:150] for r in bad).most_common(6))
    if not ok: return
    won = [r for r in ok if r['result'] == 'won']
    real = community.havoc40(300); rw = [m for m in real if m['result'] == 'won']; rl = [m for m in real if m['result'] != 'won']
    print('missions %d  won %.0f%% (real uploads, runs over 5 min: %.0f%%)  minutes: won %.1f lost %.1f (real %.1f / %.1f)  path done %.2f  coherency %.2f  wall %.0f s each' % (len(ok), 100 * len(won) / len(ok), 100 * len(rw) / len(real), q([r['time'] / 60 for r in won], .5), q([r['time'] / 60 for r in ok if r['result'] != 'won'], .5), q([m['duration_s'] / 60 for m in rw], .5), q([m['duration_s'] / 60 for m in rl], .5), sum(r['x'] / r['length'] for r in ok) / len(ok), sum(r['coherency'] for r in ok) / len(ok), sum(r['wall'] for r in ok) / len(ok)))
    rows = [(k, [p.get(k, 0) / (r['time'] / 60) for r in ok for p in r['players']]) for k in KEYS]
    print('%-14s %38s   %38s' % ('per min', 'simulated 10/25/50/75/90', 'real'))
    for k, v in rows:
        rv = [p[REAL[k]] / mi for m, p, mi in real_rows() if k in REAL and isinstance(p.get(REAL[k]), (int, float))]
        f = lambda x: ' '.join('%7.3g' % q(x, z) for z in (.1, .25, .5, .75, .9))
        print('%-14s %s   %s' % (k, f(v), f(rv) if rv else ''))
    print('per class, medians a minute (sim / real):')
    from . import targets
    RR = targets.rows()
    for c in sorted({p['class'] for _, p, _ in RR}):
        mine = [(p, r['time'] / 60) for r in ok for p in r['players'] if p['cls'] == c and r['time'] > 60]; theirs = [(p, mi) for _, p, mi in RR if p['class'] == c]
        if not mine: continue
        m1 = lambda k: q([p.get(k, 0) / mi for p, mi in mine], .5); m2 = lambda k: q([p[k] / mi for p, mi in theirs if isinstance(p.get(k), (int, float))], .5)
        print('  %-9s n %3d ' % (c, len(mine)) + ' '.join('%s %.3g/%.3g' % (n, m1(a), m2(b)) for n, a, b in (('dmg', 'damage', 'all_damage'), ('melee', 'melee_damage', 'melee_damage'), ('ranged', 'ranged_damage', 'ranged_damage'), ('lesser', 'lesser', 'lesser_kills'), ('elites', 'elites', 'elite_kills'), ('specials', 'specials', 'special_kills'), ('abil', 'abilities', 'ability_uses'), ('hurt', 'damage_taken', 'damage_taken'))) + '  real dot %.3g' % m2('dot_damage'))
    from .playdata import OF
    print('whom the damage goes to, share of each class (sim / real):'); miss = collections.defaultdict(list)
    for c in sorted({p['class'] for _, p, _ in RR}):
        mine = [p for r in ok for p in r['players'] if p['cls'] == c and r['time'] > 60 and p['damage'] > 0]; theirs = [p for _, p, _ in RR if p['class'] == c and p.get('all_damage')]; out = []
        if len(mine) < 4: continue
        for n, a, b in (('elites', 'on_elites', 'elite_damage'), ('specials', 'on_specials', 'special_damage'), ('lesser', 'on_lesser', 'lesser_damage'), ('bosses', 'on_monsters', 'boss_damage')):
            x = 100 * q([p.get(a, 0) / p['damage'] for p in mine], .5); y = 100 * q([p[b] / p['all_damage'] for p in theirs if isinstance(p.get(b), (int, float))], .5); miss[n].append(abs(x - y)); out.append('%s %.0f/%.0f%%' % (n, x, y))
        print('  %-9s n %3d  ' % (c, len(mine)) + '  '.join(out))
    print('  average miss in points: ' + ', '.join('%s %.1f' % (k, sum(v) / len(v)) for k, v in miss.items()))
    REALK = json.load(open(paths.DATA + '/real_kills.json'))      # team kills a minute per enemy type, from logged rank-40 runs
    mi = sum(r['time'] / 60 for r in ok); sp, ki = collections.Counter(), collections.Counter()
    for r in ok:
        for src, dst in ((r['spawned'], sp), (r['killed'], ki)):
            for b, n in (src.items() if isinstance(src, dict) else ()): dst[OF.get(b, b)] += n
    print('team a minute, arrived / killed / real kills: ' + ', '.join('%s %.1f/%.1f/%.1f' % (c, sp[c] / mi, ki[c] / mi, REALK[c]) for c in REALK))
    ev = collections.Counter()
    for r in ok:
        for p in r['players']:
            for d in p['down_log'] if isinstance(p['down_log'], list) else []: ev[d[1]] += 1
    tb = collections.Counter()
    for r in ok:
        for p in r['players']:
            for k, v in (p['taken_by'] if isinstance(p['taken_by'], dict) else {}).items(): tb[k] += v
    tot = sum(tb.values()) or 1; print('health lost to:', ', '.join('%s %.0f%%' % (k, 100 * v / tot) for k, v in tb.most_common(16)))
    from . import targets
    g = collections.Counter()
    for k, v in ev.items():
        if k not in ('ground/bleed',): g[targets.group(k)] += v
    rg, _, _ = targets.lethal(); a, b = sum(g.values()) or 1, sum(rg.values())
    print('what downs people (sim / real): ' + ', '.join('%s %.0f/%.0f%%' % (k, 100 * g[k] / a, 100 * rg[k] / b) for k, _ in rg.most_common(8)))
    evs = collections.Counter()
    for r in ok:
        for k, v in r['events'].items(): evs[k] += v
    for kind in ('light', 'heavy', 'monster', 'unseen'):
        a, b, c, d = (evs['%s %s %s' % (x, y, kind)] for x in ('landed', 'avoided') for y in ('answered', 'unanswered'))
        if a + b + c + d: print('  %-8s blows: answered %d of %d; landed after an answer %.0f%%, without one %.0f%%' % (kind, a + c, a + b + c + d, 100 * a / max(1, a + c), 100 * b / max(1, b + d)))
    print('  other threats:', {k: v for k, v in evs.items() if k.startswith(('net', 'pounce', 'mutant', 'seen', 'missed', 'overload', 'shot sniper', 'blast'))})
    cov = collections.Counter()
    for r in ok:
        for k, v in (r['coverage'] if isinstance(r['coverage'], dict) else {}).items(): cov[k] += v
    if cov: print('not simulated:', cov.most_common(12))
    D = [d for r in ok if isinstance(r['disables'], list) for d in r['disables']]; pm = sum(r['time'] / 60 * 4 for r in ok); mins, rn, rd, rh = targets.caught()
    med = lambda v: q(v, .5) if v else float('nan')
    for k in ('mutant_charged', 'pounced', 'netted', 'grabbed'):
        mine = [d for d in D if d['kind'] == k]; e = [d for d in mine if d.get('why') in ('downed', 'dead')]; re = rh[k, 'downed'] + rh[k, 'died']
        print('  %-15s a minute %.3f (real %.3f)   held %.1f s (%.1f)   ended down %.0f%% (%.0f%%)' % (k, len(mine) / pm, rn[k] / mins, med([d['free'] for d in mine if d.get('free')]), med(rd[k]), 100 * len(e) / max(1, len(mine)), 100 * re / max(1, rn[k])))
if __name__ == '__main__':
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 20; b = float(sys.argv[2]) if len(sys.argv) > 2 else 60.; o = json.loads(sys.argv[3]) if len(sys.argv) > 3 else {}
    J = jobs(n, o.pop('seed', 1), **o); t = time.time(); k, e = batch.bench_all([x for j in J for x in j['team']]); print('benched', k, 'builds in %.0f s' % (time.time() - t), e[:3])
    t = time.time(); R = batch.play(J, budget=b, on=lambda r: print('.', r.get('result') or 'ERR', '%.0f min' % (r.get('time', 0) / 60), '%.0f s wall' % r.get('wall', 0), flush=True)); print('played in %.0f s' % (time.time() - t)); report(R)
    from . import paths; import os; os.makedirs(paths.RESULTS, exist_ok=True); json.dump(R, open(paths.RESULTS + '/calib_last.json', 'w'))
