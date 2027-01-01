-- A whole Havoc mission with four players: moving through the level, helping each other, supplies, winning and losing.
local V3 = Vector3
M = {}
local M = M
local min, max, abs, sqrt, floor, random, log = math.min, math.max, math.abs, math.sqrt, math.floor, math.random, math.log
local Pools = require("scripts/settings/pickup/pickup_pools")
local Overrides = require("scripts/settings/circumstance/mission_overrides/pickup_overrides")
local GrenadeBox = require("scripts/settings/pickup/pickups/consumable/small_grenade_pickup")
local Clips = { small_clip = require("scripts/settings/pickup/pickups/consumable/small_clip_pickup"), large_clip = require("scripts/settings/pickup/pickups/consumable/large_clip_pickup") }

---------------------------------------------------------------- players in, scoreboard on
local base_add = W.add_players
local Coherency
function W.add_players(spec)
	base_add(spec)
	W.med, W.back_to, W.worker, W.work_next, W.furthest, W.round_at, W.leader, W.at_back = nil, nil, nil, nil, nil, nil, nil, nil
	W.clears_until, W.clears, W.team_ability_t, W.team_ability_by = nil, nil, nil, nil
	if #W.players == 0 then return end                       -- the bench builds its own
	A.plan(spec.players or {})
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
	if not target or not target.minion then return end
	local now = target.health and HEALTH_ALIVE[target] and target.health:current_health() or 0
	local before = target.hp_seen or target.health:max_health()
	local lost = max(0, before - now)
	target.hp_seen = now                                     -- also when nobody of ours did it: the next one to strike would get the credit
	local u = attacker and attacker.player and attacker.player.player_unit
	if not u or not u.stat then return end
	local s = u.stat
	s.damage = s.damage + lost
	local k = attack_type == "melee" and "melee_damage" or attack_type == "ranged" and "ranged_damage" or "other_damage"
	s[k] = s[k] + lost
	local on = "on_" .. kind_of(target.breed)
	s[on] = (s[on] or 0) + lost
	if attack_type == "melee" then s.melee_hits = (s.melee_hits or 0) + 1 if weak then s.melee_weak = (s.melee_weak or 0) + 1 end elseif attack_type == "ranged" then s.ranged_hits = (s.ranged_hits or 0) + 1 if weak then s.ranged_weak = (s.ranged_weak or 0) + 1 end end
	if result == "died" and not target.credited then
		target.credited = true
		if target.breed.tags.horde then                          -- how hordes end: did it ever get within 3 m, and how far off did it die?
			local d = 99
			for i = 1, #W.players do local p = W.players[i] if not p.gone then d = min(d, E.dist(p, target)) end end
			E.count("horde killed") E.count("horde killed, metres", d)
			if target.reached or d < 3 then E.count("horde got within 3 m") end
		end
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
	for i, x in ipairs(W.level.stations or {}) do W.stations[i] = { x = x, charges = 1 } end      -- where the map has them
	-- the game's own way (HealthStationSystem): so many charges for the whole mission, one for each station and the rest at random, four at most
	local n = #W.stations
	for _ = 1, n > 0 and math.ceil(W.cfg.station_charges * n) - n or 0 do
		local s = W.stations[random(n)]
		while s.charges >= 4 do s = W.stations[random(n)] end
		s.charges = s.charges + 1
	end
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
-- An ammo crate: four charges, and nobody walks back to one. Whose turn it is: an Ogryn whose big frag is gone, the Veteran until full but at
-- most twice, the Skitarius, then whoever is lowest. While a huge fight is on (hold) only the first two take from it: the Veteran once a
-- whole charge fits, everybody else waits until it is over. The Ogryn comes back for a second one when he has thrown his frag and elites keep
-- coming (M.keeps_coming): to throw it, or to have it just in case. With nothing on its way he still does unless the Veteran is below half
M.CRATE_CHARGES = 4
function M.crate_next(players, used, left, frag, charges, refills, hold, size, coming, most)
	most = most or {}
	local function free(p, most) return not p.gone and (used[p] or 0) < most end
	local function lacks(p) return refills and charges(p) < 1 end
	local best, bv
	local function spare(o)
		for i = 1, #players do
			local p = players[i]
			if p ~= o and not p.gone and p.build.archetype == "veteran" and left(p) < 0.5 then return false end
		end
		return true
	end
	for i = 1, #players do local p = players[i] if free(p, (hold or coming or spare(p)) and (most[p] or 2) or 1) and frag(p) and refills and charges(p) <= 0 then return p end end
	local full = hold and 1.0001 - (size or 0.4) or 0.99
	for i = 1, #players do local p = players[i] if p.build.archetype == "veteran" and free(p, 2) and left(p) < full and (not bv or left(p) < bv) then best, bv = p, left(p) end end
	if best or hold then return best end
	for i = 1, #players do local p = players[i] if p.build.archetype == "cryptic" and free(p, 1) and (left(p) < 0.9 or lacks(p)) then return p end end
	for i = 1, #players do local p = players[i] if p.build.archetype ~= "veteran" and free(p, 2) and (left(p) < 0.9 or lacks(p)) and (not bv or left(p) < bv) then best, bv = p, left(p) end end
	return best
