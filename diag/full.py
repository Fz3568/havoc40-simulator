"""One pass over whole missions that counts where health goes, where time goes and what blows, bullets and swings do.
   diag/full.py jobs maxt cfg-json   ->  work/results/diag_<first job>.json ; python diag/full.py show <folder>"""
import sys, os, json, glob, collections; sys.path.insert(0, '.'); sys.stdout.reconfigure(encoding='utf-8')
def show(folder):
    C = collections.Counter(); n = 0
    for f in glob.glob(folder + '/**/diag_*.json', recursive=True):
        n += 1
        for k, v in json.load(open(f)).items(): C[k] += v
    T = C['t player s'] / 60; fight = sum(v for k, v in C.items() if k.startswith('time ')); print('missions %d, won %d, median-ish minutes %.1f, player-min standing %.0f' % (C['missions'], C['won'], C['minutes'] / max(1, C['missions']), T))
    def top(p, unit, k=16, scale=None):
        s = [(a[len(p):], v) for a, v in C.items() if a.startswith(p)]; t = sum(v for _, v in s) or 1
        print('%s (%s)' % (p.strip(), unit(t))); print('   ' + ' | '.join('%s %.0f%%' % (a, 100 * v / t) for a, v in sorted(s, key=lambda x: -x[1])[:k]))
    hp = lambda t: '%.1f health a minute at full damage; real 25.8' % (t / T / (C['x_dmg'] / max(1, C['missions'])))
    for p in ('hp cause ', 'hp state ', 'hp both ', 'hp by ', 'hp close '): top(p, hp, 24 if 'both' in p else 14)
    top('time ', lambda t: 'fight time, %.0f%% of all' % (100 * t / (C['t player s'] + C['t calm'] + .01)), 22)
    s = [(a[4:], v, C['dmg ' + a[5:]]) for a, v in C.items() if a.startswith('time ')]
    print('damage per minute there: ' + ' | '.join('%s %.0fk' % (a.strip(), d / v * 60 / 1000) for a, v, d in sorted(s, key=lambda x: -x[1])[:14]))
    print('health hits a minute %.1f (real 2.7), %.0f health each (real about 8); sizes %s | enemies staggered a minute per player %.0f (real 30)' % (C['hits real'] / T, C['hits hp'] / max(1, C['hits real']) / (C['x_dmg'] / max(1, C['missions'])), {k[10:]: '%.1f' % (v / T) for k, v in sorted(C.items()) if k.startswith('hits size')}, C['staggers'] / T))
    top('blow ', lambda t: '%.1f blows a minute' % (t / T), 20); top('bullet ', lambda t: '%.1f shots a minute' % (t / T), 14); top('grab ', lambda t: '%.2f a minute' % (t / T), 14)
    top('awake ', lambda t: 'average %.0f awake' % (t / max(.1, C['t fight ticks'])), 16)
    print('swings/min %.0f, hits per swing %.2f, within reach %.1f, damage per hit %.0f' % (C['swing n'] / T, C['swing hits'] / max(1, C['swing n']), C['swing near'] / max(1, C['swing n']), C['swing dmg'] / max(1, C['swing hits'])))
