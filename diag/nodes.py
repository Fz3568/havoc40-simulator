"""What every defensive talent, curio or blessing of one build is worth: toughness it gives back, toughness and health damage it prevents.
   diag/nodes.py jobs maxt {"build": {..}, "mates": [..], "seed": 1, "skill": 1, "coordination": 2}   prints "ND {...}";
   python -E diag/nodes.py sum <report file>   adds up, per minute alive.  Prevented = what the hits would have cost without this one effect"""
import sys, json, collections; sys.path.insert(0, '.'); sys.stdout.reconfigure(encoding='utf-8')
if sys.argv[1] == 'sum':
    T = collections.Counter()
    for l in open(sys.argv[2], encoding='utf-8'):
        if l.startswith('ND '): T.update(json.loads(l[3:]))
    mi = T['time'] / 60; print('%d missions, %.0f minutes, won %d | lost a minute: toughness %.0f, health %.1f | regained: %.0f' % (T['missions'], mi, T['won'], T['lost tough'] / mi, T['lost health'] / mi, sum(v for k, v in T.items() if k.startswith('gain ')) / mi))
    names = sorted({k.split(' ', 1)[1] for k in T if k.split(' ')[0] in ('gain', 'savet', 'saveh', 'waste')}, key=lambda n: -(T['gain ' + n] + T['savet ' + n] + 3 * T['saveh ' + n]))
    print('%-64s %8s %8s %9s %9s' % ('a minute', 'regained', 'wasted', 'prevented', 'health'))
    for n in names[:45]: print('%-64s %8.1f %8.1f %9.1f %9.2f' % (n[:64], *[T[k + ' ' + n] / mi for k in ('gain', 'waste', 'savet', 'saveh')]))
    sys.exit()
from h40 import sim, compare
LUA = '''ND = {} CURB = nil local function c(k, v) ND[k] = (ND[k] or 0) + v end
local BT = require("scripts/settings/buff/buff_templates") local BS = require("scripts/settings/buff/buff_settings") local BASE = BS.stat_buff_type_base_values
local function wrap(name, f) return function (...) local old = CURB CURB = name local r = { f(...) } CURB = old return unpack(r, 1, table.maxn(r)) end end
for name, t in pairs(BT) do if type(t) == "table" and rawget(t, "class_name") then
  for _, k in ipairs({ "update_func", "proc_func", "start_func", "stop_func", "interval_func", "refresh_func", "on_add_stack_func" }) do if type(rawget(t, k)) == "function" then t[k] = wrap(name, t[k]) end end
  local s = rawget(t, "specific_proc_func") if type(s) == "table" then for k, f in pairs(s) do if type(f) == "function" then s[k] = wrap(name, f) end end end end end
local MULT = { { "toughness_damage_taken_multiplier", "toughness_damage_taken_modifier", nil }, { "melee_toughness_damage_taken_multiplier", "melee_toughness_damage_taken_modifier", "melee" }, { "ranged_toughness_damage_taken_multiplier", "ranged_toughness_damage_taken_modifier", "ranged" } }
local DR = { { "damage_taken_multiplier", "damage_taken_modifier", nil }, { "melee_damage_taken_multiplier", "melee_damage_taken_modifier", "melee" }, { "ranged_damage_taken_multiplier", nil, "ranged" } }
local function parts(u, list, ty)                             -- per effect: how much larger the hit would be without it
  local full, out = u.buffs:stat_buffs(), {}
  local seen = {}
  for _, b in pairs(u.buffs._buffs) do
    local temp = setmetatable({ _modified_stats = {} }, { __index = BASE })
    local ok = pcall(b.update_stat_buffs, b, temp, W.t)
    if ok then
      local f = 1
      for _, m in ipairs(list) do if not m[3] or m[3] == ty then
        local a = rawget(temp, m[1]) if a and a > 0 then f = f / a end
        local d = m[2] and rawget(temp, m[2]) if d then local now = full[m[2]] or 1 local without = now - (d - BASE[m[2]]) if now > 0.02 then f = f * without / now end end
      end end
      if math.abs(f - 1) > 1e-6 then local n = b._template.name seen[n] = (seen[n] or 1) * f end
    end
  end
  return seen
end
local ps = PL.setup PL.setup = function(u) ps(u)
  local t, h = u.tough, u.health
  local hp = t._handle_procs t._handle_procs = function(s, w, r, why, ...) if u == W.players[1] then local n = CURB or ("(" .. tostring(why) .. ")") c("gain " .. n, r) c("waste " .. n, math.max(0, w - r)) end return hp(s, w, r, why, ...) end
  local a = t.add_damage t.add_damage = function(s, am, res, act, prof, ty, ...)
    local b = s:remaining_toughness() local r = a(s, am, res, act, prof, ty, ...) local lost = b - s:remaining_toughness()
    if lost > 0 and u == W.players[1] and not u.downed then c("lost tough", lost) for n, f in pairs(parts(u, MULT, ty)) do c("savet " .. n, lost * (f - 1)) end for n, f in pairs(parts(u, DR, ty)) do c("savet " .. n, lost * (f - 1)) end end return r end
  local d = h.add_damage h.add_damage = function(s, am, perm, unit, prof, ty, ...)
    local b = s:damage_taken() local r = { d(s, am, perm, unit, prof, ty, ...) } local lost = s:damage_taken() - b
    if lost > 0 and u == W.players[1] and not u.downed then c("lost health", lost) for n, f in pairs(parts(u, DR, ty)) do c("saveh " .. n, lost * (f - 1)) end end return unpack(r, 1, table.maxn(r)) end
end
function TAP() local u = W.players[1] if not u.gone and not u.downed then c("time", 0.1) end end'''
o = json.loads(sys.argv[3]); J = compare.jobs([o['build']], 60, seed=o.get('seed', 1), skill=o.get('skill', 1.), team_skill=o.get('team_skill', 0.), coordination=o.get('coordination', 2.), mates=o.get('mates')); rt = None; T = collections.Counter()
for k in [int(x) for x in sys.argv[1].split(',')]:
    if rt is None: rt = sim.new(); rt.execute(LUA); rt.execute('M.probe_every = 2')
    rt.execute('ND = {}'); j = J[k]
    try: r = sim.run(rt, j['team'], j['order'], j['seed'], j['coordination'], maxt=float(sys.argv[2]), probe=rt.globals().TAP)
    except Exception as e: print('ERR', str(e).split('\n')[:4], flush=True); rt = None; continue
    for a, b in rt.globals().ND.items(): T[a] += b
    T['missions'] += 1; T['won'] += r['result'] == 'won'
print('ND ' + json.dumps(T), flush=True)
