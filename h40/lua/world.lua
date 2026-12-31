-- A headless mission: the game's own managers (difficulty, Havoc extension, mutators, pacing, hordes, specials, roamers,
-- monsters, terror events, minion spawning, sides, groups) running on a virtual level.
-- The level is the mission's real main path, unrolled: x = distance along the path, y = sideways offset. Line of sight
-- comes from the real path's bends. There is no navmesh, so spawn points are scattered in a corridor around the path.
local V3 = Vector3
W = {}
local W = W
SETMOD("scripts/utilities/vo", setmetatable({}, { __index = function () return NOP end }))
local sqrt, floor, min, max, abs = math.sqrt, math.floor, math.min, math.max, math.abs

---------------------------------------------------------------- virtual navmesh, spawn points, physics
local L = { length = 0, half = 14, group = 10 }
W.level = L
function W.set_level(d)
	L.length, L.sight_fwd, L.sight_back, L.segments, L.stations, L.beacons, L.spawners = d.length, d.sight_fwd, d.sight_back, d.segments, d.stations, d.beacons, d.spawners
	L.name, L.points = d.mission, d.points
	L.bosses, L.daemonhosts, L.doors = d.bosses, d.daemonhosts, d.doors
end
-- the game's own per-map spawn points (twins, rituals) are real coordinates: project them onto the real path
local baked
function W.unroll_baked(mission)
	local S = require("scripts/settings/mutator/mutator_monster_spawner_settings")
	baked = baked or table.clone_instance(S)
	for kind, maps in pairs(baked) do
		local list = maps[mission]
		if list then
			local out = {}
			for i = 1, #list do
				local p, best, at = list[i].position:unbox(), math.huge, 0
				for j = 1, #L.points do
					local q = L.points[j]
					local dx, dy, dz = q[1] - p.x, q[2] - p.y, (q[3] - p.z) * 2
					local d = dx * dx + dy * dy + dz * dz
					if d < best then best, at = d, (j - 1) * 2 end
				end
				out[i] = { section = list[i].section, position = Vector3Box(V3(at, math.min(10, math.sqrt(best)), 0)) }
			end
			S[kind][mission] = out
		end
	end
end
local function clampx(x) return x < 0 and 0 or x > L.length and L.length or x end
local function visible_between(xa, xb)                  -- real-path line of sight between two path distances
	if xb < xa then xa, xb = xb, xa end
	local r = L.sight_fwd[floor(xa / 2) + 1] or 0
	return xb - xa <= (r > 8 and r or 8)                 -- the same room is always in view
end
W.visible_between = visible_between
-- the same between two places, with real walls where the floor is real (floor.lua)
function W.view(a, b) return visible_between(a.x, b.x) and (not FL.on or FL.sight(a.x, a.y, b.x, b.y)) end
-- does u notice e at distance d? Up close nothing hides anybody but a wall
function W.notices(u, e, d)
	if FL.on and d > 1.6 and not FL.sight(u.pos.x, u.pos.y, e.pos.x, e.pos.y) then return false end
	return d < 7 or not e.masked and visible_between(u.pos.x, e.pos.x)
