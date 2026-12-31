-- Who stands where round a player, who has to wait, and who may strike. All of it is the game's own: the slot system places the enemies, the
-- behaviour trees say what each attack needs, and the utility considerations weigh it (distance, line of sight, how fast the target gets away).
-- What is answered here is only what the engine knows: where there is floor (a corridor, and the walls at the back of whoever has found a good
-- spot) and how walkers keep out of each other's way.
SL = {}
local SL = SL
local V3 = Vector3
local sqrt, abs, max, min, floor, atan2, random, pi = math.sqrt, math.abs, math.max, math.min, math.floor, math.atan2, math.random, math.pi
SL.RATE = 3                                                  -- updates per step of 0.05 s: the game does one a frame, about sixty a second
local function turn(a) return (a + pi) % (2 * pi) - pi end
-- can one walk from a to b? Only the last step up to a player matters: with a wall at his back nobody gets there from behind
function SL.walkable(a, b)
	local P = W.players
	for i = 1, #P do
		local p = P[i]
		if not p.gone and p.arc and p.arc < 3 then
			local dx, dy = b.x - p.pos.x, b.y - p.pos.y
			if dx * dx + dy * dy < 2 and abs(turn(atan2(a.y - p.pos.y, a.x - p.pos.x) - p.arc_dir)) > p.arc then return false end
		end
	end
	return true
end
local old_ray = GwNavQueries.raycango
GwNavQueries.raycango = function (world, a, b, ...) if a and b and W.players and not SL.walkable(a, b) then return false end return old_ray(world, a, b, ...) end
local System = require("scripts/extension_systems/slot/slot_system")
local Utility = require("scripts/extension_systems/behavior/utilities/utility")
local AttackIntensity = require("scripts/utilities/attack_intensity")
local Actions = require("scripts/settings/breed/breed_actions")

---------------------------------------------------------------- the slot system
local sys, world
local function fresh()
	world = W.enemies                                        -- a new mission has a new list
	sys = System:new({ name = "slot_system" })
	sys._traverse_logic, sys._nav_tag_cost_table = {}, {}
	sys._next_slot_sound_update = math.huge                  -- shouts about being surrounded are for the ears
	W.systems.slot_system = sys
	SL.system = sys
end
local function player(u)
	if not u.gone and not u.has_slots then
		u.has_slots = true
		u.slots = sys:on_add_extension("world", u, "SlotExtension", {})
		sys:register_extension_update(u, "SlotExtension", u.slots)
		if u.ai_ext then u.ai_ext._slot_extension = u.slots end      -- how many are at him eases the limit on attacks
	elseif u.gone and u.has_slots then
		u.has_slots = nil
		sys:on_remove_extension(u, "SlotExtension")
		u.slots = { num_occupied_slots = 0 }
		ScriptUnit.set_extension(u, "slot_system", u.slots)
		if u.ai_ext then u.ai_ext._slot_extension = u.slots end
	end
end
local Nav = {}
function Nav.move_to(n, p) n.unit.dest = p end
function Nav.destination(n) return n.unit.dest or n.unit.pos end
function SL.enemy(e)                                         -- from the moment it is after somebody
	if e.slotted ~= nil then return e.slotted end
	e.slotted = e.breed.slot_template ~= nil
	if not e.slotted then return false end
	e.nav = setmetatable({ unit = e }, { __index = function (_, k) return Nav[k] or W.nav_ext[k] end })
	ScriptUnit.set_extension(e, "navigation_system", e.nav)
	e.slot_ext = sys:on_add_extension("world", e, "SlotUserExtension", { breed = e.breed })
	sys:register_extension_update(e, "SlotUserExtension", e.slot_ext)
	return true
