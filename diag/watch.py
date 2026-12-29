import sys,os,collections; sys.path.insert(0,'.'); sys.stdout.reconfigure(encoding='utf-8')
from h40 import sim,calib,runtime
rt=sim.new(); g=rt.globals(); J=calib.jobs(60,1)
rt.execute('M.probe_every=%d'%(int(float(sys.argv[3])*20) if len(sys.argv)>3 else 60))
for k in [int(x) for x in sys.argv[1].split(',')]:
    j=J[k]; print('##',k,[b['archetype']+'/'+b['melee']['template']+'/'+b['ranged']['template'] for b in j['team']],j['order'][:12]); last=[0]*4
    def probe(t,x,th,n):
        W=g.W; P=[W.players[i] for i in (1,2,3,4)]; near=collections.Counter(e.breed.name.replace('renegade_','r_').replace('chaos_','c_').replace('cultist_','k_') for e in W.enemies.values() if e.bb.perception.aggro_state=='aggroed' and abs(e.pos.x-x)<26)
        s=[]
        for i,u in enumerate(P):
            d=u.stat.damage; st='D' if u.downed else 'X' if u.gone else (u.disabled or '')[:1].upper() or ('C' if u.in_cover else 'R' if u.using else 'h' if u.helping else 'v' if u.vent else 'r' if u.reloading else '*' if u.casting else ' ')
            s.append('%s%3.0f/%3.0f %s%d %5.0f'%(st,u.health.current_health(u.health),u.tough.remaining_toughness(u.tough),(u.slot or '')[5:6],u.close,d-last[i])); last[i]=d
        print('%4.0f x%3.0f thr%4.0f'%(t,x,th),' | '.join(s),' '.join('%s:%d'%(a,b) for a,b in near.most_common(6)))
    r=sim.run(rt,j['team'],j['order'],j['seed'],maxt=float(sys.argv[2]),probe=probe); print(r['result'],round(r['time']),[p['down_log'] for p in r['players']])
