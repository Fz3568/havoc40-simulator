-- Enemy behaviour. Who may attack, when a blow lands, what a dodge or block does, how many shots a gunner fires and how far they
-- stray all come from the game's own code and action tables. This file supplies walking, choosing the next action, and the
-- special enemies' grabs, which in the game are spread over behaviour-tree nodes tied to animation and navigation.
local V3 = Vector3
E = {}
local E = E
local DUMMY = { pos = V3(0, 0, 0) }
local sqrt, abs, min, max, atan2, floor, cos, sin, pi, random = math.sqrt, math.abs, math.min, math.max, math.atan2, math.floor, math.cos, math.sin, math.pi, math.random
local rad = math.rad
local huge = math.huge
local Actions = require("scripts/settings/breed/breed_actions")
local MinionAttack = require("scripts/utilities/minion_attack")
local AttackIntensity = require("scripts/utilities/attack_intensity")
local Dodge = require("scripts/extension_systems/character_state_machine/character_states/utilities/dodge")
local Attack = require("scripts/utilities/attack/attack")
local Explosion = require("scripts/utilities/attack/explosion")
local HoundSettings = require("scripts/settings/specials/chaos_hound_settings")
local MDS = require("scripts/settings/difficulty/minion_difficulty_settings")
local NurgleSettings = require("scripts/settings/monster/chaos_beast_of_nurgle_settings")
local Utility = require("scripts/extension_systems/behavior/utilities/utility")
local NO_DATA = { last_time = -math.huge, last_done_time = -math.huge }
local AIM = 1.0
E.stats = {}
E.fx = P.inert("minion_fx")
local function count(k, n) E.stats[k] = (E.stats[k] or 0) + (n or 1) end
E.count = count

---------------------------------------------------------------- engine questions asked by enemy attacks
MinionAttack.trigger_shoot_sfx_and_vfx, MinionAttack.trigger_charge_sfx, MinionAttack.trigger_charge_glint, MinionAttack.update_scope_reflection, MinionAttack.check_and_trigger_backstab_sound = NOP, NOP, NOP, NOP, NOP
require("scripts/utilities/attack/ground_impact").play = NOP
require("scripts/utilities/minion_visual_loadout").attachment_unit_and_node_from_node_name = function () return E.shooter or DUMMY, 1 end
Matrix4x4.from_quaternion_position = function (q, p) return { q = q, p = p } end
local function in_box(pos, q, p, half, pad)
	local fx, fy = -2 * (q.x * q.y - q.w * q.z), 1 - 2 * (q.x * q.x + q.z * q.z)
	local l = sqrt(fx * fx + fy * fy)
	fx, fy = -2 * (q.w * q.z - q.x * q.y) / max(l, 1e-6), fy / max(l, 1e-6)
	local dx, dy = pos.x - p.x, pos.y - p.y
	local ahead, side = dx * fx + dy * fy, dx * fy - dy * fx
	return abs(ahead) <= half.y + pad and abs(side) <= half.x + pad
end
math.point_in_box = function (pos, pose, half) return in_box(pos, pose.q, pose.p, half, 0) end
local enemy_overlap = PhysicsWorld.immediate_overlap
PhysicsWorld.immediate_overlap = function (w, ...)
	if not E.attacker then return enemy_overlap(w, ...) end
	local a = { ... }
	local pos, rot, size
	for i = 1, #a - 1 do if a[i] == "position" then pos = a[i + 1] elseif a[i] == "size" then size = a[i + 1] elseif a[i] == "rotation" then rot = a[i + 1] end end
	local out, n = {}, 0
	for i = 1, #W.players do
		local p = W.players[i]
		if HEALTH_ALIVE[p] and in_box(p.pos, rot or Quaternion.identity(), pos, size, 0.35) then n = n + 1 out[n] = D.actor(p, "torso") end
	end
	return out, n
end
local enemy_query = Broadphase.query
Broadphase.query = function (b, pos, radius, out, names)
	local heroes, villains = false, true
	if names then
		if type(names) == "string" then heroes, villains = names == "heroes", names == "villains" else villains = false for k, v in pairs(names) do local s = type(v) == "string" and v or k if s == "heroes" then heroes = true elseif s == "villains" then villains = true end end end
	end
	local n = villains and enemy_query(b, pos, radius, out) or 0
	if heroes then for i = 1, #W.players do local p = W.players[i] if HEALTH_ALIVE[p] then local dx, dy = p.pos.x - pos.x, p.pos.y - pos.y if dx * dx + dy * dy <= radius * radius then n = n + 1 out[n] = p end end end end
	for i = n + 1, #out do out[i] = nil end
	return n
end
local function dist2(a, b) local dx, dy = a.x - b.x, a.y - b.y return sqrt(dx * dx + dy * dy) end
-- a Psyker's shield stops it, and wears down: so many hits, counted a moment apart
local function stopped(p, side)
	local a = p.shield_area
	if a and a.holds and side <= 0.6 and W.t >= (a.hurt_ok or 0) then a.hurt_ok, a.holds = W.t + a.gap, a.holds - 1 if a.holds <= 0 then a.ends = W.t end end
	return true
end
-- nets, flames and vomit from outside end at a force field as well (bt_shoot_net_action, spewer_vomit_cone.lua, flamer.lua); these do not wear it down.
-- Answers how far from the sender they get, or nil if nothing is in the way
local function field_edge(e, p)
	if (p.shield_t or 0) <= W.t then return nil end
	local a = p.shield_area
	if not a then return max(0.5, dist2(e.pos, p.pos) - 1) end      -- a field worn on the body
	local d = dist2(e.pos, a.pos)
	return d > a.r and d - a.r or nil
end
E.field_edge = field_edge
-- a shot at a player: misses if spread, or the aim lagging behind a moving target, carries it past the body
local HitScan = require("scripts/utilities/attack/hit_scan")
local player_ray = HitScan.raycast
HitScan.raycast = function (pw, position, direction, max_distance, ...)
	local e = E.shooter
	if not e then return player_ray(pw, position, direction, max_distance, ...) end
	if e.companion then                                    -- a companion's shot at an enemy
		local tg = e.target
		local z = D.zones(tg.breed)
		local h = { distance = e.bb.perception.target_distance, position = tg.pos, normal = V3(0, 0, 1), actor = D.actor(tg, z.weak and random() < 0.25 and z.weak or z.body) }
		h[1], h[2], h[3], h[4] = h.position, h.distance, h.normal, h.actor
		return { h }
	end
	local out, n = {}, 0
	for i = 1, #W.players do
		local p = W.players[i]
		if HEALTH_ALIVE[p] then
			local dx, dy = p.pos.x - e.pos.x, p.pos.y - e.pos.y
			local along = dx * direction.x + dy * direction.y
			if along > 0 and along <= (max_distance or 100) and W.view(e.pos, p.pos) and not (along > 7 and (p.in_cover and not FL.on or e.hidden)) and not ((p.shield_t or 0) > W.t and (not p.shield_area or dist2(e.pos, p.shield_area.pos) > p.shield_area.r) and stopped(p, abs(dx * direction.y - dy * direction.x))) then
				local side = abs(dx * direction.y - dy * direction.x)
				local w = p.breed.name == "ogryn" and 0.55 or 0.34
				if side <= w and abs(direction.z * along) <= 0.75 then n = n + 1 local h = { distance = along, position = p.pos, normal = V3(0, 0, 1), actor = D.actor(p, "torso") } h[1], h[2], h[3], h[4] = h.position, h.distance, h.normal, h.actor out[n] = h end
			end
		end
	end
	if n == 0 then return out end
	-- other enemies in the line of fire are hit too (the game has friendly fire on for them) and stop the bullet by their hit mass
	local far = 0
	for i = 1, n do if out[i].distance > far then far = out[i].distance end end
	local ex, ey = e.pos.x, e.pos.y
	local tall = e.breed.tags.ogryn or e.breed.tags.monster
	for i = 1, #W.enemies do
		local o = W.enemies[i]
		if o ~= e and HEALTH_ALIVE[o] then
			local dx, dy = o.pos.x - ex, o.pos.y - ey
			local along = dx * direction.x + dy * direction.y
			if along > 0.6 and along < far then
				local side = abs(dx * direction.y - dy * direction.x)
				local big = o.breed.tags.ogryn or o.breed.tags.monster
				if side <= (big and 0.5 or 0.27) and (big or not tall or random() < 0.5) then n = n + 1 local h = { distance = along, position = o.pos, normal = V3(0, 0, 1), actor = D.actor(o, D.zones(o.breed).body) } h[1], h[2], h[3], h[4] = h.position, h.distance, h.normal, h.actor out[n] = h end
			end
		end
	end
	if n > 1 then table.sort(out, function (a, b) return a.distance < b.distance end) end
	return out
end

---------------------------------------------------------------- set-up of one enemy
local MAI, MSupp, MShield
local function entry(tbl) return tbl and Managers.state.difficulty:get_table_entry_by_challenge(tbl) end
local function range_of(v) if type(v) == "table" then return v[1] + random() * (v[2] - v[1]) end return v end
local kinds = { renegade_netgunner = "netgunner", chaos_hound = "hound", chaos_hound_mutator = "hound", chaos_armored_hound = "hound", cultist_mutant = "mutant", cultist_mutant_mutator = "mutant", chaos_poxwalker_bomber = "bomber", renegade_sniper = "sniper", renegade_grenadier = "grenadier", cultist_grenadier = "grenadier",
	renegade_flamer = "flamer", cultist_flamer = "flamer", renegade_flamer_mutator = "flamer", chaos_poxwalker_spewer = "spewer", chaos_beast_of_nurgle = "beast", chaos_plague_ogryn = "plague_ogryn", chaos_spawn = "spawn", chaos_mutator_ritualist = "passive", cultist_ritualist = "passive", nurgle_flies = "passive", chaos_daemonhost = "daemonhost", chaos_mutator_daemonhost = "daemonhost",
	renegade_captain = "captain", cultist_captain = "captain", renegade_twin_captain = "captain", renegade_twin_captain_two = "captain" }