end
-- What a group calls huge at rank 40: an ordinary mixed horde of three waves brings 9 to 15 elites, so it takes a dozen at once, or eight and a boss
-- Only elites who are a threat right now count: never shotgunners, gunners and reapers only while they fire; poxwalkers not at all. Two bombers
-- throwing and one more special (spewers never count) make a large amount as bad as a huge one
M.HUGE = { elites = 12, with_boss = 8, around = 40, over = 8, large = 8, bombers = 2 }
function M.is_huge(elites, bosses, bombers, specials) return elites >= M.HUGE.elites or elites >= M.HUGE.large and (bosses > 0 or bombers >= M.HUGE.bombers and specials > bombers) end
function M.keeps_coming(elites) return elites >= M.HUGE.large end      -- a boss alone is not enough: his horde has to be elites
function M.threat(e, t)
	local n = e.breed.name
	if n:find("shocktrooper") then return false end
	if n:find("gunner") then return t - (e.fired_at or -99) < 3 end
	return true
end
-- how often an Ogryn may come back: twice, or three times if he had no frag to begin with
function M.crate_limits(players, frag, charges) local most = {} for i = 1, #players do local p = players[i] if frag(p) and charges(p) <= 0 then most[p] = 3 end end return most end
-- When it is put down: a huge fight is on ("huge"); the Veteran is nearly dry and expects one ("hunch"); or everybody is down to a fifth and
-- the grenades are gone too, the Veteran's and the Ogryn's or the Skitarius' ("empty"). Without a Veteran the lowest gun stands in
function M.crate_wanted(players, left, frag, charges, shoots, hunch, huge)
	if huge then return "huge" end
	local vet, vet_out, lowest, all_low, others, others_out = nil, false, 1, true, false, false
	for i = 1, #players do
		local p = players[i]
		if not p.gone then
			local v = left(p)
			if p.build.archetype == "veteran" then if not vet or v < vet then vet, vet_out = v, charges(p) <= 0 end
			elseif frag(p) or p.build.archetype == "cryptic" then others = true if charges(p) <= 0 then others_out = true end end
			if shoots(p) then lowest = min(lowest, v) if v > 0.2 then all_low = false end end
		end
	end
	if hunch and (vet or lowest) < 0.1 then return "hunch" end
	if all_low and lowest <= 0.2 and (vet_out or not vet) and (others_out or not others) then return "empty" end
	return nil
end
local function big_frag(p) return p.blitz ~= nil and p.blitz.name == "ogryn_grenade_frag" end
local function charges_left(p) local n = p.blitz and p.ability:max_ability_charges("grenade_ability") or 0 return n > 0 and p.ability:remaining_ability_charges("grenade_ability") / n or 1 end
local function shoots(p) return (p.ud:read_component("slot_secondary").max_ammunition_reserve or 0) > 0 end
local function use_crate(u, size, refills)
	u.stat.crate = u.stat.crate + 1
	give_ammo(u, size)
	local n = u.blitz and u.ability:max_ability_charges("grenade_ability") or 0
	if refills and n > 0 and not (u.talent:has_special_rule("disable_grenade_pickups") and not u.talent:has_special_rule("ammo_pickups_refills_grenades")) then u.ability:restore_ability_charge("grenade_ability", min(n, math.ceil(n * size))) end
end
-- What lies ahead and can be known: the next objective, a boss waiting along the way. Each is noticed or missed once, as good as the
-- Veteran's nose (the best one's without a Veteran); now and then somebody expects a fight that never comes
local function foresee(t)
	local x, nose = W.anchor.x, nil
	for i = 1, #W.players do local p = W.players[i] if not p.gone then if p.build.archetype == "veteran" then nose = p.sk.foresee break end nose = max(nose or 0, p.sk.foresee) end end
	if not nose then return end
	W.seen = W.seen or {}
	local function ahead(key) if W.seen[key] == nil then W.seen[key] = random() < nose if W.seen[key] then W.hunch_until = t + 30 E.count("saw it coming") end end end
	local a = W.arenas[W.next_arena]
	if W.arena then if W.arena.index and W.arena.index <= #W.arena.events and W.seen[W.arena] then W.hunch_until = max(W.hunch_until or 0, t + 5) end
	elseif a and a.x - x < 25 then ahead(a) end
	local mp = Managers.state.pacing and Managers.state.pacing._monster_pacing
	for _, m in ipairs(mp and mp._monsters or {}) do local d = (m.travel_distance or 1e9) - x if d > 0 and d < 30 then ahead(m) end end
	if random() < (1 - nose) / 45 then W.hunch_until = max(W.hunch_until or 0, t + 20) E.count("false alarm") end      -- once in five minutes for the typical one
