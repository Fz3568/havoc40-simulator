-- Things that live on their own once a player or an enemy has made them: projectiles, burning or toxic ground, shields.
-- Projectiles use the game's ProjectileDamageExtension (impact, fuse, sticking, clusters); only their flight is simplified.
local V3 = Vector3
T = {}
local T = T
local sqrt, abs, min, max, floor = math.sqrt, math.abs, math.min, math.max, math.floor
COVERAGE = {}                                            -- parts of a build that were used but are not simulated
local function missing(k) COVERAGE[k] = (COVERAGE[k] or 0) + 1 end
T.missing = missing

---------------------------------------------------------------- small engine containers the scripts use for storage
local function holder() return setmetatable({}, { __index = { store = function (b, v) b.v = v end, unbox = function (b) return b.v end } }) end
Geometry = setmetatable({ closest_point_on_line = function (p, a, b) local d = b - a local l = Vector3.length_squared(d) if l < 1e-9 then return a end local s = max(0, min(1, Vector3.dot(p - a, d) / l)) return a + d * s end }, { __index = PROXY("Geometry") })
ActorBox, UnitBox = function (v) local b = holder() b.v = v return b end, function (v) local b = holder() b.v = v return b end
Quaternion.from_yaw_pitch_roll = function (y, p) return Quaternion.multiply(Quaternion.axis_angle(V3(0, 0, 1), y or 0), Quaternion.axis_angle(V3(1, 0, 0), p or 0)) end
Quaternion.from_euler_angles_xyz = function (x, y, z) return Quaternion.from_yaw_pitch_roll((z or 0) * math.pi / 180, (x or 0) * math.pi / 180) end
Quaternion.from_vector = function () return Quaternion.identity() end
Quaternion.angle = function (a, b) local d = abs(a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w) return 2 * math.acos(min(1, d)) end
PhysicsWorld.immediate_overlap = function (_, ...)
	local a = { ... }
	local pos, r
	for i = 1, #a - 1 do if a[i] == "position" then pos = a[i + 1] elseif a[i] == "size" then r = a[i + 1] end end
	if type(r) == "cdata" then r = max(r.x, r.y) end
	local out, n = {}, 0
	for i = 1, #W.enemies do
		local e = W.enemies[i]
		if HEALTH_ALIVE[e] then local dx, dy = e.pos.x - pos.x, e.pos.y - pos.y if dx * dx + dy * dy <= (r + 0.3) * (r + 0.3) then n = n + 1 out[n] = D.actor(e, D.zones(e.breed).body) end end
	end
	return out, n
end
PhysicsWorld.immediate_raycast = PhysicsWorld.raycast
W.loadout_ext.ailment_effect, W.loadout_ext.set_ailment_effect, W.loadout_ext.wielded_slot_fx_source = NOP, NOP, NOP

---------------------------------------------------------------- projectiles
local ProjectileDamage, PStates
local Flight = {}
Flight.__index = Flight
function Flight:current_state() return self.stuck and "sticky" or self.asleep and "sleep" or self.state end
function Flight:previous_and_current_positions() return self.unit.pos, self.unit.pos end
function Flight:current_rotation_and_direction() return self.unit.rot or Quaternion.identity(), self.dir end
function Flight:sticking_to_unit() return self.stuck, self.stuck_actor end
function Flight:mark_for_deletion() self.gone = true end
function Flight:is_marked_for_deletion() return self.gone end
function Flight:switch_to_sleep() self.asleep = true end
function Flight:switch_to_sticky(unit, actor_index) self.stuck, self.stuck_actor = unit, actor_index end
function Flight:switch_to_manual_physics(p, r, dir, speed) self:launch(p, dir, speed) end
function Flight:switch_to_engine_physics(p, r, v) self:launch(p, Vector3.normalize(v), Vector3.length(v)) end
function Flight:switch_to_true_flight(p, r, dir, speed, _, target) self.homing = target self:launch(p, dir, speed, target) end
function Flight:set_follow_owner() end
function Flight:launch(p, dir, speed, target)
	local o = self.owner
	self.dir, self.speed = dir, max(speed or 20, 8)
	target = target or o and o.target
	self.aim = target
	local d = target and target.pos and Vector3.distance(p, target.pos) or 10
	self.flying, self.hit_at = true, W.t + d / self.speed
	-- does it land? the agent's error decides, wider for lobbed projectiles; homing ones always do
	self.lands = target ~= nil
	if o and o.skill and target and not self.homing then
		local miss = d * (o.skill.aim_error * 1.5 + 0.008) / (target.breed and target.breed.tags.monster and 1.4 or target.breed and target.breed.tags.ogryn and 0.8 or 0.5)
		self.lands = math.random() < math.exp(-miss * miss)
	end
	local pos = target and target.pos or p + dir * 10
	local off = self.lands and 0 or 1 + math.random() * 1.5
	self.land_pos = V3(pos.x + off * (math.random() < 0.5 and -1 or 1), pos.y + off * (math.random() - 0.5), 0)