end
GwNavQueries = {
	triangle_from_position = function (_, p) if FL.on then return FL.ok(p.x, p.y) and p.z or nil end if abs(p.y) <= L.half and p.x >= -2 and p.x <= L.length + 2 then return p.z end end,
	inside_position_from_outside_position = function (_, p) if FL.on then local x, y = FL.near(p.x, p.y) return V3(x, y, p.z) end return V3(clampx(p.x), max(-L.half, min(L.half, p.y)), p.z) end,
	is_position_on_navmesh = function (_, p) if FL.on then return FL.ok(p.x, p.y) end return abs(p.y) <= L.half and p.x >= 0 and p.x <= L.length end,
	flood_fill_from_position = function (_, p, _, _, n, out)
		if FL.on then local l = FL.around(p.x, p.y, n) for i = 1, n do out[i] = V3(l[i][1], l[i][2], p.z) end return n end
		for i = 1, n do out[i] = V3(clampx(p.x + (i % 4 - 1.5) * 1.5), max(-L.half, min(L.half, p.y + (floor(i / 4) % 6 - 2.5) * 1.5)), p.z) end
		return n
	end,
	raycango = function (_, a, b) if FL.on and a and b then return (FL.clear(a.x, a.y, b.x, b.y)) end return true end,
	raycast = function (_, from, to) if FL.on then local free, x, y = FL.clear(from.x, from.y, to.x, to.y) return free, V3(x, y, to.z) end return true, V3(clampx(to.x), max(-L.half, min(L.half, to.y)), to.z) end,
}
GwNavTagLayerCostTable = { create = function () return {} end, destroy = NOP, forbid_layer = NOP, allow_layer = NOP, set_layer_cost_multiplier = NOP }
GwNavTraverseLogic = { create = function () return {} end, destroy = NOP, set_navtag_layer_cost_table = NOP, set_cost_map_multiplier_table = NOP }
GwNavCostMapMultiplierTable = { create = function () return {} end, destroy = NOP, set_cost_map_cost_multiplier = NOP }
GwNavAStar = { create = function () return {} end, destroy = NOP, start = NOP, processing_finished = function () return true end, path_found = function () return true end, path_distance = function () return 20 end, node_count = function () return 2 end }
GwNavTriangleGroup = { create_by_flood_fill_from_positions = function (_, positions) return { n = #positions } end, destroy = NOP }
local SUB = { 0, 7, 11 }                                 -- the game's three subgroups: 25 / 50 / 75 m of flood fill
GwNavSpawnPoints = {
	create = function (_, group) return { n = group.n } end, destroy = NOP,
	get_count = function (s) return s.n, 3 end,
	get_triangle_count = function (_, g, sub) return FL.on and min(12, #FL.spots(g, sub, L.group)) or 12 end,
	get_spawn_point_position = function (_, _, g, sub)
		if FL.on then local x, y = FL.spot(g, sub, L.group) return true, V3(clampx(x), y, 0) end
		local side = math.random() < 0.5 and -1 or 1
		return true, V3(clampx((g - 1) * L.group + math.random() * L.group), side * (SUB[sub] + math.random() * 3), 0)
	end,
	get_group_from_position = function (s, _, p)
		local g = max(1, min(s.n, floor(clampx(p.x) / L.group) + 1))
		return true, g, FL.on and FL.sub(p.x, p.y) or abs(p.y) < 7 and 1 or abs(p.y) < 11 and 2 or 3
	end,
	generate_occluded_points = function () return true end,
	-- points of the group that no player can see: past a bend of the real path, or in a side room (outer subgroups)
	get_occluded_points = function (_, _, g, sub, from)
		local out = { n = 0 }
		local n = sub == 1 and 4 or 3
		if FL.on then                                        -- any floor of the group that nobody sees; a few tries
			local list = FL.spots(g, sub, L.group)
			for _ = 1, #list > 0 and 12 or 0 do
				if out.n >= n then break end
				local x, y = FL.place(list[math.random(#list)])
				local seen = false
				for j = 1, #from do if visible_between(from[j].x, x) and FL.sight(from[j].x, from[j].y, x, y) then seen = true break end end
				if not seen then out.n = out.n + 1 out[out.n] = V3(clampx(x), y, 0) end
			end
			return out
		end
		for i = 1, n do
			local x, side = clampx((g - 1) * L.group + (i - 0.5) * L.group / n), ((g * 7 + i * 3 + sub) % 2) * 2 - 1
			local hidden_room = sub > 1 and ((g * 31 + sub * 17 + i * 7) % 10) < W.cfg.side_room_share * 10
			local seen = false
			if not hidden_room then for j = 1, #from do if visible_between(from[j].x, x) then seen = true break end end end
			if not seen then out.n = out.n + 1 out[out.n] = V3(x, side * (SUB[sub] + 2), 0) end
		end
		return out
	end,
}
GwNavOccludedPointCollection = { get_count = function (c) return c.n end, get_position = function (c, _, i) return c[i] end }
PhysicsWorld = setmetatable({ make_raycast = function () return {} end, raycast = function (_, from, dir, dist) return not visible_between(from.x, from.x + dir.x * dist) end }, { __index = PROXY("PhysicsWorld") })
GwNavWorld = PROXY("GwNavWorld")
Raycast = { cast = function (_, from) return true, V3(from.x, from.y, 0), 1, V3(0, 0, 1), nil end }
Level = { trigger_event = function (_, name) if W.on_flow then W.on_flow(name) end end, get_data = function () return nil end }
local unified = {}
EngineOptimized = setmetatable({
	register_main_path = function (path, dist, seg) unified.dist, unified.seg = dist, seg end, unregister_main_path = NOP, is_main_path_registered = function () return true end,
	main_path_total_length = function () return L.length end,
	point_on_mainpath = function (d) if d < 0 then return nil end return V3(clampx(d), 0, 0) end,
	closest_pos_at_main_path = function (p)
		local x = clampx(p.x)
		local d = unified.dist
		local a, b = 1, #d
		while b - a > 1 do local m = floor((a + b) / 2) if d[m] <= x then a = m else b = m end end
		return V3(x, 0, 0), x, x / L.length, a - 1, unified.seg[a]
	end,
}, { __index = PROXY("EngineOptimized") })
-- broadphase over live enemies: simple distance scan
Broadphase = setmetatable({ query = function (_, pos, radius, out)
	local n, r2 = 0, radius * radius
	for i = 1, #W.enemies do
		local u = W.enemies[i]
		if HEALTH_ALIVE[u] then local p = u.pos local dx, dy = p.x - pos.x, p.y - pos.y if dx * dx + dy * dy <= r2 then n = n + 1 out[n] = u end end
	end
	for i = n + 1, #out do out[i] = nil end
	return n
end }, { __index = PROXY("Broadphase") })

---------------------------------------------------------------- extension systems
CLASSES.ExtensionSystemBase = nil
local Base = class("ExtensionSystemBase")
SETMOD("scripts/foundation/managers/extension/extension_system_base", Base)
Base.init = function (s, ctx) s._is_server, s._name, s._network_event_delegate, s._extension_manager, s._unit_to_extension_map, s._nav_world, s._world = true, ctx.name, W.net, W.extman, {}, "nav", "world" end
Base.on_add_extension = function (s, world, unit, name, init, god) local e = CLASSES[name] and CLASSES[name]:new({ is_server = true, nav_world = "nav", world = "world", owner_system = s }, unit, init, god) or {} s._unit_to_extension_map[unit] = e ScriptUnit.set_extension(unit, s._name, e) return e end
Base.on_remove_extension = function (s, unit) s._unit_to_extension_map[unit] = nil ScriptUnit.set_extension(unit, s._name, nil) end
Base.register_extension_update = NOP
Base.destroy = NOP
Base.pre_update, Base.fixed_update, Base.post_update, Base.update, Base.physics_async_update, Base.hot_join_sync = NOP, NOP, NOP, NOP, NOP, NOP
Base.unit_to_extension_map = function (s) return s._unit_to_extension_map end
W.net = { register_session_events = NOP, register_connection_events = NOP, unregister_events = NOP, unregister_channel_events = NOP }
SETMOD("scripts/extension_systems/group/bot_group", class("BotGroup"))
local HealthExtensionBase = class("HealthExtensionBase")
HealthExtensionBase.kill = NOP
SETMOD("scripts/extension_systems/health/health_extension_base", HealthExtensionBase)

-- virtual minion spawner units: the game's MinionSpawnerExtension (queue, delays) on scattered positions
local SpawnerMeta
local function new_spawner(x, y, groups, no_specials)
	local E = require("scripts/extension_systems/minion_spawner/minion_spawner_extension")
	if FL.on then x, y = FL.near(clampx(x), y) end
	local u = { pos = V3(clampx(x), y, 0), spawner = true }
	POSITION_LOOKUP[u], ALIVE[u] = u.pos, true
	local e = E:new({ is_server = true, nav_world = "nav", owner_system = { enable_update_function = function () W.busy_spawners[u.ext] = true end, disable_update_function = function () W.busy_spawners[u.ext] = nil end } }, u)
	u.ext = e
	e._spawner_groups, e._spawn_position, e._exit_position, e._spawn_rotation, e._is_setup = groups, Vector3Box(u.pos), Vector3Box(u.pos), QuaternionBox(Quaternion.identity()), true
	e._exclude_from_specials_pacing = no_specials
	return e
end
local SpawnerSystem = {}
SpawnerSystem.__index = SpawnerSystem
function SpawnerSystem:spawners_in_range(pos, r)
	local out = {}
	for i = 1, #W.spawners do local s = W.spawners[i] local p = s:position() local dx, dy = p.x - pos.x, p.y - pos.y if dx * dx + dy * dy <= r * r then out[#out + 1] = s end end
	return out
end
-- a group named by an event stands where the map has it (h40.levels places); one that is not there is placed around the event arena
function SpawnerSystem:spawners_in_group(g)
	local list = W.spawner_groups[g]
	if not list then
		list = {}
		local real = L.spawners and L.spawners[g]
		for i = 1, real and #real or 0 do list[i] = new_spawner(real[i][1], FL.on and real[i][2] or max(-L.half, min(L.half, real[i][2])), { g }) end
		local at = W.arena_x or (W.players[1] and W.players[1].pos.x) or 0
		local n = real and #real > 0 and 0 or math.random(W.cfg.event_spawners[1], W.cfg.event_spawners[2])
		for i = 1, n do
			local a = math.random() * 2 * math.pi
			local d = W.cfg.event_spawner_dist[1] + math.random() * (W.cfg.event_spawner_dist[2] - W.cfg.event_spawner_dist[1])
			list[i] = new_spawner(at + math.cos(a) * d, max(-L.half, min(L.half, math.sin(a) * d)), { g })
		end
		W.spawner_groups[g] = list
	end
	return table.shallow_copy(list)
end
function SpawnerSystem:spawners_in_group_distance_sorted(g, pos, inverse)
	local list = self:spawners_in_group(g)
	for i = 1, #list do list[i].distance = V3.distance(pos, list[i]:position()) end
	table.sort(list, function (a, b) if inverse then return a.distance > b.distance end return a.distance < b.distance end)
	return list
end
function SpawnerSystem:average_position_of_spawners(g) return self:spawners_in_group(g)[1]:position() end

---------------------------------------------------------------- minions
W.BB = { "perception", "behavior", "spawn", "patrol", "stagger", "death", "gib", "suppression", "movable_platform", "nearby_units_broadphase", "slot", "weapon_switch", "disable", "blocked", "toughness", "statistics", "summon_unit", "aim", "shield", "cover", "group_data" }
local Perception = {}
Perception.__index = Perception
function Perception:aggro()
	local pc = self.pc
	if pc.aggro_state ~= "aggroed" then
		pc.aggro_state = "aggroed"
		local u = self.unit
		if u.boss and u.breed.trigger_boss_health_bar_on_aggro then u.boss._boss_encounter_started = true end
		Managers.state.pacing:add_aggroed_minion(u)
		if W.on_aggro then W.on_aggro(u) end
	end
end
-- a woken enemy first stands alerted for as long as its own alerted animations last, then attacks and wakes its neighbours
local BreedActions
local function alerted_action(b) BreedActions = BreedActions or require("scripts/settings/breed/breed_actions") local a = BreedActions[b.name] return a and a.alerted end
local function pick(v) if type(v) == "table" then return v[1] + math.random() * (v[2] - v[1]) end return v end
function Perception:alert(target, force)
	if self.unit.bypassed then return end
	local pc = self.pc
	if pc.aggro_state == "aggroed" then return end
	pc.target_unit = target or pc.target_unit or W.players[1]
	local b = self.unit.breed
	local a = alerted_action(b)
	if pc.aggro_state == "alerted" or b.force_aggro or not a then return self:end_alert(a) end
	pc.aggro_state = "alerted"
	local d = 0
	local ds = a.alerted_durations
	if ds then
		local names = {}
		for n in pairs(ds) do names[#names + 1] = n end
		table.sort(names)
		d = pick(ds[names[math.random(#names)]])
		if a.directional_alerted_anim_events and ds.alerted then d = pick(ds.alerted_fwd or 1.5) + pick(ds.alerted) end
	end
	if a.alerted_duration then d = max(d, pick(a.alerted_duration)) end
	if a.instant_aggro_chance and math.random() < a.instant_aggro_chance then d = 0 end
	self.alert_until, self.alert_near = W.t + d, a.override_aggro_distance or 8
end
function Perception:end_alert(a)
	self:aggro()
	a = a or alerted_action(self.unit.breed)
	if a and a.alert_spread_radius then self:alert_nearby_allies(self.pc.target_unit, a.alert_spread_radius, true, a.alert_spread_max_distance_to_target) end
end
function Perception:tick_alert(nearest) if self.pc.aggro_state == "alerted" and (W.t >= self.alert_until or nearest and nearest < self.alert_near) then self:end_alert() end end
function Perception:delayed_alert(target, delay) if self.unit.bypassed then return end if self.pc.aggro_state == "passive" and not self.alert_at then self.alert_at, self.alert_target = W.t + (delay or 0), target end end
function Perception:is_perception_disabled() return false end
function Perception:use_action_controlled_alert() return false end
function Perception:last_los_position(u) return u and u.pos end
-- Whoever hurts an enemy draws it (minion_perception_extension): damage times the breed's factor, up to a limit, forgotten at so much a second
function Perception:threat(u) return self:threats()[u] or 0 end
function Perception:threats()
	local T, c = self.threat_units, self.unit.breed.threat_config
	if not T then T = {} self.threat_units, self.threat_t = T, W.t end
	local gone = c and not c.decay_disabled and (W.t - self.threat_t) * (c.threat_decay_per_second or 0) or 0
	self.threat_t = W.t
	if gone > 0 then for u, v in pairs(T) do T[u] = v > gone and v - gone or nil end end
	return T
end
function Perception:add_threat(u, add, kind)
	local c = self.unit.breed.threat_config
	if not c or not u then return end
	local T, m = self:threats(), c.threat_multiplier or 1
	local k = kind and c.attack_type_multiplier and c.attack_type_multiplier[kind]
	if k then m = m + k - 1 end
	T[u] = math.min((T[u] or 0) + add * m, c.max_threat)
end
function Perception:has_line_of_sight() return true end
function Perception:set_last_los_position() end
function Perception:set_ignore_alerted_los() end
function Perception:alert_nearby_allies(target, r, need_los, max_to_target)
	r = r or 20
	local p = self.unit.pos
	for i = 1, #W.enemies do
		local e = W.enemies[i]
		if e ~= self.unit and e.bb.perception.aggro_state == "passive" and HEALTH_ALIVE[e] and not e.breed.ignore_ally_alerts then
			local dx, dy = e.pos.x - p.x, e.pos.y - p.y
			if dx * dx + dy * dy <= r * r and target and target.pos then
				local tx, ty = e.pos.x - target.pos.x, e.pos.y - target.pos.y
				if (not max_to_target or tx * tx + ty * ty <= max_to_target * max_to_target) and (not need_los or W.enemy_sees(e, target, sqrt(tx * tx + ty * ty))) then e.perception:alert(target) end
			end
		end
	end
end
function Perception:has_line_of_sight_by_id() return true end
function Perception:has_forced_aim() return false end

W.enemy_sees = function (e, p) return visible_between(e.pos.x, p.pos.x) end      -- enemies.lua refines this
local MSpawn, Health
local function spawn_unit(_, _, template_name, position, rotation, _, d)
	local breed = d and d.breed
	if not breed then                                    -- level props (totems, shrines): no gameplay here
		local prop = { pos = position, prop = true }
		ALIVE[prop], POSITION_LOOKUP[prop] = true, position
		return prop, 0
	end
	if FL.on then local x, y = FL.near(clampx(position.x), position.y) position = V3(x, y, 0) end
	local u = { pos = V3(clampx(position.x), position.y, 0), rot = rotation, breed = breed, born = W.t, minion = true, source = d.spawn_source or W.source, group_id = d.optional_group_id, yoff = position.y }
	W.uid = W.uid + 1
	u.id = W.uid
	ALIVE[u], HEALTH_ALIVE[u], POSITION_LOOKUP[u] = true, true, u.pos
	local bb = {}
	for i = 1, #W.BB do bb[W.BB[i]] = {} end
	bb.patrol.walk_position = Vector3Box(V3(0, 0, 0))
	local st = bb.stagger
	st.num_triggered_staggers, st.type, st.count, st.immune_time, st.duration, st.length = 0, "none", 0, 0, 0, 0
	st.stagger_strength_multiplier, st.stagger_strength_pool, st.stagger_pool_last_modified = 0, 0, 0
	st.controlled_stagger, st.controlled_stagger_finished, st.direction = false, false, Vector3Box(0, 1, 0)
	bb.death.fuse_timer, bb.death.is_dead, bb.death.hit_during_death = 0, false, false
	bb.death.attack_direction = Vector3Box(0, 0, 0)
	bb.suppression.is_suppressed, bb.suppression.suppress_value, bb.suppression.direction = false, 0, Vector3Box(0, 0, 0)
	bb.gib.gib_override = false
	bb.group_data.owning_auto_event_id = ""
	bb.behavior.combat_range, bb.behavior.move_state = "melee", "idle"
	local pc = bb.perception
	pc.aggro_state, pc.has_good_last_los_position, pc.has_last_los_position, pc.has_line_of_sight, pc.ignore_alerted_los, pc.lock_target, pc.target_changed = "passive", false, false, false, false, false, false
	pc.target_changed_t, pc.target_distance, pc.target_distance_z, pc.target_speed_away, pc.last_los_position, pc.target_position = -math.huge, math.huge, 0, 0, Vector3Box(0, 0, 0), Vector3Box(0, 0, 0)
	bb.__config = bb
	BLACKBOARDS[u] = bb
	u.bb = bb
	ScriptUnit.set_extension(u, "unit_data_system", W.make_minion_unit_data(u, breed))
	-- registered, or shouts and taunts do not find it: they only reach units on the side's list of targets
	W.side_system:register_extension_update(u, "SideExtension", W.side_system:on_add_extension("world", u, "SideExtension", { side_id = d.side_id, breed = breed }))
	local health = Managers.state.difficulty:get_minion_max_health(breed.name) * (d.optional_health_modifier or 1)
	local hit_mass = breed.hit_mass
	if type(hit_mass) == "table" then hit_mass = Managers.state.difficulty:get_table_entry_by_challenge(hit_mass) end
	local god = {}
	local h = Health:new({}, u, { health = health, hit_mass = hit_mass }, god)
	h:game_object_initialized("session", god)
	ScriptUnit.set_extension(u, "health_system", h)
	u.health = h
	ScriptUnit.set_extension(u, "buff_system", W.make_minion_buffs(u, breed))
	local p = setmetatable({ unit = u, pc = bb.perception }, Perception)
	ScriptUnit.set_extension(u, "perception_system", p)
	u.perception = p
	if d.optional_group_id then W.group_system:on_add_extension("world", u, "MinionGroupExtension", { group_id = d.optional_group_id, breed = breed }) u.in_group = true end
	if breed.toughness_template then W.make_minion_toughness(u, breed, d.optional_void_shield_start_depleted) end
	if breed.is_boss then W.make_boss(u, breed, d) end
	ScriptUnit.set_extension(u, "navigation_system", W.nav_ext)
	ScriptUnit.set_extension(u, "behavior_system", W.behavior_ext)
	ScriptUnit.set_extension(u, "animation_system", W.anim_ext)
	ScriptUnit.set_extension(u, "locomotion_system", W.loco_ext)
	ScriptUnit.set_extension(u, "visual_loadout_system", W.loadout_ext)
	local n = #W.enemies + 1
	W.enemies[n] = u
	W.count(u)
	if W.on_spawn then W.on_spawn(u) end
	bb.perception.target_unit = d.optional_target_unit
	if d.optional_aggro_state == "aggroed" then p:aggro() elseif d.optional_aggro_state == "alerted" then p:alert(d.optional_target_unit) end
	return u, 0
end
W.spawn_unit = spawn_unit
W.nav_ext = { move_medium = function () return "ground" end, nav_world = function () return "nav" end, traverse_logic = function () return {} end, is_using_smart_object = function () return false end, failed_move_attempts = function () return 0 end, latest_position_on_nav_mesh = function () return nil end, enabled = function () return true end, set_enabled = NOP, stop = NOP }
W.behavior_ext = { prioritize_staggered_update = NOP, behavior_state_event = NOP, get_current_tree_and_node_id = function () return "", "" end, running_action = function () return nil end }
W.anim_ext = { anim_event_1p = NOP, anim_event_with_variable_floats = NOP, anim_event_with_variable_floats_1p = NOP, anim_event_with_variable_float_1p = NOP, anim_event_with_variable_int = NOP, inventory_slot_wielded = NOP, anim_event = NOP, has_anim_event = function () return false end, anim_event_with_variable_float = NOP, set_variable = NOP }
W.loco_ext = { current_velocity = function () return V3(0, 0, 0) end, set_wanted_velocity = NOP, movement_type = function () return "" end }
W.loadout_ext = { wielded_slot_name = function () return "slot" end, wield_slot = NOP, can_wield_slot = function () return false end, inventory_slots = function () return {} end, slot_item = function () return nil end, can_drop_slot = function () return false end, drop_slot = NOP, send_on_death_event = NOP, has_slot = function () return false end, slot_material_override = NOP }
for name, t in pairs({ minion_nav = W.nav_ext, minion_behavior = W.behavior_ext, minion_anim = W.anim_ext, minion_loco = W.loco_ext, minion_loadout = W.loadout_ext }) do setmetatable(t, { __index = function (s, k) if type(k) ~= "string" then return nil end local id = name .. ":" .. k local f = function () STUBS[id] = (STUBS[id] or 0) + 1 return nil end rawset(s, k, f) return f end }) end
-- light defaults; combat.lua replaces these with the game's real extensions
W.make_minion_unit_data = function (u, breed) return { breed = function () return breed end, breed_name = function () return breed.name end, faction_name = function () return breed.faction_name end, breed_size_variation = function () return 1 end, read_component = function () return {} end, is_owned_by_death_manager = function () return u.dead or false end, destroy_hit_zone = NOP } end
local null_buffs = { add_internally_controlled_buff = NOP, add_externally_controlled_buff = function () return true, 1, nil end, remove_externally_controlled_buff = NOP, has_keyword = function () return false end, is_valid_target = function () return true end, _update_stat_buffs_and_keywords = NOP, stat_buffs = function () return W.EMPTY_STATS end, add_proc_event = NOP, request_proc_event_param_table = function () return nil end }
W.make_minion_buffs = function () return null_buffs end
W.make_minion_toughness = function (u, breed, depleted)
	local T = require("scripts/extension_systems/toughness/minion_toughness_extension")
	local e = T:new({ world = "world", physics_world = "physics" }, u, { breed = breed, start_depleted = depleted }, {})
	e:game_object_initialized("session", {})
	ScriptUnit.set_extension(u, "toughness_system", e)
	u.toughness = e
end
W.make_boss = function (u, breed, d)
	local h = u.health:max_health()
	u.boss = { _boss_encounter_started = false, is_weakened = function () return h < Managers.state.difficulty:get_minion_max_health(breed.name) end, start_boss_encounter = NOP, damaged = function (s) s.first = s.first or W.t end, time_since_first_damage = function (s) return s.first and W.t - s.first or 0 end, boss_encounter_started = function (s) return s._boss_encounter_started end }
	ScriptUnit.set_extension(u, "boss_system", u.boss)
end

local function remove_unit(u)
	if u.removed then return end
	u.removed = true
	if HEALTH_ALIVE[u] then HEALTH_ALIVE[u] = nil end
	if W.on_remove then W.on_remove(u) end
	if W.side_system.side_by_unit[u] then W.side_system:on_remove_extension(u, "SideExtension") end      -- thrown things have no side
	if u.in_group then W.group_system:on_remove_extension(u, "MinionGroupExtension") end
	W.corpses[#W.corpses + 1] = u
	W.dirty = true
end
W.remove_unit = remove_unit
W.dying = {}
function W.kill(u, by_game)                              -- by_game: the game's death manager has already told everybody
	if u.dead or not by_game and not HEALTH_ALIVE[u] then return end
	u.dead, u.died = true, W.t
	if not by_game then
		u.health:kill()
		Managers.state.pacing:remove_aggroed_minion(u)
		Managers.event:trigger("on_minion_death_event", u, u.breed)
	end
	HEALTH_ALIVE[u] = nil
	W.killed[u.breed.name] = (W.killed[u.breed.name] or 0) + 1
	W.nkilled = W.nkilled + 1
	Managers.state.minion_spawn:unregister_unit(u)
	W.dying[#W.dying + 1] = u                                -- like in the game, the body leaves its side only after everything has reacted
	W.dirty = true
end
function W.clear_corpses(age)                            -- bodies stay addressable for a while, as ragdolls do
	local c, n = W.corpses, 0
	for i = 1, #c do
		local u = c[i]
		if W.t - (u.died or W.t - age) >= age then
			ALIVE[u], POSITION_LOOKUP[u], BLACKBOARDS[u] = nil, nil, nil
			u.deleted = true
			ScriptUnit.remove_unit(u)
		else n = n + 1 c[n] = u end
	end
	for i = #c, n + 1, -1 do c[i] = nil end
end
function W.sweep()                                       -- drop removed units from the enemy list
	local c = W.corpses[1]
	if c and W.t - (c.died or 0) > 4 then W.clear_corpses(4) end
	if not W.dirty then return end
	W.dirty = false
	local d = W.dying
	if #d > 0 then
		W.dying = {}
		for i = 1, #d do
			local u = d[i]
			if u.buffs and u.minion and not u.removed then
				local ok, err = pcall(u.buffs.update, u.buffs, u, 0.05, W.t)      -- its own "on death" effects
				if not ok then COVERAGE["on-death effect: " .. tostring(err):sub(1, 90)] = (COVERAGE["on-death effect: " .. tostring(err):sub(1, 90)] or 0) + 1 end
			end
			remove_unit(u)
		end
		W.dirty = #W.dying > 0                                 -- a blast may have killed more
	end
	local e, n = W.enemies, 0
	for i = 1, #e do local u = e[i] if not u.removed then n = n + 1 e[n] = u end end
	for i = n + 1, #e do e[i] = nil end
end
function W.count(u)
	local b = u.breed.name
	W.spawned[b] = (W.spawned[b] or 0) + 1
	local s = u.source or "other"
	local t = W.by_source[s]
	if not t then t = {} W.by_source[s] = t end
	t[b] = (t[b] or 0) + 1
end

---------------------------------------------------------------- build the mission
local function null_system(extra, name)                 -- no-op system whose unknown methods are counted in STUBS
	return setmetatable(extra or {}, { __index = function (t, k)
		if type(k) ~= "string" then return nil end
		local id = (name or "system") .. ":" .. k
		local f = function () STUBS[id] = (STUBS[id] or 0) + 1 return nil end
		rawset(t, k, f)
		return f
	end })
end
function W.new_mission(spec)
	SEED_STREAMS(spec.seed)
	W.cfg = spec.cfg
	W.spec = spec
	W.set_level(spec.level)
	W.t, W.uid, W.enemies, W.players, W.killed, W.spawned, W.by_source, W.nkilled, W.corpses = 0, 0, {}, {}, {}, {}, {}, 0, {}
	W.dying, W.skipped = {}, {}
	W.busy_spawners, W.spawner_groups, W.spawners, W.flow_events = {}, {}, {}, {}
		for u in pairs(G_Entities) do G_Entities[u] = nil end
	for _, t in ipairs({ ALIVE, HEALTH_ALIVE, BLACKBOARDS, POSITION_LOOKUP }) do for k in pairs(t) do t[k] = nil end end
	local state = {}
	Managers.state = setmetatable(state, { __index = PROXY("Managers.state") })
	Managers.time = { time = function () return W.t end, has_timer = function () return true end, delta_time = function () return W.dt or 0.1 end }
	Managers.event = require("scripts/managers/event/event_manager"):new()
	Managers.server_metrics = { add_annotation = NOP }
	Managers.telemetry_events = null_system()
	local reports = null_system(nil, "telemetry")
	Managers.telemetry_reporters = null_system({ reporter = function () return reports end }, "telemetry_reporters")      -- placing a crate reports to it
	Managers.world = { wwise_world = function () return "wwise" end, world = function () return "world" end }
	Managers.package = { has_loaded = function () return true end, load = function () return 1 end, release = NOP, is_loading = function () return false end }
	local pending = { is_pending = function () return false end, is_fulfilled = function () return true end, value = {} }
	pending.next = function (p) return p end
	pending.catch = function (p) return p end
	Managers.data_service = setmetatable({ grudge_marks = { get_grudge_marks_settings_by_template = function () return pending end } }, { __index = PROXY("Managers.data_service") })
	SETMOD("scripts/utilities/ui/promise_container", { new = function () return { cancel_on_destroy = function (_, p) return p end, delete = NOP } end })
	Managers.stats = null_system()
	Managers.achievements = null_system()
	Managers.connection = { network_event_delegate = function () return W.net end, is_host = function () return true end }
	Managers.mechanism = { mechanism_name = function () return "adventure" end }
	state.game_session = { network_event_delegate = function () return W.net end, is_server = function () return true end, send_rpc_clients = NOP, send_rpc_clients_except = NOP, fixed_time_step = 0.05, is_host = function () return true end, game_session = function () return "session" end }
	state.cinematic = { is_playing = function () return false end, active = function () return false end }
	state.unit_spawner = { spawn_network_unit = W.spawn_network_unit or spawn_unit, mark_for_deletion = function (_, u) remove_unit(u) end, index_by_level = function () return 1 end, game_object_id = function (_, u) return u end, game_object_id_or_level_index = function (_, u) return false, u end }
	state.out_of_bounds = null_system()
	state.unit_job = null_system()
	state.decal, state.blood, state.world_level_despawn, state.position_lookup = null_system(), null_system(), null_system(), null_system()
	state.circumstance = { template = function () return {} end, circumstance_name = function () return "default" end, active_theme_tag = function () return "default" end }
	state.nav_mesh = { nav_world = function () return "nav" end, nav_tag_volume_layer_ids_by_volume_type = function () return {} end, nav_tag_layer_id = function () return 1 end, initialize_nav_tag_cost_table = NOP, add_nav_tag_volume = NOP, set_allowed_nav_tag_layer = NOP, is_nav_tag_volume_layer_allowed = function () return true end }
	local systems = {}
	W.systems = systems
	W.extman = { get_entities = function (_, n) return W.entities and W.entities[n] or EMPTY_TABLE end, system = function (_, n) return systems[n] end, latest_fixed_t = function () return W.t end, latest_fixed_frame = function () return floor(W.t / 0.05 + 0.5) end, has_system = function (_, n) return systems[n] ~= nil end, system_by_extension = function () return nil end }
	state.extension = W.extman
	setmetatable(systems, { __index = function (t, k) local s = null_system(nil, k) rawset(t, k, s) return s end })
	systems.component_system = null_system({ get_units_from_component_name = function () return {} end }, "component_system")      -- ritualists look for their shields here
	systems.perception_system = null_system({ is_untargetable = function () return false end })
	systems.cinematic_scene_system = null_system({ intro_played = function () return true end })
	systems.combat_vector_system = null_system({
		num_aggroed_combat_vector_minions = function () local n = 0 for i = 1, #W.enemies do local u = W.enemies[i] if u.breed.combat_vector_config and HEALTH_ALIVE[u] and u.bb.perception.aggro_state == "aggroed" then n = n + 1 end end return n end,
		main_aggro_target_scores = function () return setmetatable({}, { __index = function () return 0 end }) end, get_main_aggro_scores = function () return setmetatable({}, { __index = function () return 0 end }) end,
		 get_to_position = function () local s = W.combat_vector_x or 0 return V3(clampx(s), 0, 0) end, get_from_position = function () return V3(clampx(W.players[1] and W.players[1].pos.x or 0), 0, 0) end })
	systems.minion_spawner_system = setmetatable({}, SpawnerSystem)
	local SideSystem = require("scripts/extension_systems/side/side_system")
	local GMS = require("scripts/settings/game_mode/game_mode_settings_coop_complete_objective")
	W.side_system = SideSystem:new({ name = "side_system" }, { default_player_side_name = GMS.default_player_side_name, side_compositions = GMS.side_compositions })
	systems.side_system = W.side_system
	Managers.state.player_unit_spawn = { relinquish_unit_ownership = NOP, assign_unit_ownership = NOP, owner = function (_, u) return u and u.player end, is_player_unit = function (_, u) return u and u.player ~= nil end, alive_players = function () return W.player_objs or {} end }
	W.group_system = require("scripts/extension_systems/group/group_system"):new({ name = "group_system", extension_manager = W.extman })
	W.group_system.start_group_sfx, W.group_system.stop_group_sfx = NOP, NOP
	systems.group_system = W.group_system

	-- the real managers, in the game's order
	state.difficulty = require("scripts/managers/difficulty/difficulty_manager"):new(true, spec.resistance, spec.challenge, spec.havoc_data)
	local havoc
	local gm = { extension = function (_, n) if n == "havoc" then return havoc end end, name = function () return "coop_complete_objective" end, settings = function () return GMS end, get_additional_nav_group_points = function () end, disable_hologram = false }
	state.game_mode = { infinite_ammo_reserve = function () return false end, use_hub_aim_extension = function () return false end, game_mode = function () return gm end, settings = function () return GMS end, game_mode_name = function () return "coop_complete_objective" end, side_compositions = function () return GMS.side_compositions end, should_disable_minion_perception = function () return false end, extension = function (_, n) return gm:extension(n) end }
	local missions = require("scripts/settings/mission/mission_templates")
	local mission = missions[spec.mission]
	state.mission = { mission = function () return mission end, mission_name = function () return spec.mission end, force_third_person_mode = function () return false end, main_objective_type = function () return mission.objective_type end }
	Health = require("scripts/extension_systems/health/health_extension")
	state.main_path = W.main_path(spec)
	W.unroll_baked(spec.mission)
	if spec.havoc_data then havoc = require("scripts/managers/game_mode/game_mode_extensions/game_mode_extension_havoc"):new(true) end
	-- same order as gameplay_init_step_managers.lua
	MSpawn = require("scripts/managers/minion/minion_spawn_manager")
	state.minion_spawn = MSpawn:new(spec.seed, {}, W.net)
	state.horde = require("scripts/managers/horde/horde_manager"):new("nav", "physics")
	state.pacing = require("scripts/managers/pacing/pacing_manager"):new("world", "nav", spec.seed, nil, mission.pacing_template)
	state.terror_event = require("scripts/managers/terror_event/terror_event_manager"):new("world", true, W.net, mission, spec.mission)
	state.mutator = require("scripts/managers/mutator/mutator_manager"):new(true, "world", "nav", W.net, "default", spec.seed)
	if havoc then havoc:on_gameplay_init() end
	W.havoc = havoc
	if rawget(_G, "T") then T.reset() end
	-- players first, so that sides know them
	W.add_players(spec)
	-- hidden doors where the map has them (h40.levels places). The bench asks for none, a map without any gets some at random
	if W.cfg.spawner_density > 0 then
		if L.doors and #L.doors > 0 then for i = 1, #L.doors do local d = L.doors[i] W.spawners[i] = new_spawner(d[1], d[2], {}) end
		else
			for x = 6, L.length - 6, W.cfg.spawner_spacing do
				for side = -1, 1, 2 do
					if math.random() < W.cfg.spawner_density then W.spawners[#W.spawners + 1] = new_spawner(x + math.random() * 6 - 3, side * (6 + math.random() * 7), {}) end
				end
			end
		end
	end
	-- places for bosses and Daemonhosts, with the map's own sections: a section gets one boss or patrol at most, however many the order asks for
	for kind, list in pairs({ monsters = L.bosses or {}, witches = L.daemonhosts or {} }) do
		for i = 1, #list do
			local s, x, y = list[i][1], clampx(list[i][2]), list[i][3]
			local px, py = x, max(-L.half, min(L.half, y))
			if FL.on then px, py = FL.near(x, y) end
			state.pacing:add_monster_spawn_point({}, V3(px, py, 0), V3(x, 0, 0), x, s, kind)
		end
	end
	state.main_path:on_gameplay_post_init()
	state.main_path:update_time_slice_spawn_points()
	state.pacing:on_gameplay_post_init(spec.mission)
	state.terror_event:on_gameplay_post_init("level")
	state.mutator:on_gameplay_post_init("level", {})
	state.mutator:activate_on_load_mutators()
	state.main_path._spawn_points_time_slice_data.ready = true
	W.side_system:pre_update(nil, 0, 0)
	state.main_path:update(0, 0)
	state.main_path:update_time_slice_generate_occluded_points()
	W.setup_events(spec)
end
SETMOD("scripts/game_states/game/utilities/gameplay_init_time_slice", { MAX_DT_IN_SEC = 1, pre_loop = function () return 0, 0 end, pre_process = function () return 1 end, post_process = function () return 0 end, set_finished = function (d) d.ready = true end })
function W.main_path(spec)
	local segs = {}
	local at = 0
	for i, s in ipairs(spec.level.segments) do
		local nodes = {}
		local n = max(2, math.ceil(s / 5) + 1)
		for j = 1, n do nodes[j] = { at + s * (j - 1) / (n - 1), 0, 0 } end
		at = at + s
		segs[i] = { nodes = nodes, path_length = s }
	end
	SETMOD("h40/main_path", nil)
	OVERRIDE["h40/main_path"] = function () return { path_markers = {}, crossroads = {}, main_path_segments = segs, version = "1.00" } end
	return require("scripts/managers/main_path/main_path_manager"):new("world", "nav", spec.seed, "h40/main_path", "linear", 2, true, true)
end

---------------------------------------------------------------- mission events (objective waves)
-- spec.arenas: { at = path fraction, duration = seconds of objective work, events = { names... }, loop, chance }
function W.setup_events(spec)
	W.arenas, W.arena = {}, nil
	for i, a in ipairs(spec.arenas) do W.arenas[i] = { x = a.at * L.length, duration = a.duration, events = a.events, name = a.name, every = a.every } end
	W.next_arena = 1
	W.on_flow = function (name) W.flow_events[#W.flow_events + 1] = { W.t, name } end
end
local function start_named(name)
	local te = Managers.state.terror_event
	if te._random_event_templates[name] then te:start_random_event(name) elseif te._event_templates[name] then te:start_event(name) else error("unknown terror event " .. name) end
end
local function pacing_off()
	Managers.state.pacing:pause_spawn_type("hordes", true, "terror_event")
	Managers.state.pacing:pause_spawn_type("roamers", true, "terror_event")
	Managers.state.pacing:pause_spawn_type("trickle_hordes", true, "terror_event")
end
local function pacing_on() for _, s in ipairs({ "hordes", "roamers", "trickle_hordes", "specials", "monsters" }) do Managers.state.pacing:pause_spawn_type(s, false, "terror_event") end end
function W.start_arena(a)
	W.arena, W.arena_x, W.spawner_groups = a, a.x, {}
	a.started, a.work, a.index, a.next_at = W.t, 0, 1, 0
	pacing_off()
end
function W.update_arena(dt, working)
	local a = W.arena
	if working then a.work = a.work + dt end
	-- next scripted wave when the running ones have finished, spread over the objective
	local te = Managers.state.terror_event
	if a.work >= a.next_at then
		local name = a.events[a.index]
		if name then
			start_named(name)
			a.index = a.index + 1
			a.next_at = a.duration * (a.index - 1) / #a.events
		else a.next_at = math.huge end
	end
	if a.work >= a.duration then
		for _, e in ipairs(te._active_events) do e.stopped = true end
		te:stop_terror_trickle()
		pacing_on()
		a.ended = W.t
		W.arena = nil
		return true
	end
end

---------------------------------------------------------------- one tick of the world's spawning side
local spawn_dt = 0
local breathe = rawget(_G, "py_breathe") or function () end                     -- pauses when the processor gets warm (cool.py)
W.breathe = breathe
function W.step_spawner(dt)
	breathe()
	local s = Managers.state
	local old = STREAM("spawn")
	W.side_system:pre_update(nil, dt, W.t)
	s.main_path:update(dt, W.t)
	s.pacing:update(dt, W.t)
	s.horde:update(dt, W.t)
	s.terror_event:update(dt, W.t)
	s.mutator:update(dt, W.t)
	local per_tick = max(1, floor(dt * 30))              -- the server spawns one queued minion and one spawner minion per frame
	for _ = 1, per_tick do if s.minion_spawn._spawn_queue_size == 0 then break end s.minion_spawn:_update_spawn_queue() end
	local n = 0
	for e in pairs(W.busy_spawners) do
		local at = e:next_spawn_time()
		if at and at <= W.t and n < per_tick then e:spawn_next_minion(W.t) n = n + 1 end
		e:update(e._unit, dt, W.t)
	end
	STREAM_SET(old)
end

-- load settings before any mission exists, as the game does at boot (some templates look at Managers.state when they load)
do
	local st = Managers.state
	Managers.state = nil
	rawset(Managers, "state", false)
	for _, m in ipairs({ "scripts/settings/breed/breeds", "scripts/settings/damage/damage_profile_templates", "scripts/settings/buff/buff_templates", "scripts/settings/mutator/mutator_templates", "scripts/settings/circumstance/circumstance_templates", "scripts/settings/mission/mission_templates" }) do require(m) end
	Managers.state = st
end
-- purely visual parts of mutators need item data that only exists in the running game
do
	local vis = require("scripts/managers/mutator/mutators/mutator_minion_visual_override")
	vis._load_subnode_packages = NOP
	vis._on_random_spawn_buff_triggered = NOP
end
