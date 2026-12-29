import sys,time; sys.path.insert(0,'.'); sys.stdout.reconfigure(encoding='utf-8')
from h40 import runtime,spawntest,havoc,missions,community,builds
rt=runtime.new('world.lua','player.lua','combat.lua','driver.lua','things.lua','enemies.lua','players.lua'); g=rt.globals()
P=[p for m in community.havoc40() for p in m['players'] if builds.usable(p)]
B=lambda k:builds.from_community([p for p in P if p['class']==k][1])
spec=dict(seed=1,cfg=spawntest.CFG,level=missions.level('hm_cartel'),havoc_data=havoc.order('hm_cartel'),mission='hm_cartel',challenge=5,resistance=5,arenas=missions.arenas('hm_cartel'),players=[B('veteran')])
f=rt.eval('''function(breed, n, secs, dist, god)
  for i = 1, #W.enemies do local e = W.enemies[i] if HEALTH_ALIVE[e] then W.kill(e) end end W.sweep() T.list = {}
  local u = W.players[1] W.dt = 0.05
  u.pos.x, u.pos.y = 60, 0
  if u.gone then PL.rescue(u, u, W.t) end if u.disabled then PL.release(u) end if u.downed then PL.get_up(u, W.t) end u.cs.state_name = "walking" W.t = W.t + 5
  u.incoming = {} E.stats = {} for k in pairs(u.stat) do u.stat[k] = 0 end
  u.health:_set_damage(0) u.health:_set_permanent_damage(0)
  Toughness = Toughness or 0
  for i = 1, n do Managers.state.minion_spawn:spawn_minion(breed, Vector3(60 + dist + (i % 3) * 0.6, (i - n / 2) * 0.8, 0), Quaternion.identity(), 2, { optional_aggro_state = "aggroed", optional_target_unit = u }) end
  local start = W.t local hp0 = 0 local first
  while W.t - start < secs do
    W.t = math.floor((W.t + 0.05) * 20 + 0.5) / 20
    u.target = nil
    PL.frame(u, 0.05, W.t)
    E.update(0.05, W.t) T.update(0.05, W.t)
    if u.health:current_health() < 60 and god then u.health:_set_damage(0) u.health:_set_permanent_damage(0) end
    if u.downed and not first then first = W.t - start end
    if u.gone then break end
    W.sweep()
  end
  return u.stat.damage_taken, u.stat.hits_taken, first or (u.gone and W.t - start), u.disabled or (u.gone and "dead")
end''')
seen=set()
g.W.new_mission(runtime.lua(rt,spec))
for spec_ in (sys.argv[1] if len(sys.argv)>1 and ':' in sys.argv[1] else 'chaos_armored_infected:6:8,renegade_melee:3:8,renegade_executor:1:8,chaos_ogryn_executor:1:8,renegade_berzerker:1:8,renegade_rifleman:3:14,renegade_gunner:1:14,chaos_ogryn_gunner:1:14,renegade_shocktrooper:1:10,renegade_plasma_gunner:1:12,renegade_sniper:1:30,renegade_netgunner:1:12,chaos_hound:1:12,cultist_mutant:1:15,chaos_poxwalker_bomber:1:10,renegade_grenadier:1:18,cultist_grenadier:1:18,renegade_flamer:1:10,cultist_flamer:1:10,chaos_poxwalker_spewer:1:8,chaos_ogryn_bulwark:1:8,chaos_plague_ogryn:1:15,chaos_spawn:1:15,chaos_beast_of_nurgle:1:12,renegade_captain:1:12,cultist_berzerker:1:8,chaos_ogryn_houndmaster:1:12,cultist_assault:3:12,renegade_twin_captain_two:1:12').split(','):
    b,n,d=spec_.split(':'); t=time.time()
    try:
        g.W.new_mission(runtime.lua(rt,spec)); t=time.time()
        r=f(b,int(n),20.,float(d),True); s={k:v for k,v in g.E.stats.items()}; print('%-26s x%s dmg %5.0f hits %3d first down %s %s | %.2fs %s'%(b,n,r[0],r[1],'%.1f'%r[2] if r[2] else '-',r[3] or '',time.time()-t,s))
    except Exception as e:
        k=str(e).split('\n')[0]; print(b,'!!',' / '.join(str(e).split('\n')[:7])[:900] if k not in seen else 'same: '+k[-60:]); seen.add(k)
print(sorted(((v,k) for k,v in g.STUBS.items() if not k.startswith(('Color','fx_system','player_fx'))),reverse=True)[:30])
