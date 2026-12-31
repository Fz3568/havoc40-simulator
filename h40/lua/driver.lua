-- Runs the game's own weapon and ability actions from simulated button presses. The engine's physics questions (what does this
-- sweep touch, what does this ray hit) are answered here from the simulated positions and the agent's aim.
local V3 = Vector3
D = {}
local D = D
local sqrt, abs, min, max, atan2, floor, cos, sin, pi = math.sqrt, math.abs, math.min, math.max, math.atan2, math.floor, math.cos, math.sin, math.pi
D.dt = 0.05

---------------------------------------------------------------- actors: a unit plus the body part that is hit
local actor_cache = setmetatable({}, { __mode = "k" })
local function actor(u, zone)
	local c = actor_cache[u]
	if not c then c = {} actor_cache[u] = c end
	local a = c[zone]
	if not a then a = { unit = u, zone = zone, hz = { name = zone, actors = { zone } } } c[zone] = a end
	return a
end
D.actor = actor
Actor = setmetatable({ unit = function (a) return a and a.unit end, node = function () return 1 end, position = function (a) return a.unit.pos end, set_collision_enabled = NOP, set_scene_query_enabled = NOP, is_static = function () return false end }, { __index = PROXY("Actor") })
rawset(_G, "ACTOR_OF", function (u, name) return actor(u, type(name) == "string" and name or "torso") end)
Unit.box = function () return nil, V3(0.4, 0.4, 0.9) end
Unit.animation_find_variable = function () return nil end
Unit.num_actors = function () return 1 end
local HitZone = require("scripts/utilities/attack/hit_zone")
HitZone.actor_index = function (_, a) return a and a.zone end
HitZone.get_actor_names = function (_, z) return { z } end
local old_md = W.make_minion_unit_data
W.make_minion_unit_data = function (u, breed)
	local e = old_md(u, breed)
	e.hit_zone = function (_, a) return a and a.hz end
	e.hit_zone_actors = function (_, z) return { z } end
	return e
end

---------------------------------------------------------------- body parts: which zones exist on a breed and which one is the weak spot
local zones_of = {}
function D.zones(breed)
	local z = zones_of[breed.name]
	if z then return z end
	local has, weak = {}, nil
	for _, h in ipairs(breed.hit_zones or {}) do has[h.name] = true end
	local wt = breed.hit_zone_weakspot_types
	if wt then
		if wt.head and has.head then weak = "head" else for name in pairs(wt) do if has[name] and (not weak or name < weak) then weak = name end end end
	end
	z = { weak = weak, body = has.torso and "torso" or has.center_mass and "center_mass" or next(has) or "torso", limb = has.upper_left_leg and "upper_left_leg" or nil, shield = has.shield and "shield" or nil }
	zones_of[breed.name] = z
	return z
end
-- the part a player's hit lands on: the one aimed at with the agent's precision, otherwise the body
local function pick_zone(u, target, melee, first)
	local z = D.zones(target.breed)
	local r = math.random()
	local p = melee and u.skill.melee_weakspot or u.skill.ranged_weakspot
	if not first then p = p * u.skill.cleave_weakspot end
	if target.staggered_until and target.staggered_until > W.t then p = min(0.97, p * 1.15) end
	if z.weak and r < p then return z.weak end
	if z.shield and not (target.staggered_until and target.staggered_until > W.t) and r > 1 - u.skill.hits_shield then return "shield" end
	if z.limb and r > 0.9 then return z.limb end
	return z.body
end
D.pick_zone = pick_zone

