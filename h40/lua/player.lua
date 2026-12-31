-- A headless player built from a real loadout. Buffs, talents, blessings, perks, curios, health, toughness and ability
-- charges all run on the game's own classes; this file supplies the state those classes read (character state, wielded
-- slot, current action...) and leaves out presentation (first person, animation, sound, camera).
local V3 = Vector3
P = {}
local P = P
NILREADS = {}                                            -- component fields the game's code asked for that nothing had set

---------------------------------------------------------------- native network type limits: wide enough never to clamp
Network = setmetatable({ type_info = function () return { min = -1e9, max = 1e9, max_size = 512, tolerance = 0 } end, type_index = function () return 1 end, peer_id = function () return "peer" end }, { __index = PROXY("Network") })
Wwise = setmetatable({ wwise_world = function () return "wwise" end }, { __index = PROXY("Wwise") })
WwiseWorld = PROXY("WwiseWorld")
NetworkConstants = nil
rawset(_G, "NetworkConstants", { fixed_time_offset_unset = -math.huge, ability_resource_precision = 1000000, health_small = { min = 0, max = 1e9 } })
require("scripts/network_lookup/network_constants")

-- purely visual or audible script layers
SETMOD("scripts/utilities/vo", setmetatable({}, { __index = function () return NOP end }))
for _, m in ipairs({ "scripts/extension_systems/visual_loadout/utilities/wieldable_slot_scripts", "scripts/extension_systems/ability/utilities/equipped_ability_effect_scripts" }) do
	SETMOD(m, setmetatable({}, { __index = function () return function () return {} end end }))
end
---------------------------------------------------------------- item data: ids carry the trait name
local GADGET = {
	trait_inate_gadget_toughness = "gadget_innate_toughness_increase", trait_inate_gadget_health = "gadget_innate_health_increase", trait_inate_gadget_stamina = "gadget_stamina_increase", trait_inate_gadget_health_segment = "gadget_innate_max_wounds_increase",
	trait_gadget_cooldown = "gadget_cooldown_reduction", trait_gadget_dr_vs_gunners = "gadget_damage_reduction_vs_gunners", trait_gadget_toughness_increase = "gadget_toughness_increase", trait_gadget_revive_speed = "gadget_revive_speed_increase",
	trait_gadget_stamina_regeneration = "gadget_stamina_regeneration", trait_gadget_health_increase = "gadget_health_increase", trait_gadget_toughness_regen_delay = "gadget_toughness_regen_delay", trait_gadget_reduced_block_cost = "gadget_block_cost_reduction",
	trait_gadget_corruption_resistance = "gadget_corruption_resistance", trait_gadget_reduced_sprint_cost = "gadget_sprint_cost_reduction", trait_gadget_dr_vs_grenadiers = "gadget_damage_reduction_vs_grenadiers", trait_gadget_dr_vs_snipers = "gadget_damage_reduction_vs_snipers",
	trait_gadget_dr_vs_flamer = "gadget_damage_reduction_vs_flamers", trait_gadget_dr_vs_mutants = "gadget_damage_reduction_vs_mutants", trait_gadget_dr_vs_hounds = "gadget_damage_reduction_vs_hounds", trait_gadget_dr_vs_bombers = "gadget_damage_reduction_vs_bombers", trait_gadget_grim_corruption_resistance = "gadget_permanent_damage_resistance",
	trait_gadget_mission_xp_increase = false, trait_gadget_mission_credits_increase = false, trait_gadget_mission_reward_gear_instead_of_weapon_increase = false,
}
UNKNOWN_ITEMS = {}
TRAIT_MAP = {}                                          -- id -> template name, filled from data/trait_map.json
local function trait_of(id)
	local name = id:match("([%w_]+)$")
	if GADGET[name] ~= nil then return GADGET[name] or nil end
	local t = TRAIT_MAP[id]
	if t then return t end
	local T = require("scripts/settings/equipment/weapon_traits/weapon_trait_templates")
	if rawget(T, id) then return id end                 -- template names are accepted directly too
	UNKNOWN_ITEMS[id] = true
