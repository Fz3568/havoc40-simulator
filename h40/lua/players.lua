-- What can happen to a player: dodging, lunging and being stunned run on the game's own character-state classes; being
-- netted, pounced, grabbed, downed, killed and rescued follow the game's rules and use its buffs, health and wound code.
local V3 = Vector3
PL = {}
local PL = PL
local min, max, abs, sqrt, random = math.min, math.max, math.abs, math.sqrt, math.random
local PCC = require("scripts/settings/player_character/player_character_constants")
local Toughness = require("scripts/utilities/toughness/toughness")
local Interrupt = require("scripts/utilities/attack/interrupt")
local Interactions = require("scripts/settings/interaction/interaction_templates")
local Health = require("scripts/extension_systems/character_state_machine/character_states/utilities/health_state_transitions")
local Disruptive = require("scripts/extension_systems/character_state_machine/character_states/utilities/disruptive_state_transition")
local BuffSettings = require("scripts/settings/buff/buff_settings")
local TENSION = require("scripts/settings/difficulty/minion_difficulty_settings").tension_to_add
local ZERO = V3(0, 0, 0)
SETMOD("scripts/extension_systems/character_state_machine/character_states/utilities/crouch", setmetatable({}, { __index = function () return function () return false end end }))
SETMOD("scripts/extension_systems/character_state_machine/character_states/utilities/intoxicated_movement", { initialize_component = NOP, update = function (_, _, _, _, _, d, sp) return d, sp end })
local DIR = "scripts/extension_systems/character_state_machine/character_states/player_character_state_"
require(DIR .. "base")
CLASSES.PlayerCharacterStateBase._should_hang_on_ledge = function () return false end
CLASSES.PlayerCharacterStateBase._is_colliding_with_gameplay_collision_box = function () return false end
do local VG = require("scripts/utilities/player_voice_grunts") for k, v in pairs(VG) do if type(v) == "function" then VG[k] = NOP end end end
local STATE_NAMES = { "dodging", "lunging", "stunned" }

---------------------------------------------------------------- set-up
local function hook_toughness(u)                             -- toughness hits count as hits too
	local t = u.tough
	local add = t.add_damage
	t.add_damage = function (s, amount, ...) amount = (amount or 0) * (W.cfg.x_dmg or 1) u.tough_hit_t = W.t u.stat.toughness_taken = u.stat.toughness_taken + (amount or 0) return add(s, amount, ...) end
