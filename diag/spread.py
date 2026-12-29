"""How much players and teams differ: spread of log(health lost), kills and damage inside a team (skill, build) and between teams (teamwork, mission).
   python -E diag/spread.py <folder with parts>"""
import sys, json, glob, math, collections; sys.path.insert(0, '.'); sys.stdout.reconfigure(encoding='utf-8')
from h40 import targets, community
def parts(T):
    """T: teams as lists of values -> (sd inside a team, sd of team averages with the inside part taken out)"""
    T = [t for t in T if len(t) >= 3]; w = [sum((x - sum(t) / len(t)) ** 2 for x in t) / (len(t) - 1) for t in T]; m = [sum(t) / len(t) for t in T]; M = sum(m) / len(m); inside = sum(w) / len(w)
    between = sum((x - M) ** 2 for x in m) / (len(m) - 1) - inside * sum(1 / len(t) for t in T) / len(T); return math.sqrt(inside), math.sqrt(max(0, between)), len(T)
num = lambda x: isinstance(x, (int, float)); K = (('health lost', 'damage_taken', 'damage_taken', 2), ('kills', 'kills', 'total_kills', 1), ('damage', 'damage', 'total_damage', 500), ('elites', 'elites', 'elite_kills', .3), ('downs', 'downed', 'downed', .03))
R = [r for f in glob.glob(sys.argv[1] + '/**/part_*.json', recursive=True) for r in json.load(open(f)) if 'error' not in r and r['time'] > 300]
for name, a, b, eps in K:
    real = parts([[math.log(p[b] / m['duration_s'] * 60 + eps) for p in m['players'] if num(p.get(b))] for m in community.havoc40(300)]); line = '%-12s real: inside %.2f between %.2f (%d teams)' % (name, *real)
    for c in sorted({r['tag']['config'] for r in R}): line += '  |  setting %d: inside %.2f between %.2f (%d)' % (c, *parts([[math.log(max(0, p[a]) / r['time'] * 60 + eps) for p in r['players']] for r in R if r['tag']['config'] == c]))
    print(line)
for c in sorted({r['tag']['config'] for r in R}):
    P = [(z, math.log(max(0, p['damage_taken']) / r['time'] * 60 + 2)) for r in R if r['tag']['config'] == c for p, z in zip(r['players'], r['tag']['skill'])]; n = len(P); mx = sum(x for x, _ in P) / n; my = sum(y for _, y in P) / n
    print('setting %d: one point of skill changes health lost by a factor of %.2f' % (c, math.exp(sum((x - mx) * (y - my) for x, y in P) / sum((x - mx) ** 2 for x, _ in P))))
