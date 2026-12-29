"""Plays many missions in parallel worker processes. Each job: a team, an order, a seed, skills, coordination."""
import json, os, sys, time, traceback
from concurrent.futures import ProcessPoolExecutor, wait, FIRST_COMPLETED
from . import quiet
WORKERS = int(os.environ.get('H40_WORKERS', 1))   # one at a time: the processor has to stay below 70 C (cool.py)
_rt = None
def _job(j):
    global _rt
    from h40 import sim, cool
    try:
        if _rt is None or _rt[1] >= 12: _rt = [sim.new(), 0]                     # a fresh Lua state now and then keeps memory flat
        _rt[1] += 1
        r = sim.run(_rt[0], j['team'], j['order'], j['seed'], j.get('coordination', 0.), j.get('cfg'), j.get('maxt', 3600.))
        r['tag'] = j.get('tag'); r['peak_c'] = cool.peak; return r
    except Exception as e:
        _rt = None
        return dict(tag=j.get('tag'), error=str(e)[:1500])
def _bench(b):
    global _rt
    from h40 import sim, policy
    if policy.cached(b): return None
    if _rt is None: _rt = [sim.new(), 99]
    try: policy.bench_world(_rt[0]); policy.bench(_rt[0], b)
    except Exception as e: _rt = None; return str(e)[:600]
def bench_all(builds, workers=WORKERS):
    from h40 import policy
    todo = {policy.key(b): b for b in builds if not policy.cached(b)}
    errs = []
    if todo:
        with ProcessPoolExecutor(workers) as ex: errs = [e for e in ex.map(_bench, todo.values()) if e]
    return len(todo), errs
def play(jobs, workers=WORKERS, budget=None, on=None, grace=300):
    """runs the jobs; with a budget (seconds) it stops handing out work when the time is up, and gives up on missions that never end `grace` later"""
    t0 = time.time(); out = []; it = iter(enumerate(jobs)); live = {}
    with ProcessPoolExecutor(workers) as ex:
        def feed():
            for i, j in it: live[ex.submit(_job, j)] = i; return True
            return False
        for _ in range(workers): feed()
        while live:
            done, _ = wait(list(live), timeout=20, return_when=FIRST_COMPLETED)
            for f in done:
                live.pop(f); r = f.result(); out.append(r)
                if on: on(r)
                if budget is None or time.time() - t0 < budget: feed()
            if budget is not None and live and time.time() - t0 > budget + grace:
                for i in live.values(): r = dict(tag=jobs[i].get('tag'), error='never ended'); out.append(r); on and on(r)
                for p in list(ex._processes.values()): p.kill()
                break
    return out
