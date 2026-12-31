-- What every ability and blitz is for, and when somebody reaches for it. One rule per thing, named after the game's own template.
-- A rule looks at the fight and answers: nil = not now, 1 = this is a moment for it, 2 = badly needed. It may add what to aim at (or a function that finds it).
-- How soon one thinks of it is up to the player's awareness: about four seconds on average, half that when it is badly needed.
U = {}
local abs, max, min, random, log, floor = math.abs, math.max, math.min, math.random, math.log, math.floor
U.NEAR, U.COMING = 15, 32                                    -- metres round a player: what is on him, and what is on its way
U.HORDE = 14                                                 -- a crowd worth a grenade; seven of them is an ordinary moment at rank 40
local MELEE_ELITE = { renegade_berzerker = true, cultist_berzerker = true, renegade_executor = true, chaos_ogryn_executor = true, chaos_ogryn_bulwark = true, chaos_ogryn_houndmaster = true }
local GRABS = { netgunner = true, hound = true, mutant = true }
local CRUSHERS = { chaos_ogryn_executor = true }

-- the fight as one player sees it; built anew every quarter of a second
function U.look(u, t)
	local s = u.sight or {}
	u.sight = s
	s.t, s.trash, s.elites, s.crushers, s.melee, s.close, s.around = t, 0, 0, 0, 0, u.close, 0
	s.boss, s.boss_d, s.grab, s.beast, s.shooting, s.gunners, s.elite, s.elite_d = nil, 1e9, nil, nil, 0, 0, nil, 1e9
	for i = 1, #W.enemies do
		local e = W.enemies[i]
		if HEALTH_ALIVE[e] and e.kind ~= "passive" and e.bb.perception.aggro_state == "aggroed" then
			local d, tags, n = E.dist(u, e), e.breed.tags, e.breed.name
			local boss = tags.monster or e.kind == "captain"
			if d < 45 and t - (e.fired_at or -99) < 2 then s.shooting = s.shooting + 1 if tags.elite then s.gunners = s.gunners + 1 end end
			if d < U.COMING then
				local seen = W.notices(u, e, d)
				if d < U.NEAR then s.around = s.around + 1 end
				if boss then
					if seen and d < s.boss_d then s.boss, s.boss_d = e, d end
					e.met = e.met or t
					if n:find("beast_of_nurgle") and d < 14 then s.beast = e end
				elseif tags.special then if GRABS[e.kind] and d < 25 then s.grab = e end
				elseif tags.elite then
					s.elites = s.elites + 1
					if CRUSHERS[n] then s.crushers = s.crushers + 1 end
					if MELEE_ELITE[n] then s.melee = s.melee + 1 end
					if seen and d < s.elite_d then s.elite, s.elite_d = e, d end
				else s.trash = s.trash + 1 end
			end
		end
	end
	-- who is in trouble: oneself, the worst off of the others within reach, anybody held
	local tough, hp = u.tough:current_toughness_percent(), u.health:current_health_percent()
	s.me = (tough < 0.35 and 1 or 0) + (hp < 0.4 and 0.7 or 0) + u.close * 0.18 + u.elites * 0.35 + (u.rescue_target and 1 or 0)
	s.mate, s.mates, s.held = nil, 0, nil
	for i = 1, #W.players do
		local p = W.players[i]
		if p ~= u and not p.gone and E.dist(u, p) < 15 then
			if p.disabled or p.downed then s.held = p end
			local v = p.downed and 1 or p.disabled and 1.2 or (p.tough:current_toughness_percent() < 0.35 and 0.8 or 0) + (p.health:num_wounds() <= 1 and 0.4 or 0) + p.close * 0.18 + p.elites * 0.2
			if v > s.mates then s.mate, s.mates = p, v end
		end
	end
	s.fight = s.around >= 4 or u.close >= 2 or s.elite_d < 9 or s.boss_d < 12
	s.trouble = s.me >= 2.6 and 2 or s.me >= 1.5 and 1 or nil
	s.team_trouble = (s.me >= 2.6 or s.mates >= 1.6 and u.co.save > 0.3) and 2 or (s.me >= 1.5 or s.mates >= 1 and u.co.save > 0.3) and 1 or nil
	s.elite_horde = s.elites >= 6                            -- a large one: half a dozen elites or more
	s.big_horde = s.trash >= 25 or s.trash + 3 * s.elites >= 36
	s.mixed_horde = s.trash >= 10 and s.elites >= 4
	s.crowd = u.pack >= U.HORDE or u.elites >= 4
	return s