---------------------------------------------------------------- melee sweeps
SETMOD("scripts/extension_systems/weapon/actions/utilities/sweep_spline_exported", { new = function () return { position_and_rotation = function (_, _, p, r) return p, r end, delete = NOP } end })
PhysicsWorld.start_reusing_sweep_tables, PhysicsWorld.stop_reusing_sweep_tables = NOP, NOP
local Sweep = require("scripts/extension_systems/weapon/actions/action_sweep")
-- Swings are the game's own: every melee action names a file with the path its blade takes, frame by frame, seen from the eyes of whoever swings
-- (content/characters/player/.../animations). Along it goes a box as long, wide and high as the weapon. Here the box is a row of points, and an enemy
-- an upright cylinder as tall as his breed.
D.STEP_IN = 0.7                                              -- one steps towards the enemy one aims at while swinging; the others are hit from where one stands
local Heights = require("scripts/settings/breed/breed_settings").base_player_body_size_heights
local WTS = require("scripts/settings/equipment/weapon_templates/weapon_templates")
function D.eye(u) return u.breed and u.breed.name == "ogryn" and Heights.ogryn_sized or Heights.human_sized end
local PITCH = pi / 36                                        -- how far one looks up or down, in steps of 5 degrees
local blades = {}
-- one swing (or one of its two blades): { n points in the order they pass: x to the right, y ahead, z above the floor, thickness }, and how far it reaches
local function blade(tpl, a, index, step, eye)
	local of = blades[a]
	if not of then of = {} blades[a] = of end
	local key = index * 1000 + step * 10 + (eye > 1.9 and 1 or 0)
	local s = of[key]
	if s then return s end
	s = { n = 0, x = {}, y = {}, z = {}, far = 0 }
	of[key] = s
	local sw = a.sweeps and a.sweeps[index]
	if not sw then return s end
	local box = a.weapon_box or tpl.weapon_box
	local round = a.use_sphere_sweep
	local long = round and 0 or 2 * box[3] * (a.range_mod or 1)
	s.thick = round and a.sphere_radius or (box[1] * (a.width_mod or 1) + box[2] * (a.height_mod or 1)) / 2
	local off = sw.anchor_point_offset or { 0, 0, 0 }
	local cp, sp = cos(step * PITCH), sin(step * PITCH)
	local M, times = require(sw.matrices_data_location), {}
	for t in pairs(M) do if t >= (a.damage_window_start or 0) - 0.009 and t <= (a.damage_window_end or 9) + 0.009 then times[#times + 1] = t end end
	table.sort(times)
	local parts = round and 0 or max(1, math.ceil(long / 0.2))
	local function add(m, o, k)                              -- k: between this frame and the one before
		for i = 0, parts do
			local l = parts > 0 and long * i / parts or 0
			local function at(c) local here = m[12 + c] + m[8 + c] * l if o then here = here * (1 - k) + (o[12 + c] + o[8 + c] * l) * k end return here + off[c] end
			local x, y, z = at(1), at(2), at(3)
			y, z = y * cp - z * sp, y * sp + z * cp + eye
			if z > 0 then
				local j = s.n + 1
				s.n, s.x[j], s.y[j], s.z[j] = j, x, y, z
				s.far = max(s.far, sqrt(x * x + y * y))
			end
		end
	end
	for i = 1, #times do if i > 1 then add(M[times[i]], M[times[i - 1]], 0.5) end add(M[times[i]]) end
	return s
end
local wide = {}
local function body(b)                                       -- half the width of somebody one swings at
	local r = wide[b.name]
	if not r then r = b.half_extent_right and (b.half_extent_right + (b.half_extent_forward or b.half_extent_right)) / 2 or b.tags.monster and 0.7 or b.tags.ogryn and 0.5 or 0.25 wide[b.name] = r end
	return r
end
local function touch(s, x, y, r, tall)                       -- which point of the swing touches somebody at x, y first
	r = r + s.thick
	local r2, X, Y, Z = r * r, s.x, s.y, s.z
	for i = 1, s.n do local dx, dy = X[i] - x, Y[i] - y if dx * dx + dy * dy <= r2 and Z[i] <= tall then return i end end
end
local function look_step(u, aim)                             -- eyes on the upper body of the enemy one aims at
	local d = aim and sqrt((aim.pos.x - u.pos.x) ^ 2 + (aim.pos.y - u.pos.y) ^ 2) or 2
	return floor(atan2((aim and aim.breed.base_height or 1.7) * 0.8 - D.eye(u), max(d, 1)) / PITCH + 0.5)
end
-- how far a weapon's ordinary attacks reach, for whoever has to judge when to swing
local reaches = {}
function D.blade_reach(u)
	local name = u.build.melee.template
	local r = reaches[name]
	if not r then
		local tpl, sum, k = WTS[name], 0, 0
		for id, a in pairs(tpl.actions) do if a.kind == "sweep" and a.sweeps and (id:find("light") or id:find("heavy")) and not id:find("push") then sum, k = sum + blade(tpl, a, 1, -2, D.eye(u)).far, k + 1 end end
		r = k > 0 and sum / k or 3
		reaches[name] = r
	end
	return r
end
D.blade, D.touch, D.body = blade, touch, body
local function sweep_hits(self, a)
	local u = self._player_unit
	local index = self.h40_blade or 1
	local start = self._weapon_action_component.start_t
	if u.sweep_action ~= self or u.sweep_t ~= start then u.sweep_action, u.sweep_t, u.swept = self, start, {} end
	if u.swept[index] then return EMPTY_TABLE, 0 end
	u.swept[index] = true
	local out, n = {}, 0
	local px, py, fx, fy = u.pos.x, u.pos.y, u.face_x or 1, u.face_y or 0
	local aim = u.target and u.target.breed and u.target or nil
	local s = blade(self._weapon_template, a, index, look_step(u, aim), D.eye(u))
	for i = 1, #W.enemies do
		local e = W.enemies[i]
		if HEALTH_ALIVE[e] then
			local dx, dy = e.pos.x - px, e.pos.y - py
			local d, r = sqrt(dx * dx + dy * dy), body(e.breed)
			if d - r - s.thick <= s.far + (e == aim and D.STEP_IN or 0) then
				local ahead, right = dx * fx + dy * fy, dx * fy - dy * fx
				local tall = e.breed.base_height or 1.7
				local at = touch(s, right, ahead, r, tall)
				if not at and e == aim and d > 1 then local k = max(1, d - D.STEP_IN) / d at = touch(s, right * k, ahead * k, r, tall) end
				if at then n = n + 1 out[n] = { unit = e, at = at, d = d } end
			end
		end
	end
	if n == 0 then return out, 0 end
	if u.skill.melee_whiff > 0 and math.random() < u.skill.melee_whiff then return out, 0 end
	table.sort(out, function (p, q) if p.at ~= q.at then return p.at < q.at end return p.unit.id < q.unit.id end)
	for i = 1, n do
		local h = out[i]
		h.actor = actor(h.unit, pick_zone(u, h.unit, true, h.unit == aim))
		h.position, h.normal, h.distance = h.unit.pos, V3(0, 0, 1), h.d
	end
	return out, n
end
Sweep._run_sweeps = function (self, _, _, _, _, a) return sweep_hits(self, a) end
Sweep._run_sphere_sweeps = function (self, _, _, a) return sweep_hits(self, a) end
do                                                           -- two blades in one swing: the game asks for each by its number
	local overlap = Sweep._do_overlap
	Sweep._do_overlap = function (self, t, p0, r0, p1, r1, last, a, index) self.h40_blade = index return overlap(self, t, p0, r0, p1, r1, last, a, index) end
end

---------------------------------------------------------------- shots: rays and sphere sweeps
-- `direction` already carries the weapon's spread and recoil as the game computed them; the agent adds its own aiming error
-- and has chosen to aim at the weak spot or at the body
local function gauss() return sqrt(-2 * math.log(max(1e-9, math.random()))) * cos(2 * pi * math.random()) end
local function half_width(e) return e.breed.tags.monster and 1.1 or e.breed.tags.ogryn and 0.55 or 0.28 end
local function head_radius(e) return e.breed.tags.monster and 0.4 or e.breed.tags.ogryn and 0.22 or 0.14 end
local function ray_hits(u, max_distance, radius, direction)
	local t = u.target
	if not t or not HEALTH_ALIVE[t] then return EMPTY_TABLE end
	radius = radius or 0
	local px, py = u.pos.x, u.pos.y
	local dx, dy = t.pos.x - px, t.pos.y - py
	local d = max(0.5, sqrt(dx * dx + dy * dy))
	if t.masked and d > 7 then return EMPTY_TABLE end
	local ux, uy = dx / d, dy / d
	local yaw = direction and atan2(ux * direction.y - uy * direction.x, ux * direction.x + uy * direction.y) or 0
	local pitch = direction and math.asin(max(-1, min(1, direction.z))) or 0
	-- error of the hand is shared by all pellets of one shot
	if u.aim_shot_t ~= W.t then
		u.aim_shot_t = W.t
		local e = u.skill.aim_error * (t.speed_now and t.speed_now > 1 and 1.6 or 1)
		u.err_yaw, u.err_pitch, u.aims_weak = gauss() * e, gauss() * e, math.random() < u.skill.ranged_weakspot
	end
	yaw, pitch = yaw + u.err_yaw, pitch + u.err_pitch
	local ox, oz = yaw * d, pitch * d
	local z = D.zones(t.breed)
	local zone
	if u.aims_weak and z.weak then
		if sqrt(ox * ox + oz * oz) <= head_radius(t) + radius then zone = z.weak elseif abs(ox) <= half_width(t) + radius and oz < radius and oz > -1.5 then zone = z.body end
	elseif abs(ox) <= half_width(t) + radius and abs(oz) <= 0.75 + radius then zone = z.body end
	if zone and z.shield and not (t.staggered_until and t.staggered_until > W.t) and math.random() < u.skill.hits_shield then zone = "shield" end
	local out, n = {}, 0
	for i = 1, #W.enemies do
		local e = W.enemies[i]
		if HEALTH_ALIVE[e] then
			local ex, ey = e.pos.x - px, e.pos.y - py
			local along = ex * ux + ey * uy
			if along > 0 and along <= max_distance then
				local hit
				if e == t then hit = zone
				else
					local side = ey * ux - ex * uy - yaw * along
					if abs(side) <= half_width(e) + radius and pitch * along < 0.6 and pitch * along > -1.4 and W.view(u.pos, e.pos) then local ez = D.zones(e.breed) hit = ez.weak and math.random() < 0.12 and ez.weak or ez.body end
				end
				if hit then n = n + 1 out[n] = { unit = e, distance = along, zone = hit } end
			end
		end
	end
	table.sort(out, function (a, b) if a.distance ~= b.distance then return a.distance < b.distance end return a.unit.id < b.unit.id end)
	for i = 1, n do
		local h = out[i]
		h.actor, h.position, h.normal = actor(h.unit, h.zone), h.unit.pos, V3(0, 0, 1)
		h[1], h[2], h[3], h[4] = h.position, h.distance, h.normal, h.actor
	end
	return out
end
D.ray_hits = ray_hits
local HitScan = require("scripts/utilities/attack/hit_scan")
local world_ray = PhysicsWorld.raycast
HitScan.raycast = function (_, position, direction, max_distance) local u = D.acting if not u then return EMPTY_TABLE end return ray_hits(u, max_distance or 60, 0, direction) end
HitScan.sphere_sweep = function (_, position, direction, max_distance, _, _, _, radius) local u = D.acting if not u then return EMPTY_TABLE end return ray_hits(u, max_distance or 60, radius, direction) end

---------------------------------------------------------------- one frame of a player's own systems, in the game's order
function D.face(u, target)
	if target then
		local dx, dy = target.pos.x - u.pos.x, target.pos.y - u.pos.y
		local d = sqrt(dx * dx + dy * dy)
		if d > 1e-3 then u.face_x, u.face_y = dx / d, dy / d end
	end
	local fp = u.fp
	fp.position = V3(u.pos.x, u.pos.y, 1.6)
	fp.rotation = Quaternion.look(V3(u.face_x or 1, u.face_y or 0, 0))
	fp.previous_rotation = fp.rotation
end
function D.frame(u, dt, t)
	D.acting = u
	local frame = floor(t / dt + 0.5)
	local we, ab = u.weapon_ext, u.ability
	we:update_weapon_actions(frame)
	we:fixed_update(u, dt, t, frame)
	u.recoil:fixed_update(u, dt, t)
	u.suppression:fixed_update(u, dt, t)
	u.spread:fixed_update(u, dt, t)
	ab:update_ability_actions(frame)
	ab:fixed_update(u, dt, t, frame)
	u.talent:fixed_update(u, dt, t, frame)
	u.tough:update(EMPTY_TABLE, dt, t)
	u.health:fixed_update(u, dt, t)
	u.buffs:fixed_update(u, dt, t, frame)
	D.acting = nil
end
require("scripts/utilities/lag_compensation").rewind_miliseconds = function () return 0 end
require("scripts/utilities/lag_compensation").rewind_ms = function () return 0 end
Managers.input = P.inert("input_manager", { is_using_gamepad = function () return false end })

---------------------------------------------------------------- where the agent is aiming, for weapons that ask: ground targets, lock-on, lightning
local function ground_aim(max_range)
	local u = D.acting
	local t = u and u.target
	if not t or not ALIVE[t] then return false end
	local dx, dy = t.pos.x - u.pos.x, t.pos.y - u.pos.y
	local d = sqrt(dx * dx + dy * dy)
	local e = u.skill.aim_error * 1.5
	return true, V3(t.pos.x + (u.err_ground_x or 0) * e * d, t.pos.y + (u.err_ground_y or 0) * e * d, 0), d, V3(0, 0, 1), nil
end
require("scripts/extension_systems/weapon/actions/utilities/ballistic_raycast").cast = function () return ground_aim() end
local old_ray = PhysicsWorld.raycast
PhysicsWorld.raycast = function (w, from, dir, dist, mode, ...)
	if D.acting and dir.z and dir.z < -0.9 then return true, V3(from.x, from.y, 0), 1, V3(0, 0, 1), nil end      -- looking for the floor
	if D.acting and mode == "all" and D.acting.target and dir then return ray_hits(D.acting, dist or 60, 0, dir) end
	return old_ray(w, from, dir, dist, mode, ...)
end
PhysicsWorld.immediate_raycast = PhysicsWorld.raycast
function D.smart_targeting(u)                                -- what the crosshair is on
	local data = {}
	local box = Vector3Box(0, 0, 0)
	return P.inert("smart_targeting", {
		targeting_data = function ()
			local t = u.target
			if t and HEALTH_ALIVE[t] then
				local dx, dy = t.pos.x - u.pos.x, t.pos.y - u.pos.y
				box:store(t.pos)
				data.unit, data.distance, data.target_position, data.visible_target = t, sqrt(dx * dx + dy * dy), box, true
			else data.unit, data.distance, data.target_position, data.visible_target = nil, nil, nil, nil end
			return data
		end,
		assisted_hitscan_trajectory = function (_, _, _, rotation) return rotation end,
	})
end

---------------------------------------------------------------- flames
-- the game searches for targets with eight rays on every one of its 62 steps a second; at 20 steps a second that takes three goes each
do
	local Gas = require("scripts/extension_systems/weapon/actions/action_shoot_flamer_gas")
	local acquire, damage = Gas._acquire_targets, Gas._damage_targets
	Gas._acquire_targets = function (self, dt, t) acquire(self, dt, t) acquire(self, dt, t) return acquire(self, dt, t) end
	Gas._damage_targets = function (self, ...)
		local s = Managers.state.game_session
		local old = s.fixed_time_step
		s.fixed_time_step = 0.05 / 3
		local r = damage(self, ...)
		s.fixed_time_step = old
		return r
	end
end
-- a staff's blast without a valid spot on the ground goes off at the target, or a few steps ahead
do
	local Blast = require("scripts/extension_systems/weapon/actions/action_trigger_explosion")
	for _, name in ipairs({ "start", "fixed_update" }) do
		local old = Blast[name]
		if old then Blast[name] = function (self, ...)
			local c, u = self._action_module_position_finder_component, self._player_unit
			if c and not c.position then local tg = u.target c.position = tg and HEALTH_ALIVE[tg] and V3(tg.pos.x, tg.pos.y, 0) or V3(u.pos.x + (u.face_x or 1) * 5, u.pos.y + (u.face_y or 0) * 5, 0) end
			return old(self, ...)
		end end
	end
end