if sys.argv[1] == 'show': show(sys.argv[2]); sys.exit()
from h40 import sim, calib, runtime, paths
LUA = '''FD={} local function c(k,v) FD[k]=(FD[k] or 0)+(v or 1) end DC=c M.probe_every=2
local function state(u) return u.disabled and ("held "..u.disabled) or (u.busy_until or 0)>W.t and "getting up" or u.cs.state_name~="walking" and u.cs.state_name or u.using and "using" or u.casting and "casting" or u.in_cover and "cover" or u.reloading and "reloading" or u.vent and "venting" or u.blocking and "blocking" or u.close>=1 and "melee" or u.slot=="slot_secondary" and "shooting" or "moving" end
local ps=PL.setup PL.setup=function(u) ps(u) local h=u.health local a1=h.add_damage
 h.add_damage=function(s,am,pe,act,prof,ty,dir,by,...) local down=u.downed or u.gone local st=state(u) local b=s:current_health() local r={a1(s,am,pe,act,prof,ty,dir,by,...)} local v=b-s:current_health()
  if v>0 and ty~=nil and ty~="buff" then c("hits real") c("hits hp",v) c("hits size "..(v<5 and "<5" or v<15 and "5-15" or v<40 and "15-40" or v<80 and "40-80" or "80+")) end
  if v>0 and not down then local n=by and by.breed and by.breed.name or "none" local k=by and by.attack
   local how=ty=="melee" and (k and (k.target~=u and "melee for another" or k.answered and "melee answered" or k.kind and "melee missed" or "melee unseen") or "melee special") or ty=="ranged" and "bullet" or ty=="explosion" and "blast" or ("ground/"..tostring(ty))
   c("hp cause "..how,v) c("hp state "..st,v) c("hp both "..how.." while "..st,v) c("hp by "..n:gsub("renegade_","r_"):gsub("chaos_","c_"):gsub("cultist_","k_").." "..how:match("^%w+"),v) c("hp close "..math.min(6,u.close),v) end return unpack(r) end end
local cnt=E.count E.count=function(k,...) if k:find("^landed") or k:find("^avoided") then c("blow "..k) elseif k:find("^shot") then c("bullet "..k) elseif k:find("dodged") or k:find("grab") or k=="pounce" or k=="net" or k:find("pushed") then c("grab "..k) end return cnt(k,...) end
local S=require("scripts/extension_systems/weapon/actions/action_sweep") local o=S._run_sweeps
S._run_sweeps=function(s,...) local u=s._player_unit local fresh=not(u.sweep_action==s and u.sweep_t==s._weapon_action_component.start_t) local r,n=o(s,...) if fresh and u.stat then c("swing n") local w=0 for i=1,#W.enemies do local e=W.enemies[i] if HEALTH_ALIVE[e] and E.dist(u,e)<3 then w=w+1 end end c("swing near",w) end return r,n end
function TAP(t,x,th,near)
 for i=1,#W.enemies do local e=W.enemies[i] if HEALTH_ALIVE[e] then local n=e.bb.stagger.num_triggered_staggers if n>(e.fst or 0) then c("staggers") end e.fst=n end end
 for i=1,4 do local u=W.players[i] if not u.gone and not u.downed then c("t player s",0.1) end end
 if th<6 then c("t calm",0.4) for i=1,4 do W.players[i].fd=W.players[i].stat.damage end return end
 for i=1,4 do local u=W.players[i] local w=u.gone and "dead" or u.downed and "down" or state(u)
  if w=="melee" then w=u.slot=="slot_primary" and "melee blade" or "melee gun" if u.slot=="slot_primary" and u.ud:read_component("weapon_action").current_action_name=="none" then w="melee idle" end elseif w=="moving" then w=u.nearest_d<9 and "moving near" or "moving far" end
  c("time "..w,0.1) c("dmg "..w,u.stat.damage-(u.fd or 0)) u.fd=u.stat.damage end
 c("t fight ticks") for i=1,#W.enemies do local e=W.enemies[i] if HEALTH_ALIVE[e] and e.bb.perception.aggro_state=="aggroed" then local bd=99 for j=1,4 do local u=W.players[j] if not u.gone then bd=math.min(bd,E.dist(u,e)) end end
  c("awake "..(e.gun and "gun " or e.breed.tags.special and "special " or e.breed.tags.elite and "elite " or e.breed.tags.monster and "monster " or "lesser ")..(bd<3 and "<3" or bd<8 and "3-8" or bd<20 and "8-20" or "20+")) end end end'''
cfg = json.loads(sys.argv[3]); kw = {k: cfg.pop(k) for k in ('skill', 'coordination') if k in cfg}; J = calib.jobs(60, 1, **kw); T = collections.Counter(); rt = None; n = 0
jobs = [int(x) for x in sys.argv[1].split(',')]
for k in jobs:
    if rt is None: rt = sim.new(); rt.execute(LUA); g = rt.globals()
    rt.execute('FD={}'); j = J[k]
    try: r = sim.run(rt, j['team'], j['order'], j['seed'], j.get('coordination', 0.), cfg=cfg, maxt=float(sys.argv[2]), probe=g.TAP)
    except Exception as e: print('ERR', str(e).split('\n')[:3]); rt = None; continue
    for a, b in g.FD.items(): T[a] += b
    T['missions'] += 1; T['x_dmg'] += cfg.get('x_dmg', 1); T['won'] += r['result'] == 'won'; T['minutes'] += r['time'] / 60; T['swing hits'] += sum(p.get('melee_hits', 0) for p in r['players']); T['swing dmg'] += sum(p['melee_damage'] for p in r['players']); print(k, r['result'], round(r['time']), flush=True)
os.makedirs(paths.RESULTS, exist_ok=True); json.dump(T, open(paths.RESULTS + '/diag_%d.json' % jobs[0], 'w'))