end
local function charges(u, k) return u.ability:remaining_ability_charges(k) end
-- has anybody a shout or Chorus at hand?
local function saver_ready()
	for i = 1, #W.players do
		local p = W.players[i]
		local c = p.combat
		if c and not (p.gone or p.downed or p.disabled) and (c.ability.ability_group == "voice_of_command" or c.name == "zealot_relic") and A.ready(p, c) then return true end
	end
end
-- the grenades that are kept for the worst: elites and Crushers among them that call for one, and nothing gentler at hand
local function kept(u, s, elites, crushers) return s.elites >= elites and s.crushers >= crushers and not (u.combat and u.combat.name == "ogryn_taunt_shout" and A.ready(u, u.combat)) and not saver_ready() end
local function first(u, reach, worth)                        -- the enemy in sight that is worth most by the given table
	local best, bs
	for i = 1, #W.enemies do
		local e = W.enemies[i]
		if HEALTH_ALIVE[e] and e.kind ~= "passive" and e.bb.perception.aggro_state == "aggroed" then
			local v = worth(e)
			if v then
				local d = E.dist(u, e)
				if d < reach and d > 2 and W.notices(u, e, d) then v = v - d * 0.05 if not bs or v > bs then best, bs = e, v end end
			end
		end
	end
	return best
end
U.first = first
local function boss_in(s, reach) return s.boss and s.boss_d < reach and s.boss or nil end
local function special(e) return e.breed.tags.special and e.kind ~= "bomber" and 3 or nil end
local function pest(e) return e.breed.tags.special and e.kind ~= "bomber" and 3 or (e.breed.name:find("gunner") or e.breed.name:find("berzerker")) and 2 or nil end
local ARMOUR = { chaos_ogryn_executor = 3, chaos_ogryn_bulwark = 2.5 }
local function lead() for i = 1, #W.players do local p = W.players[i] if p.duty == "guard" and not (p.gone or p.downed) then return p end end end