local moves_of = {}
-- every attack a breed owns, split by how it is used; built once per breed from its action table
local function moves(breed)
	local m = moves_of[breed.name]
	if m then return m end
	m = { stand = {}, move = {}, shoot = nil }
	local A = Actions[breed.name] or {}
	local names = {}
	for n, a in pairs(A) do if type(a) == "table" then names[#names + 1] = n end end
	table.sort(names)
	for _, n in ipairs(names) do
		local a = A[n]
		local times = a.attack_anim_damage_timings or a.attack_sweep_damage_timings
		if a.attack_anim_damage_timings and a.attack_sweep_damage_timings then      -- the kind of attack differs per animation
			times = {}
			for k, v in pairs(a.attack_anim_damage_timings) do times[k] = v end
			for k, v in pairs(a.attack_sweep_damage_timings) do times[k] = v end
		end
		if times and type(times) == "table" and a.attack_anim_durations and n ~= "smash_obstacle" and n ~= "death" and n ~= "void_shield_explosion" and not n:find("bayonet_charge") and not n:find("shield_push") then
			local list = {}
			local ev = a.attack_anim_events
			local normal = ev and (ev.normal or (ev.directional and ev.directional.fwd) or ev) or nil
			local function add(name) if times[name] and a.attack_anim_durations[name] then list[#list + 1] = name end end
			if type(normal) == "string" then add(normal) elseif normal then for _, x in ipairs(normal) do add(x) end end
			if #list == 0 then for x in pairs(times) do if not x:find("down") and not x:find("up") and a.attack_anim_durations[x] then list[#list + 1] = x end end table.sort(list) end
			if #list > 0 then
				local mv = { name = n, a = a, events = list, times = times, weight = a.utility_weight or 1, multi = #list and type(times[list[1]]) == "table" }
				local reach = type(a.weapon_reach) == "table" and (a.weapon_reach.default or 3) or a.weapon_reach
				if a.attack_type == "oobb" then reach = a.range or 3 end
				if a.attack_sweep_damage_timings then       -- a hand or blade swept through the air: treated as a frontal arc
					local c = {}
					for k, v in pairs(a) do c[k] = v end
					c.attack_type, c.weapon_reach, c.weapon_reach_cone, c.dodge_weapon_reach, c.dodge_reach_cone = nil, 2.4 + (reach or 1.5), 0.15, 1.2 + (a.dodge_weapon_reach or 1), 0.7
					c.damage_profile = a.damage_profile or (a.attack_override_damage_data and select(2, next(a.attack_override_damage_data))[1].override_damage_profile)
					mv.arc, reach = c, c.weapon_reach
				end
				mv.reach = reach or 3
				if n:find("^power_sword") then mv.filter = "power_sword" elseif n:find("^powermaul") then mv.filter = "powermaul" end
				local moving = n:find("moving_") or n:find("^running_") or n:find("far_moving") or n:find("leap")
				if (mv.arc or a).damage_profile then m[moving and "move" or "stand"][#m[moving and "move" or "stand"] + 1] = mv end
			end
		end
	end
	m.shoot = A.shoot_spray_n_pray or A.shoot
	if m.shoot and not m.shoot.shoot_template then m.shoot = nil end
	m.push = A.shield_push
	moves_of[breed.name] = m
	return m
end
E.moves = moves
local function setup(e)
	local b = e.breed
	e.kind = kinds[b.name] or (b.ranged and "shooter" or "melee")
	e.state, e.next_think, e.speed = "idle", 0, b.run_speed or 4
	e.moves = moves(b)
	e.size = b.tags.monster and 1.2 or b.tags.ogryn and 0.6 or 0.35
	if b.attack_intensity_cooldowns then
		MAI = MAI or require("scripts/extension_systems/attack_intensity/minion_attack_intensity_extension")
		e.intensity = MAI:new({}, e, { breed = b })
		ScriptUnit.set_extension(e, "attack_intensity_system", e.intensity)
	end
	if b.suppress_config then
		MSupp = MSupp or require("scripts/extension_systems/suppression/minion_suppression_extension")
		e.suppr = MSupp:new({ is_server = true }, e, { breed = b }, nil, 1)
		ScriptUnit.set_extension(e, "suppression_system", e.suppr)
	end
	if b.shield_template then
		MShield = MShield or require("scripts/extension_systems/shield/minion_shield_extension")
		e.shield = MShield:new({ is_server = true }, e, { breed = b }, {})
		e.shield:game_object_initialized("session", 1)
		ScriptUnit.set_extension(e, "shield_system", e.shield)
	end
	if e.kind == "captain" and e.moves then
		local A, list = Actions[b.name], {}
		for _, n in ipairs({ "bolt_pistol_shoot", "plasma_pistol_shoot", "shotgun_shoot", "hellgun_shoot" }) do if A[n] and A[n].shoot_template then list[#list + 1] = A[n] end end
		e.gun = #list > 0 and list[random(#list)] or nil
		e.melee_set = b.name == "renegade_twin_captain_two" and "power_sword" or random() < 0.5 and "power_sword" or "powermaul"
	elseif e.kind == "shooter" or e.kind == "sniper" then e.gun = e.moves.shoot end
	local crd = b.combat_range_data
	e.range = crd and crd.starting_combat_range or (e.gun and "far" or "melee")
	e.bb.behavior.combat_range = e.range
	e.range_until = 0
	e.pref = e.gun and min(e.gun.max_distance_to_target or 20, 20) * (0.75 + 0.4 * random()) or 0
	if b.name:find("shocktrooper") or b.name:find("assault") or b.name:find("vanguard") then e.pref = min(e.pref, 9) end
end
-- The game scatters sleeping packs over three rings: up to 25, 50 and 75 metres of walking away from the main path. A group
-- passes most of the outer ones by without ever meeting them (cfg.bypass: share of the packs of ring two and three left alone).
local function left_alone(e)
	local b = W.cfg.bypass
	if not b or e.source ~= "roamer_pacing" then return false end
	local y = abs(e.pos.y)
	local ring = FL.on and FL.sub(e.pos.x, e.pos.y) or y < 6.5 and 1 or y < 10.5 and 2 or 3      -- on real floor by the way there, round the walls
	if ring < 2 then return false end
	local p = b[ring - 1]
	local h = math.sin(floor(e.pos.x / 7) * 12.9898 + (e.pos.y > 0 and 78.233 or 37.719) + (W.spec.seed or 0) % 1000 * 0.7312) * 43758.5453      -- the same for a whole pack
	return h - floor(h) < p
end
local spawned_hook = W.on_spawn
function W.on_spawn(e)
	if spawned_hook then spawned_hook(e) end
	if e.minion then
		setup(e)
		if left_alone(e) then
			e.kind, e.bypassed = "passive", true
			W.skipped[e.breed.name] = (W.skipped[e.breed.name] or 0) + 1
		end
	end
end

---------------------------------------------------------------- the places round each player are the game's (slots.lua)
local SLOT = require("scripts/settings/slot/slot_type_settings")
local function turn(a) return (a + pi) % (2 * pi) - pi end
-- Where a player makes a stand. The game disables slots that are off the walkable floor or overlap the slots of a neighbour, so
-- somebody with a wall, a doorway or friends at the back is only reached from the front. How often a player finds such a spot is skill.
local function stand(p, t)
	if t < (p.stand_at or 0) then return end
	p.stand_at = t + 0.3
	local sx, sy, w = 0, 0, 0
	for i = 1, #W.enemies do
		local o = W.enemies[i]
		if HEALTH_ALIVE[o] and o.bb.perception.aggro_state == "aggroed" and not o.gun then
			local dx, dy = o.pos.x - p.pos.x, o.pos.y - p.pos.y
			local d2 = dx * dx + dy * dy
			if d2 < 400 then local d = max(1, sqrt(d2)) local k = 1 / (d * (d + 3)) sx, sy, w = sx + dx * k, sy + dy * k, w + 1 end
		end
	end
	if w == 0 then p.arc = nil return end
	local dir = atan2(sy, sx)
	local ox, oy = p.pos.x - (p.stand_x or 1e9), p.pos.y - (p.stand_y or 1e9)
	local away = p.arc and p.arc < 3 and abs(turn(dir - p.arc_dir)) > 1.7
	if not p.arc or ox * ox + oy * oy > 49 or away and random() < 0.25 then
		p.stand_x, p.stand_y, p.arc_dir = p.pos.x, p.pos.y, dir
		p.arc = not FL.on and random() < (p.sk and p.sk.position or 0.5) and rad(65 + 45 * random()) or pi
	end
	if p.arc >= 3 then p.arc_dir = dir end
end

---------------------------------------------------------------- walking
local function walk(e, tx, ty, speed, dt, stop)
	local p = e.pos
	local dx, dy = tx - p.x, ty - p.y
	local d = sqrt(dx * dx + dy * dy)
	stop = stop or 0.05
	if d <= stop and not (FL.on and stop < 3 and d > 1 and not FL.clear(p.x, p.y, tx, ty)) then return end
	local limit = speed * dt * (e.slow or 1)
	local s = min(limit, d - stop)
	if FL.on then                                            -- round the corner, if it is to somebody or to a place next to him
		local tg = e.target
		if tg and tg.pos and (tx - tg.pos.x) ^ 2 + (ty - tg.pos.y) ^ 2 < 64 then
			local wx, wy, round = FL.way(e, tx, ty, tg)
			if round then
				dx, dy = wx - p.x, wy - p.y
				d = sqrt(dx * dx + dy * dy)
				s = min(limit, d)
			end
		end
	end
	if s <= 0 then return end
	dx, dy = dx / d * s, dy / d * s
	if e.attack or e.state == "fuse" then                    -- resolve a lunge before testing its hit, outside crowd steering
		SL.move(e, dx, dy, dt, "lunge")
	else
		e.walk_x, e.walk_y, e.stride = dx, dy, limit
	end
end
local function face(e, t)
	local dx, dy = t.pos.x - e.pos.x, t.pos.y - e.pos.y
	if dx * dx + dy * dy > 1e-4 then e.rot = Quaternion.look(V3(dx, dy, 0)) end
end
local function dist(a, b) local dx, dy = a.pos.x - b.pos.x, a.pos.y - b.pos.y return sqrt(dx * dx + dy * dy) end
E.dist = dist
-- walls, pillars and railings: beyond a few metres any enemy is out of sight part of the time (cfg.clutter), for both sides
local function sees(e, p, d, impact)
	-- smoke: whoever stands in it is seen from 5 m only, and nobody sees through the thick of a cloud; what is at arm's length needs no eyes
	if #T.smokes > 0 and d > 3 and not e.breed.ignore_smoke_fog_los then
		local sharp = e.breed.ignore_detection_los_modifiers
		if d > 5 and not sharp and (p.smoke_t or 0) > W.t or T.fogged(e, p, sharp) then return false end
	end
	if FL.on and (impact or d > 1.6) and not FL.sight(e.pos.x, e.pos.y, p.pos.x, p.pos.y) then return false end
	if d <= 7 then return true end
	if e.hidden or p.in_cover and not FL.on then return false end      -- on real floor cover is a place behind a wall, and sight ends there
	-- off the main path means a side room: no view down the corridor from there until one is level with it
	if not FL.on and abs(e.pos.y) > 6 and abs(e.pos.x - p.pos.x) > 9 and e.bb.perception.aggro_state ~= "aggroed" then return false end
	return W.view(e.pos, p.pos)
end
E.sees, W.enemy_sees = sees, sees
local function clutter(e, t)
	if t >= (e.hidden_t or 0) then
		local c = FL.on and W.cfg.clutter_floor or W.cfg.clutter or 0      -- with real walls only what the floor plan does not show
		e.hidden = random() < c
		e.masked = e.hidden and random() < 0.4               -- a player can lean out for an angle; an enemy just stands there
		e.hidden_t = t + 1 + 2.5 * random()
	end
end

---------------------------------------------------------------- whom to go for: the breed's own target selection from the game
local targets, los_of = {}, {}
local NO_THREAT = {}
local function select_target(e, t)
	local n = 0
	for k in pairs(targets) do targets[k] = nil end
	for i = 1, #W.players do
		local p = W.players[i]
		if HEALTH_ALIVE[p] and not p.gone and not p.buffs:has_keyword("invisible") then n = n + 1 targets[n] = p targets[p] = true los_of[p] = sees(e, p, dist(e, p)) else los_of[p] = false end
	end
	local pc = e.bb.perception
	if n == 0 then return nil end
	local f = e.breed.target_selection_template
	if not f then return pc.target_unit and targets[pc.target_unit] and pc.target_unit or targets[1] end
	return f(e, W.side_system.side_by_unit[e], pc, e.buffs, e.breed, targets, los_of, t, e.perception and e.perception.threats and e.perception:threats() or NO_THREAT, false, nil, nil, NO_THREAT)
end
local function choose_target(e, t)
	local old = e.target
	e.target = select_target(e, t)
	if e.target ~= old then
		SL.detach(e) e.bb.perception.target_changed_t, e.bb.perception.previous_target_unit = t, old
		-- as in _on_target_change: a hound, mutant or boss that picks somebody keeps the next grabber off him for some three seconds, and a boss
		-- makes everybody else look for another target
		local add = e.breed.target_changed_attack_intensities
		if e.target and add then AttackIntensity.add_intensity(e.target, add) end
		if e.breed.tags.monster then
			if old and ALIVE[old] then AttackIntensity.set_monster_attacker(old, nil) end
			if e.target then AttackIntensity.set_monster_attacker(e.target, e) end
		end
	end
	e.bb.perception.target_unit = e.target
	return e.target
end

---------------------------------------------------------------- the enemy's side of being staggered
local function check_stagger(e, t)
	local st = e.bb.stagger
	if st.controlled_stagger then st.controlled_stagger = false if st.num_triggered_staggers == (e.st_seen or 0) then st.num_triggered_staggers = st.num_triggered_staggers + 1 st.duration = max(st.duration, 0.9) st.length = max(st.length, 1) end end
	if st.num_triggered_staggers > (e.st_seen or 0) then
		e.st_seen = st.num_triggered_staggers
		e.staggered_until = t + st.duration
		local dir = st.direction:unbox()
		local l = min(3, st.length or 1) * (e.breed.tags.ogryn and 0.5 or 0.9) * (e.breed.tags.monster and 0 or 1)
		if Vector3.length_squared(dir) > 0 then
			e.motion = "stagger"
			FL.put(e.pos, e.pos.x + dir.x * l, e.pos.y + dir.y * l, 13.5)
		end
		E.interrupt(e, "stagger")
		if e.shield then e.shield:set_blocking(false) end
	elseif e.staggered_until and t >= e.staggered_until then
		e.staggered_until, e.st_seen = nil, 0
		st.num_triggered_staggers, st.count = 0, 0
		if e.shield then e.shield:set_blocking(true) end
		if e.state == "stagger" then e.state = "idle" end
	end
end
function E.interrupt(e, why)
	if e.holding then PL.release(e.holding, e, why) e.holding = nil end
	if e.attack then E.end_attack(e) end
	if e.sp and e.sp.shooting then e.sp.shooting = false end
	if e.state == "charge" or e.state == "leap" then e.ready_at = W.t + 2 end
	if e.state == "fuse" then e.fuse_at = why == "pushed" and W.t + 0.9 or math.min(e.fuse_at, W.t + 0.6) e.lunge_until = 0 return end      -- shoved away it goes off out there
	e.state = "stagger"
end

-- The game has no chance that an enemy lets an attack pass: whoever may strike, shoot, throw or leap does. What holds them back is in the
-- conditions: distance, sight, their pauses, and how much is already coming at the same player (attack_intensity). cfg.press switches kinds
-- of attack off (0) in tests, nothing else.
local function opening(kind)
	local p = W.cfg.press
	p = p and p[kind] or 1
	return p >= 1 or random() < p
end

---------------------------------------------------------------- melee attacks, timed by the breed's animation tables
local function pick_move(list, d, e)
	local tot = 0
	for i = 1, #list do local m = list[i] if d <= m.reach + (m.a.moving_attack and 0.8 or 0) and (not m.filter or m.filter == e.melee_set) then tot = tot + m.weight end end
	if tot == 0 then return end
	local r = random() * tot
	for i = 1, #list do local m = list[i] if d <= m.reach + (m.a.moving_attack and 0.8 or 0) and (not m.filter or m.filter == e.melee_set) then r = r - m.weight if r <= 0 then return m end end end
end
function E.start_attack(e, m, target, t)
	local ev = m.events[random(#m.events)]
	local kind = m.a.attack_type                              -- one action can have both sweeps and ordinary blows
	local sweep = (type(kind) == "table" and kind[ev] or kind) == "sweep"
	local a = sweep and m.arc or m.a
	if a.weapon_reach == nil then a.weapon_reach = m.reach end
	if type(a.weapon_reach) == "table" and not a.weapon_reach.default then local most = 0 for _, v in pairs(a.weapon_reach) do if type(v) == "number" then most = max(most, v) end end a.weapon_reach.default = most end
	local speed = e.buffs:stat_buffs().melee_attack_speed or 1
	local times = m.times[ev]
	local list = {}
	if type(times) == "number" then list[1] = times
	else for i, x in ipairs(times) do list[i] = type(x) == "table" and (x[1] + (x[2] or x[1])) / 2 or x end if sweep and #times == 2 and type(times[1]) == "number" then list = { (times[1] + times[2]) / 2 } end end
	for i = 1, #list do list[i] = t + list[i] end                 -- the game speeds up only the recovery
	local dur = a.attack_anim_durations[ev]
	local sp = { perception_component = e.bb.perception, multiple_attacks = #list > 1 }
	if not sweep and not a.ignore_dodge then sp.dodge_window = list[1] - (a.dodge_window or 0.5) end
	e.attack = { m = m, a = a, ev = ev, sweep = sweep, times = list, i = 1, ends = max(t + dur / speed, list[#list] + 0.27), sp = sp, target = target, override = a.attack_override_damage_data and a.attack_override_damage_data[ev], started = t }
	e.state = "attack"
	face(e, target)
	SL.did(e, m.name, t)
	if a.moving_attack then SL.lock(e, true) end             -- it keeps its place while it strikes on the move
	if a.attack_intensities then AttackIntensity.add_intensity(target, a.attack_intensities) end
	AttackIntensity.set_attacked(target)
	if target.incoming then target.incoming[#target.incoming + 1] = { e = e, at = list[1], attack = e.attack, seen = t } end
	-- a wide swing, an overhead or a stomp strikes everybody in its way, not only the one it is meant for: whoever stands near enough in front sees it too
	local type_ = type(kind) == "table" and kind[ev] or kind
	if sweep or type_ == "oobb" or type_ == "broadphase" then
		local fx, fy = target.pos.x - e.pos.x, target.pos.y - e.pos.y
		local l = max(0.1, sqrt(fx * fx + fy * fy))
		for i = 1, #W.players do
			local p = W.players[i]
			if p ~= target and p.incoming and HEALTH_ALIVE[p] and not p.gone then
				local d = dist(e, p)
				local ahead = ((p.pos.x - e.pos.x) * fx + (p.pos.y - e.pos.y) * fy) / (l * max(0.1, d))
				if d < (m.reach or 3) + 1 and (type_ == "broadphase" or d < 1.5 or ahead > 0.4) then p.incoming[#p.incoming + 1] = { e = e, at = list[1], attack = e.attack, seen = t, beside = target } end
			end
		end
	end
	count("swing " .. e.breed.name)
end
function E.end_attack(e) local a = e.attack if a and a.a.moving_attack then SL.lock(e, false) end if a and a.locked and ALIVE[a.target] then AttackIntensity.remove_attacked_melee(a.target) end e.attack = nil e.state = "idle" end
local function run_attack(e, t, dt)
	local k = e.attack
	local tg = k.target
	if not HEALTH_ALIVE[tg] or tg.gone then return E.end_attack(e) end
	local at = k.times[k.i]
	local sp = k.sp
	if at then
		if not k.locked and t >= at - 0.35 then k.locked = true AttackIntensity.set_attacked_melee(tg) end
		if k.a.moving_attack and dist(e, tg) > 1.6 then walk(e, tg.pos.x, tg.pos.y, k.a.move_speed or 4, dt, 1.5) end
		if t > at then
			local d = dist(e, tg)
			local pc = e.bb.perception
			pc.target_distance, pc.has_line_of_sight = d, sees(e, tg, d, true)
			local o = k.override and k.override[k.i]
			E.attacker = e
			if k.sweep then                                    -- each neighbour has its own view through the approximated arc
				local sight = pc.has_line_of_sight
				for i = 1, #W.players do
					local p = W.players[i]
					if HEALTH_ALIVE[p] and not p.gone and (p == tg or dist(e, p) < k.m.reach) then
						local pd = dist(e, p)
						pc.target_distance, pc.has_line_of_sight = pd, sees(e, p, pd, true)
						MinionAttack.melee(e, e.breed, p == tg and sp or { perception_component = pc }, e.bb, p, k.a, "physics", o and o.override_damage_profile, o and o.override_damage_type, k.ev)
					end
				end
				pc.target_distance, pc.has_line_of_sight = d, sight
			else MinionAttack.melee(e, e.breed, sp, e.bb, tg, k.a, "physics", o and o.override_damage_profile, o and o.override_damage_type, k.ev) end
			E.attacker = nil
			if tg.stat then
				local hit = tg.last_hit_t == t and tg.last_hit_by == e or (tg.tough_hit_t == t)
				count((hit and "landed " or "avoided ") .. (k.answered and "answered " or "unanswered ") .. (k.kind or "unseen"))
			end
			sp.target_dodged_during_attack = false
			k.i = k.i + 1
			if k.times[k.i] and tg.incoming then tg.incoming[#tg.incoming + 1] = { e = e, at = k.times[k.i], attack = k, seen = k.started, again = true } end
			if e.bb.blocked and e.bb.blocked.is_blocked then e.bb.blocked.is_blocked = false if not k.a.ignore_blocked then e.staggered_until = t + 1 return E.end_attack(e) end end
		elseif not sp.target_dodged_during_attack then
			if not k.a.dont_rotate_towards_target then face(e, tg) end
			-- BtMeleeAttackAction opens one window per action. Already dodging on entry
			-- closes it. MinionAttack still tests a live dodge on the impact tick.
			if sp.dodge_window and t >= sp.dodge_window then
				if Dodge.is_dodging(tg, "melee") then
					if sp.entered_dodge_window then sp.target_dodged_during_attack = true
					else sp.dodge_window = nil end
				end
				sp.entered_dodge_window = true
			end
		end
	elseif t >= k.ends then E.end_attack(e) end
end

---------------------------------------------------------------- shooting
local function start_aim(e, t)
	local a = e.gun
	local d = a.aim_duration
	if type(d) == "table" then
		local _, first = next(d)
		if type(first) == "table" and type(first[1]) == "table" then d = range_of(entry(first)) elseif type(first) == "table" then d = range_of(first) else d = range_of(d) end
	end
	e.state, e.aim_until = "aim", t + (d or 0.6)
	if not e.sp then
		e.sp = { perception_component = e.bb.perception, behavior_component = e.bb.behavior, current_aim_position = Vector3Box(e.target.pos), stat_buffs = e.buffs:stat_buffs(), buff_extension = e.buffs, animation_extension = W.anim_ext, perception_extension = e.perception, locomotion_extension = W.loco_ext, fx_system = W.systems.fx_system, fx_extension = E.fx, world = "world", physics_world = "physics", weapon_item = {} }
	end
	e.sp.shooting = false
end
local function track(e, t, dt)                               -- the game aims straight at the target; only spread, dodges and cover make it miss
	local tg = e.target
	local c = e.sp.current_aim_position
	c:store(tg.pos.x, tg.pos.y, 0)
end
local function shoot_cooldown(e, a)
	local cd = a.shoot_cooldown
	if a.combat_range_shoot_difficulty_settings then local x = a.combat_range_shoot_difficulty_settings[e.range] or select(2, next(a.combat_range_shoot_difficulty_settings)) cd = x.shoot_cooldown end
	if not cd then return 2 end
	local r = type(cd[1]) == "table" and entry(cd) or cd
	local v = range_of(r)
	if Managers.state.pacing:is_auric() then v = v * 0.5 end
	return max(0, v * (e.buffs:stat_buffs().minion_shoot_cooldown_modifier or 1))
end
local function run_shoot(e, t, dt, d, los)
	if W.cfg.x_noranged then return end
	local a, sp, tg = e.gun, e.sp, e.target
	local pc = e.bb.perception
	pc.target_distance, pc.has_line_of_sight = d, los
	if e.suppr and e.bb.suppression.is_suppressed then sp.shooting = false e.state, e.cool_until = "cool", t + 0.5 return end
	if e.state == "aim" then
		track(e, t, dt)
		if t >= e.aim_until and MinionAttack.get_attack_delay(e) <= 0 then
			if a.skip_attack_intensity_during_aim or AttackIntensity.minion_can_attack(e, a.attack_intensity_type, tg) then
				MinionAttack.start_shooting(e, sp, t, a, a.first_shoot_delay or a.before_shoot_effect_template_timing or a.shoot_template.scope_reflection_timing)
				e.state = "shoot"
				if tg.incoming then tg.incoming[#tg.incoming + 1] = { e = e, at = sp.next_shoot_timing, seen = t, burst = true } end
			else e.state, e.cool_until = "cool", t + (a.not_allowed_cooldown or 0.5) end
		end
	elseif e.state == "shoot" then
		track(e, t, dt)
		local due = sp.next_shoot_timing
		E.shooter = e
		local _, last = MinionAttack.update_shooting(e, sp, t, a)
		E.shooter = nil
		if last then e.state, e.cool_until = "cool", t + shoot_cooldown(e, a)
		elseif sp.next_shoot_timing ~= due then if los then tg.fired_on, tg.fired_by = t, e end count("shot " .. e.breed.name) sp.next_shoot_timing = max(t, due + (sp.next_shoot_timing - t)) end
	end
end

---------------------------------------------------------------- special enemies
local function power_of(a, key) local p = a[key or "power_level"] return type(p) == "table" and entry(p) or p or 500 end
local function strike(e, tg, profile, power, dtype, a_type)
	if type(profile) == "table" and not profile.name and not profile.targets then profile = profile[tg.breed.name] or profile.human end
	if type(dtype) == "table" then dtype = dtype[tg.breed.name] or dtype.human end
	Attack.execute(tg, profile, "power_level", power, "hit_world_position", tg.pos, "attack_type", a_type or "melee", "attacking_unit", e, "damage_type", dtype)
end
local S = {}
E.special = S
-- trapper: closes to net range, aims, the net flies at its real speed; a dodge at the moment it arrives avoids it
function S.netgunner(e, t, dt, d, los)
	local a = Actions.renegade_netgunner.shoot_net
	if e.state == "aim" then
		face(e, e.target)
		if t >= e.aim_until then
			e.state, e.net_at, e.net_target, e.net_x, e.net_y = "net", t + d / a.net_speed, e.target, e.target.pos.x, e.target.pos.y
			if e.warn then e.warn.at = e.net_at end
			if not los then e.state, e.ready_at = "idle", t + 1 end                 -- it lost sight of its target: no shot
		end
	elseif e.state == "net" then
		if t >= e.net_at then
			local tg = e.net_target
			e.state, e.ready_at = "idle", t + entry(MDS.cooldowns.shoot_net_cooldown)
			local dodging, ty = Dodge.is_dodging(tg, "incapacitating_net")
			count("net")
			local ox, oy = tg.pos.x - e.net_x, tg.pos.y - e.net_y         -- the net flies straight: whoever has moved aside is not there any more
			local nx, ny = e.net_x - e.pos.x, e.net_y - e.pos.y
			local aside = abs(ox * ny - oy * nx) / max(0.5, sqrt(nx * nx + ny * ny))
			if dodging then Dodge.sucessful_dodge(tg, e, "ranged", ty, e.breed) count("net dodged")
			elseif aside > 1.1 then count("net missed")
			elseif field_edge(e, tg) then count("net stopped by a field")
			elseif HEALTH_ALIVE[tg] and not tg.disabled and not tg.downed and dist(e, tg) < a.max_net_distance + 2 and sees(e, tg, dist(e, tg)) then PL.disable(tg, "netted", e) end
		end
	elseif t >= (e.ready_at or 0) then
		if los and d <= Actions.renegade_netgunner.approach_target.leave_distance and not e.target.disabled and not e.target.downed and opening("grab") then
			e.state, e.aim_until = "aim", t + a.aim_duration
			if e.target.incoming then e.warn = { e = e, at = t + a.aim_duration + d / a.net_speed, seen = t, grab = true } e.target.incoming[#e.target.incoming + 1] = e.warn end
		else walk(e, e.target.pos.x, e.target.pos.y, e.speed, dt, 7) end
	else walk(e, e.pos.x + (e.pos.x >= e.target.pos.x and 10 or -10), e.pos.y, e.speed, dt, 0) end
end
local function beside(e, tg, d)                              -- right next to whoever is held, but not inside a wall
	e.motion = "hold"
	if FL.on then e.pos.x, e.pos.y = FL.near(tg.pos.x + d, tg.pos.y) else e.pos.x, e.pos.y = tg.pos.x + d, tg.pos.y end
end
-- hound: leaps from its real leap distance; dodging the arrival leaves it on cooldown; it holds its victim until killed or pushed off
function S.hound(e, t, dt, d, los)
	local A = Actions[e.breed.name]
	local L = Actions.chaos_hound.leap
	local cd = e.breed.name == "chaos_armored_hound" and "chaos_armored_hound_pounce" or "chaos_hound_pounce"
	if e.state == "leap" then
		if t >= e.land_at then
			local tg = e.leap_target
			local dodging, ty = Dodge.is_dodging(tg, "incapacitating_pounce")
			count("pounce")
			if dodging then Dodge.sucessful_dodge(tg, e, "melee", ty, e.breed) count("pounce dodged") e.state, e.ready_at = "land", t + L.landing_duration
			elseif HEALTH_ALIVE[tg] and not tg.disabled and not tg.downed and not tg.gone and PL.push_off(tg, e) == nil then
				local a = A.target_pounced
				beside(e, tg, 0.3)
				strike(e, tg, a.initial_damage_profile or a.damage_profile, power_of(a, "impact_power_level"), a.damage_type)
				if HEALTH_ALIVE[tg] and not tg.downed then PL.disable(tg, "pounced", e) e.holding, e.state, e.next_bite = tg, "hold", t + a.damage_start_time end
			else e.state, e.ready_at = "land", t + L.landing_duration end
			if e.state == "land" then e.pounce_ready = t + entry(MDS.cooldowns[cd .. "_fail"]) end
		end
	elseif e.state == "hold" then
		local tg, a = e.holding, A.target_pounced
		if not tg or not HEALTH_ALIVE[tg] or tg.downed or tg.disabled ~= "pounced" then if tg then PL.release(tg, e) end e.holding, e.state, e.pounce_ready = nil, "idle", t + entry(MDS.cooldowns[cd])
		elseif t >= e.next_bite then strike(e, tg, a.damage_profile, power_of(a), a.damage_type) e.next_bite = t + a.damage_frequency end
	elseif e.state == "land" then if t >= e.ready_at then e.state = "idle" end
	elseif t >= (e.pounce_ready or 0) and d <= Actions.chaos_hound.approach_target.too_close_distance then e.pounce_ready = t + entry(MDS.cooldowns[cd .. "_fail"])      -- too close to leap
	elseif t >= (e.pounce_ready or 0) and los and d < Actions.chaos_hound.approach_target.leave_distance and not e.target.disabled and not e.target.downed and opening("grab") then
		local start = d < HoundSettings.short_distance and L.start_duration_short or L.start_duration
		e.state, e.leap_target, e.land_at = "leap", e.target, t + start + d / HoundSettings.leap_speed
		if e.target.incoming then e.target.incoming[#e.target.incoming + 1] = { e = e, at = e.land_at, seen = t, grab = true, pushable = true } end
	else
		local far = t < (e.pounce_ready or 0)
		walk(e, e.target.pos.x + (far and (e.pos.x > e.target.pos.x and 14 or -14) or 0), e.target.pos.y + (far and 6 or 0), e.speed, dt, 1)
	end
end
-- mutant: runs the target down at the charge's real speed, smashes, throws, charges again
function S.mutant(e, t, dt, d, los)
	local a = Actions.cultist_mutant.charge
	if e.state == "charge" then
		local tg = e.target
		local s = t - e.charge_from
		if s > a.start_colliding_with_players_timing.charge_fwd then
			e.v = min(a.charge_speed_max, a.charge_speed_min + (a.charge_speed_max - a.charge_speed_min) * s / a.charge_max_speed_at)
			if not e.locked then e.dx, e.dy = (tg.pos.x - e.pos.x) / max(d, .1), (tg.pos.y - e.pos.y) / max(d, .1) end
			if d < (a.close_distance or 5) and Dodge.is_dodging(tg, "incapacitating_grab") then e.locked = true end      -- seen dodging up close: it can no longer turn
			SL.move(e, e.dx * e.v * dt, e.dy * e.v * dt, dt, "charge")
			local nd = dist(e, tg)
			if tg.incoming then
				if not e.warned and nd < e.v * 1.3 then e.warned = true e.warn = { e = e, seen = t - 0.6, grab = true } tg.incoming[#tg.incoming + 1] = e.warn end
				if e.warned then e.warn.at = t + max(0, nd - a.collision_radius) / e.v end      -- judged anew all the way in
			end
			local dodging, ty = Dodge.is_dodging(tg, "incapacitating_grab")
			local slipped = e.locked and nd < 5 and ((tg.pos.x - e.pos.x) * e.dx + (tg.pos.y - e.pos.y) * e.dy) / max(nd, 0.1) < 0.95      -- the game's own rule for a dodged charge
			if not slipped and nd < a.collision_radius + 0.2 and not (dodging and nd < a.dodge_collision_radius) and not tg.disabled and not tg.downed and HEALTH_ALIVE[tg] then
				count("mutant grab")
				PL.disable(tg, "mutant_charged", e)
				local key = tg.breed.name == "ogryn" and "ogryn" or "human"
				e.holding, e.state, e.smash, e.smash_i, e.grab_t, e.throw_at = tg, "smash", a.smash_damage_timings[key], 1, t, nil
				e.throw_at = t + a.smash_damage_timings[key][#a.smash_damage_timings[key]] + a.throw_timing[key]
			elseif slipped or (tg.pos.x - e.pos.x) * e.dx + (tg.pos.y - e.pos.y) * e.dy < -0.5 and nd > 1.5 or tg.disabled or tg.downed or s > 7 then
				if e.locked then Dodge.sucessful_dodge(tg, e, "melee", ty or "dodge", e.breed) count("mutant dodged") end
				e.state, e.ready_at = "miss", t + a.miss_durations.charge_grab_miss
			end
		end
	elseif e.state == "smash" then
		local tg = e.holding
		if not tg or not HEALTH_ALIVE[tg] or tg.downed or tg.disabled ~= "mutant_charged" then if tg then PL.release(tg, e) end e.holding, e.state, e.ready_at = nil, "miss", t + 1.5 return end
		beside(e, tg, 0.5)
		if e.smash[e.smash_i] and t >= e.grab_t + e.smash[e.smash_i] then e.smash_i = e.smash_i + 1 strike(e, tg, a.damage_profile, power_of(a), a.damage_type) end
		if e.holding and t >= e.throw_at then PL.release(tg, e, "thrown") FL.put(tg.pos, tg.pos.x, tg.pos.y + (random() < .5 and -6 or 6), 10) e.holding, e.state, e.ready_at = nil, "miss", t + a.after_throw_taunt_duration end
	elseif e.state == "miss" then if t >= e.ready_at then e.state = "idle" end
	elseif t >= (e.ready_at or 0) and los and not e.target.disabled and not e.target.downed and opening("grab") then
		e.state, e.charge_from, e.locked, e.warned = "charge", t, false, false
		e.dx, e.dy = (e.target.pos.x - e.pos.x) / max(d, .1), (e.target.pos.y - e.pos.y) / max(d, .1)
	else walk(e, e.target.pos.x, e.target.pos.y, e.speed, dt, 8) end
end
-- exploding poxwalkers: go off next to their target or where they die
function E.blow(e, tpl)
	if e.blown or not tpl then return end
	e.blown = true
	count("blast " .. e.breed.name)
	Explosion.create_explosion("world", "physics", V3(e.pos.x, e.pos.y, 0), Quaternion.identity(), e, tpl, Managers.state.difficulty:get_minion_attack_power_level(e.breed) or 500, 1, "explosion")
end
function S.bomber(e, t, dt, d, los)
	local a = Actions.chaos_poxwalker_bomber.approach_target or Actions.chaos_poxwalker_bomber.approach or {}
	if e.state == "fuse" then
		if t >= e.fuse_at then E.blow(e, Actions[e.breed.name].explode.explosion_template) if HEALTH_ALIVE[e] then W.kill(e) end return end
		if t < e.lunge_until then walk(e, e.target.pos.x, e.target.pos.y, 7.5, dt, 0.6) end
	elseif d < (a.enter_lunge_distance or 6) and los and opening("blast") then          -- it lunges and goes off at the end of that, if nobody shoots or shoves it
		e.state, e.fuse_at, e.lunge_until = "fuse", t + (a.lunge_duration or 1.22), t + (a.move_during_lunge_duration or 0.67)
		for i = 1, #W.players do local p = W.players[i] if p.incoming and dist(e, p) < 8 then p.incoming[#p.incoming + 1] = { e = e, at = e.fuse_at, seen = t, blast = true } end end
	else walk(e, e.target.pos.x, e.target.pos.y, e.speed, dt, 0.5) end
end
local function throw_speed(a) return a.throw_config.projectile_template.locomotion_template.trajectory_parameters.throw.speed_initial or 20 end
function S.grenadier(e, t, dt, d, los)
	local A = Actions[e.breed.name]
	local a = A.throw_grenade
	if e.state == "throw" then
		if not e.thrown and t >= e.throw_t then
			e.thrown = true
			count("grenade " .. e.breed.name)
			local c = a.throw_config
			local dx, dy = e.target.pos.x - e.pos.x, e.target.pos.y - e.pos.y
			local g = T.spawn_projectile(V3(e.pos.x, e.pos.y, 1.6), nil, { name = c.item }, c.projectile_template, "manual_physics", V3(dx / d, dy / d, 0.3), throw_speed(a), nil, e, false, nil, 1, e.target, nil, nil, nil, "villains")
			g.flight.land_pos = e.throw_at
			g.flight.lands = false
			for i = 1, #W.players do local p = W.players[i] if p.incoming and sqrt((p.pos.x - e.throw_at.x) ^ 2 + (p.pos.y - e.throw_at.y) ^ 2) < 5 then p.incoming[#p.incoming + 1] = { e = e, at = g.flight.hit_at + 1, seen = t, ground = g.flight.land_pos } end end
		end
		if t >= e.throw_end then e.state, e.ready_at = "idle", e.throw_t + entry(MDS.cooldowns[e.breed.name == "cultist_grenadier" and "cultist_grenadier_throw" or "grenadier_throw"]) end
	elseif t >= (e.ready_at or 0) and d < 32 and (d >= A.follow.min_distance_from_target or not los or t - (e.threw_at or -99) >= 5) and W.view(e.pos, e.target.pos) and opening("hazard") then
		e.threw_at = t
		local ev, x = nil, nil
		local names = {}
		for n in pairs(a.throw_timings) do names[#names + 1] = n end
		table.sort(names)
		ev = names[random(#names)]
		e.state, e.thrown, e.throw_t, e.throw_end = "throw", false, t + a.throw_timings[ev], t + a.action_durations[ev]
		-- where it goes is settled now, before the long wind-up: beside the target, led by as much as he moves while it flies (BtGrenadierFollowAction).
		-- Dregs who find the way towards themselves throw well short, to cut it off
		local F, w = A.follow, random() * 2 * pi
		local reach = F.throw_position_distance
		local tx, ty = e.target.pos.x, e.target.pos.y
		if F.throw_position_distance_fwd and (cos(w) * (e.pos.x - tx) + sin(w) * (e.pos.y - ty)) / max(d, 0.1) > F.throw_position_distance_fwd_dot then reach = F.throw_position_distance_fwd end
		local r, v = reach[1] + random() * (reach[2] - reach[1]), e.target.loc and e.target.loc.velocity_current
		local fly = d / throw_speed(a)
		tx, ty = tx + cos(w) * r + (v and v.x or 0) * fly, ty + sin(w) * r + (v and v.y or 0) * fly
		if FL.on then tx, ty = FL.near(tx, ty) end
		e.throw_at = V3(tx, ty, 0)
	else walk(e, e.target.pos.x, e.target.pos.y, e.speed, dt, los and 20 or 10) end
end
local function spray(e, t, a, buff, range, half, liquid, every)
	for i = 1, #W.players do
		local p = W.players[i]
		if HEALTH_ALIVE[p] and not p.gone then
			local dx, dy = p.pos.x - e.pos.x, p.pos.y - e.pos.y
			local d = sqrt(dx * dx + dy * dy)
			if d < range and W.view(e.pos, p.pos) and not (p.in_cover and not FL.on and d > 4) and not field_edge(e, p) then
				local ang = abs(atan2(e.ax * dy - e.ay * dx, e.ax * dx + e.ay * dy))
				if ang * max(d, 1) < half and not Dodge.is_dodging(p, "ranged") and p.buffs:is_valid_target(buff) then p.buffs:add_internally_controlled_buff(buff, t, "owner_unit", e) count("sprayed") end
			end
		end
	end
end
local FLAME = 20                                             -- metres: the jet is thrown the harder the further off its target is, up to its range
function S.flamer(e, t, dt, d, los)
	local a = Actions[e.breed.name].shoot
	if e.state == "aim" then
		e.ax, e.ay = (e.target.pos.x - e.pos.x) / max(d, .1), (e.target.pos.y - e.pos.y) / max(d, .1)
		if t >= e.aim_until then
			e.state, e.spray_from, e.spray_end, e.next_spray = "spray", t, t + a.attack_duration + (a.attack_finished_grace_period or 0), t
			local half = d * a.range_percentage_front
			if e.target.incoming then e.target.incoming[#e.target.incoming + 1] = { e = e, at = t + a.attack_duration * half / (half + a.range_back), seen = t - 0.4, burst = true, flame = true } end
		end
	elseif e.state == "spray" then
		local tx, ty = (e.target.pos.x - e.pos.x) / max(d, .1), (e.target.pos.y - e.pos.y) / max(d, .1)
		local k = min(1, 3 * dt)
		e.ax, e.ay = e.ax + (tx - e.ax) * k, e.ay + (ty - e.ay) * k
		local half = d * a.range_percentage_front
		local reach = min(FLAME, d - half + (half + a.range_back) * min(1, (t - e.spray_from) / a.attack_duration))
		if t >= e.next_spray then e.next_spray = t + a.sphere_cast_frequency spray(e, t, a, a.on_hit_buff, reach, 0.55) end
		if t >= e.spray_end then
			local far = min(d, FLAME, field_edge(e, e.target) or FLAME)
			if d < FLAME + 2 then T.spawn_liquid(V3(e.pos.x + e.ax * far, e.pos.y + e.ay * far, 0), a.liquid_area_template, nil, e, 12) end
			e.state, e.ready_at = "idle", t + 0.5               -- half a second of walking, then the next one
		end
	elseif t >= (e.ready_at or 0) and los and d < Actions[e.breed.name].follow.wanted_distance and d > Actions[e.breed.name].follow.min_range and opening("hazard") then
		local ad = a.aim_duration
		local _, f = next(ad)
		e.state, e.aim_until = "aim", t + range_of(entry(f))
		AttackIntensity.add_intensity(e.target, a.attack_intensities)
	else walk(e, e.target.pos.x, e.target.pos.y, e.speed, dt, 6) end
end
function S.spewer(e, t, dt, d, los)
	local a = Actions[e.breed.name].vomit
	if e.state == "aim" then e.ax, e.ay = (e.target.pos.x - e.pos.x) / max(d, .1), (e.target.pos.y - e.pos.y) / max(d, .1)
		if d > 3 then walk(e, e.target.pos.x, e.target.pos.y, a.moving_windup_speed or 3, dt, 2) end
		if t >= e.aim_until then e.state, e.spray_end, e.next_spray = "spray", t + a.spew_duration, t if e.target.incoming then e.target.incoming[#e.target.incoming + 1] = { e = e, at = t + 0.2, seen = t - 0.8, burst = true, flame = true } end end
	elseif e.state == "spray" then
		if t >= e.next_spray then e.next_spray = t + a.hit_frequency spray(e, t, a, a.on_hit_buff, a.cone.range + 0.5, 1.3) end
		if t >= e.spray_end then e.state, e.ready_at = "idle", t + a.vomit_cooldown end
	elseif t >= (e.ready_at or 0) and los and d < 5.5 then e.state, e.aim_until = "aim", t + a.windup_duration AttackIntensity.add_intensity(e.target, a.attack_intensities)
	else return "melee" end
end
-- The Beast's blows are for those around it, not for the one it is after: a slam (every 7 s) when two are close or somebody else is right at
-- it, unless its target is covered in vomit, else the tail (1.5 s after the last one) for whoever stands beside or behind it.
local function lash_out(e, t)
	local tg, cd = e.target, NurgleSettings.cooldowns
	local dx, dy = tg.pos.x - e.pos.x, tg.pos.y - e.pos.y
	local l = max(0.1, sqrt(dx * dx + dy * dy))
	dx, dy = dx / l, dy / l
	local n, at, name = 0, nil, nil
	for i = 1, #W.players do
		local p = W.players[i]
		if HEALTH_ALIVE[p] and not (p.gone or p.downed or p.disabled) then
			local pd = dist(e, p)
			if pd <= 5 and sees(e, p, pd) then
				if pd <= 4.75 then n = n + 1 end
				if p ~= tg then
					if pd < 2 then n = 2 end
					local x, y = (p.pos.x - e.pos.x) / max(0.1, pd), (p.pos.y - e.pos.y) / max(0.1, pd)
					local dot, left = dx * x + dy * y, dx * y - dy * x > 0
					local which = dot < -0.8 and "bwd" or dot < 0.6 and (left and "left" or "right") or dot < 0.9 and pd <= 4.25 and (left and "fwd_left" or "fwd_right") or nil
					if which then at, name = p, "melee_attack_" .. which end
				end
			end
		end
	end
	local slam = t >= (e.slam_ready or 0) and n >= 2 and not tg.buffs:has_buff_id("chaos_beast_of_nurgle_hit_by_vomit")
	if slam then name, at = "melee_attack_body_slam_aoe", tg elseif t < (e.whip_ready or 0) then return false end
	if not at then return false end
	for _, list in ipairs({ e.moves.stand, e.moves.move }) do for i = 1, #list do
		if list[i].name == name then
			E.start_attack(e, list[i], at, t)
			local over = t + (list[i].a.attack_anim_durations[e.attack.ev] or 1)
			if slam then e.slam_ready = over + cd.melee_aoe else e.whip_ready = over + cd.melee end
			return true
		end
	end end
	return false
end
function S.beast(e, t, dt, d, los)
	local A = Actions.chaos_beast_of_nurgle
	local a, cd = A.vomit, NurgleSettings.cooldowns
	local tg = e.target
	if e.state == "aim" then e.ax, e.ay = (tg.pos.x - e.pos.x) / max(d, .1), (tg.pos.y - e.pos.y) / max(d, .1)
		if t >= e.aim_until then e.state, e.spray_end, e.next_spray = "spray", t + a.attack_duration, t if tg.incoming then tg.incoming[#tg.incoming + 1] = { e = e, at = t + 0.2, seen = t - 0.5, burst = true, flame = true } end end
	elseif e.state == "spray" then
		if t >= e.next_spray then e.next_spray = t + a.sphere_cast_frequency spray(e, t, a, a.on_hit_buff, 12, 1.6) end
		if t >= e.spray_end then local far = min(d, 10, field_edge(e, tg) or 10) T.spawn_liquid(V3(e.pos.x + e.ax * far, e.pos.y + e.ay * far, 0), a.liquid_area_template, nil, e, 25) e.state, e.ready_at = "idle", t + (a.attack_finished_grace_period or 0) + cd.vomit end
	elseif e.state == "swallow" then
		local held = e.holding
		local c = A.consume
		if not held or held.downed or held.disabled ~= "consumed" or not HEALTH_ALIVE[held] then if held then PL.release(held, e) end e.holding, e.state, e.eat_ready = nil, "idle", t + cd.consume return end
		held.pos.x, held.pos.y = e.pos.x, e.pos.y
		if t >= e.next_bite then e.next_bite = t + 1 strike(e, held, c.damage_profile, power_of(c), c.damage_type) end
		if e.holding and t >= e.spit_at then PL.release(held, e, "thrown") FL.put(held.pos, held.pos.x, held.pos.y + 5, 10) e.holding, e.state, e.eat_ready = nil, "idle", t + cd.consume end
	-- in the order of its tree: vomit, swallow somebody covered in it, blows for the others, move
	elseif los and d <= 10 and t >= (e.ready_at or 0) then e.state, e.aim_until = "aim", t + 0.5
	elseif d < A.consume.consume_check_radius and t >= (e.eat_ready or 0) and not tg.disabled and not tg.downed and tg.buffs:has_buff_id("chaos_beast_of_nurgle_hit_by_vomit") and opening("grab") then
		if Dodge.is_dodging(tg, "incapacitating_grab") then e.eat_ready = t + cd.consume_failed
		else PL.disable(tg, "consumed", e) e.holding, e.state, e.next_bite, e.spit_at = tg, "swallow", t + 1, t + 12 end
	elseif opening("boss") and lash_out(e, t) then return
	else walk(e, tg.pos.x, tg.pos.y, e.speed, dt, 2) end
end
function S.plague_ogryn(e, t, dt, d, los)
	local a = Actions.chaos_plague_ogryn.charge
	if e.state == "charge" then
		local s = t - e.charge_from
		if s > 1.9 then
			e.v = min(a.charge_speed_max, a.charge_speed_min + (a.charge_speed_max - a.charge_speed_min) * (s - 1.9) / a.charge_max_speed_at)
			if not e.locked then e.dx, e.dy = (e.target.pos.x - e.pos.x) / max(d, .1), (e.target.pos.y - e.pos.y) / max(d, .1) end
			if d < 4 and Dodge.is_dodging(e.target, "melee") then e.locked = true end
			SL.move(e, e.dx * e.v * dt, e.dy * e.v * dt, dt, "charge")
			for i = 1, #W.players do local p = W.players[i] if HEALTH_ALIVE[p] and not p.gone and not e.charge_hit[p] and dist(e, p) < (Dodge.is_dodging(p, "melee") and 1.2 or a.collision_radius) then e.charge_hit[p] = true strike(e, p, a.damage_profile, a.power_level, a.damage_type) PL.knock(p, 0.9) end end
			if not e.warned and d < e.v and e.target.incoming then e.warned = true e.target.incoming[#e.target.incoming + 1] = { e = e, at = t + max(0, d - 2) / e.v, seen = t - 1 } end
			if (e.target.pos.x - e.pos.x) * e.dx + (e.target.pos.y - e.pos.y) * e.dy < -1 or s > 7 then e.state, e.ready_at = "miss", t + 1.5 end
		end
	elseif e.state == "miss" then if t >= e.ready_at then e.state = "idle" end
	elseif los and d > 6 and t >= (e.charge_ready or 0) and t >= (e.charge_look or 0) then
		local worth = min(1, (d / 15 - 0.4) / 0.3)            -- weighed against following (1), four times a second
		e.charge_look = t + 0.25
		if random() * (worth + 1) < worth then e.state, e.charge_from, e.charge_hit, e.locked, e.warned, e.charge_ready = "charge", t, {}, false, false, t + 15 return end
		return "melee"
	else return "melee" end
end
function S.spawn(e, t, dt, d, los)
	local a = Actions.chaos_spawn.grab
	local key = e.target.breed.name == "ogryn" and "ogryn" or "human"
	if e.state == "grab" then
		if not e.holding and t >= e.grab_t then
			local tg = e.grab_target
			local dodging, ty = Dodge.is_dodging(tg, "incapacitating_grab")
			if dodging then Dodge.sucessful_dodge(tg, e, "melee", ty, e.breed) end
			if not dodging and dist(e, tg) < 3.2 and HEALTH_ALIVE[tg] and not tg.disabled and not tg.downed then PL.disable(tg, "grabbed", e) e.holding, e.smash_i, e.grab_from = tg, 1, t count("spawn grab") else e.state, e.ready_at, e.grab_ready = "miss", t + a.grab_durations_missed[key] - 0.8, t + a.cooldown end
		elseif e.holding then
			local tg = e.holding
			if not HEALTH_ALIVE[tg] or tg.downed or tg.disabled ~= "grabbed" then PL.release(tg, e) e.holding, e.state, e.grab_ready = nil, "idle", t + a.cooldown return end
			local times = { 1.5, 2.3, 3.3 }
			if times[e.smash_i] and t >= e.grab_from + times[e.smash_i] then e.smash_i = e.smash_i + 1 strike(e, tg, a.smash_damage_profile, power_of(a), a.damage_type) end
			if e.holding and t >= e.grab_from + 4.5 then PL.release(tg, e, "thrown") e.holding, e.state, e.ready_at, e.grab_ready = nil, "miss", t + 1, t + a.cooldown end
		end
	elseif e.state == "miss" then if t >= e.ready_at then e.state = "idle" end
	elseif los and d < 3.9 and t >= (e.grab_ready or 0) and not e.target.disabled and not e.target.downed and opening("grab") then
		e.state, e.grab_t, e.grab_target = "grab", t + 0.85, e.target
		if e.target.incoming then e.target.incoming[#e.target.incoming + 1] = { e = e, at = e.grab_t, seen = t, grab = true } end
	else return "melee" end
end
S.passive = function () end
S.daemonhost = function () return "melee" end

---------------------------------------------------------------- range switching (melee / close / far) from the breed's combat range table
local function update_range(e, t, d, los)
	local crd = e.breed.combat_range_data
	if not crd or t < e.range_until then return end
	local list = crd.config[e.range]
	if not list then return end
	for i = 1, #list do
		local c = list[i]
		local lim = c.distance
		local tw = c.target_weapon_type_distance
		if tw then lim = tw[e.target.slot == "slot_primary" and "melee" or "ranged"] or lim end
		if c.locked_in_melee_distance and e.target.ai_ext and e.target.ai_ext:locked_in_melee() then lim = max(lim, min(c.locked_in_melee_distance, 5)) end
		if (c.distance_operator == "lesser" and d < lim or c.distance_operator == "greater" and d > lim) and (not c.require_line_of_sight or los) then
			e.range, e.range_until = c.switch_combat_range, t + (c.sticky_time or 0)
			e.bb.behavior.combat_range = e.range
			if e.range == "melee" and (e.state == "aim" or e.state == "shoot" or e.state == "cool") then e.state = "idle" if e.sp then e.sp.shooting = false end end
			return
		end
	end
end

---------------------------------------------------------------- one enemy, one tick
-- Whether it strikes, and with what, is decided by the game's rules (SL.pick): from a standstill only at somebody who is within reach and not
-- getting away, on the move only with a place of its own. Plague Ogryn and Chaos Spawn are weighed the same way. The Beast, captains and the
-- gunmen's rifle butts have no such weighing here: they strike whenever somebody is in reach.
local function melee(e, t, dt, d)
	local tg = e.target
	if e.state == "attack" then return run_attack(e, t, dt) end
	local slotted = SL.enemy(e)
	SL.search(e, true)
	local pc = e.bb.perception
	pc.target_speed_away, pc.target_distance_z = SL.speed_away(e, tg), 0
	local to = slotted and e.dest or nil
	if SL.chooses(e) then
		if (e.range == "melee" or not e.by_range) and t >= (e.look_at or 0) then
			local close = to and (to.x - tg.pos.x) ^ 2 + (to.y - tg.pos.y) ^ 2 < 9      -- on its way right to somebody it looks all the time, else four times a second
			e.look_at = close and t or t + 0.25
			local m = SL.pick(e, t)
			local share = m and W.cfg.press and W.cfg.press[e.breed.tags.elite and "elite" or "melee"]      -- for tests and diagnosis only
			if m and (not share or random() < share) then return E.start_attack(e, m, tg, t) end
		end
	elseif t >= (e.next_try or 0) then
		local boss = e.breed.tags.monster or e.kind == "captain"
		local near = d <= SLOT[e.slot_ext and e.slot_ext.use_slot_type or "normal"].distance + 0.55
		local kind = near and "melee" or "moving_melee"
		local list = near and e.moves.stand or e.moves.move
		if (near or d < 4.2 and (not slotted or e.bb.slot.has_slot)) and (boss or pc.target_speed_away <= 0.4) and #list > 0 and (not e.breed.attack_intensity_cooldowns or AttackIntensity.minion_can_attack(e, e.breed.attack_intensity_cooldowns[kind] and kind or "melee", tg)) then
			local m = pick_move(list, near and d or 0, e)
			if m and (not boss or opening("boss")) then
				return E.start_attack(e, m, tg, t)
			end
			if m then e.next_try = t + 0.5 + 1.2 * random() end
		end
		if t >= (e.next_try or 0) then e.next_try = t + 0.1 end
	end
	if to then walk(e, to.x, to.y, SL.pace(e, to, d), dt, 0.15)
	else walk(e, tg.pos.x, tg.pos.y, SL.pace(e, tg.pos, d), dt, slotted and 4.5 or 1.6) end      -- no place yet: not on top of anybody
end
local function shooter(e, t, dt, d, los)
	if e.state == "cool" and t >= e.cool_until then e.state = "idle" end
	if e.state == "aim" or e.state == "shoot" then if e.gun.can_strafe_shoot and d > e.pref and los then walk(e, e.target.pos.x, e.target.pos.y, 1.6, dt, e.pref) end return run_shoot(e, t, dt, d, los) end
	if e.bb.suppression.is_suppressed then e.hidden, e.hidden_t = true, t + 0.4 if d < 14 then walk(e, e.pos.x + (e.pos.x >= e.target.pos.x and 6 or -6), e.pos.y, e.speed, dt, 0) else e.speed_now = 0 end return end      -- heads down, a few steps back
	-- without a view of its target a shooter comes looking for one, nearer and nearer, instead of waiting behind its wall
	local pref = e.pref
	if los then e.blind = max(0, (e.blind or 0) - 2 * dt) else e.blind = min(9, (e.blind or 0) + dt) end
	if e.blind > 1 then pref = max(5.5, pref - (e.blind - 1) * 3.5) end
	local good = d <= e.pref + 3
	if e.state == "idle" and los and t >= (e.moves_until or 0) then
		local a = e.gun
		local worth = e.kind ~= "captain" and a.considerations and a.utility_weight and Utility.get_action_utility(a, e.bb, t, NO_DATA) or d < 45 and 10 or 0
		if worth > 0 and (good or random() * (worth + 1) < worth) then
			if AttackIntensity.minion_can_attack(e, a.attack_intensity_type, e.target) and opening("ranged") then start_aim(e, t)
			else e.state, e.cool_until = "cool", t + (a.not_allowed_cooldown or 0.5) end
			return
		end
		if not good then e.moves_until = t + 1.5 end
	end
	if not (los and good) then walk(e, e.target.pos.x, e.target.pos.y + (e.id % 11 - 5), e.speed, dt, pref) end
end
-- The sniper (bt_sniper_shoot_action): aims for 1.05 s, then the laser has to rest on its target for a third of a second in one go, the scope
-- flashes, 0.45 s later comes the shot. It asks nobody's leave, and out of sight it keeps aiming where it saw him last. In between it moves,
-- the further off the more willingly.
function S.sniper(e, t, dt, d, los)
	update_range(e, t, d, los)
	e.by_range = true
	if e.range == "melee" then e.state = e.attack and "attack" or "idle" return "melee" end
	SL.search(e, false)
	local a, tg = e.gun, e.target
	if e.state == "cool" and t >= e.cool_until then e.state = "idle" end
	if e.state == "aim" then
		if t < e.scope_at then return end
		if e.fires_at then
			if t < e.fires_at then return end
			local sp = e.sp
			e.fires_at, e.on_him = nil, 0
			if los then
				E.shooter = e
				sp.current_aim_position:store(tg.pos.x, tg.pos.y, 0)
				if Dodge.is_dodging(tg, "ranged") then Dodge.sucessful_dodge(tg, e, "ranged", "dodge", e.breed) sp.current_aim_position:store(tg.pos.x, tg.pos.y + 1.5, 0) end
				MinionAttack.shoot_hit_scan("world", "physics", e, tg, sp.weapon_item, nil, sp.current_aim_position:unbox(), a.shoot_template, 1, e.bb.perception, a)
				E.shooter = nil
				count("shot sniper")
			end
			e.state, e.cool_until = "cool", t + range_of(a.shoot_cooldown)
			return
		end
		if los and not tg.disabled then
			e.on_him, e.blind_from = (e.on_him or 0) + dt, nil
			if e.on_him >= entry(a.in_sight_duration_shoot_requirement) then
				e.fires_at = t + a.scope_reflection_timing_before_shooting
				if tg.incoming then tg.incoming[#tg.incoming + 1] = { e = e, at = e.fires_at, seen = e.aim_from, sniper = true } end
			end
		else
			e.on_him, e.blind_from = 0, e.blind_from or t
			if t - e.blind_from > a.reconsider_position_duration then e.state, e.moves_until = "idle", t + 3 end
		end
		return
	end
	if e.state == "idle" and t >= (e.moves_until or 0) then
		if los then e.saw_him = true end
		local x = min(1, d / 50)
		local shoot = (e.saw_him and opening("sniper")) and 5 * max(0, min(1, (x - 0.1) / 0.651)) or 0
		local move = 2 * (x < 0.5 and 0.1 + 0.8 * x or min(1, 0.5 + (x - 0.5) * 2))
		if random() * (shoot + move) < shoot then
			start_aim(e, t)
			e.fires_at, e.aim_from, e.scope_at, e.on_him, e.blind_from = nil, t, t + range_of(a.aim_duration.aim_standing) - a.scope_reflection_timing_before_shooting, 0, nil
			if los and a.attack_intensities then AttackIntensity.add_intensity(tg, a.attack_intensities) AttackIntensity.set_attacked(tg) end
			return
		end
		e.moves_until = t + 2
	end
	if e.state == "idle" then walk(e, tg.pos.x, tg.pos.y + (e.id % 11 - 5), e.speed, dt, 24) end
end
local function wake(e, t)                                   -- asleep: notices whom the game's selection would notice (nearer, or shooting)
	if e.bypassed then return end
	local pc = e.bb.perception
	local had = pc.target_unit
	if pc.aggro_state == "passive" then
		local tg = select_target(e, t)
		if tg then pc.target_unit = tg e.target = tg e.perception:alert(tg) elseif had then pc.target_unit = nil end
	elseif e.target and ALIVE[e.target] then e.perception:tick_alert(dist(e, e.target)) end
end
-- The twins' void shield holds at its last point until they act out its collapse (BtRenegadeTwinCaptainShieldDownAction): the shield
-- bursts, they reel, and their health can be hurt until it has recharged.
local function shield_down(e, t)
	local b, tough = e.bb.behavior, e.toughness
	if b.toughness_broke then
		local a = Actions[e.breed.name].shield_down_recharge or {}
		local delay = entry(a.regenerate_full_delay) or 20
		tough:break_shield(V3(0, 0, 1), false, t + delay)
		tough:set_toughness_damage(tough:max_toughness())
		tough:set_invulnerable(false)
		b.toughness_broke, b.remove_toughness_clamp = false, true
		e.shield_open = true
		E.interrupt(e, "shield")
		e.staggered_until = t + (a.shield_break_duration or 3)
		count("twin shield broken")
	elseif e.shield_open and tough:current_toughness_percent() > 0 then e.shield_open, b.remove_toughness_clamp = nil, false end
end
function E.update(dt, t)
	local tick = floor(t / dt + 0.5)
	local list = W.enemies
	for i = 1, #W.players do local p = W.players[i] if not p.gone then stand(p, t) end end
	SL.update(dt, t)
	for i = 1, #list do
		local e = list[i]
		if HEALTH_ALIVE[e] then
			e.motion, e.avoid_x, e.avoid_y = nil, 0, 0
			local slow_tick = (tick + e.id) % 2 == 0
			local pc = e.bb.perception
			if slow_tick then
				-- an enemy with only the buffs it was born with needs no quick updates
				local nb = #e.buffs._buffs
				if not e.nb0 then e.nb0 = nb end
				if nb ~= e.nb0 then e.buffs:update(e, dt * 2, t) e.buff_dt = 0
				else e.buff_dt = (e.buff_dt or 0) + dt * 2 if e.buff_dt >= 0.5 then e.buffs:update(e, e.buff_dt, t) e.buff_dt = 0 end end
				if e.toughness then e.toughness:update({}, dt * 2, t) end
			end
			if not HEALTH_ALIVE[e] then                              -- a burn or bleed finished it
			elseif pc.aggro_state ~= "aggroed" then
				if e.perception.alert_at and t >= e.perception.alert_at then e.perception:alert(e.perception.alert_target) e.perception.alert_at = nil elseif (tick + e.id) % 5 == 0 then wake(e, t) end
				local hp = e.health:current_health()
				if hp < (e.hp_alert or e.health:max_health()) then e.hp_alert = hp local by = e.health.last_damaging_unit and e.health:last_damaging_unit() e.perception:alert(by and by.player and by or nil) end
				if pc.aggro_state == "alerted" and t >= e.perception.alert_until then e.perception:tick_alert() end
			else
				check_stagger(e, t)
				clutter(e, t)
				if (tick + e.id) % 10 == 0 or not e.target or e.target.gone or not HEALTH_ALIVE[e.target] then if not e.attack and not e.holding and e.state ~= "charge" and e.state ~= "leap" and e.state ~= "net" and e.state ~= "throw" then choose_target(e, t) end end
				local tg = e.target
				if tg then
					local d = dist(e, tg)
					if e.toughness and (e.bb.behavior.toughness_broke or e.shield_open) and e.breed.name:find("twin") then shield_down(e, t) end
					if slow_tick and e.suppr and (d < 30 or e.bb.suppression.suppress_value > 0) then e.suppr:update(e, dt * 2, t) end
					if slow_tick and d < 30 then
						if e.intensity then e.intensity:update(e, dt * 2, t) end
						if e.shield then e.shield:update(nil, dt * 2, t) end
					end
					local bs = e.buffs:stat_buffs()
					e.slow = bs.movement_speed or 1
					if e.staggered_until and e.state ~= "fuse" then e.speed_now = 0
					elseif e.buffs:has_keyword("stunned") or e.buffs:has_keyword("electrocuted") then e.speed_now = 0 if e.attack or e.state == "charge" or e.state == "aim" then E.interrupt(e, "stun") e.state = "idle" end
					else
						local los = sees(e, tg, d)
						pc.has_line_of_sight, pc.target_distance = los, d
						local h = S[e.kind]
						if e.attack and not e.bb.behavior.should_disappear then run_attack(e, t, dt)
						elseif h then if h(e, t, dt, d, los) == "melee" then melee(e, t, dt, d) end
						elseif e.kind == "captain" and e.bb.behavior.should_disappear then      -- a twin at a quarter of its health is untouchable and leaves
							e.leaves_at = e.leaves_at or t + 0.95
							if t >= e.leaves_at then W.kill(e) end
						elseif e.kind == "captain" then
							if e.gun and (d > 6 or e.state == "aim" or e.state == "shoot") and los then e.pref = 8 shooter(e, t, dt, d, los) else e.state = e.attack and "attack" or "idle" melee(e, t, dt, d) end
						elseif e.gun then
							update_range(e, t, d, los)
							e.by_range = true
							if e.range == "melee" then melee(e, t, dt, d) else SL.search(e, false) shooter(e, t, dt, d, los) end
						else
							if e.breed.combat_range_data then update_range(e, t, d, los) e.by_range = true end
							melee(e, t, dt, d)
						end
					end
				end
			end
		end
	end
	SL.apart(dt)
end
local old_remove = W.on_remove
function W.on_remove(e)
	if old_remove then old_remove(e) end
	if e.holding then PL.release(e.holding, e, "killed") e.holding = nil end
	if e.minion then
		SL.drop(e)
		if e.breed.tags.monster and e.target and ALIVE[e.target] then AttackIntensity.set_monster_attacker(e.target, nil) end
		if e.attack and e.attack.locked and ALIVE[e.attack.target] then AttackIntensity.remove_attacked_melee(e.attack.target) end
		if (e.kind == "bomber" or e.kind == "spewer") and not e.blown then local a = Actions[e.breed.name].explode E.blow(e, a.explosion_template) end
	end
end
