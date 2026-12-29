"""Finds missions that never end: one line per game minute with position, enemies alive and seconds needed; stops a mission after 200 s.
   diag/stuck.py jobs maxt cfg-json"""
import sys, json, time; sys.path.insert(0, '.'); sys.stdout.reconfigure(encoding='utf-8')
from h40 import sim, calib
cfg = json.loads(sys.argv[3]); co = cfg.pop('coordination', 2); J = calib.jobs(63, 3, skill={'mean': 0, 'sd': 1}, coordination=co)
for k in [int(x) for x in sys.argv[1].split(',')]:
    rt = sim.new(); rt.execute('M.probe_every=1200'); j = J[k]; t0 = time.time(); last = [t0]; g = rt.globals()
    def tap(t, x, threat, near, *a):
        n = rt.eval('(function() local c, m = {}, 0 for i = 1, #W.enemies do local e = W.enemies[i] local b = e.breed.name c[b] = (c[b] or 0) + 1 end local s = "" for b, v in pairs(c) do if v > 15 then s = s .. " " .. b .. " " .. v end end return #W.enemies .. s .. " | things " .. #T.list end)()')
        now = time.time(); print('job %d  %4.1f min  x %.0f  threat %.0f  enemies %s  %.1f s' % (k, t / 60, x, threat, n, now - last[0]), flush=True); last[0] = now
        if now - t0 > 200: raise RuntimeError('too slow')
    try: r = sim.run(rt, j['team'], j['order'], j['seed'], j.get('coordination', 0.), cfg=cfg, maxt=float(sys.argv[2]), probe=tap); print('job %d ended: %s after %.1f min, %.0f s' % (k, r['result'], r['time'] / 60, time.time() - t0), flush=True)
    except Exception as e: print('job %d stopped: %s' % (k, str(e).split('\n')[0][:200]), flush=True)
