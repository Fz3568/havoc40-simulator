-- A whole Havoc mission with four players: moving through the level, helping each other, supplies, winning and losing.
local V3 = Vector3
M = {}
local M = M
local min, max, abs, sqrt, floor, random, log = math.min, math.max, math.abs, math.sqrt, math.floor, math.random, math.log
local Pools = require("scripts/settings/pickup/pickup_pools")
local Overrides = require("scripts/settings/circumstance/mission_overrides/pickup_overrides")
local Clips = { small_clip = require("scripts/settings/pickup/pickups/consumable/small_clip_pickup"), large_clip = require("scripts/settings/pickup/pickups/consumable/large_clip_pickup") }

---------------------------------------------------------------- players in, scoreboard on
local base_add = W.add_players
local Coherency
function W.add_players(spec)
	base_add(spec)
	if #W.players == 0 then return end                       -- the bench builds its own
	for i, b in ipairs(spec.players or {}) do A.setup(W.players[i], b) end
	-- the game's coherency system (who is near whom, chains, stickiness)
	Coherency = Coherency or require("scripts/extension_systems/coherency/coherency_system")
	local old = W.systems.coherency_system
	local sys = setmetatable({ _unit_to_extension_map = {}, _is_server = true, _is_hub = false, _broadphase = Broadphase, _name = "coherency_system", _delayed_coherency_buffs_update_for_unit = {}, _trigger_delay_coherency_buffs_update = false }, { __index = function (_, k) return Coherency[k] or old[k] end })
	for i = 1, #W.players do
		local u = W.players[i]
		sys._unit_to_extension_map[u] = u.coherency
		u.coherency._coherency_data = { units_in_direct_coherence = {}, units_in_direct_coherence_temp = {}, units_left_coherence_stickiness_time = {} }
		u.coherency.side = u.coherency.side or W.side_system.side_by_unit[u]
	end
	W.coherency = sys
	W.systems.coherency_system = sys
	Managers.state.attack_report = P.inert("attack_report", { add_attack_result = M.attack_result })
	for i = 1, #W.players do T.companions(W.players[i]) end
	W.anchor, W.held_since, W.opening_t = { x = 3 }, nil, nil
	W.team_ability_t = nil
	PL.log_disable = {}
end
local KIND = {}
local function kind_of(b)
	local k = KIND[b.name]
	if not k then k = (b.tags.monster or b.is_boss) and "monsters" or b.tags.special and "specials" or b.tags.elite and "elites" or "lesser" KIND[b.name] = k end
	return k
end
function M.attack_result(_, profile, target, attacker, _, _, weak, damage, result, attack_type, _, crit)
	if not target or not target.minion or not attacker then return end
	local u = attacker.player and attacker.player.player_unit
	if not u or not u.stat then return end
	local now = target.health and HEALTH_ALIVE[target] and target.health:current_health() or 0
	local before = target.hp_seen or target.health:max_health()
	local lost = max(0, before - now)
	target.hp_seen = now
	local s = u.stat
	s.damage = s.damage + lost
	local k = attack_type == "melee" and "melee_damage" or attack_type == "ranged" and "ranged_damage" or "other_damage"
	s[k] = s[k] + lost
	local on = "on_" .. kind_of(target.breed)
	s[on] = (s[on] or 0) + lost
	if attack_type == "melee" then s.melee_hits = (s.melee_hits or 0) + 1 if weak then s.melee_weak = (s.melee_weak or 0) + 1 end elseif attack_type == "ranged" then s.ranged_hits = (s.ranged_hits or 0) + 1 if weak then s.ranged_weak = (s.ranged_weak or 0) + 1 end end
	if result == "died" and not target.credited then
		target.credited = true
		s.kills = s.kills + 1
		local c = kind_of(target.breed)
		s[c] = s[c] + 1
	end
end

