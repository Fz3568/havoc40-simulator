-- Companions (the Arbites' mastiff, the Skitarius' servo-skulls) and things left standing on the ground: smoke, force fields,
-- drones, stimm fields, banners, shock mines. Damage profiles, timings, buffs, radii and durations are the game's; the
-- companions' movement and choice of target are simplified.
local V3 = Vector3
local sqrt, abs, min, max, random, atan2, pi = math.sqrt, math.abs, math.min, math.max, math.random, math.atan2, math.pi
local TS = require("scripts/settings/talent/talent_settings")
local Actions = require("scripts/settings/breed/breed_actions")
local Breeds = require("scripts/settings/breed/breeds")
local Attack = require("scripts/utilities/attack/attack")
local MinionAttack = require("scripts/utilities/minion_attack")
local BuffSettings = require("scripts/settings/buff/buff_settings")
local proc = BuffSettings.proc_events
local function dist(a, b) local dx, dy = a.x - b.x, a.y - b.y return sqrt(dx * dx + dy * dy) end
local function put(th) th.born = W.t ALIVE[th], POSITION_LOOKUP[th] = true, th.pos T.list[#T.list + 1] = th return th end

---------------------------------------------------------------- an area that buffs whoever is inside
local function leave(area, e) local id = area.inside[e] area.inside[e] = nil if id and id ~= true and ALIVE[e] then local b = ScriptUnit.has_extension(e, "buff_system") if b then for i = 1, #id do b:remove_externally_controlled_buff(id[i]) end end end end
local function area_step(a, dt, t)
	if a.follow then if not HEALTH_ALIVE[a.follow] then a.ends = t end a.pos = a.follow.pos end
	if t >= a.ends then for e in pairs(a.inside) do leave(a, e) end if a.done then a:done() end return true end
	if t < (a.next or 0) then return end
	a.next = t + 0.25
	for pass = 1, 2 do
		local list = pass == 1 and a.ally and W.players or pass == 2 and a.foe and W.enemies or nil
		if list then
			local names = pass == 1 and a.ally or a.foe
			for i = 1, #list do
				local e = list[i]
				local within = HEALTH_ALIVE[e] and dist(e.pos, a.pos) <= a.r and (not a.sees or not FL.on or FL.sight(a.pos.x, a.pos.y, e.pos.x, e.pos.y))
				if within and not a.inside[e] then
					local ids = {}
					for _, n in ipairs(names) do if e.buffs:is_valid_target(n) then local _, id = e.buffs:add_externally_controlled_buff(n, t, "owner_unit", a.owner) if id then ids[#ids + 1] = id end end end
					a.inside[e] = ids
				elseif a.inside[e] and not within then leave(a, e) end
			end
		end
	end
	if a.tick then a:tick(t) end
end
local function area(pos, owner, r, secs, o)
	o = o or {}
	o.thing, o.pos, o.owner, o.r, o.ends, o.inside, o.step = "area", V3(pos.x, pos.y, 0), owner, r, W.t + secs, {}, area_step
	return put(o)
end
T.area = area

---------------------------------------------------------------- units the game's code asks to be spawned
T.special = {}
local Sp = T.special
T.smokes = {}
function Sp.smoke_fog(position, _, _, _, owner, tpl)
	local mod = owner and owner.buffs and owner.buffs:stat_buffs().smoke_fog_duration_modifier or 1
	local names = {}
	if tpl.in_fog_buff_template_name then names[1] = tpl.in_fog_buff_template_name end
	local a = area(position, owner, tpl.outer_radius or tpl.inner_radius or 6, (tpl.duration or 15) * mod, { ally = names, tick = function (a, t) for i = 1, #W.players do local p = W.players[i] if a.thick and dist(p.pos, a.pos) <= a.r then p.smoke_t = t + 0.5 end end end })
	-- the Sister's cloud hides somebody only with the talent for it
	local rule = tpl.block_line_of_sight_special_rule
	if tpl.block_line_of_sight or rule and owner and owner.talent and owner.talent:has_special_rule(rule) then a.thick = tpl.inner_radius or 4.5 T.smokes[#T.smokes + 1] = a end
	return a
end
-- does an enemy have to look through the thick of a smoke cloud? As the game asks it: out of the cloud he stands in he sees, except the few breeds
-- with sharper eyes, whom that does stop.
function T.fogged(e, p, from_inside)
	local S = T.smokes
	local ex, ey = e.pos.x, e.pos.y
	local tx, ty = p.pos.x - ex, p.pos.y - ey
	local l2 = max(1e-6, tx * tx + ty * ty)
	for i = #S, 1, -1 do
		local a = S[i]
		if W.t >= a.ends or a.born > W.t then table.remove(S, i)
		else
			local dx, dy, r2 = a.pos.x - ex, a.pos.y - ey, a.thick * a.thick
			if dx * dx + dy * dy < r2 then if from_inside then return true end
			else
				local k = min(1, (dx * tx + dy * ty) / l2)
				if k > 0 then local cx, cy = dx - k * tx, dy - k * ty if cx * cx + cy * cy < r2 then return true end end
			end
		end
	end
	return false
end
local PF = TS.psyker
local function find(tbl, key, depth) if type(tbl) ~= "table" or depth > 4 then return end if tbl[key] then return tbl end for _, v in pairs(tbl) do local r = find(v, key, depth + 1) if r then return r end end end
local shield_settings = find(PF, "sphere_duration", 0) or { duration = 17.5, sphere_duration = 25 }
function Sp.psyker_force_field(position, _, _, _, owner, shape, _, settings)
	local sphere = shape == "sphere" or owner and owner.talent and owner.talent:has_special_rule("psyker_sphere_shield")
	local secs = settings and settings.duration or sphere and shield_settings.sphere_duration or shield_settings.duration
	-- Telekine Dome with "Sanctuary": toughness for everybody inside, and less toughness damage for a while once it ends
	local kind = sphere and owner and owner.talent and owner.talent:has_special_rule("psyker_boost_allies_in_sphere")
	local a = area(position, owner, sphere and 6 or 4, secs, { ally = kind and { "psyker_boost_allies_in_sphere_buff" } or {}, tick = function (a, t) for i = 1, #W.players do local p = W.players[i] if dist(p.pos, a.pos) <= a.r then p.shield_t, p.shield_area = t + 0.3, a end end end,
		done = function (a) if kind then for i = 1, #W.players do local p = W.players[i] if HEALTH_ALIVE[p] and dist(p.pos, a.pos) <= a.r then p.buffs:add_internally_controlled_buff("psyker_boost_allies_in_sphere_end_buff", W.t, "owner_unit", owner) end end end end })
	a.holds, a.gap = sphere and shield_settings.sphere_health or shield_settings.health or 20, shield_settings.damage_cooldown or 0.33
	return a
end
function Sp.cryptic_personal_force_field(position, _, _, owner, secs)
	return area(position, owner, 0.5, secs or 8, { follow = owner, ally = {}, tick = function (a, t) owner.shield_t, owner.shield_area = t + 0.3, nil end })
end
function Sp.dauntless_banner(position) local s = TS.dauntless.abilities.banner.unit_settings local o = D.acting return area(position, o, 1e4, s.life_time, { ally = { s.banner_buff }, sees = true }) end      -- it reaches whoever sees it, however far off
function Sp.broker_stimm_field_crate_deployable(position, _, _, deployable, _, owner) local d = deployable.proximity_init_data return area(position, owner, deployable.proximity_check_params.proximity_radius, d.life_time, { ally = { d.buff_to_add } }) end
require("scripts/extension_systems/weapon/actions/action_place_predicted_unit")._place_unit = function (self)
	local u, name = D.acting, self._action_settings.unit_template_name
	if name and Sp[name] then Sp[name](u.pos) else T.missing("placed unit " .. tostring(name)) end
	return true
end
function A.fallen(u, reach)                                   -- a friend who is down or in a net, and nobody at it yet
	for i = 1, #W.players do
		local p = W.players[i]
		if p ~= u and not p.gone and (p.downed or p.disabled == "netted") and E.dist(u, p) < reach then
			local busy = false
			for j = 1, #W.players do local q = W.players[j] if q.using and q.using.who == p then busy = true end end
			if not busy then return p end
		end
	end
end
-- Who of the others is about to go down, and how badly: that is what shout, dome and smoke are for as well.
local function shot_at(p, t) return t - (p.fired_on or -9) < 0.8 end
A.shot_at = shot_at
function A.in_need(u, reach, bullets)
	local best, bs, under = nil, 0, 0
	for i = 1, #W.players do
		local p = W.players[i]
		if p ~= u and not p.gone and not p.lifted_at and E.dist(u, p) < reach then
			local s = 0
			if p.downed then s = bullets and 0.7 or 0
			elseif not p.disabled then
				s = (p.tough:current_toughness_percent() < 0.35 and 0.8 or 0) + (p.health:num_wounds() <= 1 and 0.4 or 0) + p.close * 0.18 + p.elites * 0.2 + (p.using and p.using.who and 0.3 or 0)
			end
			if bullets and shot_at(p, W.t) then under, s = under + 1, s + 0.3 end
			if s > bs then best, bs = p, s end
		end
	end
	return best, bs + 0.3 * max(0, under - 1), under
end
-- a place to aim at that is nobody: between oneself and a friend, or one's own feet
function A.spot(u, p, k)
	local s = u.spot or {}
	u.spot = s
	k = k or 1
	s.pos = p and p ~= u and V3(u.pos.x + (p.pos.x - u.pos.x) * k, u.pos.y + (p.pos.y - u.pos.y) * k, 0) or V3(u.pos.x + 0.3 * (u.face_x or 1), u.pos.y + 0.3 * (u.face_y or 0), 0)
	ALIVE[s] = true
	return s
end
-- who needs smoke: somebody under fire who is down, on the last segment or without toughness, and not in a cloud yet
function A.smoke_for(u, reach)
	local best, bs
	for i = 1, #W.players do
		local p = W.players[i]
		if not p.gone and E.dist(u, p) < reach and (p.smoke_t or 0) <= W.t and (p == u or W.view(u.pos, p.pos)) then
			local s = 0
			if p.downed then for j = 1, #W.enemies do local e = W.enemies[j] if HEALTH_ALIVE[e] and e.gun and e.bb.perception.aggro_state == "aggroed" and E.dist(e, p) < 30 and E.sees(e, p, E.dist(e, p)) then s = 2 break end end
			elseif shot_at(p, W.t) then s = (p.health:num_wounds() <= 1 and 1 or 0) + (p.tough:current_toughness_percent() < 0.4 and 1 or 0) + (p.using and p.using.who and 0.6 or 0) end
			if s > 0.5 and (not bs or s > bs) then best, bs = p, s end
		end
	end
	return best
end
-- a shout that lifts ("Only In Death Does Duty End"): how far it reaches with the talents worn, and who lies within that
function A.lift_reach(u)
	if not u.lifts then return nil end
	return 9 * (u.buffs:stat_buffs().shout_radius_modifier or 1)
end
function A.can_lift(u) return u.lifts and u.combat and not u.casting and A.ready(u, u.combat) and true or false end
function A.lying(u, reach)
	for i = 1, #W.players do
		local p = W.players[i]
		if p ~= u and p.downed and not p.gone and not p.lifted_at and E.dist(u, p) < reach then
			local soon = false                               -- somebody kneeling there is about to finish anyway
			for j = 1, #W.players do local g = W.players[j].using if g and g.who == p and g.ends - W.t < 1.2 then soon = true end end
			if not soon then return p end
		end
	end
end
-- helping hands: whom a syringe goes to is the nearby friend who needs it most
function A.needy(u, reach)
	local best, bs = nil, -1
	for i = 1, #W.players do
		local p = W.players[i]
		if p ~= u and not p.gone and not p.lifted_at and HEALTH_ALIVE[p] and E.dist(u, p) < reach then
			local s = (p.downed or p.disabled == "netted") and 3 or (1 - p.health:current_health_percent()) * 1.2 + (p.tough:current_toughness_percent() < 0.35 and 1 or 0) + p.close * 0.15
			if s > bs then best, bs = p, s end
		end
	end
	return best, bs
end
local Notes = require("scripts/utilities/player_assist_notifications")      -- pop-ups for the screen
for k, f in pairs(Notes) do if type(f) == "function" then Notes[k] = NOP end end
require("scripts/extension_systems/weapon/actions/action_target_ally")._find_target = function (self)
	self._action_module_target_finder_component.target_unit_1 = A.needy(self._player_unit, 9)
end
-- projectiles that turn into something when they land
function T.deploy(u)
	local tpl, owner = u.projectile, u.flight.owner
	local rel = tpl.deployable and tpl.deployable.relation_init_data
	if not rel then return false end
	local rule = function (r) return r and owner and owner.talent and owner.talent:has_special_rule(r) end
	local ally, foe, r, secs, mine = {}, {}, 5, 20, nil
	for side, d in pairs(rel) do
		for _, l in ipairs(d.logic or {}) do
			local i = l.init_data or {}
			r = d.proximity_check_params and d.proximity_check_params.proximity_radius or r
			secs = i.life_time or secs
			if l.class_name == "ProximityShockMine" then mine = i
			else
				local list = side == "allied" and ally or foe
				local better = i.improved_buff_to_add and owner and owner.build.talents.adamant_drone_improved
				list[#list + 1] = better and i.improved_buff_to_add or i.buff_to_add
				if i.buff_to_add_special_rule and rule(i.special_rule) then list[#list + 1] = i.buff_to_add_special_rule end
			end
		end
	end
	if mine then
		local at = W.t + mine.arming_time
		area(u.pos, owner, r, min(secs, 40), { tick = function (a, t)
			if t < at then return end
			at = t + mine.trigger_interval
			local n = 0
			for i = 1, #W.enemies do local e = W.enemies[i] if HEALTH_ALIVE[e] and dist(e.pos, a.pos) <= r and n < mine.num_targets_per_trigger and not e.buffs:has_keyword("electrocuted") then n = n + 1 e.buffs:add_internally_controlled_buff(mine.buff_to_add, t, "owner_unit", owner) end end
		end })
	elseif #ally + #foe > 0 then area(u.pos, owner, r, secs, { ally = ally, foe = foe })
	else T.missing("deployable " .. tostring(tpl.name)) end
	return true
end

---------------------------------------------------------------- companions
local Comp = {}
Comp.__index = Comp
local function proc_owner(o, ev, tg, c)
	local pt = o.buffs:request_proc_event_param_table()
	if pt then pt.companion_unit, pt.companion_breed, pt.owner_unit, pt.target_unit_breed_name, pt.pounced_unit, pt.target_unit = c, c.breed.name, o, tg and tg.breed.name, tg, tg o.buffs:add_proc_event(ev, pt) end
end
local function new_companion(o, breed, rule)
	local c = setmetatable({ thing = "companion", pos = V3(o.pos.x - 1, o.pos.y, 0), owner = o, player = o.player, breed = breed, companion = true, state = "idle", next = W.t + 2, rule = rule }, Comp)
	local ud = W.make_minion_unit_data(c, breed)
	ud.is_companion = function () return true end
	ScriptUnit.set_extension(c, "unit_data_system", ud)
	ScriptUnit.set_extension(c, "locomotion_system", P.inert("companion_loco", { current_velocity = function () return V3(0, 0, 0) end }))
	c.bb = { perception = { target_distance = 5, has_line_of_sight = true } }
	W.side_system:on_add_extension("world", c, "SideExtension", { side_id = 1, breed = breed })
	return put(c)
end
local function companion_target(c, reach)
	local o = c.owner
	local best, bs
	for i = 1, #W.enemies do
		local e = W.enemies[i]
		if HEALTH_ALIVE[e] and e.bb.perception.aggro_state == "aggroed" and e.kind ~= "passive" then
			local d = dist(e.pos, o.pos)
			if d < reach and (d < 7 or not e.hidden) then
				local s = A.danger(e) * (e.breed.companion_pounce_setting and 1.4 or 1) - d * 0.15 + (e == o.best and 3 or 0) + (e.tagged and 2 or 0) + (e.pinned and -20 or 0)
				if not bs or s > bs then best, bs = e, s end
			end
		end
	end
	return best
end
-- the mastiff: runs its target down, pins human-sized ones and bites on the game's timing, knocks big ones and springs off
local function dog(c, dt, t)
	local o = c.owner
	local a, L = Actions.companion_dog.target_pounced, Actions.companion_dog.leap
	local function go(p, v) local d = dist(c.pos, p) if d > 0.3 then local s = min(v * dt, d) c.pos = V3(c.pos.x + (p.x - c.pos.x) / d * s, c.pos.y + (p.y - c.pos.y) / d * s, 0) POSITION_LOOKUP[c] = c.pos end return d end
	local function bite(e, profile) if profile then Attack.execute(e, profile, "power_level", 500, "hit_world_position", e.pos, "attack_type", "companion_dog", "attacking_unit", c, "damage_type", a.damage_type, "attack_direction", V3(0, 0, -1)) end end
	if c.state == "hold" then
		local e = c.target
		if not HEALTH_ALIVE[e] then c.state, c.next = "idle", t + L.leap_cooldown proc_owner(o, proc.on_player_companion_pounce_finish, e, c) return end
		e.staggered_until, e.pinned = max(e.staggered_until or 0, t + 0.3), t
		c.pos = V3(e.pos.x, e.pos.y, 0) POSITION_LOOKUP[c] = c.pos
		if t >= c.bite_at then c.bite_at = t + a.damage_frequency bite(e, e.breed.companion_pounce_setting.damage_profile) end
		return
	end
	if t >= c.next then
		local e = c.target
		if not e or not HEALTH_ALIVE[e] or t > (c.retarget or 0) then e = companion_target(c, 22) c.target, c.retarget = e, t + 1.5 end
		if e then
			if go(e.pos, 11) < 2.2 then
				local s = e.breed.companion_pounce_setting
				if not s then c.next, c.target = t + 1, nil return end
				bite(e, s.initial_damage_profile or s.damage_profile)
				proc_owner(o, proc.on_player_companion_pounce, e, c)
				o.stat.companion = (o.stat.companion or 0) + 1
				if s.companion_pounce_action == "human" and HEALTH_ALIVE[e] then
					if e.attack or e.holding then E.interrupt(e, "pounced") e.state = "idle" end
					c.state, c.bite_at = "hold", t + a.damage_start_time
				else
					if HEALTH_ALIVE[e] and not e.breed.tags.monster then e.staggered_until = max(e.staggered_until or 0, t + 1) if e.attack then E.end_attack(e) end end
					c.target, c.next = nil, t + L.leap_cooldown + 1.2
				end
			end
			return
		end
	end
	go(o.pos, 7)
end
-- the servo-skull: single shots on the game's cooldown; ordered, it burns an area or tends an ally
local function skull(c, dt, t)
	local o = c.owner
	if c.saves and t >= c.saves_at then
		local p = c.saves
		c.saves = nil
		if not p.gone and (p.downed or p.disabled == "netted") then
			if p.downed then PL.get_up(p, t) else PL.release(p, p.disabler, "medicae") end
			p.buffs:add_internally_controlled_buff("cryptic_servo_skull_medicae_buff", t, "owner_unit", o)
			o.stat.revives = o.stat.revives + 1
		end
	end
	if c.flame then
		local f = c.flame
		if t >= f.ends then c.flame = nil return end
		if t >= f.next then
			local g = Actions.companion_servo_skull.shoot_flames.flamer_gas_template
			f.next = t + g.dot_stack_application_rate
			f.hits = (f.hits or 0) + 1
			for i = 1, #W.enemies do
				local e = W.enemies[i]
				if HEALTH_ALIVE[e] and dist(e.pos, f.pos) < Actions.companion_servo_skull.shoot_flames.max_range * 0.62 and random() < 0.45 then
					Attack.execute(e, g.damage.impact.damage_profile, "power_level", 500, "attack_type", "ranged", "attacking_unit", c, "damage_type", "burning", "attack_direction", V3(1, 0, 0), "hit_zone_name", "torso", "hit_world_position", e.pos)
					if HEALTH_ALIVE[e] then
						local n = e.buffs:current_stacks(g.dot_buff_name)
						if n < g.burn_max_stacks then e.buffs:add_internally_controlled_buff_with_stacks(g.dot_buff_name, g.stacks, t, "owner_unit", o)
						elseif n == g.burn_max_stacks then e.buffs:refresh_duration_of_stacking_buff(g.dot_buff_name, t) end
					end
				end
			end
		end
		return
	end
	c.pos = V3(o.pos.x, o.pos.y + 0.8, 0) POSITION_LOOKUP[c] = c.pos
	if t >= c.next then
		local a = Actions.companion_servo_skull.shoot
		local cd = a.shoot_cooldown[1]
		local e = companion_target(c, 35)
		c.next = t + (e and cd[1] + random() * (cd[2] - cd[1]) or 0.5)
		if e then
			c.bb.perception.target_distance = dist(c.pos, e.pos)
			E.shooter, c.target = c, e
			MinionAttack.shoot_hit_scan("world", "physics", c, e, {}, nil, e.pos, a.shoot_template, 1, c.bb.perception, a)
			E.shooter = nil
		end
	end
end
function Comp:step(dt, t)
	if self.owner.gone then return false end
	if self.breed.name == "companion_dog" then dog(self, dt, t) else skull(self, dt, t) end
	return false
end
local Rules = require("scripts/settings/ability/special_rules_settings").special_rules
function T.companions(u)                                     -- called once a player stands: gives them what their class and talents grant
	local name = u.archetype.companion_breed
	if not name or u.talent:has_special_rule(Rules.disable_companion) then return end
	local list, by = {}, {}
	local b = Breeds[name]
	if name == "companion_servo_skull" then
		local first
		for _, r in ipairs({ Rules.cryptic_servo_skull_flamethrower, Rules.cryptic_servo_skull_inject_ally }) do if u.talent:has_special_rule(r) then local c = new_companion(u, b, r) list[#list + 1], by[r] = c, c first = first or c end end
		if not first then list[1] = new_companion(u, b) end
		for i = 2, #list do list[i].next = math.huge end        -- extra skulls serve orders only
	else for i = 1, u.archetype.num_companions or 1 do list[i] = new_companion(u, b) end end
	u.companions = list
	ScriptUnit.set_extension(u, "companion_spawner_system", P.inert("companion", { should_have_companion = function () return true end, companion_unit = function () return list[1] end, companion_units = function () return list end, has_any_spawned_companions = function () return #list > 0 end, spawned_unit_lookup = function (_, r) return by[r] end }))
	for i = 1, #list do proc_owner(u, proc.on_player_companion_spawn, nil, list[i]) end
end
local Order = require("scripts/utilities/companion/companion_servo_skull_ability")
local function order(_, _, u)
	local ab = u.ability
	local cs = ScriptUnit.extension(u, "companion_spawner_system")
	local heal, fire = cs:spawned_unit_lookup(Rules.cryptic_servo_skull_inject_ally), cs:spawned_unit_lookup(Rules.cryptic_servo_skull_flamethrower)
	-- the Medicae skull gets up whoever is down or in a net, within 25 m, and shields them for some seconds; it heals nobody who stands
	local mate = heal and A.fallen(u, 25)
	if mate and u.order_ally then
		u.order_ally = nil
		ab:consume_ability_usage_cost("grenade_ability", 1)
		heal.saves, heal.saves_at = mate, W.t + E.dist(u, mate) / 12 + Actions.companion_servo_skull.inject_ally.delay_before_reviving
		return
	end
	u.order_ally = nil
	if fire and u.target and not fire.flame then
		-- put down where the horde is going, not where it is: between oneself and the thick of it, so that those at one's throat stand in it too
		local d = E.dist(u, u.target)
		local k = d > 0.1 and min(d * 0.6, 6) / d or 0
		fire.flame = { pos = V3(u.pos.x + (u.target.pos.x - u.pos.x) * k, u.pos.y + (u.target.pos.y - u.pos.y) * k, 0), ends = W.t + Actions.companion_servo_skull.shoot_flames.duration, next = W.t + 0.7 }
		if not u.buffs:has_keyword("cryptic_servo_skull_flamethrower_uses_no_charge") then ab:consume_ability_usage_cost("grenade_ability", 1) end
	end
end
-- the ability template took hold of the game's function when it was loaded: replacing it in the module alone changed nothing
Order.start_order_ability = order
require("scripts/settings/ability/ability_templates/cryptic_servo_skull_order").actions.action_companion_start_ability.ability_function = order