end
PL.stat_names = { "damage", "kills", "damage_taken", "toughness_taken", "hits_taken", "downed", "deaths", "revives", "rescues", "frees", "disabled", "dodges", "dodge_ok", "blocks", "abilities", "blitzes", "blitz_spent", "packs", "crate", "shots", "swings", "elites", "specials", "lesser", "monsters", "time_disabled", "time_down", "melee_damage", "ranged_damage", "other_damage", "heal" }
function PL.setup(u)
	local ud = u.ud
	u.inp = { get = function (_, k) if k == "move" then return u.move or ZERO end return u.hold and u.hold[k] or false end }
	ScriptUnit.set_extension(u, "input_system", u.inp)
	local AI = require("scripts/extension_systems/attack_intensity/player_unit_attack_intensity_extension")
	u.ai_ext = AI:new({}, u, {})
	ScriptUnit.set_extension(u, "attack_intensity_system", u.ai_ext)
	u.ai_ext:extensions_ready("world", u)
	u.incoming = {}
	u.stat = {}
	for _, k in ipairs(PL.stat_names) do u.stat[k] = 0 end
	u.down_log, u.taken_by = {}, {}
	local ctx = { world = "world", physics_world = "physics", nav_world = "nav", wwise_world = "wwise", unit = u, player = u.player, is_server = true, is_local_unit = false, unit_data = ud, player_character_constants = PCC, breed = u.breed, archetype = u.archetype, game_session = "session", game_object_id = u }
	for _, c in ipairs({ "movement_settings", "locomotion_steering", "locomotion", "movement_state", "first_person", "first_person_mode", "inair_state", "locomotion_force_rotation", "locomotion_force_translation", "ladder_character_state", "dodge_character_state", "lunge_character_state", "stunned_character_state", "weapon_action", "combat_ability_action", "grenade_ability_action", "sprint_character_state", "inventory", "character_state", "interaction", "interactee", "alternate_fire", "sway", "action_sweep", "minigame_character_state", "disabled_character_state" }) do ctx[c .. "_component"] = ud:write_component(c) end
	u.states = {}
	for _, n in ipairs(STATE_NAMES) do
		local C = require(DIR .. n)
		local s = C:new(ctx, n)
		if s.extensions_ready then s:extensions_ready("world", u) end
		if s.game_object_initialized then s:game_object_initialized("session", u) end
		u.states[n] = s
	end
	u.cs, u.mv, u.loc, u.steer = ud:write_component("character_state"), ud:write_component("movement_state"), ud:write_component("locomotion"), ud:write_component("locomotion_steering")
	u.cs.state_name = "walking"
	hook_toughness(u)
	local h, tough = u.health, u.tough
	local add = h.add_damage
	h.add_damage = function (s, amount, permanent, ...)
		if W.cfg.x_dmg then amount, permanent = amount * W.cfg.x_dmg, permanent and permanent * W.cfg.x_dmg end      -- diagnosis only
		local before, stood = s:current_health(), not u.downed and not u.gone
		local r = { add(s, amount, permanent, ...) }
		local lost = before - s:current_health()
		if stood and (u.downed or u.gone or lost < 0) then lost = before end      -- the blow that fells somebody costs all that was left
		if stood then u.stat.damage_taken = u.stat.damage_taken + lost end
		u.last_hit_t, u.last_hit_by = W.t, select(5, ...)
		if lost > 0 then
			u.stat.hits_taken = u.stat.hits_taken + 1
			if stood then
				local by = u.last_hit_by
				local n = by and by.breed and by.breed.name or "ground/bleed"
				local ty = select(3, ...)
				n = n .. (ty == "melee" and " melee" or ty == "ranged" and " ranged" or " other")
				u.taken_by[n] = (u.taken_by[n] or 0) + lost
			end
		end
		return unpack(r)
	end
end
local function interrupt(u, why)
	Interrupt.ability_and_action(W.t, u, why, nil)
	u.input.q, u.input.raw = {}, {}
end

---------------------------------------------------------------- the small state machine round the game's state classes
function PL.enter(u, name, params, dt, t)
	local cs = u.cs
	local old = u.states[cs.state_name]
	if old then old:on_exit(u, t, name) end
	local prev = cs.state_name
	cs.previous_state_name, cs.state_name, cs.entered_t = prev, name, u.states[name] and t - (dt or 0.05) or t
	u.mv.method = name == "walking" and "idle" or u.mv.method
	local new = u.states[name]
	if new then new:on_enter(u, dt, t, prev, params) if name == "stunned" then u.ud:write_component("stun_state_input").disorientation_type = "none" u.stunned_n = (u.stunned_n or 0) + 1 end end
end
local params = {}
local function poll(u, t)
	table.clear(params)
	return Health.poll(u.ud, params) or Disruptive.poll(u, u.ud, params)
