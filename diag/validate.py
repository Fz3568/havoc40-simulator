"""How well do simulated community teams match what those players and teams really did?  Nothing here was fitted per class or weapon.
   python -E diag/validate.py <folder with part_*.json>"""
import sys, glob, json, math, collections, random; sys.path.insert(0, '.'); sys.stdout.reconfigure(encoding='utf-8')
from h40 import community, targets, calib
q = lambda v, f=.5: sorted(v)[min(len(v) - 1, int(len(v) * f))] if v else float('nan'); mean = lambda v: sum(v) / len(v) if v else float('nan')
R = [r for f in glob.glob(sys.argv[1] + '/**/part_*.json', recursive=True) for r in json.load(open(f)) if 'error' not in r]; ms = {m['n']: m for m in community.havoc40(0)}
def corr(x, y, w=None):
    w = w or [1] * len(x); W = sum(w); a = sum(i * k for i, k in zip(x, w)) / W; b = sum(i * k for i, k in zip(y, w)) / W; sx = math.sqrt(sum(k * (i - a) ** 2 for i, k in zip(x, w)) / W); sy = math.sqrt(sum(k * (i - b) ** 2 for i, k in zip(y, w)) / W)
    return sum(k * (i - a) * (j - b) for i, j, k in zip(x, y, w)) / W / (sx * sy) if sx and sy else float('nan')
PAIR = (('damage', 'total_damage'), ('melee_damage', 'melee_damage'), ('ranged_damage', 'ranged_damage'), ('kills', 'total_kills'), ('elites', 'elite_kills'), ('specials', 'special_kills'), ('damage_taken', 'damage_taken'))
S = [(c, p, r['time'] / 60) for r in R if r['time'] > 120 for p, c in zip(r['players'], ms[r['tag']['match']]['players'])]; T = [(p, mi) for m, p, mi in targets.rows()]
print('%d missions, %d won; %d simulated players, %d real ones' % (len(R), sum(r['result'] == 'won' for r in R), len(S), len(T)))
for name, key in (('class', lambda c: c['class']), ('class + melee weapon', lambda c: (c['class'], c['melee'])), ('class + ranged weapon', lambda c: (c['class'], c['ranged']))):
    G = collections.defaultdict(list); H = collections.defaultdict(list)
    for c, p, mi in S: G[key(c)].append((p, mi))
    for p, mi in T: H[key(p)].append((p, mi))
    ks = [k for k in G if len(G[k]) >= (3 if name != 'class' else 5) and len(H[k]) >= 8]; line = []
    for a, b in PAIR:
        x, y, w = [], [], []
        for k in ks:
            real = [p[b] / mi for p, mi in H[k] if isinstance(p.get(b), (int, float))]
            if len(real) >= 5: x.append(q([p.get(a, 0) / mi for p, mi in G[k]])); y.append(q(real)); w.append(min(len(G[k]), len(real)))
        if len(x) >= 5: line.append('%s r=%.2f, typical miss %.0f%%' % (a, corr(x, y, w), 100 * q([abs(i / j - 1) for i, j in zip(x, y) if j])))
    print('%s (%d groups): %s' % (name, len(ks), ' | '.join(line)))
D = collections.defaultdict(list)
for r in R: D[r['tag']['match']].append(min(1., r['x'] / r['length']))
won = [mean(v) for k, v in D.items() if ms[k]['result'] == 'won']; lost = [mean(v) for k, v in D.items() if ms[k]['result'] != 'won']
auc = mean([(a > b) + .5 * (a == b) for a in won for b in lost]); print('real winning teams get %.2f of the way in the sim (n %d), real losing teams %.2f (n %d); a winner beats a loser %.0f%% of the time (50%% = builds say nothing)' % (mean(won), len(won), mean(lost), len(lost), 100 * auc))
z = [mean(r['tag']['skill']) for r in R if 'skill' in r['tag']]; 
if z: print('progress against team skill: correlation %.2f' % corr(z, [min(1., r['x'] / r['length']) for r in R if 'skill' in r['tag']]))
w = [r['time'] / 60 for r in R if r['result'] == 'won']; l = [r['time'] / 60 for r in R if r['result'] != 'won' and r['time'] >= 300]; print('won %.0f%% of runs over 5 min (real 33%%); minutes won %.1f (32.9), lost %.1f (13.6)' % (100 * len(w) / max(1, len(w) + len(l)), q(w), q(l)))
