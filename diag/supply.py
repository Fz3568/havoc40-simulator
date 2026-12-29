"""What lies about on a mission: pickups by kind, the ammunition modifier, and who picked up what by the end.  diag/supply.py jobs maxt cfg-json"""
import sys, json; sys.path.insert(0, '.'); sys.stdout.reconfigure(encoding='utf-8')
from h40 import sim, calib
cfg = json.loads(sys.argv[3]); J = calib.jobs(60, 1, skill=1., coordination=1.)
for k in [int(x) for x in sys.argv[1].split(',')]:
    rt = sim.new(); g = rt.globals(); j = J[k]
    r = sim.run(rt, j['team'], j['order'], j['seed'], j.get('coordination', 0.), cfg=cfg, maxt=float(sys.argv[2]))
    print('job', k, r['result'], round(r['time'] / 60, 1), 'min; laid out', dict(g.W.supply_counts.items()), 'walked past', g.W.next_supply - 1, 'of', len(g.W.supplies), 'modifier', rt.eval('(function() local d=Managers.state.difficulty return d.get_ammo_modifier and d:get_ammo_modifier() end)()'), 'ammo packs taken', g.W.ammo_taken, 'ammo left', [round(p['ammo'], 2) for p in r['players']])