local crowd = function (u, s) if s.crowd then return s.trouble or 1, A.cluster end end
local buff = function (u, s) if s.fight and (s.elites > 0 or s.boss or u.pack >= 5) then return 1, u.best or u.nearest end end
U.RULES = {
	-- Veteran
	shout = function (u, s)                                  -- whenever it is ready in a fight; a boss it staggers; those it lifts are seen to in abilities()
		local mate, need = A.in_need(u, 9 * (u.buffs:stat_buffs().shout_radius_modifier or 1))
		if mate and need >= 0.8 and u.co.save > 0.3 then return 2, nil, "shout" end
		if s.boss_d < 9 or s.fight then return s.trouble or 1, boss_in(s, 9) end
	end,
	veteran_stealth = function (u, s) if s.trouble then return 2 end if boss_in(s, 9) and (charges(u, "combat_ability") >= 2 or s.t - (u.combat.used_t or -99) < 15) then return 1, s.boss end end,
	veteran_stance = buff,
	veteran_combat_ability = buff,
	frag_grenade = crowd, arc_grenade = crowd,
	krak_grenade = function (u, s) if u.pack < 20 then local e = boss_in(s, 18) or first(u, 18, function (e) return ARMOUR[e.breed.name] end) if e then return 1, e end end end,
	smoke_grenade = function (u, s)                          -- under the Ogryn or one's own feet
		local p = random() < u.co.save and A.smoke_for(u, 18)
		if p then return 2, A.spot(u, p), p ~= u and "smoke" or nil end
		if s.shooting >= 2 or s.trouble and s.shooting >= 1 then
			local o = lead()
			if o and o ~= u and E.dist(u, o) < 18 and (o.smoke_t or 0) <= s.t and (o.close >= 2 or A.shot_at(o, s.t)) then return 1, A.spot(u, o) end
			if (u.smoke_t or 0) <= s.t then return 1, A.spot(u, u) end
		end
	end,
	-- Psyker
	psyker_shout = function (u, s) if A.heat(u) > 0.72 and s.around > 0 then return 2 end if s.trouble then return s.trouble end end,
	psyker_overcharge_stance = buff,
	psyker_force_field = function (u, s)                     -- over the team: trouble, bullets, a revive, any real fight, a Beast of Nurgle
		local mate, need, under = A.in_need(u, 11, true)
		if mate and need >= 0.8 and u.co.save > 0.3 then return 2, A.spot(u, mate, 0.6), "shield" end
		if A.shot_at(u, s.t) and s.shooting >= 2 or under >= 2 or s.trouble then return 2, A.spot(u, mate, 0.6) end
		if s.beast or s.fight then return 1, A.spot(u, mate or lead(), 0.6) end
	end,
	psyker_smite = function () end,                          -- Brain Burst is there for what it does by itself
	psyker_chain_lightning = function (u, s) if u.pack >= 7 and u.close <= 2 then return 1, A.cluster end end,
	psyker_throwing_knives = function (u, s) local e = first(u, 28, pest) if e then return 1, e end if u.pack >= 8 then return 1, u.nearest end end,
	-- Zealot
	zealot_dash = function (u, s)                            -- at any elite in sight; with two charges the last one stays for the worst
		if s.trouble then return s.trouble, s.elite or u.nearest end
		if s.elite and s.elite_d < 14 and (charges(u, "combat_ability") >= 2 or u.ability:max_ability_charges("combat_ability") < 2) then return 1, s.elite end
	end,
	zealot_invisibility = function (u, s) if s.trouble then return 2 end if s.elite_horde or boss_in(s, 9) then return 1, boss_in(s, 9) end end,
	zealot_relic = function (u, s) if s.team_trouble then return s.team_trouble end if s.elite_horde and s.elite_d < 9 or boss_in(s, 12) then return 1 end end,
	zealot_throwing_knives = function (u, s) local e = first(u, 25, pest) if e then return 1, e end end,
	shock_grenade = function (u, s) if s.trouble and (s.elites >= 4 or u.pack >= 10) or kept(u, s, 7, 3) then return s.trouble or 1, A.cluster end end,
	fire_grenade = function (u, s) if s.mixed_horde or s.big_horde then return 1, A.cluster end end,
	-- Ogryn
	ogryn_taunt_shout = function (u, s) if s.mates >= 1 and u.co.save > 0.3 then return 2 end if s.elite_d < 14 or s.boss_d < 14 or s.grab or s.around >= 4 then return s.trouble or 1 end end,
	ogryn_charge = function (u, s) if u.pack >= 5 and u.nearest_d < 12 then return 1, u.nearest end end,
	ogryn_gunlugger_stance = function (u, s) if s.elite_horde or s.big_horde or s.trash >= 16 or boss_in(s, 20) then return 1, s.boss or u.best or u.nearest end end,
	ogryn_grenade_frag = function (u, s) if kept(u, s, 10, 4) then return 1, A.cluster end end,
	ogryn_grenade_box = function (u, s) if s.trouble and (s.elites >= 4 or u.pack >= 10) or kept(u, s, 7, 3) then return s.trouble or 1, A.cluster end end,
	ogryn_grenade_friend_rock = function (u, s)              -- mutants, then other specials, then elites of human size
		local e = first(u, 28, function (e) return e.kind == "mutant" and 6 or special(e) or e.breed.tags.elite and not e.breed.tags.ogryn and not e.breed.name:find("ogryn") and 1.5 or nil end)
		if e then return 1, e end
	end,
	-- Skitarius
	cryptic_transonic_claw = function (u, s)                 -- surrounded before the first blow; and all charges on a boss, one after the other
		if boss_in(s, 5) then return 2, s.boss end
		if u.close >= 5 and s.t - (u.struck_t or -9) > 1.2 or s.trouble == 2 then return 2, A.prey(u, 4) or u.nearest end
	end,
	cryptic_discharge = function (u, s) if s.trouble then return s.trouble end if s.shooting > 2 or boss_in(s, 9) then return 1, boss_in(s, 9) end end,
	cryptic_precision_stance = buff,
	cryptic_force_field = function (u, s)                    -- more than two gunners firing, and no smoke or dome to be had
		if s.gunners <= 2 or (u.smoke_t or 0) > s.t or (u.shield_t or 0) > s.t then return end
		for i = 1, #W.players do local p = W.players[i] if not (p.gone or p.downed) and (p.combat and p.combat.name:find("psyker_force_field") and A.ready(p, p.combat) or p.blitz and p.blitz.name == "smoke_grenade" and A.ready(p, p.blitz)) then return end end
		return 1
	end,
	cryptic_servo_skull_order = function (u, s) if s.mixed_horde then return 1, A.cluster end end,      -- the Purgator; the Medicae is seen to in abilities()
	-- Arbites
	adamant_charge = function (u, s) if s.trouble then return s.trouble, u.nearest end if s.elite_d < 14 then return 1, s.elite end end,
	adamant_stance = function (u, s) if s.trouble and s.mates < 1 then return 2 end if boss_in(s, 9) then return 1, s.boss end end,
	adamant_area_buff_drone = function (u, s) if s.held or s.mates >= 0.8 and u.co.save > 0.3 then return 2, A.spot(u, s.mate, 0.6) end if s.fight then return s.trouble or 1, A.spot(u, u) end end,
	adamant_whistle = function (u, s) if s.crowd or s.trouble or boss_in(s, 15) then return s.trouble or 1, boss_in(s, 15) or A.cluster end end,
	adamant_grenade = function (u, s) if s.crowd or s.trouble or boss_in(s, 15) then return s.trouble or 1, boss_in(s, 15) or A.cluster end end,
	shock_mine = function (u, s) if (s.crowd or s.trouble) and not boss_in(s, 12) then return s.trouble or 1, A.spot(u, u) end end,
	-- Hive Scum
	broker_focus = function (u, s) if s.me >= 1.1 then return s.trouble or 1 end end,
	broker_punk_rage = function (u, s) if s.me >= 1.1 then return s.trouble or 1 end end,
	broker_stimm_field = function (u, s) if s.team_trouble or s.me >= 1.1 then return s.team_trouble or 1 end end,
	broker_flash_grenade = crowd, tox_grenade = crowd,
	missile_launcher = function (u, s) if s.elites >= 5 and s.crushers >= 3 then return 1, first(u, 28, function (e) return ARMOUR[e.breed.name] end) or A.cluster end end,
	-- Sister
	dauntless_syringe = function (u, s)
		local mate, need = A.needy(u, 8)
		if mate and (need >= 1 or mate.health:current_health_percent() < 0.5) then return need >= 2 and 2 or 1, mate end
	end,
	dauntless_banner = function (u, s) if s.team_trouble then return 2 end if boss_in(s, 10) or s.melee >= 4 then return 1 end end,
	dauntless_whip = function (u, s) if s.trouble then return 2, u.nearest end if s.melee >= 4 and s.elite_d < 9 then return 1, s.elite end end,
	holy_grenade = function (u, s)                           -- like smoke, and to stagger a boss as it arrives
		if boss_in(s, 14) and s.t - (s.boss.met or 0) < 8 then return 2, s.boss end
		return U.RULES.smoke_grenade(u, s)
	end,
	dauntless_prayer = function (u, s) if s.held then return 2 end if s.big_horde or boss_in(s, 12) then return 1 end end,
	dauntless_area_buff_drone = function () end,             -- the Auto-Broadcaster is left out
}
local R = U.RULES
R.psyker_force_field_dome, R.cryptic_discharge_base, R.ogryn_grenade_box_cluster, R.quick_flash_grenade = R.psyker_force_field, R.cryptic_discharge, R.ogryn_grenade_box, crowd
R.cryptic_chordclaw, R.cryptic_servo_skull_order_base, R.ogryn_grenade = R.cryptic_transonic_claw, function () end, R.ogryn_grenade_box
function U.rule_of(plan)                                     -- the Veteran's three abilities share one template
	local ab, n = plan.ability, plan.name
	if ab.ability_group == "voice_of_command" then return R.shout end
	if n == "veteran_stealth_combat_ability" or ab.name:find("stealth") and n:find("veteran") then return R.veteran_stealth end
	if n == "veteran_combat_ability" then return R.veteran_stance end
	if n:find("flash_grenade") then return R.broker_flash_grenade end
	return R[n]