end
P.trait_of = trait_of
local items = setmetatable({}, { __index = function (t, id) local tr = type(id) == "string" and trait_of(id) local v = tr and { trait = tr, name = id } or nil if v then rawset(t, id, v) end return v end })
local MasterItems = require("scripts/backend/master_items")
MasterItems.get_cached = function () return items end
MasterItems.item_exists = function (id) return items[id] ~= nil end
MasterItems.get_item = function (id) return items[id] end

---------------------------------------------------------------- component state
local DEFAULTS = {
	character_state = { state_name = "walking", previous_state_name = "walking", entered_t = 0 },
	movement_state = { method = "idle", is_crouching = false, is_crouching_transition_start_t = -1000, is_dodging = false, can_jump = true, can_crouch = true },
	inair_state = { on_ground = true, flying_frames = 0 },
	sprint_character_state = { is_sprinting = false, is_sprint_jumping = false, wants_sprint_camera = false, last_sprint_time = 0, sprint_overtime = 0, cooldown = 0 },
	dodge_character_state = { consecutive_dodges = 0, consecutive_dodges_cooldown = 0, started_from_crouch = false, distance_left = 0, dodge_time = -1000, dodge_direction = V3(0, 1, 0), jump_override_time = 0 },
	lunge_character_state = { is_lunging = false, is_aiming = false, lunge_target = nil, lunge_template = "none" },
	slide_character_state = { was_in_dodge_cooldown = false },
	stunned_character_state = { stunned = false, start_time = 0, actions_not_allowed = false },
	disabled_character_state = { is_disabled = false, disabling_type = "none", disabling_unit = nil, has_reached_drag_position = false },
	disabled_state_input = { wants_disable = false, disabling_type = "none" },
	assisted_state_input = { in_progress = false, success = false, force_assist = false },
	stun_state_input = { disorientation_type = "none", stun_frame = 0, push_direction = V3(0, 0, 0) }, hogtied_state_input = { hogtie = false }, character_state_random = {}, character_state_hit_mass = { used_hit_mass_percentage = 0 }, intoxicated_movement = {}, first_person_mode = {}, movement_settings = { player_speed_scale = 1 }, locomotion_force_rotation = {}, locomotion_force_translation = {}, interaction_ = {}, sway = { pitch = 0, yaw = 0 }, force_look_rotation = {},
	knocked_down_state_input = { knock_down = false }, dead_state_input = { die = false },
	catapulted_state_input = { new_input = false },
	locomotion = { velocity_current = V3(0, 0, 0), position = V3(0, 0, 0), parent_unit = nil },
	locomotion_steering = { velocity_wanted = V3(0, 0, 0) },
	first_person = { position = V3(0, 0, 0), rotation = Quaternion.from_elements(0, 0, 0, 1), previous_rotation = Quaternion.from_elements(0, 0, 0, 1), height = 1.7, wanted_height = 1.7 },
	weapon_action = { template_name = "none", current_action_name = "none", previous_action_name = "none", start_t = 0, end_t = nil, is_infinite_duration = false, time_scale = 1, combo_count = 0, special_active_at_start = false, sprint_ready_time = 0, action_kind = "none" },
	combat_ability_action = { template_name = "none", current_action_name = "none", previous_action_name = "none", start_t = 0, end_t = nil },
	grenade_ability_action = { template_name = "none", current_action_name = "none", previous_action_name = "none", start_t = 0, end_t = nil },
	inventory = { wielded_slot = "slot_primary", previously_wielded_slot = "none", previously_wielded_weapon_slot = "none" },
	critical_strike = { is_active = false, num_critical_shots = 0, prd_state = nil, seed = 1 },
	block = { is_blocking = false, has_blocked = false, is_perfect_blocking = false },
	alternate_fire = { is_active = false, start_t = 0 },
	shooting_status = { shooting = false, shooting_end_time = 0, num_shots = 0 },
	stamina = { current_fraction = 1, regeneration_paused = false, last_drain_time = -math.huge },
	action_module_charge = { charge_level = 0, max_charge = 1, charge_start_time = 0, charge_complete_time = 0 },
	action_module_targeting = {}, action_module_ability_target_finder = {}, action_module_position_finder = { position_valid = true, position = V3(0, 0, 0), normal = V3(0, 0, 1) },
	action_sweep = { is_dirty = false, sweep_state = "before_damage_window", sweep_aborted = false, attack_direction = V3(0, 1, 0) },
	weapon_tweak_templates = {}, spread_control = {}, recoil_control = {}, sway_control = {}, peeking = { in_cover = false, is_peeking = false }, scanning = { is_active = false }, weapon_lock_view = { state = "in_active" },
	interaction = { type = "none", state = "none", target_unit = nil }, interactee = { interacted_with = false }, suppression = { time = 0, num_suppression_hits = 0 }, hud = {}, warp_charge = {}, talent_resource = {}, buff = {}, equipped_abilities = {}, combat_ability = {}, grenade_ability = {}, pocketable_ability = {},
	action_shoot = { fire_last_t = -1000, fire_at_time = 0, fire_state = "waiting_to_shoot", num_shots_fired = 0, shooting_position = V3(0, 0, 0), shooting_rotation = Quaternion.from_elements(0, 0, 0, 1), current_fire_config = 1 },
	locomotion_push = { velocity = V3(0, 0, 0), new_velocity = V3(0, 0, 0), time_to_apply = 0 }, action_module_target_finder = {}, pocketable_ability_action = { template_name = "none", current_action_name = "none", previous_action_name = "none", start_t = 0 },
	exploding_character_state = { is_exploding = false }, minigame_character_state = {}, falling = {}, ladder_character_state = {}, player_visibility = { visible = true },
	slot_primary = { existing_unit_3p = nil, max_ammunition_reserve = 0, current_ammunition_reserve = 0, special_active = false, special_active_start_t = 0, num_special_charges = 0, special_charge_remove_at_t = 0, last_ammunition_usage = 0, overheat_state = "idle", overheat_current_percentage = 0, free_ammunition_transfer = false, reload_state = "none", num_special_activations = 0, current_ammunition_clip = {}, max_ammunition_clip = {}, current_ammunition_clips_in_use = {} },
}
DEFAULTS.slot_secondary = DEFAULTS.slot_primary
local function copy(t) local c = {} for k, v in pairs(t) do if type(v) == "table" then c[k] = {} else c[k] = v end end return c end
local UnitData = {}
UnitData.__index = UnitData
local function component(self, name)
	local c = self.c[name]
	if not c then
		local d = DEFAULTS[name] or (name:find("^slot_") and DEFAULTS.slot_primary)
		if not d then NILREADS["component " .. name] = (NILREADS["component " .. name] or 0) + 1 end
		c = copy(d or {})
		c.__name = name
		self.c[name] = c
	end
	return c
