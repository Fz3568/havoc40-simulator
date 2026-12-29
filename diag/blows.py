"""Melee blows: what the target did about each and what it cost.  diag/blows.py jobs maxt cfg"""
import sys,json,collections; sys.path.insert(0,'.'); sys.stdout.reconfigure(encoding='utf-8')
from h40 import sim,calib,runtime
rt=sim.new(); g=rt.globals(); cfg=json.loads(sys.argv[3]); J=calib.jobs(60,1,skill=cfg.pop('skill',0))
rt.execute('''BL={} BH={} BN={} local function c(T,k,v) T[k]=(T[k] or 0)+v end
local od=PL.dodge PL.dodge=function(u,...) local ok=od(u,...) u.ans={W.t,ok and "dodged" or ("dodge refused: "..(u.cs.state_name~="walking" and u.cs.state_name or W.t<(u.ud:read_component("dodge_character_state").cooldown or 0) and "cooldown" or "other"))} return ok end
local MA=require("scripts/utilities/minion_attack") local om=MA.melee
MA.melee=function(e,br,sp,bb,tg,a,...) local k=e.attack local h0=tg.health and tg.health:current_health() or 0 local t0=tg.tough and tg.tough:remaining_toughness() or 0
 local dodged=sp.target_dodged_during_attack local isd=tg.cs and tg.cs.state_name=="dodging" local blk=tg.ud and tg.ud:read_component("block").is_blocking local slide=tg.slide_until and tg.slide_until>W.t
 local ex,ey,px,py=e.pos.x,e.pos.y,tg.pos and tg.pos.x or 0,tg.pos and tg.pos.y or 0
 local r={om(e,br,sp,bb,tg,a,...)} if tg.stat and not tg.downed then local h=h0-tg.health:current_health() local tt=t0-tg.tough:remaining_toughness()
  local w=k and (k.target~=tg and "for another" or k.answered and "answered" or k.kind and "missed" or "unseen") or "?"
  local st=tg.disabled and "held" or (tg.busy_until or 0)>W.t and "getting up" or tg.using and "using" or tg.casting and "casting" or tg.cs.state_name~="walking" and tg.cs.state_name or slide and "sliding" or "walking"
  local an=tg.ans and W.t-tg.ans[1]<0.45 and tg.ans[2] or "no dodge tried"
  local kind=e.breed.tags.monster and "monster" or (e.breed.tags.elite or e.breed.tags.ogryn) and "heavy" or "light"
  local key=kind.." | "..w.." | "..st.." | "..an.." | "..(dodged and "counted as dodged" or "not dodged").." | "..(blk and "blocking" or "no block")
  c(BN,key,1) if h>0 or tt>0 then c(BL,key,1) c(BH,key,h) end end return unpack(r) end''')
pm=0
for k in [int(x) for x in sys.argv[1].split(',')]:
    j=J[k]
    try: r=sim.run(rt,j['team'],j['order'],j['seed'],cfg=cfg,maxt=float(sys.argv[2])); pm+=r['time']/15
    except Exception as e: print(str(e).split('\n')[0]); break
N=dict(g.BN.items()); L=dict(g.BL.items()); H=dict(g.BH.items()); T=sum(H.values()) or 1; print('player-min %.0f blows/min %.1f landed %.0f%% health/min %.1f'%(pm,sum(N.values())/pm,100*sum(L.values())/sum(N.values()),T/pm))
for k,v in sorted(H.items(),key=lambda x:-x[1])[:22]: print('  %4.1f%% of health  %5.2f blows/min  landed %3.0f%%  %s'%(100*v/T,N[k]/pm,100*L.get(k,0)/N[k],k))