end
T.list = {}
function T.spawn_projectile(position, rotation, item, template, starting_state, direction, speed, momentum, owner, crit, origin_slot, charge_level, target, target_position, weapon_item, fuse_time, owner_side)
	if not ProjectileDamage then ProjectileDamage = require("scripts/extension_systems/projectile_damage/projectile_damage_extension") ProjectileDamage._handle_explosion_achivements, ProjectileDamage._record_impact_concluded_stats = NOP, NOP end
	local u = { pos = position, rot = rotation, projectile = template, thing = "projectile" }
	ALIVE[u], POSITION_LOOKUP[u] = true, position
	if owner and owner.player then u.player = owner.player end
	local f = setmetatable({ unit = u, owner = owner, state = starting_state, dir = direction or V3(1, 0, 0) }, Flight)
	u.flight = f
	ScriptUnit.set_extension(u, "projectile_locomotion_system", f)
	ScriptUnit.set_extension(u, "locomotion_system", f)
	ScriptUnit.set_extension(u, "fx_system", P.inert("projectile_fx"))
	W.entities = W.entities or { ProjectileUnitLocomotionExtension = {} }
	W.entities.ProjectileUnitLocomotionExtension[u] = f
	f.owner_unit = function () return owner end
	local we = owner and ScriptUnit.has_extension(owner, "weapon_system")
	if we then
		local P1, P2 = we:damage_profile_lerp_values(), we:explosion_template_lerp_values()
		ScriptUnit.set_extension(u, "weapon_system", { damage_profile_lerp_values = function () return P1 end, explosion_template_lerp_values = function () return P2 end })
	end
	local be = owner and owner.player and ScriptUnit.has_extension(owner, "buff_system")
	if be then
		local E = require("scripts/extension_systems/buff/player_projectile_unit_buff_extension")
		ScriptUnit.set_extension(u, "buff_system", E:new({ is_server = true }, u, { stat_buffs = table.shallow_copy(be:stat_buffs()), keywords = table.shallow_copy(be:keywords()) }))
	end
	local e = ProjectileDamage:new({ world = "world", nav_world = "nav", is_server = true }, u, { projectile_template = template, owner_unit = owner, charge_level = charge_level, is_critical_strike = crit, origin_item_slot = origin_slot, weapon_item_or_nil = weapon_item or item, fuse_override_time_or_nil = fuse_time, owner_side_or_nil = owner_side, initial_direction = direction })
	ScriptUnit.set_extension(u, "projectile_damage_system", e)
	u.damage_ext = e
	if e.extensions_ready then e:extensions_ready() end
	T.list[#T.list + 1] = u
	if starting_state and starting_state ~= "sleep" and speed and speed > 0 then f:launch(position, direction or V3(1, 0, 0), speed, target) end
	return u
end
local ground = { thing = "ground" }
local function step_projectile(u, dt, t)
	local f, e = u.flight, u.damage_ext
	if f.flying and t >= f.hit_at then
		f.flying = false
		local tgt = f.aim
		local o = f.owner
		u.pos = f.lands and tgt and tgt.pos and V3(tgt.pos.x, tgt.pos.y, 0) or f.land_pos
		POSITION_LOOKUP[u] = u.pos
		if f.lands and tgt and HEALTH_ALIVE[tgt] and tgt.breed and tgt.minion then
			local zone = D.zones(tgt.breed).body
			if o and o.skill and D.zones(tgt.breed).weak and math.random() < o.skill.ranged_weakspot * 0.8 then zone = D.zones(tgt.breed).weak end
			local r = e:on_impact(u.pos, tgt, D.actor(tgt, zone), f.dir, V3(0, 0, 1), f.speed, nil, true)
			-- penetrating projectiles carry on into whatever stands behind
			local n = 0
			while r == "continue_straight" and n < 8 and not f.gone do
				local best, bd = nil, 6
				for i = 1, #W.enemies do local q = W.enemies[i] if HEALTH_ALIVE[q] and not e:hit_units()[q] then local d = Vector3.distance(q.pos, u.pos) if d < bd and abs(q.pos.y - u.pos.y) < 1.2 then best, bd = q, d end end end
				if not best then break end
				u.pos = V3(best.pos.x, best.pos.y, 0) POSITION_LOOKUP[u] = u.pos
				r = e:on_impact(u.pos, best, D.actor(best, D.zones(best.breed).body), f.dir, V3(0, 0, 1), f.speed)
				n = n + 1
			end
		else
			e:on_impact(u.pos, ground, nil, f.dir, V3(0, 0, 1), f.speed)
		end
	end
	if not f.flying and u.projectile.deployable and not u.deployed and u.age and u.age > 0.3 then u.deployed = true if T.deploy and T.deploy(u) then return true end end
	if f.stuck and f.stuck.pos and ALIVE[f.stuck] then u.pos = f.stuck.pos POSITION_LOOKUP[u] = u.pos end
	if not f.gone then e:fixed_update(u, dt, t) end
	if not f.gone and e.post_update then e:post_update(u, dt, t) end
	u.age = (u.age or 0) + dt
	return f.gone or u.age > 40 or (not f.flying and not f.stuck and u.age > 14)
end

---------------------------------------------------------------- burning, toxic or healing ground: the template's own buffs on whoever stands in it
function T.spawn_liquid(position, template, flow, source, max_liquid, _, source_item, side)
	-- so many hexagons of so many metres, filled from the middle outwards; how fast follows from the template's pressure (worked out from liquid_area_extension.lua)
	local cells, wide = max_liquid or template.max_liquid or 40, template.cell_size or 1
	local size = max(3, cells * 0.866 * wide * wide)
	local u = { pos = V3(position.x, position.y, 0), thing = "liquid", tpl = template, source = source, item = source_item, born = W.t, radius = sqrt(size / math.pi), ends = W.t + (template.life_time or 15), inside = {} }
	u.fills = max(0.3, sqrt(cells / 3) * 7.2 / ((template.start_pressure or 40) + (template.end_pressure or 10)))
	if FL.on then u.rank, u.n = FL.pool(position.x, position.y, size) end
	u.from_player = source and source.player ~= nil
	u.everybody = template.buff_target_side_relation == nil     -- without a side in its template a pool spares nobody: gunmen's fire burns the horde as well
	ALIVE[u], POSITION_LOOKUP[u] = true, u.pos
	T.list[#T.list + 1] = u
	return u
end
-- is this place in it by now?
function T.in_pool(l, p, t)
	if l.cleared then for i = 1, #l.cleared do local c = l.cleared[i] if (p.x - c.x) ^ 2 + (p.y - c.y) ^ 2 < c.r2 then return false end end end
	local share = min(1, ((t - l.born + 0.05) / l.fills) ^ 2)
	if l.rank then local k = l.rank[FL.cell(p.x, p.y) or -1] return k ~= nil and k <= max(1, share * l.n) end
	local dx, dy = p.x - l.pos.x, p.y - l.pos.y
	return dx * dx + dy * dy <= l.radius * l.radius * share
end
local function liquid_buff(l, e, is_player, t)
	local tpl = l.tpl
	local name = tpl.in_liquid_buff_template_name
	if type(name) == "table" then name = name.default or name[1] end
	if not name then return end
	local be = ScriptUnit.has_extension(e, "buff_system")
	if be and be:is_valid_target(name) and not (tpl.forbidden_keyword and be:has_keyword(tpl.forbidden_keyword)) then
		local _, id = be:add_externally_controlled_buff(name, t, "owner_unit", l.source, "source_item", l.item)
		return id
	end
end
local function step_liquid(l, dt, t)
	if t >= l.ends then
		for e, id in pairs(l.inside) do if ALIVE[e] and id ~= true then ScriptUnit.extension(e, "buff_system"):remove_externally_controlled_buff(id) end end
		return true
	end
	if t < (l.next or 0) then return end
	l.next = t + 0.2
	local function visit(e, is_player)
		local within = HEALTH_ALIVE[e] and T.in_pool(l, e.pos, t)
		local had = l.inside[e]
		if within and not had then l.inside[e] = liquid_buff(l, e, is_player, t) or true
		elseif had and not within then
			l.inside[e] = nil
			local leave = l.tpl.leaving_liquid_buff_template_name
			if ALIVE[e] and had ~= true then ScriptUnit.extension(e, "buff_system"):remove_externally_controlled_buff(had) end
			if leave and HEALTH_ALIVE[e] then ScriptUnit.extension(e, "buff_system"):add_internally_controlled_buff(leave, t, "owner_unit", l.source) end
		end
	end
	if l.from_player or l.everybody then for i = 1, #W.enemies do local e = W.enemies[i] if l.inside[e] or not e.companion and abs(e.pos.x - l.pos.x) < 25 then visit(e, false) end end end
	if not l.from_player or l.everybody then for i = 1, #W.players do visit(W.players[i], true) end end
end

---------------------------------------------------------------- hooks into the game's spawner of networked units
local spawn_minion_unit = W.spawn_unit
function W.spawn_network_unit(self, unit_name, template, position, rotation, material, ...)
	if template == "item_projectile" or template == "item_deployable_side_relation_projectile" then return T.spawn_projectile(position, rotation, ...), 0 end
	if template == "liquid_area" then return T.spawn_liquid(position, ...), 0 end
	local d = ...
	if type(d) == "table" and d.breed and d.side_id then return W.spawn_unit(self, unit_name, template, position, rotation, material, ...) end
	if T.special and T.special[template] then local u = T.special[template](position, rotation, ...) return u, u end
	missing("unit:" .. tostring(template))
	local prop = { pos = position, prop = true }
	ALIVE[prop], POSITION_LOOKUP[prop] = true, position
	return prop, 0
end
function T.update(dt, t)
	local L = T.list
	local n = #L
	local k = 0
	for i = 1, n do
		local u = L[i]
		local done
		if u.thing == "projectile" then done = step_projectile(u, dt, t) elseif u.thing == "liquid" then done = step_liquid(u, dt, t) elseif u.step then done = u:step(dt, t) end
		if done then
			if u.damage_ext then u.damage_ext:delete() W.entities.ProjectileUnitLocomotionExtension[u] = nil end
			ALIVE[u], POSITION_LOOKUP[u] = nil, nil
			ScriptUnit.remove_unit(u)
		else k = k + 1 L[k] = u end
	end
	for i = n, k + 1, -1 do if i > #L then break end end
	-- keep things added while updating
	local extra = #L
	for i = n + 1, extra do k = k + 1 L[k] = L[i] end
	for i = extra, k + 1, -1 do L[i] = nil end
	W.weapon_system:pre_update(EMPTY_TABLE, dt, t)
	W.weapon_system:update(EMPTY_TABLE, dt, t)
end
function T.reset()
	T.list = {}
	W.entities = { ProjectileUnitLocomotionExtension = {} }
	for k in pairs(COVERAGE) do COVERAGE[k] = nil end
	local WS = require("scripts/extension_systems/weapon/weapon_system")
	W.weapon_system = WS:new({ name = "weapon_system" })
	W.systems.weapon_system = W.weapon_system
	-- an explosion that clears pools takes out what lies within its reach, of the kinds it clears, and no more (LiquidAreaExtension.externally_clear_liquid)
	W.systems.liquid_area_system = P.inert("liquid_area_system", { externally_clear_liquid = function (_, pos, r, _, side, _, kinds)
		local n = 0
		for i = 1, #T.list do
			local l = T.list[i]
			if side and l.thing == "liquid" and not l.from_player and (not kinds or kinds[l.tpl.liquid_type]) then
				local dx, dy = l.pos.x - pos.x, l.pos.y - pos.y
				if dx * dx + dy * dy < (r + l.radius) ^ 2 then l.cleared = l.cleared or {} l.cleared[#l.cleared + 1] = { x = pos.x, y = pos.y, r2 = r * r } n = n + 1 end
			end
		end
		return n
	end, traverse_logic = function () return nil end, is_position_in_liquid = function (_, p)
		for i = 1, #T.list do local l = T.list[i] if l.thing == "liquid" and T.in_pool(l, p, W.t) then return true end end
		return false
	end })
end
