import sys,json,collections; sys.path.insert(0,'.'); sys.stdout.reconfigure(encoding='utf-8')
from h40 import sim,calib,runtime
rt=sim.new(); g=rt.globals(); J=calib.jobs(60,1); cfg=json.loads(sys.argv[3])
rt.execute('''HL={} M.probe_every=40 local HM=require("scripts/managers/horde/horde_manager") local o=HM.horde
HM.horde=function(self,ty,tn,...) local r={o(self,ty,tn,...)} HL[#HL+1]=string.format("%.0fs %s/%s ok=%s at x=%.0f awake=%d",W.t,tostring(ty),tostring(tn),tostring(r[1]),W.anchor and W.anchor.x or 0,NEAR or 0) return unpack(r) end function TAP(t,x,th,n) NEAR=n end''')
for k in [int(x) for x in sys.argv[1].split(',')]:
    j=J[k]; rt.execute('HL={}'); r=sim.run(rt,j['team'],j['order'],j['seed'],cfg=cfg,maxt=float(sys.argv[2]),probe=g.TAP); print('job',k,*list(g.HL.values()),sep='\n   ')
