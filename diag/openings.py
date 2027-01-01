"""The first minutes of a mission, many times: who loses health to what. Several versions of the code side by side, each as a patch.
The spec: {"diag": "openings.py", "jobs": [0, 1, ...], "secs": 90, "teams": [{"order": "...", "builds": [..4..]}], "plan": [[team, seed, variant], ...], "variants": [{"name": "base", "patch": "", "cfg": {}}], "player": {...}, "coordination": 1.5}
jobs are places in the plan. Prints one line per opening: O {json}. Teams and patches come with the encrypted spec and are not part of the repository."""
import sys, os, json, shutil, subprocess, collections; sys.path.insert(0, '.'); sys.stdout.reconfigure(encoding='utf-8')
LUA = '''HOOKED, H, T5, NEAR = false, {}, {}, { n = 0, aw = 0, el = 0, e12 = 0, m8 = 0 } M.probe_every = 1
local dg = PL.dodge PL.dodge = function (u, a, b) local ok = dg(u, a, b) local dc = u.ud:read_component("dodge_character_state") if ok then u.dodged_t = W.t else u.why, u.why_t = u.cs.state_name ~= "walking" and u.cs.state_name or W.t < (dc.cooldown or 0) and "cooldown" or (u.busy_until or 0) > W.t and "busy" or "blade stuck", W.t end return ok end
local function hook(u) local h = u.health local add = h.add_damage h.add_damage = function (s, amount, permanent, ...) local stood, before = not u.downed and not u.gone, s:current_health() local r = { add(s, amount, permanent, ...) } local lost = before - s:current_health() if stood and (u.downed or u.gone or lost < 0) then lost = before end
  if stood and lost > 0.5 then local b = u.last_hit_by local k = b and b.attack local near, mel = 0, 0 for q = 1, #W.enemies do local e = W.enemies[q] if HEALTH_ALIVE[e] and e.bb.perception.aggro_state == "aggroed" and E.dist(u, e) < 4 then near = near + 1 if e.breed.tags.elite and not e.gun then mel = mel + 1 end end end
    H[#H + 1] = { c = u.build.archetype, t = W.t, lost = lost, by = b and b.breed and b.breed.name or "ground/bleed", kind = k and k.kind or "", tgt = k and (k.target == u and 1 or 0) or -1, ans = k and (k.answered and "answered" or k.kind and "missed" or "unseen") or "", m = k and k.m and k.m.name or (b and b.state) or "", tp = u.tough:current_toughness_percent(), d = b and b.pos and E.dist(u, b) or -1, act = u.ud:read_component("weapon_action").current_action_name, slot = u.slot, st = u.cs.state_name, wish = u.wish or "", near = near, mel = mel, dod = W.t - (u.dodged_t or -9), cast = u.casting and 1 or 0, use = u.using and u.using.kind or "", help = u.helping and 1 or 0, blk = u.blocking and 1 or 0, stam = u.ud:read_component("stamina").current_fraction, why = (u.why_t or -9) > W.t - 0.5 and u.why or "-", lead = k and k.crushing and "crush" or "" } end return unpack(r) end end
function STAGE(t) if not HOOKED then HOOKED = true for i = 1, 4 do hook(W.players[i]) end end for i = 1, 4 do local u = W.players[i] if not (u.gone or u.downed) then local c = u.build.archetype T5[c] = T5[c] or { 0, 0, 0 } local q, tp = T5[c], u.tough:current_toughness_percent() q[1], q[2], q[3] = q[1] + 0.05, q[2] + 0.05 * tp, q[3] + (tp < 0.02 and 0.05 or 0) end end
  if math.floor(t * 20 + 0.5) % 20 == 0 then NEAR.n = NEAR.n + 1 for i = 1, #W.enemies do local e = W.enemies[i] if HEALTH_ALIVE[e] and e.kind ~= "passive" and e.bb.perception.aggro_state == "aggroed" then local d = 99 for q = 1, 4 do local p = W.players[q] if not p.gone then d = math.min(d, E.dist(p, e)) end end
    if d < 40 then NEAR.aw = NEAR.aw + 1 if e.breed.tags.elite then NEAR.el = NEAR.el + 1 if d < 12 then NEAR.e12 = NEAR.e12 + 1 end if d < 8 and not e.gun then NEAR.m8 = NEAR.m8 + 1 end end end end end end end'''