end
local function crates(t)                                      -- twice a second
	W.crates = W.crates or {}
	local x = W.anchor.x
	local elites, bosses, bombers, specials = 0, 0, 0, 0
	for i = 1, #W.enemies do
		local e = W.enemies[i]
		if HEALTH_ALIVE[e] and e.bb.perception.aggro_state == "aggroed" and abs(e.pos.x - x) < M.HUGE.around then
			if e.state == "shoot" then e.fired_at = t end
			if e.breed.tags.monster or e.kind == "captain" then bosses = bosses + 1
			elseif e.breed.tags.elite then if M.threat(e, t) then elites = elites + 1 end
			elseif e.breed.tags.special and e.kind ~= "spewer" and e.kind ~= "passive" then
				specials = specials + 1
				if e.kind == "grenadier" and t - (e.throw_end or -99) < 15 then bombers = bombers + 1 end
			end
		end
	end
	if M.is_huge(elites, bosses, bombers, specials) then W.huge_since, W.huge_at = W.huge_since or t, t elseif t - (W.huge_at or -99) > M.HUGE.over then W.huge_since = nil end
	if floor(t * 20 + 0.5) % 40 < 10 then foresee(t) end                    -- every two seconds
	local together = W.team_co.share + 0.2
	local hunch = t < (W.hunch_until or 0)
	-- the whole group has to see what it is up against: two seconds, and somebody who says so
	local huge = W.huge_since and t - W.huge_since > 2 and random() < together * 0.5
	local size = Managers.state.difficulty.get_ammo_modifier and Managers.state.difficulty:get_ammo_modifier() or 1
	if (W.bag.ammo_cache_pocketable or 0) > 0 and #W.crates == 0 then
		local why = M.crate_wanted(W.players, A.ammo_left, big_frag, charges_left, shoots, hunch, huge)
		if why then
			W.bag.ammo_cache_pocketable = W.bag.ammo_cache_pocketable - 1
			W.crates[1] = { x = x, left = M.CRATE_CHARGES, used = {}, most = M.crate_limits(W.players, big_frag, charges_left), fight = why ~= "empty" or W.huge_since ~= nil, next = t + 1.5 }      -- whatever the reason, in a huge fight the others hold off
			E.count("crate " .. why)
		end
	end
	local c = W.crates[1]
	if not c then return end
	if abs(x - c.x) > 15 or c.left <= 0 then if c.left > 0 then E.count("crate charges left behind", c.left) end W.crates[1] = nil return end
	if t < c.next then return end
	c.fight = c.fight and (W.huge_since ~= nil or hunch)         -- over: the usual order is back
	-- somebody's Field Improvisation makes the crate refill grenades, for everybody
	local refills = false
	for i = 1, #W.players do if not W.players[i].gone and W.players[i].buffs:has_keyword("improved_ammo_pickups") then refills = true end end
	local u
	if random() < together then u = M.crate_next(W.players, c.used, A.ammo_left, big_frag, charges_left, refills, c.fight, size, M.keeps_coming(elites), c.most)
	else u = W.players[random(#W.players)] if not (A.ammo_left(u) < 0.9 or refills and charges_left(u) < 1) then u = nil end end
	c.next = t + 0.5
	if not u or u.gone or u.downed or u.disabled or (u.busy_until or 0) > t or abs(u.pos.x - c.x) > 14 or c.fight and u.close > 1 then return end
	c.used[u], c.left, c.next = (c.used[u] or 0) + 1, c.left - 1, t + 1
	use_crate(u, size, refills)
end
M.crates, M.foresee = crates, foresee
local function take(s)
	local mod = Managers.state.difficulty.get_ammo_modifier and Managers.state.difficulty:get_ammo_modifier() or 1
	if Clips[s.name] then
		-- a sharing group leaves it to whoever has the claim; otherwise whoever walks past takes it
		local size = Clips[s.name].ammunition_percentage * mod
		local u = random() < W.team_co.share + 0.2 and M.claims(W.players, size, A.ammo_left) or W.players[random(#W.players)]
		if u and (u.gone or A.ammo_left(u) > 0.9) then u = M.claims(W.players, size, A.ammo_left) end      -- nobody takes what they cannot carry
		if u and A.ammo_left(u) < 1 then W.ammo_taken = (W.ammo_taken or 0) + 1 u.stat.packs = u.stat.packs + 1 give_ammo(u, size) end
	elseif s.name == "small_grenade" then
		local u = neediest(function (p) if not p.blitz or p.ability:max_ability_charges("grenade_ability") == 0 or p.talent:has_special_rule("disable_grenade_pickups") then return 99 end return p.ability:remaining_ability_charges("grenade_ability") / max(1, p.ability:max_ability_charges("grenade_ability")) end)
		if u and u.blitz then u.ability:restore_ability_charge("grenade_ability", GrenadeBox.charges_restored) end      -- a box fills up whoever takes it
	else W.bag[s.name] = (W.bag[s.name] or 0) + 1 end
end
T.medical_crate = require("scripts/settings/deployables/templates/medical_crate").proximity_init_data
local function supplies(t, calm)
	local x = W.anchor.x
	while W.supplies[W.next_supply] and W.supplies[W.next_supply].x <= x + 2 do
		local s = W.supplies[W.next_supply]
		if s.found then take(s) end
		W.next_supply = W.next_supply + 1
	end
	M.med_crate(t)
	if not calm then return end
	if (W.bag.syringe_corruption_pocketable or 0) > 0 then
		-- the healing stimm: at least half of the maximum health at once, corruption included (the game's own buff), so it is kept for whoever is below half
		local u, v = neediest(function (p) return p.downed and 9 or p.health:current_health_percent() end)
		if u and v < 0.5 then W.bag.syringe_corruption_pocketable = W.bag.syringe_corruption_pocketable - 1 u.buffs:add_internally_controlled_buff("syringe_heal_corruption_buff", t, "owner_unit", u) E.count("healing stimm") end
	end
	W.back_to = nil
	for _, s in ipairs(W.stations) do
		local d = x - s.x
		if s.charges > 0 and d > -20 and d < M.STATION_BACK then
			if s.order == nil then s.order = random() < W.team_co.share + 0.2 end      -- does this group go by who needs it most, or does the first one hurt help himself?
			local u, why
			if s.order then u, why = M.next_patient(W.players)
			else
				local v
				u, v = neediest(function (p) if p.downed or p.disabled or p.using or p.helping then return 9 end return p.health:current_health_percent() end)
				if not u or v >= M.DECENT then u = nil end
			end
			if u and d < 20 then
				if (not u.using or u.using.kind == "work") and not u.helping then u.using = { kind = "heal", ends = t + 3 + 2, station = s } s.charges = s.charges - 1 E.count("station " .. (why or "whoever")) end
			elseif u and s.order and why ~= "sturdy" and not W.arena and (W.threat or 0) < 16 then W.back_to = s.x end      -- a charge left behind: worth the way back, if it is not too far
		end
	end
end
M.supplies = supplies
-- Who gets the next charge: first whoever has a single health segment left, however full it is; then the ones who can take the least, if they are hurt;
-- the sturdy ones only when badly hurt and nobody else needs it. With all of them in decent health the charge stays where it is.
M.DECENT, M.BADLY, M.STATION_BACK = 0.7, 0.5, 60
M.HEAL_ORDER = { psyker = 1, veteran = 2, cryptic = 3, broker = 4, adamant = 5, ogryn = 6, zealot = 7, dauntless = 8 }
function M.next_patient(players)
	local best, key, why
	for i = 1, #players do
		local p = players[i]
		if not (p.gone or p.downed or p.disabled or p.helping or p.using and p.using.kind ~= "work") then
			local hp, rank = p.health:current_health_percent(), M.HEAL_ORDER[p.build.archetype] or 6
			local last = p.health:num_wounds() <= 1 and (p.health:max_wounds() > 1 or hp < 1)
			local group = last and 0 or rank <= 4 and hp < M.DECENT and 1 or rank > 4 and hp < M.BADLY and 2 or nil
			if group then
				local k = group * 100 + rank * 10 + hp
				if not key or k < key then best, key, why = p, k, group == 0 and "last segment" or group == 1 and "fragile" or "sturdy" end
			end
		end
	end
	return best, why
end
-- The med crate is for the worst: two of the four below half, and a huge horde on them or coming, or a boss with a good many others.
-- It heals whoever stands within three metres, 6% of the maximum health a second and 500 points in all.
function M.med_crate(t)
	local c = W.med
	if c then
		local d = T.medical_crate
		local dt = t - c.at
		c.at = t
		for i = 1, #W.players do
			local u = W.players[i]
			if not u.gone and c.left > 0 and abs(u.pos.x - c.x) < 3 and abs(u.pos.y) < 3 then
				local h = u.health
				local can = min(h:damage_taken() - h:permanent_damage_taken(), h:max_health() * d.heal_rate_percentage * dt * (u.downed and d.knock_down_player_heal_speed_multiplier or 1))
				if can > 0 then h:add_heal(can, "medkit") c.left = c.left - can * (u.downed and d.knock_down_player_heal_cost_multiplier or 1) u.stat.heal = u.stat.heal + can end
			end
		end
		if c.left <= 0 or t > c.ends or abs(W.anchor.x - c.x) > 25 then W.med = nil end
		return
	end
	if (W.bag.medical_crate_pocketable or 0) <= 0 then return end
	local half, up = 0, 0
	for i = 1, #W.players do local u = W.players[i] if not u.gone then if u.health:current_health_percent() < 0.5 then half = half + 1 end if not (u.downed or u.disabled) then up = up + 1 end end end
	if half < 2 or up == 0 then return end
	local huge = W.huge_since and t - W.huge_since > 1 or t < (W.hunch_until or 0)
	if not huge then
		local boss, others = false, 0
		for i = 1, #W.enemies do
			local e = W.enemies[i]
			if HEALTH_ALIVE[e] and e.kind ~= "passive" and e.bb.perception.aggro_state == "aggroed" and abs(e.pos.x - W.anchor.x) < 30 then
				if e.breed.tags.monster or e.kind == "captain" then boss = true else others = others + (e.breed.tags.elite and 3 or 1) end
			end
		end
		huge = boss and others >= 16
	end
	if huge then
		local d = T.medical_crate
		W.bag.medical_crate_pocketable = W.bag.medical_crate_pocketable - 1
		W.med = { x = W.anchor.x, at = t, left = d.optional_heal_reserve, ends = t + d.optional_heal_time }
		E.count("med crate")
	end
end

---------------------------------------------------------------- looking after each other
local function able(p) return not (p.gone or p.downed or p.disabled) and (p.busy_until or 0) <= W.t end
local HELD = { pounced = true, mutant_charged = true, grabbed = true, consumed = true }
local function drop_help(u) u.helping, u.goal, u.rescue_target, u.reach_goal = nil, nil, nil, nil if u.using and u.using.who then u.using = nil end end
local PROCS = require("scripts/settings/buff/buff_settings").proc_events
local HELPED = { revive = PROCS.on_revive, net = PROCS.on_remove_net, rescue = PROCS.on_rescue }
local function finish(u, t)
	local g = u.using
	local p = g.who
	local on = HELPED[g.kind]                                   -- talents that answer to having helped somebody (AssistBaseInteraction._handle_buffs)
	local pt = on and u.buffs:request_proc_event_param_table()
	if pt then pt.unit, pt.target_unit = u, p u.buffs:add_proc_event(on, pt) end
	if g.kind == "revive" then PL.get_up(p, t) u.stat.revives = u.stat.revives + 1
	elseif g.kind == "net" then PL.release(p, p.disabler, "freed") u.stat.frees = u.stat.frees + 1
	elseif g.kind == "rescue" then PL.rescue(p, u, t) p.trouble_t = nil u.stat.rescues = u.stat.rescues + 1
	elseif g.kind == "heal" then u.health:_set_permanent_damage(0) u.health:_set_damage(0) u.stat.stations = (u.stat.stations or 0) + 1 end
	u.using = nil
	drop_help(u)
end
-- whoever goes away from the one he is helping lets go of him: the game looks again all the time (InteractorExtension._check_valid_ongoing_interaction)
local Reach = require("scripts/settings/interaction/interaction_settings")
local function reaches(u, p)
	local o = u.breed.name == "ogryn"
	return E.dist(u, p) <= ((o and Reach.ogryn_detection_radius or Reach.detection_radius) + (o and Reach.ogryn_sphere_offset or Reach.sphere_offset)) * Reach.ongoing_interaction_leeway and (not FL.on or FL.sight(u.pos.x, u.pos.y, p.pos.x, p.pos.y))
end
local function around(p)                                      -- enemies about somebody who needs help
	local n = 0
	for i = 1, #W.enemies do local e = W.enemies[i] if HEALTH_ALIVE[e] and e.kind ~= "passive" and E.dist(p, e) < 5 and e.bb.perception.aggro_state == "aggroed" then n = n + 1 end end
	return max(0, n - 1)
end
function M.help(dt, t, calm)
	for i = 1, #W.players do
		local u = W.players[i]
		if u.using then
			local g = u.using
			if not able(u) or u.cs.state_name == "stunned" then u.using = nil if g.kind == "heal" then g.station.charges = g.station.charges + 1 end
			elseif g.who and (g.kind == "revive" and not g.who.downed or g.kind == "net" and g.who.disabled ~= "netted" or g.kind == "rescue" and not g.who.hogtied) then u.using = nil drop_help(u)
			elseif g.who and not reaches(u, g.who) then u.using = nil E.count("let go of a friend")
			elseif t >= g.ends then finish(u, t) end
		elseif u.helping then
			local p = u.helping
			if not able(u) or p.lifted_at or not (p.downed or p.disabled or p.hogtied) then drop_help(u)
			else
				local d = E.dist(u, p)
				if p.downed and u.lifts then u.reach_goal = (A.can_lift(u) or t - (u.lifted_mate or -9) < 1) and A.lift_reach(u) - 1 or 1.2 end      -- his voice carries: he need not run all the way
				if p.disabled and HELD[p.disabled] then u.rescue_target, u.reach_goal = p.disabler, 1.8
				elseif d < 1.8 then
					u.rescue_target = nil
					local kind = p.hogtied and "rescue" or p.downed and "revive" or "net"
					-- with enemies all round, reviving is started only when somebody covers or there is a gap
					local cover = false
					for j = 1, #W.players do local o = W.players[j] if o ~= u and able(o) and E.dist(o, p) < 7 then cover = true end end
					local ok = u.close <= 1 or cover and u.close <= 2 and random() < u.co.cover_me * dt * 4 or kind == "net" and u.close <= 4 or p.downed and p.health:current_health_percent() < 0.35
					if ok then u.using = { kind = kind, who = p, ends = t + PL.durations[kind == "net" and "net" or kind == "rescue" and "rescue" or "revive"] / PL.time_scale(u, kind) } u.blocking = nil end
				end
			end
		end
	end
	for i = 1, #W.players do
		local p = W.players[i]
		local bad = not p.lifted_at and (p.downed or p.disabled or (p.gone and p.hogtied and p.pos.x <= W.anchor.x + 12))
		if not bad then p.trouble_t = nil
		else
			if not p.trouble_t then p.trouble_t, p.trouble_at = t, t + 0.35 + W.team_co.help_delay * -log(max(0.03, random())) end
			if t >= p.trouble_at then
				local best, bd = nil, 1e9
				local helped = false
				for j = 1, #W.players do
					local u = W.players[j]
					if u.helping == p then helped = true end
					if u ~= p and able(u) and not u.helping and (not u.using or u.using.kind == "work") then      -- the objective can wait
						local d = E.dist(u, p) + u.close * 2.5
						if u.frail then d = d + 8 * around(p) end      -- on the last segment: into a crowd only if nobody else can
						if p.downed and A.can_lift(u) then d = max(0, E.dist(u, p) - A.lift_reach(u)) end      -- the shout works from here, enemies or not
						if d < bd then best, bd = u, d end
						-- everyone who can see it shoots at what is holding a friend
						if p.disabled and HELD[p.disabled] and not u.rescue_target and E.dist(u, p) < 28 and random() < u.co.help * 0.3 then u.rescue_target = p.disabler end
					end
				end
				if best and not helped then
					if random() < best.co.help and (not p.hogtied or calm or (W.threat or 0) < 45) then best.using, best.helping, best.goal, best.reach_goal = nil, p, p, 1.2 else p.trouble_at = t + 0.8 end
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
-- Falling back is for one thing only: gunmen who are firing, no smoke or dome up, and neither to be had in time
M.FIRING = 3
function M.under_fire(t)
	local n = 0
	for i = 1, #W.enemies do local e = W.enemies[i] if HEALTH_ALIVE[e] and e.gun and t - (e.fired_at or -99) < 3 and abs(e.pos.x - W.anchor.x) < 35 then n = n + 1 end end
	if n < M.FIRING then return false end
	for i = 1, #W.players do
		local p = W.players[i]
		if not (p.gone or p.downed) then
			if (p.smoke_t or 0) > t or (p.shield_t or 0) > t then return false end
			local c, b = p.combat, p.blitz
			if c and c.name:find("psyker_force_field") and A.ready(p, c) or b and b.name == "smoke_grenade" and A.ready(p, b) then return false end
		end
	end
	return true
end
-- What a group may leave behind: one ordinary trickle horde. No boss, no special in sight and no burster to be heard, at most two gunners and two
-- plasma gunners and nobody worse with a gun, at most two melee elites.
M.SAFE = { trash = 10, melee = 2, gunner = 2, plasma = 2, heard = 25, around = 45 }
function M.safe_to_leave(x)
	local trash, melee, gunner, plasma = 0, 0, 0, 0
	for i = 1, #W.enemies do
		local e = W.enemies[i]
		if HEALTH_ALIVE[e] and e.kind ~= "passive" and e.bb.perception.aggro_state == "aggroed" and abs(e.pos.x - x) < M.SAFE.around then
			local n, tags = e.breed.name, e.breed.tags
			local d = abs(e.pos.x - x)
			local seen = d < 7 or not e.masked and W.visible_between(e.pos.x, x)
			if tags.monster or e.kind == "captain" then return false, "boss" end
			if e.kind == "bomber" then if d < M.SAFE.heard then return false, "burster" end
			elseif tags.special then if seen then return false, "special" end
			elseif tags.elite then
				if n:find("plasma_gunner") then if seen then plasma = plasma + 1 end
				elseif n:find("shocktrooper") or n == "chaos_ogryn_gunner" then if seen then return false, "gun" end
				elseif n:find("gunner") then if seen then gunner = gunner + 1 end
				else melee = melee + 1 end
			else trash = trash + 1 end
		end
	end
	if melee > M.SAFE.melee then return false, "melee elites" elseif gunner > M.SAFE.gunner or plasma > M.SAFE.plasma then return false, "guns" elseif trash > M.SAFE.trash then return false, "trash" end
	return true
end
local function tactics(t, threat)
	local a = W.anchor
	if a.fall_back then
		if threat < 25 or t > a.fall_until then a.fall_back, a.next_look = nil, t + 45 end        -- held long enough: forward again
		return
	end
	if t < (a.next_look or 0) then return end
	a.next_look = t + 1.5
	if M.under_fire(t) then
		-- somebody has to call it, and the others have to follow
		if random() < W.team_co.wait then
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
		elseif HEALTH_ALIVE[e] and e.kind ~= "passive" and e.pos.x > x - 5 and e.pos.x - x < 21 and (FL.on or abs(e.pos.y) <= 6 or abs(e.pos.x - x) < 9) and W.visible_between(x, e.pos.x) then
			th = th + 0.5 * (e.breed.challenge_rating or 1)  -- a sleeping pack ahead: nobody walks into it
		end
	end
	return th, near
end
function M.setup()
	W.bag, W.next_supply = {}, 1
	W.crates, W.seen, W.hunch_until, W.huge_since, W.huge_at = {}, {}, nil, nil, nil
	setup_supplies()
	E.stats = {}
end
-- Scanning, decoding, carrying: about half the time at an objective one of the four has no hands free. He stops for whoever gets at him.
M.WORK = { 6, 12 }
local function objective_work(t)
	local w = W.worker
	if not W.arena then if w and w.using and w.using.kind == "work" then w.using = nil end W.worker, W.work_next = nil, nil return end
	if w then
		if not (w.using and w.using.kind == "work") then W.worker, W.work_next = nil, t + M.WORK[1] + random() * (M.WORK[2] - M.WORK[1])      -- done, or pulled away
		elseif w.close >= 2 or t - (w.fired_on or -9) < 0.3 and w.tough:current_toughness_percent() < 0.4 then w.using = nil end
		return
	end
	W.work_next = W.work_next or t + 3
	if t < W.work_next then return end
	local best, bs
	for i = 1, #W.players do
		local u = W.players[i]
		if able(u) and not u.using and not u.helping and not u.casting and u.close <= 1 then
			local s = u.close + (u.duty == "guard" and 3 or 0) + random()
			if not bs or s < bs then best, bs = u, s end
		end
	end
	if best then best.using = { kind = "work", ends = t + M.WORK[1] + random() * (M.WORK[2] - M.WORK[1]) } W.worker = best E.count("busy at the objective") else W.work_next = t + 1 end
end
function M.clears(t, tick)                                   -- does the group clear up before it goes on? Nearly always if it listens, two times out of three otherwise
	if not W.clears_until or t >= W.clears_until then W.clears_until, W.clears = t + 10, random() < W.team_co.wait end
	return W.clears
end
-- The dead wait at the map's first rescue point more than 25 m ahead of the foremost, or at the last there is (RespawnBeaconSystem), all of them at the
-- same one. From 40 m on, three guards stand round it. Once everybody is 30 m past them they are taken to the next one.
local Guards = require("scripts/extension_systems/respawn_beacon/respawn_beacon_guard_settings")
function M.captive(u, L)
	local front, x = W.anchor.x, nil
	for i = 1, #W.players do
		local p = W.players[i]
		if p.hogtied then x = p.pos.x elseif not p.gone then front = max(front, p.pos.x) end
	end
	local first = not x
	if not x then
		local B = W.level.beacons or {}
		x = B[#B] or min(L - 4, front + 75)
		for i = 1, #B do if B[i] > front + 25 then x = B[i] break end end
		x = min(L - 4, x)
	end
	u.hogtied = true
	u.pos.x, u.pos.y = x, 0
	W.furthest = max(W.furthest or 0, front)
	local s = Managers.state.difficulty:get_table_entry_by_challenge(Guards)
	if first and x - W.furthest >= s.travel_distance_threshold then
		local breeds = s.breeds[Managers.state.pacing:current_faction()] or s.breeds.renegade
		for i = 1, s.num_guards do
			local a = (i / s.num_guards - 0.5) * math.pi
			Managers.state.minion_spawn:spawn_minion(breeds[random(#breeds)], Vector3(x - math.cos(a) * s.position_offset_range, math.sin(a) * s.position_offset_range, 0), Quaternion.identity(), s.side_id)
		end
		E.count("guards at the rescue")
	end
end
local function captives_left_behind(L)
	local last, n = math.huge, 0
	for i = 1, #W.players do local p = W.players[i] if not p.gone then last = min(last, p.pos.x) elseif p.hogtied then n = n + 1 end end
	if n == 0 or last == math.huge then return end
	local moved
	for i = 1, #W.players do local p = W.players[i] if p.hogtied and last - p.pos.x > 30 then p.hogtied = false moved = moved or {} moved[#moved + 1] = p end end
	for i = 1, moved and #moved or 0 do M.captive(moved[i], L) end
end
-- Nobody gets anywhere, nobody dies and no objective is on for three minutes: a fault of the simulator, not a fight. The mission ends there and says who
-- stood where
M.HANGS = 180
local function hanging(t, x)
	local h = W.hang
	local kills = 0
	for i = 1, #W.players do kills = kills + W.players[i].stat.kills end
	if not h or W.arena or abs(x - h.x) > 3 or kills > h.kills then W.hang = { x = x, kills = kills, t = t } return nil end
	if t - h.t < M.HANGS then return nil end
	local o = {}
	for i = 1, #W.players do local u = W.players[i] o[#o + 1] = string.format("%s (%.0f,%.0f)%s", u.build.archetype, u.pos.x, u.pos.y, u.gone and " dead" or u.downed and " down" or u.disabled and " held" or u.using and " " .. u.using.kind or "") end
	for i = 1, #W.enemies do local e = W.enemies[i] if #o < 16 and HEALTH_ALIVE[e] and abs(e.pos.x - x) < 45 then o[#o + 1] = string.format("%s%s (%.0f,%.0f)", e.bb.perception.aggro_state == "aggroed" and "" or "asleep ", e.breed.name, e.pos.x, e.pos.y) end end
	return string.format("%.0f s at %.0f m, threat %.0f: ", t, x, W.threat or 0) .. table.concat(o, ", ")
end
function M.run(maxt, probe)
	W.hang = nil
	local hang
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
	local near_sum, near_n = 0, 0                            -- enemies within 3 m of a player, on average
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
		if tick % 5 == 0 then objective_work(t) end
		if tick % 20 == 0 then captives_left_behind(L) end
		if tick % 10 == 0 then supplies(t, calm or threat < 16) crates(t) end        -- nobody waits for total silence to patch up
		if t >= coh_at then
			coh_at = t + 0.25
			W.coherency:update(EMPTY_TABLE, 0.25, t)
			for i = 1, #W.players do local u = W.players[i] if not u.gone then coh_sum = coh_sum + u.coherency:num_units_in_coherency() coh_n = coh_n + 1 u.in_fire = T.fire_at(u.pos)
					-- a step too far into a pool goes unnoticed for a moment; whoever has burned for half a second knows
					if not u.in_fire then u.burns = nil else u.burns = u.burns or t if t - u.burns < 0.5 and random() > 0.5 + 0.35 * u.sk.look then u.in_fire = nil end end
					if not (u.downed or u.disabled) then near_n = near_n + 1 for k = 1, u.nnear do local e = u.near[k] if HEALTH_ALIVE[e] and E.dist(u, e) < 3 then near_sum = near_sum + 1 if e.breed.tags.horde then e.reached = true end end end end
				end end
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
				if not u.hogtied and t >= u.respawn_at then M.captive(u, L) end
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
		elseif W.back_to and W.back_to < a.x - 2 and threat < 16 then a.x = a.x - cfg.travel_speed * dt
		elseif threat < cfg.hold_threat or near == 0 and t - (W.held_since or t) > 15 then      -- a pack nobody can get at is walked up to
			local lag = 0
			for i = 1, #W.players do local u = W.players[i] if not u.gone then lag = max(lag, a.x - u.pos.x - (u.behind or 0)) end end
			if lag < 14 then
				a.x = min(L, a.x + cfg.travel_speed * dt)
				if arena and a.x >= arena.x then a.x = arena.x W.start_arena(arena) end
			end
		elseif M.clears(t, tick) and not M.safe_to_leave(a.x) then      -- first this, then on
			if W.push_to and threat < 60 then a.x = a.x + max(-1.5 * dt, min(1.8 * dt, W.push_to - a.x)) end
		elseif W.push_to and threat < 60 then a.x = a.x + max(-1.5 * dt, min(1.8 * dt, W.push_to - a.x))      -- only shooters left: the group closes in
		elseif threat < 28 then                                  -- light resistance is fought through on the move
			local lag = 0
			for i = 1, #W.players do local u = W.players[i] if not u.gone then lag = max(lag, a.x - u.pos.x - (u.behind or 0)) end end
			if lag < 8 and not (arena and a.x + 2 >= arena.x) then a.x = min(L, a.x + cfg.travel_speed * (threat < 12 and 0.7 or 0.35) * dt) end
		elseif threat > 130 then a.x = max(2, a.x - 0.1 * dt)
		else                                                     -- a horde in tow does not stop a group for long
			local lag = 0
			for i = 1, #W.players do local u = W.players[i] if not u.gone then lag = max(lag, a.x - u.pos.x - (u.behind or 0)) end end
			if lag < 9 and not (arena and a.x + 2 >= arena.x) then a.x = min(L, a.x + cfg.push_speed * (threat < 55 and 1 or threat < 90 and 0.7 or 0.35) * dt) end
		end
		if W.arena and W.update_arena(dt, standing >= 2 and threat < cfg.work_threat) then W.next_arena = W.next_arena + 1 end
		W.combat_vector_x = min(L, a.x + 25)
		if a.x >= L - 3 and not W.arena then result = "won" break end
		if tick % 40 == 0 then hang = hanging(t, a.x) if hang then result = "stuck" break end end
		if probe and tick % (M.probe_every or 200) == 0 then probe(t, a.x, threat, near) end
	end
	W.result = { result = result, stuck = hang, time = W.t, x = W.anchor.x, length = L, combat = combat_t, coherency = coh_n > 0 and coh_sum / coh_n or 0, near3 = near_n > 0 and near_sum / near_n or 0 }
	return result
end
function T.fire_at(p)
	for i = 1, #T.list do local l = T.list[i] if l.thing == "liquid" and not l.from_player and T.in_pool(l, p, W.t) then return l end end
end