---------------------------------------------------------------- supplies: the Havoc pickup pools, spread over the path
local function setup_supplies()
	local L = W.level.length
	W.supplies, W.stations, W.ammo_taken = {}, {}, 0
	local D = Pools.default_distribution_pool
	local H = Overrides.havoc_pickups and Overrides.havoc_pickups.pickup_settings or {}
	local diff = 5
	local function count(pool, group, name)
		local d = D[pool] and D[pool][group] and D[pool][group][name]
		local h = H[pool] and H[pool][group] and H[pool][group][name]
		local function of(v) return type(v) == "table" and #v > 0 and (v[min(#v, diff)] or 0) or 0 end
		return max(0, of(d) + of(h))                         -- the order's numbers come on top of the usual ones, as the pickup system adds them up
	end
	W.supply_counts = {}
	for pool in pairs(D) do
		for group, list in pairs(D[pool]) do
			if type(list) == "table" then
				for name in pairs(list) do
					local n = count(pool, group, name)
					if type(n) == "number" and n > 0 and (Clips[name] or name == "small_grenade" or name == "ammo_cache_pocketable" or name == "medical_crate_pocketable" or name == "syringe_corruption_pocketable") then
						W.supply_counts[name] = (W.supply_counts[name] or 0) + n
						for _ = 1, n do
							local x
							if pool:find("event") then local a = W.arenas[pool == "mid_event" and 1 or #W.arenas] x = a and a.x - random() * 5 or random() * L else x = (0.03 + 0.95 * random()) * L end
							W.supplies[#W.supplies + 1] = { x = x, name = name, found = random() < ((Clips[name] or name == "ammo_cache_pocketable") and W.cfg.ammo_found or W.cfg.supply_found) }
						end
					end
				end
			end
		end
	end
	table.sort(W.supplies, function (a, b) if a.x ~= b.x then return a.x < b.x end return a.name < b.name end)
	for i, a in ipairs(W.arenas) do W.stations[i] = { x = max(5, a.x - 18), charges = W.cfg.station_charges } end
	for _, f in ipairs(W.cfg.stations_at) do W.stations[#W.stations + 1] = { x = f * L, charges = W.cfg.station_charges } end
end
local function clip_size(s) local n = 0 for _, v in pairs(s.max_ammunition_clip or {}) do if type(v) == "number" then n = n + v end end return n end
local function give_ammo(u, share)                            -- a share of everything the weapon can hold, as the pickups count it
	local s = u.ud:write_component("slot_secondary")
	if (s.max_ammunition_reserve or 0) > 0 then s.current_ammunition_reserve = min(s.max_ammunition_reserve, s.current_ammunition_reserve + math.ceil((s.max_ammunition_reserve + clip_size(s)) * share)) end
end
local function neediest(f)
	local best, bv
	for i = 1, #W.players do local u = W.players[i] if not u.gone then local v = f(u) if not bv or v < bv then best, bv = u, v end end end
	return best, bv
end
-- whose pack it is: the Veteran's as long as all of it fits in, also when others run just as low; the rest share what the Veteran has no use for
function M.claims(players, size, left)
	local vet, vv, other, ov
	for i = 1, #players do
		local p = players[i]
		if not p.gone then
			local v = left(p)
			if p.build.archetype == "veteran" then if not vv or v < vv then vet, vv = p, v end
			elseif not ov or v < ov then other, ov = p, v end
		end
	end
	if vet and vv + size <= 1.0001 then return vet end
	if other and ov < 1 then return other end
	return vet and vv < 1 and vet or nil
end
-- an ammo crate: four charges, used up on the spot, since nobody walks back to one. Whose turn it is: an Ogryn whose big frag is gone, the
-- Veteran until full but at most twice, the Skitarius, then whoever is lowest
M.CRATE_CHARGES = 4
function M.crate_next(players, used, left, frag, charges, refills)
	local function free(p, most) return not p.gone and (used[p] or 0) < most end
	local function lacks(p) return refills and charges(p) < 1 end
	local best, bv
	for i = 1, #players do local p = players[i] if free(p, 1) and frag(p) and refills and charges(p) <= 0 then return p end end
	for i = 1, #players do local p = players[i] if p.build.archetype == "veteran" and free(p, 2) and left(p) < 0.99 and (not bv or left(p) < bv) then best, bv = p, left(p) end end
	if best then return best end
	for i = 1, #players do local p = players[i] if p.build.archetype == "cryptic" and free(p, 1) and (left(p) < 0.9 or lacks(p)) then return p end end
	for i = 1, #players do local p = players[i] if p.build.archetype ~= "veteran" and free(p, 2) and (left(p) < 0.9 or lacks(p)) and (not bv or left(p) < bv) then best, bv = p, left(p) end end
	return best
end
-- it is put down when the Veteran runs low, or the Ogryn has no frag left and the Veteran could do with some too; without a Veteran, when a gun runs low
function M.crate_wanted(players, left, frag, charges)
	local vet
	for i = 1, #players do local p = players[i] if not p.gone and p.build.archetype == "veteran" then vet = min(vet or 1, left(p)) end end
	for i = 1, #players do
		local p = players[i]
		if not p.gone then
			if left(p) < (p.role == "ranged" and not vet and 0.35 or 0.12) then return true end
			if frag(p) and charges(p) <= 0 and vet and vet < 0.6 then return true end
		end
	end
	return vet ~= nil and vet < 0.35
end
local function big_frag(p) return p.blitz ~= nil and p.blitz.name == "ogryn_grenade_frag" end
local function charges_left(p) local n = p.blitz and p.ability:max_ability_charges("grenade_ability") or 0 return n > 0 and p.ability:remaining_ability_charges("grenade_ability") / n or 1 end
local function open_crate()
	local mod = Managers.state.difficulty.get_ammo_modifier and Managers.state.difficulty:get_ammo_modifier() or 1
	-- somebody's Field Improvisation makes the crate refill grenades, for everybody
	local refills = false
	for i = 1, #W.players do if not W.players[i].gone and W.players[i].buffs:has_keyword("improved_ammo_pickups") then refills = true end end
	local used = {}
	for _ = 1, M.CRATE_CHARGES do
		local u = random() < W.players[1].co.share + 0.2 and M.crate_next(W.players, used, A.ammo_left, big_frag, charges_left, refills) or W.players[random(#W.players)]
		if u and (u.gone or A.ammo_left(u) >= 0.99 and not (refills and charges_left(u) < 1)) then u = M.crate_next(W.players, used, A.ammo_left, big_frag, charges_left, refills) end
		if not u then break end                                  -- what nobody can use stays behind
		used[u] = (used[u] or 0) + 1
		u.stat.crate = u.stat.crate + 1
		give_ammo(u, mod)
		local n = u.blitz and u.ability:max_ability_charges("grenade_ability") or 0
		if refills and n > 0 and not (u.talent:has_special_rule("disable_grenade_pickups") and not u.talent:has_special_rule("ammo_pickups_refills_grenades")) then u.ability:restore_ability_charge("grenade_ability", min(n, math.ceil(n * mod))) end
	end
end
local function take(s)
	local mod = Managers.state.difficulty.get_ammo_modifier and Managers.state.difficulty:get_ammo_modifier() or 1
	if Clips[s.name] then
		-- a sharing group leaves it to whoever has the claim; otherwise whoever walks past takes it
		local size = Clips[s.name].ammunition_percentage * mod
		local u = random() < W.players[1].co.share + 0.2 and M.claims(W.players, size, A.ammo_left) or W.players[random(#W.players)]
		if u and (u.gone or A.ammo_left(u) > 0.9) then u = M.claims(W.players, size, A.ammo_left) end      -- nobody takes what they cannot carry
		if u and A.ammo_left(u) < 1 then W.ammo_taken = (W.ammo_taken or 0) + 1 u.stat.packs = u.stat.packs + 1 give_ammo(u, size) end
	elseif s.name == "small_grenade" then
		local u = neediest(function (p) if not p.blitz or p.ability:max_ability_charges("grenade_ability") == 0 then return 99 end return p.ability:remaining_ability_charges("grenade_ability") / max(1, p.ability:max_ability_charges("grenade_ability")) end)
		if u and u.blitz then u.ability:restore_ability_charge("grenade_ability", 1) end
	else W.bag[s.name] = (W.bag[s.name] or 0) + 1 end
end
local function supplies(t, calm)
	local x = W.anchor.x
	while W.supplies[W.next_supply] and W.supplies[W.next_supply].x <= x + 2 do
		local s = W.supplies[W.next_supply]
		if s.found then take(s) end
		W.next_supply = W.next_supply + 1
	end
	if not calm then return end
	if (W.bag.ammo_cache_pocketable or 0) > 0 and M.crate_wanted(W.players, A.ammo_left, big_frag, charges_left) then
		W.bag.ammo_cache_pocketable = W.bag.ammo_cache_pocketable - 1
		open_crate()
	end
	if (W.bag.medical_crate_pocketable or 0) > 0 then
		local hurt = 0
		for i = 1, #W.players do local u = W.players[i] if not u.gone and u.health:current_health_percent() < 0.6 then hurt = hurt + 1 end end
		if hurt >= 2 then
			W.bag.medical_crate_pocketable = W.bag.medical_crate_pocketable - 1
			for i = 1, #W.players do local u = W.players[i] if not u.gone and not u.downed then local h = u.health local d = h:damage_taken() - h:permanent_damage_taken() if d > 0 then h:add_heal(d, "medkit") u.stat.heal = u.stat.heal + d end end end
		end
	end
	if (W.bag.syringe_corruption_pocketable or 0) > 0 then
		local u, v = neediest(function (p) return -(p.health:permanent_damage_taken_percent()) end)
		if u and -v > 0.3 and not u.downed then W.bag.syringe_corruption_pocketable = W.bag.syringe_corruption_pocketable - 1 u.health:reduce_permanent_damage(u.health:wound_max_health() * 0.5) end
	end
	for _, s in ipairs(W.stations) do
		if s.charges > 0 and abs(s.x - x) < 20 then
			local u, v = neediest(function (p) if p.downed or p.disabled then return 9 end return p.health:current_health_percent() - p.health:permanent_damage_taken_percent() end)
			if u and v < 0.7 and not u.using and not u.helping then u.using = { kind = "heal", ends = t + 3 + 2, station = s } s.charges = s.charges - 1 end
		end
	end
end

---------------------------------------------------------------- looking after each other
local function able(p) return not (p.gone or p.downed or p.disabled) and (p.busy_until or 0) <= W.t end
local HELD = { pounced = true, mutant_charged = true, grabbed = true, consumed = true }
local function drop_help(u) u.helping, u.goal, u.rescue_target, u.reach_goal = nil, nil, nil, nil if u.using and u.using.who then u.using = nil end end
local function finish(u, t)
	local g = u.using
	local p = g.who
	if g.kind == "revive" then PL.get_up(p, t) u.stat.revives = u.stat.revives + 1
	elseif g.kind == "net" then PL.release(p, p.disabler, "freed") u.stat.frees = u.stat.frees + 1
	elseif g.kind == "rescue" then PL.rescue(p, u, t) p.trouble_t = nil u.stat.rescues = u.stat.rescues + 1
	elseif g.kind == "heal" then u.health:_set_permanent_damage(0) u.health:_set_damage(0) u.stat.stations = (u.stat.stations or 0) + 1 end
	u.using = nil
	drop_help(u)
end
function M.help(dt, t, calm)
	for i = 1, #W.players do
		local u = W.players[i]
		if u.using then
			local g = u.using
			if not able(u) or u.cs.state_name == "stunned" then u.using = nil if g.kind == "heal" then g.station.charges = g.station.charges + 1 end
			elseif g.who and (g.kind == "revive" and not g.who.downed or g.kind == "net" and g.who.disabled ~= "netted" or g.kind == "rescue" and not g.who.hogtied) then u.using = nil drop_help(u)
			elseif t >= g.ends then finish(u, t) end
		elseif u.helping then
			local p = u.helping
			if not able(u) or not (p.downed or p.disabled or p.hogtied) then drop_help(u)
			else
				local d = E.dist(u, p)
				if p.disabled and HELD[p.disabled] then u.rescue_target, u.reach_goal = p.disabler, 1.8
				elseif d < 1.8 then
					u.rescue_target = nil
					local kind = p.hogtied and "rescue" or p.downed and "revive" or "net"
					-- with enemies all round, reviving is started only when somebody covers or there is a gap
					local cover = false
					for j = 1, #W.players do local o = W.players[j] if o ~= u and able(o) and E.dist(o, p) < 7 then cover = true end end
					local ok = u.close <= 1 or cover and u.close <= 2 and random() < u.co.cover_me * dt * 4 or kind == "net" and u.close <= 4 or p.downed and p.health:current_health_percent() < 0.35
					if ok then u.using = { kind = kind, who = p, ends = t + PL.durations[kind == "net" and "net" or kind == "rescue" and "rescue" or "revive"] / PL.time_scale(u, "revive") } u.blocking = nil end
				end
			end
		end
	end
	for i = 1, #W.players do
		local p = W.players[i]
		local bad = p.downed or p.disabled or (p.gone and p.hogtied and p.pos.x <= W.anchor.x + 12)
		if not bad then p.trouble_t = nil
		else
			if not p.trouble_t then p.trouble_t, p.trouble_at = t, t + 0.35 + W.players[1].co.help_delay * -log(max(0.03, random())) end
			if t >= p.trouble_at then
				local best, bd = nil, 1e9
				local helped = false
				for j = 1, #W.players do
					local u = W.players[j]
					if u.helping == p then helped = true end
					if u ~= p and able(u) and not u.helping and not u.using then
						local d = E.dist(u, p) + u.close * 2.5
						if d < bd then best, bd = u, d end
						-- everyone who can see it shoots at what is holding a friend
						if p.disabled and HELD[p.disabled] and not u.rescue_target and E.dist(u, p) < 28 and random() < u.co.help * 0.3 then u.rescue_target = p.disabler end
					end
				end
				if best and not helped then
					if random() < best.co.help and (not p.hogtied or calm or (W.threat or 0) < 45) then best.helping, best.goal, best.reach_goal = p, p, 1.2 else p.trouble_at = t + 0.8 end
				end
			end
		end
	end
	for i = 1, #W.players do local u = W.players[i] if u.rescue_target and (not HEALTH_ALIVE[u.rescue_target] or not u.rescue_target.holding) then u.rescue_target = nil end end
end

---------------------------------------------------------------- falling back to a corner when a fight gets too big for open ground
local function sight(x) return W.level.sight_fwd[floor(max(0, x) / 2) + 1] or 0 end
local function corner(x, reach)                              -- the nearest spot behind from which one is seen from close up only
	local best, bs
	for d = 0, reach, 2 do
		local y = x - d
		if y < 2 then break end
		local s = max(8, sight(y)) + d * 0.35
		if not bs or s < bs - 0.5 then best, bs = y, s end
	end
	return best or x
end
local function shooters_on(x)
	local n = 0
	for i = 1, #W.enemies do local e = W.enemies[i] if HEALTH_ALIVE[e] and e.gun and e.bb.perception.aggro_state == "aggroed" and abs(e.pos.x - x) < 32 and W.visible_between(x, e.pos.x) then n = n + 1 end end
	return n
end
local function tactics(t, threat)
	local a = W.anchor
	if a.fall_back then
		if threat < 25 or t > a.fall_until then a.fall_back, a.next_look = nil, t + 45 end        -- held long enough: forward again
		return
	end
	if t < (a.next_look or 0) then return end
	a.next_look = t + 1.5
	if threat > 60 and shooters_on(a.x) >= 5 or threat > 110 then
		-- somebody has to call it, and the others have to follow
		if random() < W.players[1].co.wait then
			local c = corner(a.x, 16)                                 -- the nearest doorway or bend, not half the map
			if a.x - c > 3 then a.fall_back, a.fall_until = c, t + 25 E.count("fell back") end
		end
	end
end
---------------------------------------------------------------- the whole mission
local function threat_at(x)
	local th, near = 0, 0
	for i = 1, #W.enemies do
		local e = W.enemies[i]
		if HEALTH_ALIVE[e] and e.bb.perception.aggro_state == "aggroed" and e.kind ~= "passive" then
			local d = abs(e.pos.x - x)
			if d < 45 then near = near + 1 end
			if d < 24 then th = th + (e.breed.challenge_rating or 1) end
		elseif HEALTH_ALIVE[e] and e.kind ~= "passive" and e.pos.x > x - 5 and e.pos.x - x < 21 and (abs(e.pos.y) <= 6 or abs(e.pos.x - x) < 9) and W.visible_between(x, e.pos.x) then
			th = th + 0.5 * (e.breed.challenge_rating or 1)  -- a sleeping pack ahead: nobody walks into it
		end
	end
	return th, near
end
function M.setup()
	W.bag, W.next_supply = {}, 1
	setup_supplies()
	E.stats = {}
end
function M.run(maxt, probe)
	local cfg = W.cfg
	local dt = 0.05
	W.dt = dt
	M.setup()
	local L = W.level.length
	local fail_t
	local result = "timeout"
	local coh_at, tick = 0, 0
	local threat, near = 0, 0
	local combat_t = 0
	local coh_sum, coh_n = 0, 0
	while W.t < maxt do
		tick = tick + 1
		W.t = floor((W.t + dt) * 20 + 0.5) / 20
		local t = W.t
		if tick % 2 == 0 then W.step_spawner(dt * 2) end
		if tick % 4 == 0 then threat, near = threat_at(W.anchor.x) W.threat = threat end
		local calm = near == 0
		if near > 0 or threat < cfg.hold_threat then W.held_since = nil elseif not W.held_since then W.held_since = t end
		if threat > 3 then combat_t = combat_t + dt end
		M.help(dt, t, calm)
		if tick % 10 == 0 then supplies(t, calm or threat < 16) end        -- nobody waits for total silence to patch up
		if t >= coh_at then
			coh_at = t + 0.25
			W.coherency:update(EMPTY_TABLE, 0.25, t)
			for i = 1, #W.players do local u = W.players[i] if not u.gone then coh_sum = coh_sum + u.coherency:num_units_in_coherency() coh_n = coh_n + 1 u.in_fire = T.fire_at(u.pos) if u.in_fire and random() > 0.5 + 0.35 * u.sk.look then u.in_fire = nil end end end
		end
		for i = 1, #W.players do local u = W.players[i] A.think(u, dt, t) end
		for i = 1, #W.players do PL.frame(W.players[i], dt, t) end
		E.update(dt, t)
		T.update(dt, t)
		W.sweep()
		-- time held, downed: does anybody still stand?
		local standing, dead = 0, 0
		for i = 1, #W.players do
			local u = W.players[i]
			if u.gone then
				dead = dead + 1
				if not u.hogtied and t >= u.respawn_at then u.hogtied = true u.pos.x, u.pos.y = min(L - 4, max(W.anchor.x + cfg.respawn_ahead * (0.4 + random()), 5)), 0 end
			elseif not (u.downed or u.disabled == "netted") then standing = standing + 1 end
		end
		if standing == 0 then
			fail_t = fail_t or t + (dead == #W.players and 4 or 10)
			if t >= fail_t then result = "lost" break end
		else fail_t = nil end
		-- the group's centre
		local a = W.anchor
		local gx
		for i = 1, #W.players do local u = W.players[i] if u.downed or u.disabled then gx = u.pos.x end end
		local arena = W.arenas[W.next_arena]
		if tick % 4 == 0 then tactics(t, threat) end
		if tick % 10 == 0 then
			local n, sx, melee = 0, 0, 0
			for i = 1, #W.enemies do local e = W.enemies[i] if HEALTH_ALIVE[e] and e.bb.perception.aggro_state == "aggroed" and abs(e.pos.x - a.x) < 34 then if e.gun then n = n + 1 sx = sx + e.pos.x elseif e.kind == "melee" then melee = melee + 1 end end end
			W.push_to = n > 0 and melee <= 5 and sx / n or nil
		end
		if gx then a.x = a.x + max(-3 * dt, min(3 * dt, gx - a.x))
		elseif a.fall_back then a.x = a.x + max(-4.2 * dt, min(4.2 * dt, a.fall_back - a.x))
		elseif W.arena then
			a.x = a.x + max(-3 * dt, min(3 * dt, W.arena.x - a.x))
		elseif threat < cfg.hold_threat or near == 0 and t - (W.held_since or t) > 15 then      -- a pack nobody can get at is walked up to
			local lag = 0
			for i = 1, #W.players do local u = W.players[i] if not u.gone then lag = max(lag, a.x - u.pos.x) end end
			if lag < 14 then
				a.x = min(L, a.x + cfg.travel_speed * dt)
				if arena and a.x >= arena.x then a.x = arena.x W.start_arena(arena) end
			end
		elseif W.push_to and threat < 60 then a.x = a.x + max(-1.5 * dt, min(1.8 * dt, W.push_to - a.x))      -- only shooters left: the group closes in
		elseif threat < 28 then                                  -- light resistance is fought through on the move
			local lag = 0
			for i = 1, #W.players do local u = W.players[i] if not u.gone then lag = max(lag, a.x - u.pos.x) end end
			if lag < 8 and not (arena and a.x + 2 >= arena.x) then a.x = min(L, a.x + cfg.travel_speed * (threat < 12 and 0.7 or 0.35) * dt) end
		elseif threat > 130 then a.x = max(2, a.x - 0.1 * dt)
		else                                                     -- a horde in tow does not stop a group for long
			local lag = 0
			for i = 1, #W.players do local u = W.players[i] if not u.gone then lag = max(lag, a.x - u.pos.x) end end
			if lag < 9 and not (arena and a.x + 2 >= arena.x) then a.x = min(L, a.x + cfg.push_speed * (threat < 55 and 1 or threat < 90 and 0.7 or 0.35) * dt) end
		end
		if W.arena and W.update_arena(dt, standing >= 2 and threat < cfg.work_threat) then W.next_arena = W.next_arena + 1 end
		W.combat_vector_x = min(L, a.x + 25)
		if a.x >= L - 3 and not W.arena then result = "won" break end
		if probe and tick % (M.probe_every or 200) == 0 then probe(t, a.x, threat, near) end
	end
	W.result = { result = result, time = W.t, x = W.anchor.x, length = L, combat = combat_t, coherency = coh_n > 0 and coh_sum / coh_n or 0 }
	return result
end
function T.fire_at(p)
	for i = 1, #T.list do local l = T.list[i] if l.thing == "liquid" and not l.from_player then local dx, dy = l.pos.x - p.x, l.pos.y - p.y if dx * dx + dy * dy < l.radius * l.radius then return l end end end
end