end
function PL.go_down(u, t)
	u.ud:write_component("knocked_down_state_input").knock_down = false
	if u.downed then return end
	if u.disabled then PL.release(u, u.disabler, "downed") end
	PL.enter(u, "knocked_down", nil, W.dt, t)
	interrupt(u, "knocked_down")
	u.downed, u.down_t = true, t
	u.ud:write_component("assisted_state_input").force_assist = false
	u.stat.downed = u.stat.downed + 1
	u.down_log[#u.down_log + 1] = { t, u.last_hit_by and u.last_hit_by.breed and u.last_hit_by.breed.name or "ground/bleed" }
	local _, a, b = u.buffs:add_externally_controlled_buff(PCC.knocked_down_damage_reduction_buff, t)
	local _, c, d = u.buffs:add_externally_controlled_buff(PCC.knocked_down_damage_tick_buff, t)
	u.kd_buffs = { a, b, c, d }
	u.health:entered_knocked_down()
	Managers.state.pacing:add_tension_type("knocked_down", u)
	u.health:remove_wounds(1)
	for i = 1, #W.players do
		local p = W.players[i]
		local pt = p.buffs:request_proc_event_param_table()
		if pt then pt.downed_unit = u p.buffs:add_proc_event(BuffSettings.proc_events.on_ally_knocked_down, pt) end
	end
	u.mv.is_dodging = false
end
-- a Veteran's shout or a Sister's syringe picks people up from afar: the game sets a mark on whoever is down or netted, and the rest runs by itself
local AFAR = require("scripts/settings/character_state/character_state_assist_settings").force_assist_duration
local function from_afar(u, t)
	local a = u.ud:write_component("assisted_state_input")
	if not a.force_assist then u.lifted_at = nil return end
	if not (u.downed or u.disabled == "netted") then a.force_assist, u.lifted_at = false, nil return end
	u.lifted_at = u.lifted_at or t + AFAR
	if t >= u.lifted_at then
		a.force_assist, u.lifted_at = false, nil
		E.count("picked up from afar")
		if u.downed then PL.get_up(u, t) else PL.release(u, u.disabler, "freed") end
	end
end
function PL.get_up(u, t)
	if not u.downed then return end
	u.downed = false
	u.stat.time_down = u.stat.time_down + t - u.down_t
	local k = u.kd_buffs
	u.buffs:remove_externally_controlled_buff(k[1], k[2])
	u.buffs:remove_externally_controlled_buff(k[3], k[4])
	u.buffs:add_internally_controlled_buff(PCC.leave_knocked_down_damage_immunity_buff, t)
	u.buffs:add_internally_controlled_buff(PCC.leave_knocked_down_damage_reduction_buff, t)
	u.health:exited_knocked_down()
	PL.enter(u, "walking", nil, W.dt, t)
	Toughness.recover_max_toughness(u, "exit_knock_down", true)
end
function PL.die(u, t)
	if u.gone then return end
	if u.disabled then PL.release(u, u.disabler, "dead") end
	u.stat.deaths = u.stat.deaths + 1
	if u.downed then u.stat.time_down = u.stat.time_down + t - u.down_t local k = u.kd_buffs u.buffs:remove_externally_controlled_buff(k[1], k[2]) u.buffs:remove_externally_controlled_buff(k[3], k[4]) end
	interrupt(u, "dead")
	u.downed, u.gone, u.died_at = false, true, t
	HEALTH_ALIVE[u] = nil
	PL.enter(u, "dead", nil, W.dt, t)
	u.respawn_at = t + 20                                    -- the game mode's respawn time; the captive waits further along the path
	for i = 1, #W.enemies do local e = W.enemies[i] if e.target == u then e.target = nil if e.attack then E.end_attack(e) end end end
	u.slots.num_occupied_slots = 0
end
function PL.rescue(u, by, t)
	u.gone, u.hogtied, u.respawn_at = false, false, nil
	u.ud:write_component("dead_state_input").die = false
	HEALTH_ALIVE[u] = true
	PL.enter(u, "walking", nil, W.dt, t)
	u.health._is_knocked_down = false                        -- the game spawns a fresh body: all wounds back, half health
	u.health:_set_permanent_damage(0)
	u.health:on_player_unit_respawn(0.5)
	u.pos.x, u.pos.y = by.pos.x, by.pos.y
	FL.put(u.pos, by.pos.x + 1, by.pos.y, 13)
	Toughness.recover_max_toughness(u, "respawn", true)
	local s = u.ud:write_component("slot_secondary")
	-- a fresh body has a full clip, half of the reserve and no grenades (game_mode_settings_coop_complete_objective.lua: respawn)
	if (s.max_ammunition_reserve or 0) > 0 then s.current_ammunition_reserve = math.ceil(s.max_ammunition_reserve * 0.5) end
	if u.ability and u.ability:uses_ability_charges("grenade_ability") then u.ability:set_ability_charges("grenade_ability", 0) end
	-- no "player_unit_spawned" here: the Havoc order and the mutators hang their buffs on a fresh body, but this one still wears them. Triggering
	-- it took another 35% of the maximum health with every rescue, below zero after the second
end

---------------------------------------------------------------- disabling enemies
function PL.disable(u, kind, e)
	local t = W.t
	if u.downed or u.gone or u.disabled or W.cfg.x_nocatch then return false end
	if u.buffs:has_keyword("invulnerable") then return false end
	interrupt(u, kind)
	if u.cs.state_name ~= "walking" then PL.enter(u, "walking", nil, W.dt, t) end
	u.disabled, u.disabler, u.disabled_t = kind, e, t
	u.stat.disabled = u.stat.disabled + 1
	u.cs.previous_state_name, u.cs.state_name, u.cs.entered_t = u.cs.state_name, kind, t
	local d = u.ud:write_component("disabled_character_state")
	d.is_disabled, d.disabling_type, d.disabling_unit = true, kind, e
	u.mv.is_dodging = false
	if kind == "netted" then local _, a, b = u.buffs:add_externally_controlled_buff(PCC.netted_damage_tick_buff, t) u.net_buff = { a, b } end
	if TENSION[kind] then Managers.state.pacing:add_tension_type(kind, u) end
	PL.log_disable = PL.log_disable or {}
	PL.log_disable[#PL.log_disable + 1] = { t = t, kind = kind, who = u.index }
	u.dis_rec = PL.log_disable[#PL.log_disable]
	return true
end
function PL.release(u, e, why)
	if not u.disabled then return end
	local t = W.t
	u.stat.time_disabled = u.stat.time_disabled + t - u.disabled_t
	u.dis_rec.free, u.dis_rec.why = t - u.disabled_t, why or "freed"
	u.disabled, u.disabler = nil, nil
	local d = u.ud:write_component("disabled_character_state")
	d.is_disabled, d.disabling_type, d.disabling_unit = false, "none", nil
	if u.net_buff then u.buffs:remove_externally_controlled_buff(u.net_buff[1], u.net_buff[2]) u.net_buff = nil end
	if why ~= "downed" and why ~= "dead" then PL.enter(u, "walking", nil, W.dt, t) u.busy_until = t + (why == "thrown" and 1.2 or 0.7) end
end
function PL.knock(u, secs) if not (u.buffs:has_keyword("stun_immune") or u.downed or u.disabled or u.gone) then interrupt(u, "catapulted") u.busy_until = max(u.busy_until or 0, W.t + secs) end end
-- a hound met by a push or a raised shield does not get its hold
function PL.push_off(u, e)
	if u.pushing_until and u.pushing_until > W.t then
		require("scripts/utilities/attack/stagger").force_stagger(e, "heavy", V3(e.pos.x - u.pos.x, e.pos.y - u.pos.y, 0), 2.5, 1, 0.5, u)
		E.count("pounce pushed")
		return true
	end
end
function PL.time_scale(u, what)                              -- revive speed buffs, as the interaction system applies them
	local sb = u.buffs:stat_buffs()
	return (sb.revive_speed_modifier or 1) / (what == "revive" and sb.revive_duration_multiplier or 1)
end
PL.durations = { revive = Interactions.revive.duration, net = Interactions.remove_net.duration, rescue = Interactions.rescue and Interactions.rescue.duration or 3 }

-- speed: stats are rebuilt at once when a buff comes or goes and otherwise every other step (0.1 s)
local PBuff = require("scripts/extension_systems/buff/player_unit_buff_extension")
local rebuild = PBuff._update_stat_buffs_and_keywords
PBuff._update_stat_buffs_and_keywords = function (self, t, removed)
	if self._rest and not removed and self._rest_n == #self._buffs then self._rest = nil return end
	self._rest, self._rest_n = nil, #self._buffs
	return rebuild(self, t, removed)
end
---------------------------------------------------------------- one frame of a player's body and systems, in the game's order
function PL.dodge(u, dx, dy)                                 -- dx, dy: world direction
	local t = W.t
	local dc = u.ud:write_component("dodge_character_state")
	if u.cs.state_name ~= "walking" or t < (dc.cooldown or 0) or (u.busy_until or 0) > t then return false end
	local sw = u.ud:read_component("action_sweep")
	if sw.is_sticky then return false end
	-- the state wants the direction relative to where the player looks
	local fx, fy = u.face_x or 1, u.face_y or 0
	local rx, ry = fy, -fx
	table.clear(params)
	params.dodge_direction = V3(dx * rx + dy * ry, dx * fx + dy * fy, 0)
	PL.enter(u, "dodging", params, W.dt, t)
	u.dodge_from = t
	u.stat.dodges = u.stat.dodges + 1
	return true
end
function PL.frame(u, dt, t)
	local frame = math.floor(t / dt + 0.5)
	local we, ab = u.weapon_ext, u.ability
	if u.gone then return end
	from_afar(u, t)
	D.face(u, u.target and ALIVE[u.target] and u.target or nil)
	u.ud:write_component("inair_state").on_ground = true
	FL.put(u.pos, u.pos.x, u.pos.y, 13)
	u.loc.position, u.loc.rotation, u.steer.target_rotation = u.pos, u.fp.rotation, u.fp.rotation
	local can_act = not (u.downed or u.disabled or (u.busy_until or 0) > t)
	D.acting = u
	local st = u.states[u.cs.state_name]
	local next_state
	if st and can_act then
		table.clear(params)
		next_state = st:fixed_update(u, dt, t, params, frame)
		if u.cs.state_name ~= "stunned" then
			local v = u.steer.velocity_wanted
			if v then FL.put(u.pos, u.pos.x + v.x * dt, u.pos.y + v.y * dt, 13) u.loc.velocity_current = v u.last_speed = sqrt(v.x * v.x + v.y * v.y) end
		end
	elseif can_act then
		u.steer.velocity_wanted = u.loc.velocity_current or ZERO  -- walking keeps wanted and actual speed together
		we:update_weapon_actions(frame)
		ab:update_ability_actions(frame)
		next_state = poll(u, t)
		if not next_state then
			local s, p = ab:wanted_character_state_transition()
			if not s then s, p = we:wanted_character_state_transition() end
			if s and u.states[s] then next_state = s for k, v in pairs(p or {}) do params[k] = v end end
		end
	else next_state = Health.poll(u.ud, params) end
	if next_state == "dead" then PL.die(u, t) D.acting = nil return
	elseif next_state == "knocked_down" then PL.go_down(u, t)
	elseif next_state == "exploding" then PL.overload(u, t)
	elseif next_state == "sliding" or next_state == "walking" then PL.enter(u, "walking", nil, dt, t)
	elseif next_state and u.states[next_state] and not (u.downed or u.disabled) then PL.enter(u, next_state, params, dt, t)
	elseif next_state and not (u.downed or u.disabled) then      -- falling, jumping, being thrown: no such places here, back on one's feet
		if next_state == "catapulted" then u.ud:write_component("catapulted_state_input").new_input = false u.busy_until = t + 1 end
		PL.enter(u, "walking", nil, dt, t)
	elseif st and t - u.cs.entered_t > 4 and not (u.downed or u.disabled) then PL.enter(u, "walking", nil, dt, t) E.count("state watchdog " .. u.cs.previous_state_name) end
	we:fixed_update(u, dt, t, frame)
	u.recoil:fixed_update(u, dt, t)
	u.suppression:fixed_update(u, dt, t)
	u.spread:fixed_update(u, dt, t)
	local odd = (frame + u.index) % 2 == 1
	if u.casting or u.ab_busy then ab:fixed_update(u, dt, t, frame) u.ab_busy = u.ud:read_component("combat_ability_action").current_action_name ~= "none" or u.ud:read_component("grenade_ability_action").current_action_name ~= "none"
	elseif odd then ab:fixed_update(u, dt * 2, t, frame) u.ab_busy = u.ud:read_component("combat_ability_action").current_action_name ~= "none" or u.ud:read_component("grenade_ability_action").current_action_name ~= "none" end
	u.buffs._rest = odd
	u.talent:fixed_update(u, dt, t, frame)
	u.tough:update(EMPTY_TABLE, dt, t)
	u.health:fixed_update(u, dt, t)
	u.buffs:fixed_update(u, dt, t, frame)
	u.ai_ext:update(u, dt, t)
	D.acting = nil
end
-- a weapon or warp overload: the real explode action needs animation; its effect is being downed outright
function PL.overload(u, t)
	E.count("overload")
	local c = u.ud:write_component("warp_charge") c.current_percentage, c.state = 0, "idle"
	local s = u.ud:write_component("slot_secondary") s.overheat_current_percentage, s.overheat_state = 0, "idle"
	if u.talent:has_special_rule("psyker_no_knock_down_overload") then return end      -- one Psyker talent leaves its owner standing
	u.ud:write_component("knocked_down_state_input").knock_down = true
end
