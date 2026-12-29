"""Runs simulation work on GitHub's machines (.github/workflows/sim.yml) and puts the pieces together again.
   python -m h40.cloud run <spec.json> <shard> <shards>      plays this shard's part, writes work/results/part_<shard>.json
   python -m h40.cloud report <spec.json> <folder>           reads all parts and prints one line (or a full report) per configuration
 on your own computer (inputs and results travel encrypted, see vault.py):
   python -m h40.cloud start '<spec>' <shards>               starts a run with the code that is on GitHub, prints its number
                                                             ('@file.json' reads the spec from a file, `tests` runs the tests;
                                                             PowerShell drops the quotes inside a JSON argument, so use a file there)
   python -m h40.cloud wait <run> [seconds]                  waits for it and prints its report
   python -m h40.cloud fetch <run>                           gets every part, prints the folder
   spec: {"n": missions per configuration, "configs": [{...}], "report": true, "maxt": seconds, "diag": "ta.py", "jobs": [..], "cfg": {..}} or {"tests": true}"""
import glob, json, os, re, subprocess, sys, time
from . import paths
def work(mode):
    from . import batch, calib
    spec = json.loads(open(sys.argv[2], encoding='utf-8').read())
    if mode == 'run' and spec.get('tests'):
        names = re.findall(r'^def t_(\w+)', open('tests/test_fight.py', encoding='utf-8').read(), re.M)[int(sys.argv[3])::int(sys.argv[4])]
        sys.exit(subprocess.run([sys.executable, '-E', 'tests/test_fight.py', *names]).returncode if names else 0)
    if mode == 'run':
        i, n = int(sys.argv[3]), int(sys.argv[4]); os.makedirs(paths.RESULTS, exist_ok=True); out = []; t = time.time(); todo = []
        if spec.get('diag'):
            mine = spec['jobs'][i::n]
            if mine:
                q = subprocess.Popen([sys.executable, '-E', 'diag/' + spec['diag'], ','.join(map(str, mine)), str(spec.get('maxt', 200)), json.dumps(spec.get('cfg', {}))], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, start_new_session=True)
                try: said = q.communicate(timeout=spec.get('budget', 900))[0]
                except subprocess.TimeoutExpired: q.kill(); said = q.communicate()[0] + '\nstopped: out of time'
                print(said, flush=True)
        if spec.get('compare'):
            from . import compare
            J = compare.jobs(spec['compare'], **{k: v for k, v in spec.items() if k not in ('compare', 'names', 'budget')}); J.sort(key=lambda j: j['tag']['config']); todo = J[len(J) * i // n:len(J) * (i + 1) // n] if len(spec['compare']) > 5 else [j for j in J if j['tag']['k'] % n == i]      # many builds: a machine keeps to one or two, since every new one is benched first
        for c, o in enumerate(spec.get('configs', [])):
            o = dict(o); J = calib.jobs(spec['n'], maxt=o.pop('maxt', spec.get('maxt', 3600.)), seed=o.pop('seed', spec.get('seed', 1)), **o)
            for k, j in enumerate(J):
                if (k + c) % n == i: j['tag'] = dict(j['tag'], config=c, k=k); todo.append(j)
        out = batch.play(todo, budget=spec.get('budget', 700), on=lambda r: print('.', r.get('result') or 'ERR ' + r.get('error', '')[:300], '%.1f min' % (r.get('time', 0) / 60), '%.0f s' % r.get('wall', 0), flush=True))
        json.dump(out, open(paths.RESULTS + '/part_%d.json' % i, 'w')); print('shard %d: %d of %d missions in %.0f s' % (i, len(out), len(todo), time.time() - t))
    else:
        if spec.get('tests') or spec.get('diag'):
            for f in sorted(glob.glob(sys.argv[3] + '/*/log.txt'), key=lambda f: int(f.replace('\\', '/').split('/')[-2].split('-')[-1])): print(open(f, encoding='utf-8').read().strip(), flush=True)
            if glob.glob(sys.argv[3] + '/**/diag_*.json', recursive=True): subprocess.run([sys.executable, 'diag/full.py', 'show', sys.argv[3]])
        R = [r for f in sorted(glob.glob(sys.argv[3] + '/**/part_*.json', recursive=True)) for r in json.load(open(f))]
        if spec.get('compare'):
            from . import compare; compare.report(R, spec['names'])
        for c, o in enumerate(spec.get('configs', [])):
            mine = [r for r in R if r['tag']['config'] == c]
            if mine: calib.line(mine, json.dumps(o))
            if mine and spec.get('report'): calib.report(mine); print(flush=True)
MOST = 12                                                # machines per run, and one big run at a time: free machines are for testing this project, not for a farm
def _gh(*a):
    r = subprocess.run(['gh', *a], capture_output=True, text=True, encoding='utf-8', cwd=paths.ROOT)
    if r.returncode: print('gh:', r.stderr.strip()[:300], file=sys.stderr)
    return r.stdout
def start(spec, shards=8):
    """starts the workflow with the code that is on GitHub; returns the number of the run"""
    from . import vault
    if subprocess.run(['git', 'status', '--porcelain'], capture_output=True, text=True, cwd=paths.ROOT).stdout.strip(): print('note: local changes that are not pushed are not part of this run', file=sys.stderr)
    shards = max(1, min(MOST, shards)); L = lambda k='databaseId': [r[k] for r in json.loads(_gh('run', 'list', '-w', 'sim.yml', '--limit', '5', '--json', 'databaseId,status') or '[]')]
    if shards > 6 and sum(x != 'completed' for x in L('status')) > 1: raise SystemExit('two runs are still going; wait for one of them')
    old = set(L()); _gh('workflow', 'run', 'sim.yml', '-f', 'spec=' + vault.seal_text(json.dumps(spec, separators=(',', ':'))), '-f', 'shards=%d' % shards)
    for _ in range(20):
        time.sleep(3); new = [r for r in L() if r not in old]
        if new: return str(new[-1])
    raise SystemExit('the run did not start')
def _get(run, pattern, folder):
    from . import vault
    os.makedirs(folder, exist_ok=True); _gh('run', 'download', run, '-D', folder, '-p', pattern); vault.open_all(folder); return folder
def fetch(run): return _get(run, 'part-*', paths.WORK + '/parts/' + run)
def wait(run, seconds=1800):
    """waits for the run and returns its report"""
    end = time.time() + seconds
    while json.loads(_gh('run', 'view', run, '--json', 'status') or '{}').get('status') != 'completed':
        if time.time() > end: return 'still running: python -m h40.cloud wait ' + run
        time.sleep(8)
    f = _get(run, 'report', paths.WORK + '/reports/' + run) + '/report.txt'
    if not os.path.exists(f): f = paths.WORK + '/reports/' + run + '/report/report.txt'
    return open(f, encoding='utf-8').read().rstrip() if os.path.exists(f) else 'no report; see: gh run view %s' % run
def dispatch(spec, shards=8, seconds=1800):
    run = start(spec, shards); print('running on GitHub, run', run, file=sys.stderr); return wait(run, seconds)
def main():
    sys.stdout.reconfigure(encoding='utf-8'); a = sys.argv[1:]
    if len(a) < 2: raise SystemExit(__doc__)
    if a[0] in ('run', 'report'): work(a[0])
    elif a[0] == 'start':
        spec = {'tests': True} if a[1] == 'tests' else json.loads(open(a[1][1:], encoding='utf-8').read() if a[1][0] == '@' else a[1])
        print(start(spec, int(a[2]) if len(a) > 2 else 8))
    elif a[0] == 'wait': print(wait(a[1], float(a[2]) if len(a) > 2 else 1800))
    elif a[0] == 'fetch': print(fetch(a[1]))
    else: raise SystemExit(__doc__)
if __name__ == '__main__': main()
