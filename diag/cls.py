"""What the players of one class do with their time and what each action yields.  diag/cls.py jobs maxt {"cls": "psyker", ...cfg}"""
import sys,json,collections; sys.path.insert(0,'.'); sys.stdout.reconfigure(encoding='utf-8')
from h40 import sim,calib,runtime
cfg=json.loads(sys.argv[3]); cls=cfg.pop('cls'); wp=cfg.pop('ranged',None); mw=cfg.pop('melee',None); rt=sim.new(); g=rt.globals(); J=calib.jobs(60,1,skill=cfg.pop('skill',0))
rt.execute('''CL={} CD={} M.probe_every=1 local function c(T,k,v) T[k]=(T[k] or 0)+v end
function TAP(t,x,th,n) for i=1,4 do local u=W.players[i] if u.build.archetype==rawget(_G,'CLS') and (not rawget(_G,'RWP') or u.build.ranged.template==RWP) and (not rawget(_G,'MWP') or u.build.melee.template==MWP) and not u.gone and not u.downed then
 local a=u.ud:read_component("weapon_action").current_action_name:gsub("action_","")
 local k=th<6 and "calm" or u.disabled and "caught" or (u.busy_until or 0)>t and "busy" or u.casting and ("cast "..u.casting.plan.name) or u.in_cover and "cover" or (u.slot or ""):sub(6,8)..": "..a..(u.cs.state_name~="walking" and " ("..u.cs.state_name..")" or "")
 if a=="none" and th>=6 and not u.casting then k=k.." "..(u.blocking and "blocking" or u.vent and "vent" or u.reloading and "reload" or not u.target and "no target" or not u.row and "no row" or (u.input.q.weapon_action and "pending "..u.input.q.weapon_action) or t<u.next_attack and "pause" or "ready") end
 c(CL,k,0.05) c(CD,k,u.stat.damage-(u.cd or 0)) c(CL,"~all",0.05) c(CD,"~all",u.stat.damage-(u.cd or 0)) c(CL,"~heat",A.heat(u)*0.05) c(CL,"~close",u.close*0.05) c(CL,"~row "..(u.row and u.row.name or "none"),0.05) end W.players[i].cd=W.players[i].stat.damage end end''')
rt.execute('rawset(_G,"CLS","%s")'%cls);
if wp: rt.execute('rawset(_G,"RWP","%s")'%wp)
if mw: rt.execute('rawset(_G,"MWP","%s")'%mw)
n=0
for k in [int(x) for x in sys.argv[1].split(',')]:
    j=J[k]
    if not any(b['archetype']==cls and (not wp or b['ranged']['template']==wp) and (not mw or b['melee']['template']==mw) for b in j['team']): continue
    try: r=sim.run(rt,j['team'],j['order'],j['seed'],cfg=cfg,maxt=float(sys.argv[2]),probe=g.TAP); n+=1
    except Exception as e: print(str(e).split('\n')[0]); break
L=dict(g.CL.items()); D=dict(g.CD.items()); T=L.pop('~all',0) or 1; H=L.pop('~heat',0); C=L.pop('~close',0); print('runs',n,'player-min %.1f dmg/min %.0f mean heat %.2f close %.1f'%(T/60,D.get('~all',0)/T*60,H/T,C/T)); rows=[(k,L.pop(k)) for k in list(L) if k.startswith('~row')]
print(' rows:',', '.join('%s %.0f%%'%(k[5:],100*v/T) for k,v in sorted(rows,key=lambda x:-x[1])[:5]))
for k,v in sorted(L.items(),key=lambda x:-x[1])[:20]: print('  %-46s %5.1f%%  %6.0f dmg/min  %4.1f%% of damage'%(k[:46],100*v/T,D.get(k,0)/v*60,100*D.get(k,0)/max(1,D['~all'])))
G=collections.Counter(); H2=collections.Counter()
for k,v in L.items():
    g=k.split(':')[0] if k[:4] in ('sec:','pri:','com:','gre:') else k.split(' ')[0]
    if g=='sec' or g=='pri': g+=' '+('vent' if 'vent' in k else 'reload' if 'reload' in k else 'draw' if 'wield' in k else 'nothing' if ' none' in k else 'attack')
    G[g]+=v; H2[g]+=D.get(k,0)
print('time by kind: '+' | '.join('%s %.0f%% (%.0f%% of damage)'%(k,100*v/T,100*H2[k]/max(1,D['~all'])) for k,v in G.most_common(14)))
print('doing nothing, why: '+' | '.join('%s %.1f%%'%(k,100*v/T) for k,v in sorted(L.items(),key=lambda x:-x[1]) if ' none' in k)[:900])