def one(spec, team, seed, variant):
    from h40 import sim, missions, runtime
    o = spec['teams'][team]; f = o['order'].split(';'); ok = missions.played()
    if f[0] not in ok: f[0] = ok[seed % len(ok)]
    rt = sim.new(); rt.execute(LUA); g = rt.globals(); z = spec.get('coordination', 0.)
    r = sim.run(rt, [dict(b, **spec.get('player', {})) for b in o['builds']], ';'.join(f), 900 + seed, coordination=z, cfg=spec['variants'][variant].get('cfg') or None, maxt=float(spec['secs']), probe=g.STAGE); n = g.NEAR.n or 1
    return dict(team=team, seed=seed, variant=spec['variants'][variant]['name'], map=f[0], res=r['result'], t=r['time'], x=r['x'], H=[{k: round(v, 2) if isinstance(v, float) else v for k, v in h.items()} for h in g.H.values()], up={a: [round(x, 2) for x in b.values()] for a, b in g.T5.items()},
                near={k: round(v / n, 2) for k, v in g.NEAR.items()}, P=[{k: p.get(k, 0) for k in ('cls', 'damage', 'melee_damage', 'ranged_damage', 'other_damage', 'kills', 'elites', 'damage_taken', 'toughness_taken', 'hits_taken', 'downed', 'deaths', 'disabled', 'time_disabled', 'abilities', 'blitzes', 'blocks', 'dodges', 'swings', 'shots')} for p in r['players']], ev={k: round(v, 1) for k, v in r['events'].items()})
def main():
    here = os.path.abspath(os.environ.get('H40_SPEC', 'spec.json')); spec = json.load(open(here, encoding='utf-8'))
    if sys.argv[1] == 'one': print('O ' + json.dumps(one(spec, *map(int, sys.argv[2:5])), separators=(',', ':')), flush=True); return
    from concurrent.futures import ThreadPoolExecutor
    from h40 import batch, paths
    todo = [spec['plan'][int(k)] for k in sys.argv[1].split(',')]; workers = int(os.environ.get('H40_WORKERS', 1)); roots = {}
    for v in sorted({p[2] for p in todo}):                      # every version in a folder of its own
        patch = spec['variants'][v].get('patch'); d = paths.WORK + '/version_%d' % v; shutil.rmtree(d, ignore_errors=True); roots[v] = d
        for x in ('h40', 'diag', 'data'): shutil.copytree(x, d + '/' + x, ignore=shutil.ignore_patterns('__pycache__'))
        if patch:
            # cut off from the repository around it: there git would quietly skip files outside the folder it stands in
            look = lambda: {os.path.join(a, n): open(os.path.join(a, n), 'rb').read() for a, _, fs in os.walk(d + '/h40') for n in fs if n.endswith(('.lua', '.py'))}; was = look()
            q = subprocess.run(['git', 'apply', '--ignore-whitespace', '-'], input=patch.replace('\r\n', '\n').encode(), capture_output=True, cwd=d, env=dict(os.environ, GIT_CEILING_DIRECTORIES=os.path.dirname(os.path.abspath(d))))
            if q.returncode or look() == was: print('the patch of "%s" %s: %s' % (spec['variants'][v]['name'], 'does not fit' if q.returncode else 'changed nothing', q.stderr.decode()[:600])); roots.pop(v)
    builds = [b for t in sorted({p[0] for p in todo}) for b in spec['teams'][t]['builds']]; print('weapons tried out: %s' % (batch.bench_all(builds, workers),), flush=True)
    def go(p):
        if p[2] not in roots: return ''
        q = subprocess.run([sys.executable, '-E', 'diag/openings.py', 'one', *map(str, p)], cwd=roots[p[2]], env=dict(os.environ, H40_SPEC=here, H40_SOURCE=paths.SOURCE, H40_WORK=paths.WORK, H40_WORKSPACE=paths.WORKSPACE), capture_output=True, text=True, encoding='utf-8')
        return q.stdout.strip() or 'failed %s: %s' % (p, q.stderr.strip()[-700:])
    with ThreadPoolExecutor(workers) as ex:
        for s in ex.map(go, todo): print(s, flush=True)
if __name__ == '__main__': main()