end
function SL.drop(e) if e.slotted and world == W.enemies then e.slotted = false sys:on_remove_extension(e, "SlotUserExtension") end end
function SL.detach(e) if e.slotted then sys:detach_user_unit(e) e.dest = nil end end
function SL.search(e, on) if e.slotted then sys:do_slot_search(e, on or false) end end
function SL.lock(e, on) if e.slotted then sys:set_release_slot_lock(e, on) end end
function SL.update(dt, t)
	if world ~= W.enemies then fresh() end
	for i = 1, #W.players do player(W.players[i]) end
	for _ = 1, SL.RATE do sys:physics_async_update(nil, dt / SL.RATE, t) end
end

---------------------------------------------------------------- what an attack needs, from the behaviour trees
local Trees
local needs_of = {}
local function walk_tree(node, out, choice)
	if type(node) ~= "table" then return end
	local kind = node[1]
	local a = node.action_data
	local known = node.name and out[node.name]
	if a and node.name and type(kind) == "string" and kind:find("Attack") and (not known or choice and not known.choice) then
		out[node.name] = { condition = node.condition, kind = node.condition_args and node.condition_args.attack_type, choice = choice }
	end
	for i = 2, #node do walk_tree(node[i], out, type(kind) == "string" and kind:find("Utility") and true or false) end
end
function SL.needs(breed)                                     -- attack name -> { condition, kind of attack, picked by utility? }
	local n = needs_of[breed.name]
	if n then return n end
	Trees = Trees or require("scripts/extension_systems/behavior/trees/behavior_trees")
	n = {}
	walk_tree(Trees[breed.behavior_tree_name or breed.name], n, false)
	needs_of[breed.name] = n
	return n
end
local choosers = {}
function SL.chooses(e)                                       -- does its behaviour tree weigh its attacks at all?
	local b = e.breed
	local c = choosers[b.name]
	if c == nil then
		c = false
		if e.kind ~= "captain" then                            -- their weapons come and go with their phases
			local needs = SL.needs(b)
			for _, list in ipairs({ e.moves.stand, e.moves.move }) do for i = 1, #list do local w = needs[list[i].name] if w and w.choice and list[i].a.considerations and list[i].a.utility_weight then c = true end end end
		end
		choosers[b.name] = c
	end
	return c
end
-- the attack an enemy picks now, or nil: go on walking, or stand and wait. As in the game's random utility node every action that is allowed
-- counts with its utility, following and idling included
local NO_DATA = { last_time = -math.huge, last_done_time = -math.huge }
local done_of = setmetatable({}, { __mode = "k" })
local cand, score = {}, {}
local function utility(a, e, t, name)
	local d = done_of[e]
	return Utility.get_action_utility(a, e.bb, t, d and d[name] or NO_DATA)
end
function SL.speed_away(e, tg)                                -- metres a second at which the target gets away from it
	local v = tg.loc and tg.loc.velocity_current
	if not v then return 0 end
	local dx, dy = tg.pos.x - e.pos.x, tg.pos.y - e.pos.y
	return (dx * v.x + dy * v.y) / max(1e-3, sqrt(dx * dx + dy * dy))
end
function SL.pick(e, t)
	local bb, tg = e.bb, e.target
	local slot = bb.slot
	local needs = SL.needs(e.breed)
	local n, total = 0, 0
	for pass = 1, 2 do
		local list = pass == 1 and e.moves.stand or e.moves.move
		for i = 1, #list do
			local m = list[i]
			local w = needs[m.name]
			local a = m.a
			if a.considerations and a.utility_weight and w and w.choice and (not m.filter or m.filter == e.melee_set) then
				local ok = true
				if w.condition == "moving_attack_allowed" then ok = slot.has_slot and not slot.has_ghost_slot and (e.speed_now or 0) > 0.1 end
				if ok then
					local s = utility(a, e, t, m.name)
					if s > 0 and (not w.kind or AttackIntensity.minion_can_attack(e, w.kind, tg)) then n = n + 1 cand[n], score[n] = m, s total = total + s end
				end
			end
		end
	end
	if n == 0 then return nil end
	local A = Actions[e.breed.name]
	local f, idle = A.follow, A.combat_idle
	local rest = f and f.considerations and f.utility_weight and utility(f, e, t, "follow") or 0
	if slot.is_waiting_on_slot and (e.speed_now or 0) < 0.1 and idle and idle.considerations and idle.utility_weight then rest = rest + utility(idle, e, t, "combat_idle") end
	local r = random() * (total + rest)
	for i = 1, n do r = r - score[i] if r <= 0 then return cand[i] end end
	return nil
