-- Stage 1 only: four interchangeable fighters with a flat kill budget. Used to test the spawner by itself.
local V3 = Vector3
local min, max, abs, sqrt = math.min, math.max, math.abs, math.sqrt
local mt = { requires_help = false }
function W.add_players(spec)
	W.player_objs = {}
	for i = 1, 4 do
		local u = { pos = V3(2, (i - 2.5) * 2, 0), index = i, name = "p" .. i }
		u.player = { player_unit = u, slot = function () return i end, is_human_controlled = function () return true end, account_id = function () return "a" .. i end }
		W.player_objs[i], W.players[i] = u.player, u
		ALIVE[u], HEALTH_ALIVE[u], POSITION_LOOKUP[u] = true, true, u.pos
		local comp = { character_state = { state_name = "walking" }, locomotion = { parent_unit = nil, position = u.pos }, disabled_character_state = { is_disabled = false, disabling_type = "none" } }
		ScriptUnit.set_extension(u, "unit_data_system", { read_component = function (_, n) return comp[n] or {} end, breed = function () return { name = "human", tags = {} } end, breed_name = function () return "human" end })
		ScriptUnit.set_extension(u, "health_system", { num_wounds = function () return 1 end, is_alive = function () return true end, current_health_percent = function () return 1 end })
		ScriptUnit.set_extension(u, "buff_system", { has_keyword = function () return false end, add_internally_controlled_buff = NOP })
		ScriptUnit.set_extension(u, "coherency_system", { num_units_in_coherency = function () return 4 end })
		ScriptUnit.set_extension(u, "navigation_system", { latest_position_on_nav_mesh = function () return u.pos end, move_medium = function () return "ground" end })
		ScriptUnit.set_extension(u, "locomotion_system", { move_medium = function () return "ground" end, current_velocity = function () return V3(0, 0, 0) end })
		W.side_system:on_add_extension("world", u, "SideExtension", { side_id = 1, is_player_unit = true, is_human_unit = true, breed = { tags = {} } })
		ScriptUnit.extension(u, "side_system").update_registered = true
	end
	Managers.player = { players = function () return W.player_objs end, human_players = function () return W.player_objs end }
end
function W.run_lite(maxt)
	local cfg = W.cfg
	local dt = cfg.dt
	W.dt = dt
	local x, L = 2, W.level.length
	local st = Managers.state
	local trace = {}
	while W.t < maxt do
		W.t = W.t + dt
		W.step_spawner(dt)
		-- enemies wake up, close in, get killed
		local e, near, threat = W.enemies, 0, 0
		local budget = cfg.team_dps * dt
		local target, best, bd = nil, 1e9, 0
		for i = 1, #e do
			local u = e[i]
			if HEALTH_ALIVE[u] then
				local p = u.pos
				local d = abs(p.x - x)
				local pc = u.bb.perception
				if u.perception.alert_at and W.t >= u.perception.alert_at then u.perception:alert(u.perception.alert_target) u.perception.alert_at = nil end
				u.perception:tick_alert(d)
				if pc.aggro_state ~= "aggroed" then
					if d < cfg.aggro_range and W.visible_between(p.x, x) or d < 6 then u.perception:alert(W.players[1]) end
				else
					near = near + 1
					local ranged = u.breed.ranged
					local stop = ranged and 14 or 2
					if d > stop then
						local sp = (u.breed.run_speed or 4) * dt
						p.x = p.x + (p.x > x and -1 or 1) * min(sp, d - stop)
					end
					if d < (ranged and 25 or 6) then
						threat = threat + (u.breed.challenge_rating or 1)
						if d < best then best, target = d, u end
						u.close = true
					else u.close = false end
				end
			end
		end
		if threat > 0 then
			local n = 0
			for i = 1, #e do
				local u = e[i]
				if budget <= 0 then break end
				if HEALTH_ALIVE[u] and u.close then
					local h = u.health
					local give = min(budget, h:current_health())
					h:add_damage(give, 0)
					budget = budget - give
					if h:current_health() <= 0.01 then W.kill(u) end
				end
			end
		end
		W.sweep()
		-- progress
		local arena = W.arenas[W.next_arena]
		if W.arena then
			if W.update_arena(dt, threat < cfg.work_threat) then W.next_arena = W.next_arena + 1 end
		elseif threat < cfg.hold_threat then
			local sp = cfg.travel_speed * dt
			x = min(L, x + sp)
			if arena and x >= arena.x then x = arena.x W.start_arena(arena) end
		end
		for i = 1, 4 do local u = W.players[i] u.pos.x = max(0, x - (i - 1) * 1.5) end
		W.combat_vector_x = min(L, x + 30)
		if x >= L - 3 and not W.arena and near == 0 then break end
	end
	return W.t
end