end
UnitData.read_component, UnitData.write_component = component, component
function UnitData:has_component(name) return self.c[name] ~= nil or DEFAULTS[name] ~= nil end
function UnitData:breed() return self._breed end
function UnitData:breed_name() return self._breed.name end
function UnitData:archetype() return self._archetype end
function UnitData:archetype_name() return self._archetype.name end
function UnitData:is_owned_by_death_manager() return false end
function UnitData:last_fixed_frame() return math.floor(W.t / 0.05 + 0.5) end
function UnitData:is_companion() return false end
function UnitData:is_local_unit() return true end
function UnitData:hit_zone(a) return a and a.hz end
function UnitData:hit_zone_actors() return {} end

---------------------------------------------------------------- weapon extension: the game's class, without its presentation set-up
-- button presses: the agent queues one wanted input per action set; the game's action handler decides if and when it is valid
local Input = {}
Input.__index = Input
function Input:peek_next_input(id) return self.q[id], self.raw[id] end
function Input:consume_next_input(id, t) self.last, self.last_t, self.n = self.q[id], t, (self.n or 0) + 1 self.q[id], self.raw[id] = nil, nil end
function Input:action_transitioned_with_automatic_input() end
function Input:clear_input_queue_and_sequences(id) self.q[id] = nil end
function Input:clear_input_queue_and_sequences_by_ability_type() end
function Input:last_action_auto_completed() return false end
function Input:set_active_slot() end
function Input:press(id, input, raw) self.q[id], self.raw[id] = input, raw end
local WeaponTemplates, Weapon
local function equip(u, slot, spec, t)
	WeaponTemplates = WeaponTemplates or require("scripts/settings/equipment/weapon_templates/weapon_templates")
	Weapon = Weapon or require("scripts/extension_systems/weapon/weapon")
	local tpl = WeaponTemplates[spec.template]
	if not tpl then error("unknown weapon template " .. tostring(spec.template)) end
	local stats = {}                                         -- unknown ones: the average of a finished weapon, which has four at 80% and one at 60%
	for name in pairs(tpl.base_stats or {}) do stats[#stats + 1] = { name = name, value = (spec.stats and spec.stats[name]) or spec.stat_default or 0.76 } end
	local item = { name = spec.id or spec.template, weapon_template = spec.template, base_stats = stats, perks = {}, traits = {}, item_type = slot == "slot_primary" and "WEAPON_MELEE" or "WEAPON_RANGED" }
	for i, p in ipairs(spec.perks or {}) do item.perks[i] = { id = p[1], rarity = p[2], value = p[3] } end
	for i, p in ipairs(spec.blessings or {}) do item.traits[i] = { id = p[1], rarity = p[2], value = p[3] } end
	local we = u.weapon_ext
	u.items[slot] = item
	u.loadout[slot] = item                                -- blessings and perks read their tier values from here
	we:on_wieldable_slot_equipped(item, slot, nil, {}, t)
	local w = we._weapons[slot]
	u.ud:write_component(slot).current_ammunition_clips_in_use = u.ud:write_component(slot).current_ammunition_clips_in_use or {}
	u.ud:write_component(slot).max_ammunition_reserve = u.ud:write_component(slot).max_ammunition_reserve or 0
	return w
end
function P.wield(u, slot, t)
	if u.slot == slot then return end
	local Loadout = require("scripts/extension_systems/visual_loadout/utilities/player_unit_visual_loadout")
	if not u.slot then u.ud:write_component("inventory").wielded_slot = "none" end
	u.next_slot = slot
	Loadout.wield_slot(slot, u, t)
	u.slot = slot
end

---------------------------------------------------------------- the player unit
PCC = require("scripts/settings/player_character/player_character_constants")
W.input_ext = setmetatable({}, { __index = function () return function () return nil end end })
P.DEFAULT_SKILL = { melee_weakspot = .42, ranged_weakspot = .3, cleave_weakspot = .5, hits_shield = .3, melee_whiff = .03, aim_error = .02 }
local function inert(name, extra) return setmetatable(extra or {}, { __index = function (t, k) if type(k) ~= "string" then return nil end local id = name .. ":" .. k local f = function () STUBS[id] = (STUBS[id] or 0) + 1 return nil end rawset(t, k, f) return f end }) end
P.inert = inert
function P.new(index, build, pos)
	local Archetypes = require("scripts/settings/archetype/archetypes")
	local Breeds = require("scripts/settings/breed/breeds")
	local arch = Archetypes[build.archetype]
	if not arch then error("unknown class " .. tostring(build.archetype)) end
	local breed = Breeds[arch.breed]
	local u = { pos = pos or V3(2, 0, 0), index = index, is_player = true, archetype = arch, breed = breed, build = build, items = {}, name = build.name }
	local talents = {}
	local layout = require(arch.talent_layout_file_path)
	local node_of = {}
	for _, n in ipairs(layout.nodes) do
		if n.talent then node_of[n.talent] = { n.widget_name, n.target_slot } end
		for _, c in ipairs(n.choices or {}) do if c.talent then node_of[c.talent] = { n.widget_name, c.target_slot or n.target_slot } end end
	end
	for name, tier in pairs(build.talents or {}) do
		if not arch.talents[name] then UNKNOWN_ITEMS["talent " .. name] = true
		elseif node_of[name] then talents[name] = { tier = tier, node_name = node_of[name][1], target_slot = node_of[name][2] } end
	end
	u.loadout = {}
	local profile = { archetype = arch, talents = talents, runtime_talents = {}, loadout = u.loadout, current_level = 30, character_id = "c" .. index, selected_voice = "" }
	u.player = { player_unit = u, slot = function () return index end, is_human_controlled = function () return true end, account_id = function () return "a" .. index end, profile = function () return profile end, archetype_name = function () return arch.name end, name = function () return "p" .. index end, peer_id = function () return "peer" end, local_player_id = function () return 1 end, unique_id = function () return index end, channel_id = function () return 1 end, unit_is_alive = function () return true end, character_id = function () return "c" .. index end, breed_name = function () return breed.name end, remote = false, viewport_name = "", unique_id_v = index }
	ALIVE[u], HEALTH_ALIVE[u], POSITION_LOOKUP[u] = true, true, u.pos
	W.player_objs[index], W.players[index] = u.player, u
	local ctx = { is_server = true, world = "world", physics_world = "physics", wwise_world = "wwise", nav_world = "nav", fixed_frame_t = W.t }
	local set = function (sys, e) ScriptUnit.set_extension(u, sys, e) return e end
	local ud = setmetatable({ c = {}, _breed = breed, _archetype = arch }, UnitData)
	u.ud = set("unit_data_system", ud)
	W.side_system:on_add_extension("world", u, "SideExtension", { side_id = 1, is_player_unit = true, is_human_unit = true, breed = breed })
	ScriptUnit.extension(u, "side_system").update_registered = true
	set("first_person_system", inert("first_person", { is_within_default_view = function () return true end, first_person_unit = function () return u end, is_in_first_person_mode = function () return true end, extrapolated_character_height = function () return 1.7 end, is_camera_follow_target = function () return false end, wants_first_person_camera = function () return true end }))
	set("fx_system", inert("player_fx"))
	set("animation_system", W.anim_ext)
	set("input_system", W.input_ext)
	u.input = set("action_input_system", setmetatable({ q = {}, raw = {} }, Input))
	set("camera_system", inert("camera"))
	set("dialogue_system", inert("dialogue", { input = inert("dialogue_input") }))
	set("smart_targeting_system", rawget(_G, "D") and D.smart_targeting(u) or inert("smart_targeting", { targeting_data = function () return {} end }))
	set("mood_system", inert("mood"))
	set("navigation_system", { latest_position_on_nav_mesh = function () return u.pos end, move_medium = function () return "ground" end })
	set("locomotion_system", inert("locomotion", { move_medium = function () return "ground" end, current_velocity = function () return V3(0, 0, 0) end }))
	set("visual_loadout_system", inert("visual_loadout", { NO_WIELDED_SLOT = "none", wield_slot = function (_, sl) local inv = ud:write_component("inventory") inv.previously_wielded_slot = inv.wielded_slot if inv.wielded_slot == "slot_primary" or inv.wielded_slot == "slot_secondary" then inv.previously_wielded_weapon_slot = inv.wielded_slot end inv.wielded_slot = sl u.slot = sl end, unwield_slot = NOP, current_wielded_slot_scripts = function () return nil end, is_visible_in_first_person = function () return true end, item_in_slot = function (_, s) return u.items[s] end, item_from_slot = function (_, s) return u.items[s] end, inventory_slot = function (_, s) return u.items[s] end, can_wield = function () return true end, slot_configuration = function () return PCC.slot_configuration end, slot_configuration_by_type = function (_, ty) return PCC.slot_configuration_by_type[ty] end, weapon_template_from_slot = function (_, s) local w = u.weapon_ext._weapons[s] return w and w.weapon_template end, currently_wielded_slot = function () return u.slot end, is_equipped = function (_, s) return u.items[s] ~= nil end, wielded_slot_name = function () return u.slot end }))
	set("companion_spawner_system", inert("companion", { should_have_companion = function () return false end, companion_unit = function () return nil end, companion_units = function () return {} end, has_any_spawned_companions = function () return false end }))
	u.slots = set("slot_system", { num_occupied_slots = 0 })
	set("attack_intensity_system", inert("attack_intensity"))
	set("interactor_system", inert("interactor"))
	local god = {}
	local BuffExt = require("scripts/extension_systems/buff/player_unit_buff_extension")
	local buffs = BuffExt:new(ctx, u, { player = u.player, is_local_unit = false, buff_seed = 1000 + index * 77 + (W.spec and W.spec.seed or 0), breed = breed, initial_buffs = breed.spawn_buffs }, god)
	u.buffs = set("buff_system", buffs)
	W.systems.buff_system._map[u] = buffs
	u.weapon_ext = set("weapon_system", require("scripts/extension_systems/weapon/player_unit_weapon_extension"):new(ctx, u, { player = u.player, is_server = true, is_local_unit = false, is_human_unit = true, critical_strike_seed = 5000 + index * 991 + (W.spec and W.spec.seed or 0), default_wielded_slot_name = "slot_primary" }))
	u.weapon_ext._persistent_data_by_slot = u.weapon_ext._persistent_data_by_slot or { slot_primary = {}, slot_secondary = {} }
	u.suppression = set("suppression_system", require("scripts/extension_systems/suppression/player_suppression_extension"):new(ctx, u, { player = u.player, is_local_unit = false }))
	u.suppression.add_suppress_value = NOP                       -- only enemies have a suppression value
	local sd = 7000 + index * 313 + (W.spec and W.spec.seed or 0)
	u.spread = set("weapon_spread_system", require("scripts/extension_systems/spread/player_unit_weapon_spread_extension"):new(ctx, u, { spread_seed = sd }))
	u.recoil = set("weapon_recoil_system", require("scripts/extension_systems/recoil/player_unit_weapon_recoil_extension"):new(ctx, u, { recoil_seed = sd + 1, player = u.player, is_local_unit = false }))
	local Ability = require("scripts/extension_systems/ability/player_unit_ability_extension")
	if not P.ability_ready then                               -- once: count what really goes off; nobody dashes in the corridor, so talents that add a dash take the way without it
		P.ability_ready = true
		local spend = Ability.consume_ability_usage_cost
		Ability.consume_ability_usage_cost = function (self, ability_type, ...)
			local owner = self._unit
			if ability_type == "combat_ability" and owner and owner.stat then owner.stat.abilities = owner.stat.abilities + 1 end
			return spend(self, ability_type, ...)
		end
		local Talents = require("scripts/extension_systems/talent/player_unit_talent_extension")
		local rule = Talents.has_special_rule
		Talents.has_special_rule = function (self, name) if name == "allow_dash" then return false end return rule(self, name) end
	end
	local ability = Ability:new(ctx, u, { player = u.player, is_server = true, is_local_unit = false }, god)
	u.ability = set("ability_system", ability)
	local cs = require("scripts/settings/player_character/player_character_constants").coherency
	local Coh = require("scripts/extension_systems/coherency/unit_coherency_extension")
	u.coherency = set("coherency_system", Coh:new(ctx, u, { player = u.player, coherency_settings = cs }))
	local Health = require("scripts/extension_systems/health/player_unit_health_extension")
	u.health = set("health_system", Health:new(ctx, u, { player = u.player, health = arch.health, knocked_down_health = arch.knocked_down_health, wounds = Managers.state.difficulty:player_wounds(arch.name), golden_health = arch.golden_health, max_golden_health = arch.max_golden_health }, god))
	local Tough = require("scripts/extension_systems/toughness/player_unit_toughness_extension")
	u.tough = set("toughness_system", Tough:new(ctx, u, { toughness_template = arch.toughness, is_local_unit = false, is_human_controlled = true }, god))
	local Talent = require("scripts/extension_systems/talent/player_unit_talent_extension")
	u.talent = set("talent_system", Talent:new(ctx, u, { player = u.player, is_local_unit = false, archetype = arch, talents = talents }))
	for _, e in ipairs({ buffs, u.suppression, u.weapon_ext, ability, u.health, u.tough, u.talent }) do if e.extensions_ready then e:extensions_ready("world", u) end end
	for _, e in ipairs({ buffs, u.health, u.tough, ability }) do e:game_object_initialized("session", god) end
	-- loadout in the game's order: weapons, curios, then talents
	equip(u, "slot_primary", build.melee, W.t)
	equip(u, "slot_secondary", build.ranged, W.t)
	equip(u, "slot_unarmed", { template = "unarmed" }, W.t)
	local BuffTemplates = require("scripts/settings/buff/buff_templates")
	for i, c in ipairs(build.curios or {}) do
		local item = { name = "curio_" .. i, traits = {}, perks = {} }
		for k, tr in ipairs(c.perks or {}) do item.perks[k] = { id = tr[1], rarity = tr[2], value = tr[3] } end
		for k, tr in ipairs(c.blessings or {}) do item.traits[k] = { id = tr[1], rarity = tr[2], value = tr[3] } end
		u.loadout["slot_attachment_" .. i] = item
		for _, list in ipairs({ c.perks or {}, c.blessings or {} }) do
			for _, tr in ipairs(list) do
				local name = trait_of(tr[1])
				if name and BuffTemplates[name] and not BuffTemplates[name].meta_buff then buffs:add_externally_controlled_buff(name, W.t, "item_slot_name", "slot_attachment_" .. i, "buff_lerp_value", tr[3], "owner_unit", u) end
			end
		end
	end
	u.talent:game_object_initialized("session", god)
	u.god = god
	u.fp = ud:write_component("first_person")
	u.skill = build.skill_values or P.DEFAULT_SKILL
	W.side_dirty = true
	Managers.event:trigger("player_unit_spawned", u.player)
	P.wield(u, "slot_primary", W.t)
	if rawget(_G, "PL") then PL.setup(u) end
	return u
end
function W.add_players(spec)
	W.player_objs = {}
	local map = {}
	W.systems.buff_system = inert("buff_system", { _map = map, unit_to_extension_map = function () return map end })
	W.systems.coherency_system = inert("coherency_system", { add_external_buff = function (_, u, name) return u.coherency:add_external_buff(name) end, remove_external_buff = function (_, u, i) return u.coherency:remove_external_buff(i) end })
	W.systems.talent_system = inert("talent_system")
	W.systems.broadphase_system = { broadphase = Broadphase }
	W.systems.gadget_system = inert("gadget_system")
	Managers.state.player_unit_spawn = { relinquish_unit_ownership = NOP, assign_unit_ownership = NOP, owner = function (_, u) return u and u.player end, is_player_unit = function (_, u) return u and u.player ~= nil end, alive_players = function () return W.player_objs end }
	Managers.player = { players = function () return W.player_objs end, human_players = function () return W.player_objs end, player_by_unit = function (_, u) return u and u.player end, local_player = function () return nil end, player = function (_, peer) for _, p in pairs(W.player_objs) do if p.peer_id and p:peer_id() == peer then return p end end end, player_from_unique_id = function (_, i) return W.player_objs[i] end }
	Managers.state.game_mode.talents_disabled = function () return false end
	Managers.state.attack_report = inert("attack_report")
	Managers.state.player_overlap_manager = inert("player_overlap")
	for i, b in ipairs(spec.players or {}) do P.new(i, b, V3(3, (i - 2.5) * 2, 0)) end
end
-- one talent of the game assumes that whoever hit the player still exists
do
	local BT = require("scripts/settings/buff/buff_templates")
	local b = rawget(BT, "broker_passive_knockback_on_taking_melee_damage")
	if b then
		local old = b.check_proc_func
		b.check_proc_func = function (params, ...)
			local a = params.attack_instigator_unit or params.attacking_unit
			if not a or not ScriptUnit.has_extension(a, "unit_data_system") then return false end
			return old(params, ...)
		end
	end
end
