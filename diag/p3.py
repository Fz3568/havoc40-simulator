import sys, json; sys.path.insert(0, '.')
from h40 import sim, policy, community, builds, runtime
o = json.loads(sys.argv[3]); rt = sim.new(); policy.bench_world(rt); g = rt.globals()
b = [builds.from_community(p) for m in community.havoc40(300) for p in m['players'] if p['ranged'] == 'forcestaff_p3_m1' and builds.usable(p)][int(sys.argv[1].split(',')[0])]
rt.execute('''OUT={} local C=require("scripts/extension_systems/weapon/actions/action_chain_lightning") local d=C._deal_damage
C._deal_damage=function(self,t,ti,...) local before=0 for i=1,#W.enemies do local e=W.enemies[i] if HEALTH_ALIVE[e] then before=before+e.health:current_health() end end d(self,t,ti,...) local after=0 for i=1,#W.enemies do local e=W.enemies[i] if HEALTH_ALIVE[e] then after=after+e.health:current_health() end end
 local ch=self._action_module_charge_component.charge_level local tm=self._targeting_module_component
 OUT[#OUT+1]=string.format("t %.2f in action %.2f s, charge %.2f, targets hit %d (finder %s %s %s), damage %.0f, alive %d, crit %s",t,ti,ch,#self._temp_targets,tostring(tm.target_unit_1~=nil),tostring(tm.target_unit_2~=nil),tostring(tm.target_unit_3~=nil),before-after,#W.enemies,tostring(self._critical_strike_component.is_active)) end''')
f = rt.eval('function(b,loop) local u=P.new(1,b,Vector3(20,0,0)) u.skill={melee_weakspot=.46,ranged_weakspot=.26,cleave_weakspot=.95,hits_shield=.3,melee_whiff=.03,aim_error=.02} B.note_full(u) OUT={} local d=B.try(u,"slot_secondary",{},loop,B.far.horde,8) return d end')
for loop in (['charge', 'shoot_charged', 'shoot_charged_release'], ['charge', 'shoot_charged', '~spent'], ['charge', '~full', 'shoot_charged', '~spent']):
    print(loop, 'dps %.0f' % f(runtime.lua(rt, b), runtime.lua(rt, loop)))
    for x in list(g.OUT.values())[:7]: print('   ', x)