end
function SL.did(e, name, t)                                  -- some attacks ask how long ago they were used
	local d = done_of[e]
	if not d then d = {} done_of[e] = d end
	local x = d[name]
	if not x then x = {} d[name] = x end
	x.last_time, x.last_done_time = t, t
end

---------------------------------------------------------------- walking there
local GAITS = {}
local function gait(breed)                                   -- the breed's two ways of following: in a melee, and on the way to it
	local g = GAITS[breed.name]
	if g then return g end
	local A = Actions[breed.name] or {}
	local function of(f)
		if not f then return nil end
		local w = f.walk_speed
		if f.walk_speeds then local s, n = 0, 0 for _, v in pairs(f.walk_speeds) do if type(v) == "number" then s, n = s + v, n + 1 end end if n > 0 then w = s / n end end
		return { run = f.move_speed or breed.run_speed or 4, walk = w or breed.walk_speed or 2, enter = f.enter_walk_distance, leave = f.leave_walk_distance or f.enter_walk_distance }
	end
	g = { melee = of(A.follow) or of(A.assault_follow), far = of(A.assault_follow) or of(A.follow) }
	GAITS[breed.name] = g
	return g
end
function SL.pace(e, to, d)                                   -- near its place an enemy walks, further off it runs
	local own = e.breed.run_speed or 4
	if e.speed ~= own then return e.speed end                -- somebody has set it
	local g = gait(e.breed)
	g = e.range == "melee" and g.melee or g.far
	if not g then return own end
	if not g.enter then return g.run end
	local dx, dy = to.x - e.pos.x, to.y - e.pos.y
	local left = sqrt(dx * dx + dy * dy)
	if e.walks then if left > g.leave and d > g.leave then e.walks = false end elseif left < g.enter and d < g.enter then e.walks = true end
	return e.walks and g.walk or g.run
end
-- Breeds that avoid each other do not walk through one another. The game's steering looks ahead; here those who overlap are pushed apart, no
-- faster than they walk, and whoever stands or strikes is left where he is
local cells, used = {}, {}
function SL.apart(dt)
	for i = 1, #used do local c = cells[used[i]] for j = #c, 1, -1 do c[j] = nil end used[i] = nil end
	local E1 = W.enemies
	for i = 1, #E1 do
		local e = E1[i]
		if HEALTH_ALIVE[e] and e.breed.use_avoidance and e.slotted then
			local k = floor(e.pos.x / 1.5)
			local c = cells[k]
			if not c then c = {} cells[k] = c end
			if #c == 0 then used[#used + 1] = k end
			c[#c + 1] = e
		end
	end
	for u = 1, #used do
		local k = used[u]
		local c = cells[k]
		for i = 1, #c do
			local a = c[i]
			for side = 0, 1 do
				local o = cells[k + side]
				if o then
					for j = side == 0 and i + 1 or 1, #o do
						local b = o[j]
						local dx, dy = b.pos.x - a.pos.x, b.pos.y - a.pos.y
						local r = a.size + b.size
						local d2 = dx * dx + dy * dy
						if d2 < r * r then
							local ma, mb = (a.speed_now or 0) > 0.1 and not a.attack, (b.speed_now or 0) > 0.1 and not b.attack
							if ma or mb then
								local d = sqrt(d2)
								if d < 1e-3 then dx, dy, d = random() - 0.5, random() - 0.5, 0.5 end
								local s = min((r - d) * 0.5, 2 * dt)
								local x, y = dx / d * s, dy / d * s
								if ma then FL.put(a.pos, a.pos.x - x, a.pos.y - y, 13.5) end
								if mb then FL.put(b.pos, b.pos.x + x, b.pos.y + y, 13.5) end
							end
						end
					end
				end
			end
		end
	end
end
