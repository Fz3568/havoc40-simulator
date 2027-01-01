-- What a build can do with its weapons: tries the weapon's own input combinations on dummies with real Havoc 40 health and
-- armour and records damage per second, control and ammunition cost. The agent then picks attacks from these results.
local V3 = Vector3
B = {}
local B = B
local min, max, abs, floor, random, huge = math.min, math.max, math.abs, math.floor, math.random, math.huge
local WT = require("scripts/settings/equipment/weapon_templates/weapon_templates")
-- dummy set-ups: breed, number, distance to the first, spacing
B.near = {
	horde = { "chaos_armored_infected", 16, 1.85, 0.35, 3 }, flak = { "renegade_executor", 1, 2.0, 0 }, rager = { "renegade_berzerker", 1, 1.9, 0 }, carapace = { "chaos_ogryn_executor", 1, 2.3, 0 }, monster = { "chaos_plague_ogryn", 1, 2.8, 0 },
}
B.far = {
	horde = { "chaos_armored_infected", 16, 6.5, 0.45, 4 }, flak = { "renegade_executor", 1, 12, 0 }, rager = { "renegade_berzerker", 1, 10, 0 }, carapace = { "chaos_ogryn_executor", 1, 11, 0 }, monster = { "chaos_plague_ogryn", 1, 9, 0 }, special = { "renegade_gunner", 1, 16, 0 },
}
local SKIP = { "^wield", "^inspect", "^grenade_ability", "^combat_ability", "^block", "^push", "reload", "vent", "cancel", "rewield", "unwield", "flashlight", "^weapon_special$" }
local function skip(n) for _, p in ipairs(SKIP) do if n:find(p) then return true end end end
-- every input sequence the weapon's own input hierarchy allows, up to three presses deep
function B.sequences(tpl)
	local out, seen = {}, {}
	local h = tpl.action_input_hierarchy
	local function visit(list, path, depth)
		for _, node in ipairs(list) do
			local n, tr = node.input, node.transition
			if n and not skip(n) then
				local p = {}
				for i = 1, #path do p[i] = path[i] end
				p[#p + 1] = n
				local key = table.concat(p, ">")
				if not seen[key] then seen[key] = true out[#out + 1] = p end
				if type(tr) == "table" and depth < 3 then visit(tr, p, depth + 1) end
			end
		end
	end
	if type(h) == "table" then visit(h, {}, 1) end
	-- streams (flames, chain lightning) are held until the charge or clip is spent instead of being let go at once
	local kind = {}
	for name, act in pairs(tpl.actions) do
		if act.start_input then kind[act.start_input] = kind[act.start_input] or act.kind end
		for input, to in pairs(act.allowed_chain_actions or {}) do
			local list = to.action_name and { to } or to
			for _, x in ipairs(list) do local b = x.action_name and tpl.actions[x.action_name] if b and (b.kind == "chain_lightning" or b.kind == "flamer_gas") then kind[input] = b.kind end end
		end
	end
	for i = 1, #out do
		local p = out[i]
		local k = kind[p[#p]]
		if (k == "chain_lightning" or k == "flamer_gas") and not p[#p]:find("release") then
			local c = {}
			for x = 1, #p do c[x] = p[x] end
			c[#c + 1] = "~spent"
			out[#out + 1] = c
		end
	end
	for i = 1, #out do                                       -- charge weapons: the same path, waiting for a full charge
		local p = out[i]
		for j = 1, #p - 1 do
			if p[j]:find("charge") and not p[j]:find("release") or p[j] == "shoot_pressed" and p[j + 1]:find("release_charged") or p[j] == "zoom_shoot_hold" then
				local c = {}
				for x = 1, j do c[x] = p[x] end
				c[#c + 1] = "~full"
				for x = j + 1, #p do c[#c + 1] = p[x] end
				out[#out + 1] = c
				break
			end
		end
	end
	return out
end
local function clear_field()
	for i = 1, #W.enemies do local e = W.enemies[i] if HEALTH_ALIVE[e] then e.blown = true W.kill(e) end end
	W.sweep()
	T.list = {}
end
B.clear_field = clear_field
local function place(spec, k, u)
	local br, n, d, gap = spec[1], spec[2], spec[3], spec[4]
	local i = (k - 1) % n
	local a = (i - (n - 1) / 2) * gap / max(d, 1)
	local r = d + (i % (spec[5] or 2)) * 0.8                    -- hordes stand several rows deep
	local e = Managers.state.minion_spawn:spawn_minion(br, V3(u.pos.x + r * math.cos(a), r * math.sin(a), 0), Quaternion.identity(), 2, { optional_aggro_state = "aggroed" })
	e.rot = Quaternion.look(V3(-1, 0, 0))
	return e
end
-- runs one repeated sequence for `secs`; returns damage/s, kills/s, staggers/s per enemy, ammunition used/s
-- what is already on is not pressed again: a power mode that stays on would be switched off, and a gun that is already up ignores the button for as long as one waits
local AIMS = { zoom = true, brace = true, brace_pressed = true, brace_held = true }
function B.powered(u, tok)
	if tok == "special_action" then return u.slot == "slot_primary" and u.ud:read_component("slot_primary").special_active and true or false end
	return AIMS[tok] and u.slot == "slot_secondary" and u.ud:read_component("alternate_fire").is_active and true or false
end
-- What the hands are at when the next button of a sequence is due. "on": the weapon is doing just that already and would ignore the button; "lost": what it
-- belongs to has been broken off, by a dodge or a blow; otherwise, where a held button is in the way, the input that lets go of it
local buttons = {}
local function button_map(name, tpl)                           -- which buttons start something with free hands, and which lead to each action
	local m = { starts = {}, leads = {}, aims = {} }
	local function leads(action, input) if action then m.leads[action] = m.leads[action] or {} m.leads[action][input] = true end end
	for n, x in pairs(tpl.actions) do
		if x.start_input then m.starts[x.start_input] = true leads(n, x.start_input) if x.kind == "aim" then m.aims[x.start_input] = true end end
		for input, to in pairs(x.allowed_chain_actions or {}) do
			if to.action_name then leads(to.action_name, input) else for _, y in ipairs(to) do leads(y.action_name, input) end end
		end
	end
	buttons[name] = m
	return m
end
function B.hands(u, tok)
	local name = u.slot == "slot_primary" and u.build.melee.template or u.slot == "slot_secondary" and u.build.ranged.template
	local tpl = name and WT[name]
	if not tpl or tok:sub(1, 1) == "~" then return nil end
	local m = buttons[name] or button_map(name, tpl)
	local cur = u.ud:read_component("weapon_action").current_action_name
	local a = tpl.actions[cur]
	if a and a.allowed_chain_actions and a.allowed_chain_actions[tok] then return nil end
	if a and m.leads[cur] and m.leads[cur][tok] or m.aims[tok] and u.slot == "slot_secondary" and u.ud:read_component("alternate_fire").is_active then return "on" end
	if a and a.total_time == huge and a.stop_input then return a.stop_input end
	return not m.starts[tok] and "lost" or nil
end
function B.trigger(u)                                         -- the input that stops a gun, flame or stream which runs as long as its button is held; a charge is no such thing
	if u.slot ~= "slot_secondary" then return nil end
	local a = WT[u.build.ranged.template].actions[u.ud:read_component("weapon_action").current_action_name]
	local k = a and a.stop_input and a.kind or ""
	return (k:find("shoot") or k == "flamer_gas" or k == "chain_lightning") and (a.minimum_hold_time or 0) <= W.t - (u.ud:read_component("weapon_action").start_t or 0) and a.stop_input or nil
end
function B.hands_off(u)                                       -- lets go of everything that keeps one from running: trigger, sights, what was pressed last. Loading goes on
	local q = u.input.q
	u.seq_i, u.pre_i, u.macro, u.asked = 1, 1, nil, nil
	if u.reloading then return end
	local off = B.trigger(u)
	if not off and (u.slot == "slot_primary" or u.slot == "slot_secondary") then      -- a charge or a wind-up held back slows one down more than anything
		local x = WT[u.slot == "slot_primary" and u.build.melee.template or u.build.ranged.template].actions[u.ud:read_component("weapon_action").current_action_name]
		if x and x.total_time == huge and x.stop_input then off = x.stop_input end
	end
	if not off and u.slot == "slot_secondary" and u.ud:read_component("alternate_fire").is_active then
		for _, a in pairs(WT[u.build.ranged.template].actions) do if a.kind == "unaim" and a.start_input then off = a.start_input break end end
	end
	if off then if q.weapon_action ~= off then u.input:press("weapon_action", off, off) end else q.weapon_action = nil end
end
function B.try(u, slot, prefix, loop, spec, secs)
	clear_field()
	W.dt = 0.05
	W.t = floor((W.t + 6) * 20 + 0.5) / 20
	local n = spec[2]
	local list = {}
	for i = 1, n do list[i] = place(spec, i, u) end
	W.dirty = true
	-- fresh hands: full ammunition, no heat or peril, no leftovers of the last run
	u.input.q, u.input.raw = {}, {}
	local sec = u.ud:write_component("slot_secondary")
	if u.full_ammo then for k, v in pairs(u.full_ammo.clip) do sec.current_ammunition_clip[k] = v end sec.current_ammunition_reserve = u.full_ammo.reserve end
	sec.overheat_current_percentage, sec.overheat_state = 0, "idle"
	local wc = u.ud:write_component("warp_charge")
	wc.current_percentage, wc.state = 0, "idle"
	-- put the weapon away and take it out again: ends aiming, charging and any running attack
	local other = slot == "slot_primary" and "slot_secondary" or "slot_primary"
	if u.slot == slot then P.wield(u, other, W.t) end
	P.wield(u, slot, W.t)
	local act = u.ud:read_component("weapon_action")
	u.target = list[1]
	for _ = 1, 40 do
		W.breathe()
		W.t = floor((W.t + 0.05) * 20 + 0.5) / 20
		D.face(u, u.target)
		D.frame(u, 0.05, W.t)
		if act.current_action_name == "none" then break end
	end
	wc.current_percentage, wc.state = 0, "idle"
	local start = W.t
	local dealt, killed, stag = 0, 0, 0
	local hp = {}
	for i = 1, n do hp[i] = list[i].health:current_health() list[i].bench_nb = #list[i].buffs._buffs end
	local k, pre, since = 1, 1, W.t
	u.err_ground_x, u.err_ground_y = 0.5, 0.5
	local res0 = B.ammo(u, slot)
	local used = 0
	local fired_dry = false
	local reloading
	local rin = slot == "slot_secondary" and B.reload_input(WT[u.build.ranged.template])
	while W.t - start < secs do
		W.breathe()
		W.t = floor((W.t + 0.05) * 20 + 0.5) / 20
		local t = W.t
		local tg
		for i = 1, n do if HEALTH_ALIVE[list[i]] and (not tg or abs(list[i].pos.y) < abs(tg.pos.y)) then tg = list[i] end end
		u.target = tg
		if u.input.q.weapon_action and t - since > 1.8 then u.input.q.weapon_action = nil pre, k = 1, 1 end
		local clip, cmax, res = 1, 0, 0
		if slot == "slot_secondary" then clip, cmax, res = B.clip(u) end
		if cmax > 0 and clip <= 0 and res > 0 and not reloading then reloading, u.input.q.weapon_action = t, nil end
		if reloading then
			if clip >= cmax or t - reloading > 8 or clip > 0 and act.current_action_name == "none" and t - reloading > 1 then reloading, u.input.q.weapon_action = nil, nil pre, k = 1, 1
			elseif not u.input.q.weapon_action and not act.current_action_name:find("reload") and rin then u.input:press("weapon_action", rin, rin) since = t end
		elseif not u.input.q.weapon_action then
			local tok
			if pre <= #prefix then tok = prefix[pre] else tok = loop[k] end
			if B.powered(u, tok) then
				if pre <= #prefix then pre = pre + 1 else k = k % #loop + 1 end
				if pre <= #prefix then tok = prefix[pre] else tok = loop[k] end
			end
			if tok:sub(1, 1) == "~" and not B.waited(u, tok, t - since) then tok = nil
			else
				if pre <= #prefix then pre = pre + 1 else k = k % #loop + 1 end
				if tok:sub(1, 1) ~= "~" then u.input:press("weapon_action", tok, tok) end
				since = t
			end
		end
		if W.t - start < 0.6 and slot == "slot_secondary" then sec.overheat_current_percentage = 0 end
		D.face(u, tg)
		D.frame(u, 0.05, t)
		T.update(0.05, t)
		for i = 1, n do
			local e = list[i]
			if HEALTH_ALIVE[e] then
				if floor(t * 20 + 0.5) % 2 == 0 then e.buffs:update(e, 0.1, t) end
			end
			if HEALTH_ALIVE[e] then
				local h = e.health:current_health()
				if h < hp[i] then dealt = dealt + hp[i] - h hp[i] = h end
				local st = e.bb.stagger
				if st.num_triggered_staggers > 0 then stag = stag + 1 e.staggered_until = t + st.duration st.num_triggered_staggers = 0 st.controlled_stagger = false end
				if e.staggered_until and t > e.staggered_until then e.staggered_until = nil end
			else
				dealt = dealt + hp[i]
				killed = killed + 1
				list[i] = place(spec, i, u)
				hp[i] = list[i].health:current_health()
				list[i].bench_nb = #list[i].buffs._buffs
			end
		end
		W.sweep()
		if u.ud:read_component("knocked_down_state_input").knock_down or wc.current_percentage >= 0.97 or sec.overheat_current_percentage >= 0.97 then fired_dry = true break end
	end
	local span = max(0.5, W.t - start)
	-- what was set alight or made to bleed goes on after the attack: that damage counts too
	for _ = 1, 50 do
		local any = false
		W.t = floor((W.t + 0.1) * 20 + 0.5) / 20
		for i = 1, n do
			local e = list[i]
			if HEALTH_ALIVE[e] and #e.buffs._buffs > (e.bench_nb or 0) then
				any = true
				e.buffs:update(e, 0.1, W.t)
				if HEALTH_ALIVE[e] then local h = e.health:current_health() if h < hp[i] then dealt = dealt + hp[i] - h hp[i] = h end else dealt = dealt + hp[i] killed = killed + 1 hp[i] = 0 end
			end
		end
		W.breathe()
		if not any then break end
	end
	local a1 = B.ammo(u, slot)
	return dealt / span, killed / span, stag / span / n, (res0 - a1) / span, span, max(wc.current_percentage or 0, sec.overheat_current_percentage or 0) / span
end
local reload_of = {}
function B.reload_input(tpl)
	local r = reload_of[tpl.name]
	if r == nil then
		r = false
		local names = {}
		for n in pairs(tpl.actions) do names[#names + 1] = n end
		table.sort(names)
		for _, n in ipairs(names) do local a = tpl.actions[n] if a.kind and a.kind:find("reload") and a.start_input and not a.start_input:find("brace") then r = a.start_input break end end
		if not r and tpl.action_inputs.reload then r = "reload" end
		reload_of[tpl.name] = r
	end
	return r
end
function B.clip(u)
	local s = u.ud:read_component("slot_secondary")
	local c, m = 0, 0
	for _, v in pairs(s.current_ammunition_clip or {}) do if type(v) == "number" then c = c + v end end
	for _, v in pairs(s.max_ammunition_clip or {}) do if type(v) == "number" then m = m + v end end
	return c, m, s.current_ammunition_reserve or 0
end
-- "~full": the charge is complete; "~spent": the stream has run out
function B.waited(u, tok, waited)
	if tok == "~full" then return B.charged(u, waited) end
	if waited > 3.5 then return true end
	if waited < 0.3 then return false end
	local act = u.ud:read_component("weapon_action")
	local tpl = WT[u.slot == "slot_secondary" and u.build.ranged.template or u.build.melee.template]
	local a = tpl.actions[act.current_action_name]
	return not a or a.kind ~= "chain_lightning" and a.kind ~= "flamer_gas"
end
function B.charged(u, waited) return u.ud:read_component("action_module_charge").charge_level >= 0.97 or waited > 3 end
function B.ammo(u, slot)
	local s = u.ud:read_component(slot == "slot_primary" and "slot_primary" or "slot_secondary")
	local c = 0
	for _, v in pairs(s.current_ammunition_clip or {}) do if type(v) == "number" then c = c + v end end
	return c + (s.current_ammunition_reserve or 0)
end
local function note_full(u)
	local s = u.ud:read_component("slot_secondary")
	local c = {}
	for k, v in pairs(s.current_ammunition_clip or {}) do c[k] = v end
	u.full_ammo = { clip = c, reserve = s.current_ammunition_reserve }
end
B.note_full = note_full
local MELEE = { { "L", "L" }, { "H", "H" }, { "L", "H" }, { "L", "L", "H" }, { "H", "L" }, { "H", "H", "L" } }
local function expand(p, special)
	local o = {}
	for _, c in ipairs(p) do
		if special then o[#o + 1] = special end
		o[#o + 1] = "start_attack"
		o[#o + 1] = c == "L" and "light_attack" or "heavy_attack"
	end
	return o
end
-- the whole table for one build. Results are per attack and enemy class: { dps, kills/s, control/s, ammo/s }
function B.bench(build, secs)
	secs = secs or 6
	local result = { melee = {}, ranged = {}, errors = {} }
	for k = #W.players, 1, -1 do ScriptUnit.remove_unit(W.players[k]) W.players[k] = nil end
	local u = P.new(1, build, V3(20, 0, 0))
	note_full(u)
	local function run(group, slot, name, prefix, loop, sets, s)
		local row = { name = name, prefix = prefix, loop = loop, class = {} }
		for cls, spec in pairs(sets) do
			local ok, a, b, c, d, e, f = pcall(B.try, u, slot, prefix, loop, spec, s)
			if ok then row.class[cls] = { a, b, c, d, e, f }
			else
				result.errors[#result.errors + 1] = name .. " " .. cls .. ": " .. tostring(a):sub(1, 160)
				D.acting, E.shooter, E.attacker = nil, nil, nil
				ScriptUnit.remove_unit(u) W.players[1] = nil
				u = P.new(1, build, V3(20, 0, 0))
				note_full(u)
				return
			end
		end
		group[#group + 1] = row
	end
	-- melee
	local mt = WT[build.melee.template]
	local special = mt.action_inputs.special_action and "special_action" or nil
	for _, p in ipairs(MELEE) do run(result.melee, "slot_primary", table.concat(p), {}, expand(p), B.near, secs) end
	if special then for _, p in ipairs({ MELEE[1], MELEE[2], MELEE[3] }) do run(result.melee, "slot_primary", "S" .. table.concat(p), {}, expand(p, special), B.near, secs) end end
	-- ranged: screen every input path on one target, keep the best few for the full table
	local rt = WT[build.ranged.template]
	local seqs = B.sequences(rt)
	local screen = {}
	for _, q in ipairs(seqs) do
		for hold = 0, #q - 1 do                              -- "hold" presses are kept (aiming, bracing), the rest repeats
			local pre, loop = {}, {}
			for i = 1, #q do if i <= hold then pre[#pre + 1] = q[i] else loop[#loop + 1] = q[i] end end
			local ok, a, _, _, _, span = pcall(B.try, u, "slot_secondary", pre, loop, B.far.flak, 2.5)
			local a2 = 0
			if ok then local ok2, h = pcall(B.try, u, "slot_secondary", pre, loop, B.far.horde, 2.5) if ok2 then a2 = h else ok, a = false, h end end
			if not ok then
				result.errors[#result.errors + 1] = "ranged " .. table.concat(q, ">") .. ": " .. tostring(a):sub(1, 160)
				D.acting, E.shooter, E.attacker = nil, nil, nil
				ScriptUnit.remove_unit(u) W.players[1] = nil
				u = P.new(1, build, V3(20, 0, 0))
				note_full(u)
			elseif a + a2 > 5 then screen[#screen + 1] = { pre, loop, a, a2, a + a2 * 0.5 } end
		end
	end
	table.sort(screen, function (x, y) if x[5] ~= y[5] then return x[5] > y[5] end return #x[2] < #y[2] end)
	local keep, seen = {}, {}
	local function add(s) if s then local key = table.concat(s[1], ">") .. "|" .. table.concat(s[2], ">") if not seen[key] then seen[key] = true keep[#keep + 1] = s end end end
	add(screen[1]) add(screen[2]) add(screen[3])
	table.sort(screen, function (x, y) if x[4] ~= y[4] then return x[4] > y[4] end return #x[2] < #y[2] end)
	add(screen[1])
	local all = {}
	for k, v in pairs(B.far) do all[k] = v end
	for k, v in pairs(B.near) do all["near_" .. k] = v end
	for _, s in ipairs(keep) do run(result.ranged, "slot_secondary", table.concat(s[1], ">") .. "|" .. table.concat(s[2], ">"), s[1], s[2], all, 8) end
	clear_field()
	return result
end