end
-- Is this the moment, and has one thought of it yet? Answers the target (or true) once it is to be used
function U.moment(u, plan, s, t)
	if plan.rule == nil then plan.rule = U.rule_of(plan) or false if not plan.rule then T.missing("no rule for " .. tostring(plan.name)) end end
	if not plan.rule or not A.ready(u, plan) then plan.think_at = nil return end
	local need, target, note = plan.rule(u, s)
	if not need then if plan.think_at and t - (plan.seen or t) > 1 then plan.think_at = nil end return end
	plan.seen = t
	if need < 2 and plan.kind == "combat_ability" and t - (W.team_ability_t or -99) < 5 and W.team_ability_by ~= u and not (s.boss_d < 9) then      -- one after the other, not all at once
		if plan.waits == nil then plan.waits = random() < u.co.stagger_abilities end
		if plan.waits then return end
	else plan.waits = nil end
	-- thinking of it: anew for every use, quicker once things turn bad
	if not plan.think_at then plan.think_need, plan.think_at = need, t + u.sk.ability_think * (need >= 2 and 0.5 or 1) * -log(max(0.03, random()))
	elseif need > plan.think_need then plan.think_need, plan.think_at = need, min(plan.think_at, t + u.sk.ability_think * 0.5 * -log(max(0.03, random()))) end
	if t < plan.think_at then return end
	if type(target) == "function" then target = target(u) end      -- looking for the thick of the crowd takes a while: only now
	return target or true, need, note
end
