-- Fighting on the game's own attack code: every hit goes through Attack.execute, so damage, armour, crits, stagger, buff
-- procs, toughness and health behave as scripted.
local V3 = Vector3
C = {}
local C = C
local Attack, MinionBuffs, FAttr
SETMOD("scripts/utilities/vo", setmetatable({}, { __index = function () return NOP end }))
-- presentation-only helpers the attack path calls
for _, m in ipairs({ "scripts/utilities/attack/impact_effect" }) do SETMOD(m, setmetatable({}, { __index = function () return NOP end })) end
Attack = require("scripts/utilities/attack/attack")
C.Attack = Attack
local MinionDeath = require("scripts/utilities/minion_death")
-- Deaths run through the game's own manager: kill talents, bleed and burn effects on death, suppression round a kill, tension, and
-- the "locked in melee" timer that keeps shooters off somebody fighting hand to hand. Only ragdolls and gibs are left out.
local DeathManager
local ALONG = V3(1, 0, 0)
MinionDeath.die = function (u, attacker, direction, actor_index, zone, profile, ...)
	if not HEALTH_ALIVE[u] then return end
	if u.minion and u.bb and u.bb.death and u.buffs and profile then
		if not DeathManager then
			local DM = require("scripts/managers/minion/minion_death_manager")
			DeathManager = setmetatable({ _is_server = true, _unit_id_or_level_index = {}, _minions_awaiting_death = {} }, { __index = DM })
		end
		DeathManager:die(u, attacker, direction or ALONG, actor_index, zone, profile, ...)
		W.kill(u, true)
	else W.kill(u) end
end
MinionDeath.attack_ragdoll = NOP
local Stagger = require("scripts/utilities/attack/stagger")
local BuffSettings = require("scripts/settings/buff/buff_settings")
-- enemies carry the game's buff extension (damage-taken debuffs, brittleness, bleeds, Havoc buffs)
W.make_minion_buffs = function (u, breed)
	MinionBuffs = MinionBuffs or require("scripts/extension_systems/buff/minion_buff_extension")
	local e = MinionBuffs:new({ is_server = true, world = "world", physics_world = "physics", wwise_world = "wwise", owner_system = P.inert("minion_buff_owner") }, u, { breed = breed, buff_seed = W.uid * 31 + 7 }, {})
	e:game_object_initialized("session", u)
	u.buffs = e
	return e
end
local FORWARD = V3(1, 0, 0)
local crit_rng = math.random
-- one hit by a player: profile, zone and target position in the sweep; returns damage, result
function C.hit(u, target, profile, o)
	return Attack.execute(target, profile, "target_index", o.index or 1, "target_number", o.number or 1, "power_level", o.power or 500, "charge_level", o.charge, "hit_world_position", target.pos, "attack_direction", FORWARD, "hit_zone_name", o.zone, "instakill", false, "attacking_unit", u, "attack_type", o.attack_type or "melee", "damage_type", o.damage_type, "is_critical_strike", o.crit or false, "dropoff_scalar", o.dropoff, "item", u.items[u.slot])
end
function C.tick_player(u, dt, t)
	u.buffs:fixed_update(u, dt, t, 1)
	u.tough:update({}, dt, t)
	u.health:fixed_update(u, dt, t)
	u.ability:fixed_update(u, dt, t, 1)
	u.talent:fixed_update(u, dt, t, 1)
	local we = u.weapon_ext
	we:_update_overheat(dt, t)
	we:_update_stamina(dt, t, 1)
	we:_update_ammo()
end
