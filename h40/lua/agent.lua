-- The person at the keyboard. Three dials for every player, each a standard score (0 = the typical Havoc 40 player, +1 = better than about 84%):
-- handling (aim, dodging, blocking, reactions), awareness (when to use what, whom to go for, where to stand, what to save) and listening (how
-- well one follows the plan and whoever sees most). Whoever listens is lifted towards the most aware player of the four.
local V3 = Vector3
A = {}
local A = A
local sqrt, abs, min, max, atan2, floor, cos, sin, pi, exp, log, random = math.sqrt, math.abs, math.min, math.max, math.atan2, math.floor, math.cos, math.sin, math.pi, math.exp, math.log, math.random
local WT = require("scripts/settings/equipment/weapon_templates/weapon_templates")
local AT = require("scripts/settings/ability/ability_templates/ability_templates")
local AttackIntensity = require("scripts/utilities/attack_intensity")
local Stamina = require("scripts/utilities/attack/stamina")
local PCC = require("scripts/settings/player_character/player_character_constants")
local Sprint = require("scripts/extension_systems/character_state_machine/character_states/utilities/sprint")
local Interrupt = require("scripts/utilities/attack/interrupt")
local function gauss() return sqrt(-2 * log(max(1e-9, random()))) * cos(2 * pi * random()) end
local function sigm(x) return 1 / (1 + exp(-x)) end
local function logit(p) return log(p / (1 - p)) end

---------------------------------------------------------------- the dials
-- { value of the typical player, change per standard score, "p" probability | "x" factor }
A.SKILL = {
	melee_weakspot = { .46, .35, "p" }, ranged_weakspot = { .26, .45, "p" }, cleave_weakspot = { .95, 0, "x" }, hits_shield = { .3, -.4, "p" }, melee_whiff = { .03, -.35, "x" }, aim_error = { .02, -.3, "x" },
	react = { .30, -.16, "x" },                              -- seconds from an attack starting to answering it
	avoid_light = { .93, .60, "p" }, avoid_heavy = { .965, .65, "p" }, avoid_grab = { .965, .6, "p" }, avoid_shot = { .88, .55, "p" }, avoid_blast = { .97, .6, "p" }, avoid_sniper = { .96, .6, "p" },
	idle = { .35, -.30, "x" },                               -- seconds lost between one attack sequence and the next
	burst = { 3.0, .15, "x" }, rest = { 1.8, -.25, "x" },    -- seconds of swinging, whatever the weapon, then seconds of dodging, backing off and looking round: real melee comes in bursts
	sloppy = { .30, -.40, "x" },                             -- share of time spent on a worse attack than the best known one
	priority = { .70, .60, "p" },                            -- picks the most pressing target over the nearest one
	reach = { 11, .22, "x" },                                -- metres over which attention fades: what is close comes first
	ability_think = { 4, -.4, "x" },                         -- seconds until one thinks of an ability whose moment has come, half that in serious trouble (uses.lua)
	careful = { .72, .60, "p" },                             -- hangs back on the last health segment (A.frail); thought of anew every quarter of a minute
	foresee = { .70, .60, "p" },                             -- expects a huge fight before it is there
	blitz_every = { 11, -.25, "x" }, give_ground = { .6, .7, "p" }, push = { .6, .6, "p" }, position = { .62, .5, "p" } --[[ finds a wall or doorway to fight from ]], footwork = { .78, .55, "p" } --[[ share of full walking speed kept up while fighting ]], cover = { .55, .5, "p" }, look = { .55, .4, "p" },
}
-- Who stands in front gets hit more: with equal skill for all, Vets and Psykers lost as much health as 288 real ones, the front line only half to
-- two thirds (Ogryn 534 against 1064 per 30 minutes, Sister 522/945, Arbites 360/634, Skitarius 394/648, Zealot 669/952). Taken off the chance to avoid a blow.
A.FRONT = { ogryn = .6, dauntless = .5, adamant = .5, cryptic = .4, zealot = .3, broker = .2 }
A.COORD = {
	spread = { 4.2, -.28, "x" },                             -- typical distance from the middle of the group, metres
	-- what a drilled team does better is getting people back up: it goes down nearly as often as any other and dies far less
	help_delay = { 1.1, -.55, "x" }, help = { .88, 1.0, "p" }, focus = { .45, .6, "p" }, cover_me = { .5, 1.1, "p" }, stagger_abilities = { .4, .7, "p" }, wait = { .7, .8, "p" }, share = { .5, .7, "p" },
	save = { .35, .9, "p" },                                 -- shout, dome and smoke for others: how much their trouble counts next to one's own
	place = { .15, 2.6, "p" },                               -- how closely one keeps to one's place behind the Ogryn (A.PLACE); an ordinary group just stays together
	roles = { .10, 1.35, "p" },                              -- how strictly the four split the work (A.duties): rare in ordinary groups, .6 at +2
}
local function resolve(tbl, z, over)                        -- over: fixed values for everybody; cfg.skill_base: another typical value, players still differ
	local o, base = {}, W.spec.cfg.skill_base or {}
	for k, d in pairs(tbl) do
		local typical = base[k] or d[1]
		local v = d[3] == "p" and sigm(logit(typical) + d[2] * z) or typical * exp(d[2] * z)
		o[k] = over and over[k] or v
	end
	return o
end
-- what depends on seeing and deciding; the rest of A.SKILL is in the hands
local AWARE = { burst = true, rest = true, sloppy = true, priority = true, reach = true, ability_think = true, careful = true, foresee = true, blitz_every = true, give_ground = true, position = true, cover = true, look = true }
A.AWARE = AWARE
function A.listens(z) return sigm(logit(.15) + 1.157 * z) end   -- how far towards the most aware player: 15% for the typical one, half at +1.5
-- Weak spots by weapon for a player with typical handling, from logged runs: the first name that fits counts
A.WEAK = {
	melee = { { "ogryn_powermaul", .30 }, { "powermaul_2h", .30 }, { "chainsword_2h", .30 }, { "combatsword_p4", .27 }, { "combatsword", .37 }, { "thunderhammer", .45 }, { "transonic", .45 }, { "powersword", .38 }, { "", .37 } },
	ranged = { { "forcestaff", .06 }, { "flamer", 0.01 }, { "autogun", .10 }, { "shotgun", .12 }, { "thumper", .09 }, { "meltagun", .16 }, { "", .14 } },
}
local function weak_of(list, name) for i = 1, #list do if (name or ""):find(list[i][1], 1, true) then return list[i][2] end end end
function A.plan(builds)                                      -- before anybody is set up: who sees most, and how well the four listen on average
	local best, sum, n = nil, 0, 0
	for _, b in ipairs(builds) do
		local z = b.awareness or b.skill or 0
		best = best and max(best, z) or z
		sum, n = sum + (b.listening or W.spec.coordination or 0), n + 1
	end
	W.most_aware, W.listening = best or 0, n > 0 and sum / n or 0
	W.team_co = resolve(A.COORD, W.listening, W.spec.cfg.coord_values)
end
function A.setup(u, build)
	u.z, u.zc = build.handling or build.skill or 0, build.listening or W.spec.coordination or 0
	local own = build.awareness or build.skill or 0
	u.za = own + A.listens(u.zc) * max(0, (W.most_aware or own) - own)
	local over = build.skill_values or W.spec.cfg.skill_values
	local hands, head = resolve(A.SKILL, u.z, over), resolve(A.SKILL, u.za, over)
	for k in pairs(AWARE) do hands[k] = head[k] end
	u.sk, u.co = hands, resolve(A.COORD, u.zc, W.spec.cfg.coord_values)
	local function weak(kind, item) local v = over and over[kind .. "_weakspot"] if v then return v end local base, d = weak_of(A.WEAK[kind], item and item.template), A.SKILL[kind .. "_weakspot"] return sigm(logit(base) + d[2] * u.z) end
	u.sk.melee_weakspot, u.sk.ranged_weakspot = weak("melee", build.melee), weak("ranged", build.ranged)
	u.skill = u.sk
	u.old_targets = W.spec.cfg.old_targets
	u.policy = build.policy
	u.err_ground_x, u.err_ground_y = 0, 0
	u.gunner_d, u.crowd = 1e9, 0
	u.near, u.nnear, u.close, u.press, u.pack, u.elites, u.nearest_d, u.cx, u.cy, u.best_s = {}, 0, 0, 0, 0, 0, 1e9, 0, 0, 0
	u.seq_i, u.next_attack, u.think_at, u.blitz_at, u.ability_at = 1, 0, 0, 8 + random() * 8, 0
	u.off_a = (u.index - 1) * pi / 2 + random()
	u.role = A.role(u)
	u.caster = build.ranged and build.ranged.template:find("forcestaff") and true or false      -- a staff is its owner's main weapon at any range
	-- the abilities: which inputs fire them
	local eq = u.ability._equipped_abilities
	u.combat = A.ability_plan(u, "combat_ability", eq.combat_ability)
	u.blitz = A.ability_plan(u, "grenade_ability", eq.grenade_ability)
	u.medic = u.blitz and u.blitz.name == "cryptic_servo_skull_order" and u.talent:has_special_rule("cryptic_servo_skull_inject_ally") or false
	u.purgator = u.talent:has_special_rule("cryptic_servo_skull_flamethrower") or false
	u.lifts = u.combat and u.combat.name == "veteran_combat_ability" and u.talent:has_special_rule("shout_revives_allies") or false
end
function A.role(u)
	local best = { melee = 0, ranged = 0 }
	if u.policy then for _, g in ipairs({ "melee", "ranged" }) do for _, r in ipairs(u.policy[g]) do local h = (r.class.near_horde or r.class.horde)[1] if h > best[g] then best[g] = h end end end end
	-- how much of a marksman the build makes: what the gun does to a special against what the blade does to a horde, 0 to 1
	local gs = 0
	if u.policy then for _, r in ipairs(u.policy.ranged) do if r.class.special and r.class.special[1] > gs then gs = r.class.special[1] end end end
	u.marksman = min(1, gs / max(1, best.melee))
	u.crowd_value = max(best.melee, best.ranged)
	u.crowd_staff = u.build.ranged and u.build.ranged.template:find("forcestaff") and best.ranged >= gs
	local far = 0
	if u.policy then for _, r in ipairs(u.policy.ranged) do local c = r.class.horde if c then far = max(far, c[1] / (1 + 3.5 * (c[6] or 0))) end end end
	u.crowd_gun = far >= 0.8 * best.melee                        -- flamers and the like: drawn for a horde on its way, not only for single targets
	-- what gun and blade do to a boss
	local function against(g, cls) local v = 0 if u.policy then for _, r in ipairs(u.policy[g]) do local c = r.class[cls] if c then v = max(v, c[1] / (1 + 3.5 * (c[6] or 0))) end end end return v end
	u.boss_gun = against("ranged", "near_monster") > 0.9 * against("melee", "monster")
	-- how much the build is made for bosses: the best it does to one against the best it does to a horde. Its owner goes for them
	local bv = 0
	if u.policy then for _, g in ipairs({ "melee", "ranged" }) do for _, r in ipairs(u.policy[g]) do local c = r.class.monster if c then bv = max(bv, c[1] / (1 + 3.5 * (c[6] or 0))) end end end end
	u.boss_pull = max(0.6, min(2.6, bv / max(1, u.crowd_value) / 1.2))
	-- Who fights with what: those who live off a staff or a crowd gun stay with it, everybody else clears what comes up to him with the blade and keeps the gun for
	-- specials and gunmen. Good Veterans deal more with the sword than with the gun, whatever gun it is
	return (u.build.ranged and u.build.ranged.template:find("forcestaff") or best.ranged > best.melee * 1.8) and "ranged" or "melee"
end

---------------------------------------------------------------- abilities and blitzes as button sequences
local PRESS = {                                              -- template abilities: { press, release, seconds held }
	shout = { "shout_pressed", "shout_released", 0.1 }, aim = { "aim_pressed", "aim_released", 0.15 }, stance = { "stance_pressed" }, veteran = { "combat_ability_pressed", "combat_ability_released", 0.1 }, direct = { "ability_pressed" },
}
local HAND = {                                               -- abilities held like a weapon: item name -> weapon template, inputs { input, seconds before the next }
	grenade_frag = { "frag_grenade", { { "aim_hold", .15 }, { "aim_released", .8 } } }, grenade_krak = { "krak_grenade", { { "aim_hold", .85 }, { "aim_released", .8 } } }, grenade_smoke = { "smoke_grenade", { { "aim_hold", .15 }, { "aim_released", .8 } } }, grenade_fire = { "fire_grenade", { { "aim_hold", .15 }, { "aim_released", .8 } } },
	grenade_shock = { "shock_grenade", { { "aim_hold", .15 }, { "aim_released", .8 } } }, grenade_adamant = { "adamant_grenade", { { "aim_hold", .15 }, { "aim_released", .8 } } }, mine_shock = { "shock_mine", { { "aim_hold", .85 }, { "aim_released", .8 } } }, grenade_tox = { "tox_grenade", { { "aim_hold", .15 }, { "aim_released", .8 } } }, grenade_holy = { "holy_grenade", { { "aim_hold", .15 }, { "aim_released", .8 } } }, grenade_arc = { "arc_grenade", { { "aim_hold", .15 }, { "aim_released", .8 } } }, grenade_holy = { "holy_grenade", { { "aim_hold", .15 }, { "aim_released", .8 } } },
	grenade_box_ogryn = { "ogryn_grenade_box", { { "aim_hold", .95 }, { "aim_released", .8 } } }, grenade_box_ogryn_cluster = { "ogryn_grenade_box_cluster", { { "aim_hold", .95 }, { "aim_released", .8 } } }, grenade_ogryn_frag = { "ogryn_grenade_frag", { { "aim_hold", .5 }, { "aim_released", .8 } } }, grenade_ogryn_friend_rock = { "ogryn_grenade_friend_rock", { { "aim_hold", .45 }, { "aim_released", .8 } } },
	psyker_smite = { "psyker_smite", { { "charge_power_sticky", 1.6 }, { "use_power", .9 } } }, psyker_chain_lightning = { "psyker_chain_lightning", { { "charge_heavy", 1.2 }, { "shoot_heavy_hold", 2.2 } } }, psyker_throwing_knives = { "psyker_throwing_knives", { { "shoot", .5 }, { "shoot", .5 }, { "shoot", .5 }, { "shoot", .6 } } },
	preacher_relic = { "zealot_relic", { { "channel", 3.7 } } }, drone_area_buff = { "adamant_area_buff_drone", { { "instant_aim_drone", .1 }, { "instant_release_drone", 1 } } }, dauntless_drone_area_buff = { "dauntless_area_buff_drone", { { "instant_aim_drone", .1 }, { "instant_release_drone", 1 } } }, broker_stimm_field_crate = { "broker_stimm_field", { { "ability_pressed", .3 }, { "ability_released", .8 } } },
	psyker_shield = { "psyker_force_field", { { "place_force_field", .7 } } }, psyker_shield_dome = { "psyker_force_field_dome", { { "place_force_field", .7 } } }, dauntless_banner = { "dauntless_banner", { { "place_aim_start", .1 }, { "place_aim_end", 1 } } }, dauntless_beads = { "dauntless_prayer", { { "channel", 1.2 } } },
	dauntless_whip = { "dauntless_whip", { { "ability_pressed", .8 }, { "ability_pressed", .3 }, { "ability_pressed", .8 } } }, missile_launcher = { "missile_launcher", { { "shoot_charge", 4 } } }, dauntless_syringe_p1_m1 = { "dauntless_syringe", { { "select_lunge_or_use", .9 } } },
}
HAND.transonic_claw_p1_m1 = { "cryptic_transonic_claw", { { "lunge_aim_end", 1.2 } } }      -- drawn like a weapon: aims by itself, strikes on letting go
A.HAND, A.PRESS = HAND, PRESS
function A.ability_plan(u, kind, ab)
	if not ab then return nil end
	local tn = ab.ability_template
	-- some abilities carry a template that only marks them as used: what is pressed is the item in the hand
	local starts = false
	if tn and AT[tn] and AT[tn].actions then for _, a in pairs(AT[tn].actions) do if a.start_input then starts = true end end end
	local held = ab.inventory_item_name and HAND[ab.inventory_item_name:match("([%w_]+)$")]
	if tn == "cryptic_chordclaw" then starts = false end      -- its own template only aims; the strike is the claw's
	if tn and AT[tn] and AT[tn].action_inputs and (starts or not held) then
		local ai = AT[tn].action_inputs
		local p = ai.shout_pressed and PRESS.shout or ai.combat_ability_pressed and PRESS.veteran or ai.stance_pressed and PRESS.stance or ai.ability_pressed and PRESS.direct or ai.aim_pressed and { "aim_pressed", ai.aim_released and "aim_released" or nil, 0.15 } or nil
		if p then return { kind = kind, id = kind .. "_action", press = p, name = tn, ability = ab } end
	end
	local item = ab.inventory_item_name
	if not item and ab.name:find("throwing_knives") then return { kind = kind, quick = "zealot_throwing_knives", name = ab.name, ability = ab } end
	if not item and ab.name:find("flash_grenade") then return { kind = kind, quick = "quick_flash_grenade", name = ab.name, ability = ab } end
	local h = item and HAND[item:match("([%w_]+)$")]
	if h and WT[h[1]] then
		local slot = kind == "combat_ability" and "slot_combat_ability" or "slot_grenade_ability"
		local it = { name = item, weapon_template = h[1], base_stats = {}, perks = {}, traits = {}, item_type = "WEAPON" }
		u.items[slot] = it
		local ok, err = pcall(function () u.weapon_ext:on_wieldable_slot_equipped(it, slot, nil, {}, W.t) end)
		if ok then return { kind = kind, slot = slot, steps = h[2], repeats = h.repeats or 1, name = h[1], ability = ab } end
		T.missing("ability item " .. h[1] .. ": " .. tostring(err):sub(1, 80))
		return nil
	end
	T.missing("ability " .. tostring(ab.name))
end
function A.ready(u, plan)
	if not plan then return false end
	local ab = u.ability
	return ab:can_use_ability(plan.kind) and true or false
end
-- what a single hard blow is saved for: the boss first, then armour and ragers, then other elites and disablers; nobody spends it on the walking dead
local PREY = { monster = 10, carapace = 6, rager = 5, flak = 3 }
function A.prey(u, reach)
	local best, bs
	for i = 1, #W.enemies do
		local e = W.enemies[i]
		if HEALTH_ALIVE[e] and e.kind ~= "passive" and e.kind ~= "bomber" and (e.breed.tags.elite or e.breed.tags.monster or e.kind == "captain" or e.kind == "mutant") then
			local d = E.dist(u, e) - (e.breed.tags.monster and 1.5 or 0)
			if d < reach then
				local s = (PREY[A.class_of(e.breed)] or 3) - d * 0.3
				if e.health:current_health() < 800 then s = s - 4 end      -- anything finishes that one
				if s > 0 and (not bs or s > bs) then best, bs = e, s end
			end
		end
	end
	return best, bs
end
function A.fire(u, plan, t)
	u.casting = { plan = plan, step = 0, at = t, rep = 1, started = t }
	if plan.kind == "grenade_ability" then u.blitz_left, u.blitz_look = u.ability:remaining_ability_charges("grenade_ability"), t + 3 end
	-- the Chordclaw held strikes one target; tapped it sweeps (Axial Slash) or stabs, which is what a crowd calls for
	if plan.name == "cryptic_transonic_claw" and u.close >= 3 and u.talent:has_special_rule("cryptic_chordclaw_do_horizontal_swipe") and not (u.target and A.prey(u, 3.5) == u.target) then u.casting.steps = { { "instant_ability_use", 1.1 } } end
	u.input.q.weapon_action = nil
end
local function cast(u, t)
	local c = u.casting
	local p = c.plan
	if t - c.started > 9 then u.casting = nil u.input.q[p.id or "weapon_action"] = nil if p.slot and u.slot == p.slot then P.wield(u, u.main_slot or "slot_primary", t) end return end
	if t < c.at then return end
	if p.press then
		if u.input.q[p.id] and t - (c.asked or t) > 0.45 then u.input.q[p.id] = nil u.casting = nil return end      -- already done by itself, or refused
		if not u.input.q[p.id] then c.asked = t end
		c.step = c.step + 1
		if c.step == 1 then u.input:press(p.id, p.press[1], p.press[1]) c.at = t + (p.press[3] or 0.05)
		elseif c.step == 2 and p.press[2] then if u.input.q[p.id] then c.step = 1 return end u.input:press(p.id, p.press[2], p.press[2]) c.at = t + 0.05
		elseif u.input.q[p.id] == nil then u.casting = nil else c.step = c.step - 1 end
		return
	end
	if p.quick then u.input:press("weapon_action", "wield", "grenade_ability_pressed") u.casting = nil return end      -- thrown past the weapon in hand; the template asks for the button, not for the thing
	if c.step == 0 then
		u.main_slot = (u.slot == "slot_primary" or u.slot == "slot_secondary") and u.slot or u.main_slot
		P.wield(u, p.slot, t)
		c.step, c.at = 1, t + (c.steps and 0.05 or 0.3)
		return
	end
	if u.slot ~= p.slot then u.casting = nil u.input.q.weapon_action = nil return end      -- it was used and has been put away
	local s = (c.steps or p.steps)[c.step]
	if s then
		if c.pressed then
			if u.input.q.weapon_action == nil or t - c.pressed_at > 0.8 then u.input.q.weapon_action = nil c.pressed = nil c.step = c.step + 1 c.at = t + s[2] end
		else u.input:press("weapon_action", s[1], s[1]) c.pressed, c.pressed_at = true, t end
		return
	end
	if c.rep < p.repeats and A.ready(u, p) then c.rep, c.step = c.rep + 1, 1 return end
	u.casting = nil
	u.input.q.weapon_action = nil
	if u.slot == p.slot then P.wield(u, u.main_slot or "slot_primary", t) end
end

---------------------------------------------------------------- what the agent sees
local CLASS = {}
local function class_of(b)
	local c = CLASS[b.name]
	if c then return c end
	local n = b.name
	if b.tags.monster or n:find("captain") then c = "monster"
	elseif n == "chaos_ogryn_executor" or n == "chaos_ogryn_bulwark" or n == "chaos_ogryn_houndmaster" or n == "chaos_ogryn_gunner" then c = "carapace"
	elseif n:find("berzerker") then c = "rager"
	elseif b.tags.horde or n:find("poxwalker") and not b.tags.special or n:find("infected") or n:find("_melee$") or n:find("vanguard") then c = "horde"
	else c = "flak" end
	CLASS[n] = c
	return c
end
A.class_of = class_of
A.class_of = class_of
local DANGER = { renegade_netgunner = 10, chaos_hound = 9, chaos_armored_hound = 9, chaos_hound_mutator = 9, cultist_mutant = 8, cultist_mutant_mutator = 7, renegade_sniper = 9, chaos_poxwalker_bomber = 8, renegade_grenadier = 7, cultist_grenadier = 7, renegade_flamer = 8, cultist_flamer = 8, chaos_poxwalker_spewer = 5,
	renegade_gunner = 6.5, cultist_gunner = 6.5, chaos_ogryn_gunner = 6.5, renegade_plasma_gunner = 7, renegade_radio_operator = 6, renegade_shocktrooper = 5.5, cultist_shocktrooper = 5.5, renegade_berzerker = 5, cultist_berzerker = 5, renegade_executor = 4.5, chaos_ogryn_executor = 4.5, chaos_ogryn_bulwark = 2.5, chaos_ogryn_houndmaster = 4.5, renegade_assault = 3, cultist_assault = 3, renegade_rifleman = 2.6 }
local function danger(e) return DANGER[e.breed.name] or (e.breed.tags.monster or e.kind == "captain") and 5.6 or 1 end
A.danger = danger
-- up close people go for these before anything else: before the horde round them, and before far away specials and elites
local FOCUS = { renegade_berzerker = 1, cultist_berzerker = 1, renegade_executor = 1, chaos_ogryn_executor = 1, renegade_netgunner = 1, cultist_mutant = 1, cultist_mutant_mutator = 1, chaos_poxwalker_bomber = 1 }
local function focus(e, d) return FOCUS[e.breed.name] and max(0, min(1, (14 - d) / 7)) or 0 end      -- in full within 7 m, gone at 14
-- The split of work in a well drilled group. sniper: gunners and the specials that shoot, net, burn and throw. horde: thins the crowd. guard:
-- staggers and taunts what is round the team. boss: monsters and captains, and a hand for the guard. Factors on what an enemy is worth.
local DUTY = {
	sniper = { renegade_netgunner = 6, renegade_grenadier = 5, cultist_grenadier = 5, renegade_flamer = 5, cultist_flamer = 5, renegade_sniper = 6, chaos_hound = 2, chaos_armored_hound = 2, chaos_hound_mutator = 2, renegade_gunner = 2.5, cultist_gunner = 2.5, chaos_ogryn_gunner = 2.5, renegade_plasma_gunner = 2.5,
		cultist_mutant = .3, cultist_mutant_mutator = .3, chaos_poxwalker_bomber = .5, lesser = .6, boss = .5 },
	horde = { his = .4, lesser = 16, renegade_rifleman = 4, renegade_assault = 4, cultist_assault = 4, boss = .5, other = .5 },
	guard = { boss = .7, his = .4 },
	boss = { boss = 4, his = .4 },
}
local OWN = { veteran = "sniper", psyker = "horde", ogryn = "guard" }
-- what the others leave to the sniper unless it is close: he gets three quarters of the trappers, two thirds of the snipers, 6 of 10 bombers and flamers
local SNIPERS = { renegade_netgunner = true, renegade_sniper = true, renegade_grenadier = true, cultist_grenadier = true, renegade_flamer = true, cultist_flamer = true }
function A.duties()                                          -- every class its own job; doubles and gaps are filled by who suits best
	local free, left = { sniper = true, horde = true, guard = true, boss = true }, {}
	for i = 1, #W.players do local u = W.players[i] local d = OWN[u.build.archetype] if d and free[d] then u.duty, free[d] = d, nil else left[#left + 1] = u end end
	for _, d in ipairs({ "sniper", "horde", "guard", "boss" }) do
		if free[d] and #left > 0 then
			local bi, bv = 1, -1
			for i, u in ipairs(left) do local v = d == "sniper" and u.marksman or d == "horde" and u.crowd_value or d == "guard" and u.health:max_health() or 1 if v > bv then bi, bv = i, v end end
			-- with the usual vet, psyker and ogryn there is one left and one job left; missing classes are covered only by somebody able to
			if d == "boss" or #left > 1 or d == "sniper" and bv >= 0.6 then table.remove(left, bi).duty = d free[d] = nil end
		end
	end
	for _, u in ipairs(left) do u.duty = "boss" end
	W.sniper = nil
	for i = 1, #W.players do if W.players[i].duty == "sniper" then W.sniper = W.players[i] end end
	for i = 1, #W.players do local u = W.players[i] if u.duty == "boss" then u.co.help = u.co.help + (0.97 - u.co.help) * u.co.roles * 0.7 end end
end
local function at_mates(u, e)                                -- is this enemy on somebody else?
	if e.attack and e.attack.target ~= u then return true end
	for i = 1, #W.players do local p = W.players[i] if p ~= u and not p.gone then local dx, dy = p.pos.x - e.pos.x, p.pos.y - e.pos.y if dx * dx + dy * dy < 12 then return true end end end
	return false
end
local function sniper_up() local s = W.sniper return s and not (s.gone or s.downed or s.disabled) end
local function by_duty(u, e, w)
	local f = DUTY[u.duty]
	local boss = e.breed.tags.monster or e.kind == "captain"
	if not f then return boss and u.boss_pull or 1 end
	local m = f[e.breed.name] or f.his and SNIPERS[e.breed.name] and sniper_up() and E.dist(u, e) > 9 and f.his or boss and f.boss or w <= 1 and f.lesser or f.other or 1
	if (u.duty == "guard" or u.duty == "boss") and not boss and at_mates(u, e) then m = m * (u.duty == "guard" and 2 or 1.5) end
	local r = u.co.roles
	if boss then return (1 + (m - 1) * r) * u.boss_pull end
	if u.crowd_staff and u.duty == "horde" and r < 0.4 then r = 0.4 end      -- most staffs are crowd weapons in any group: real Psykers put 41% of their damage into the horde. The lightning staff reaches one or two and is for elites
	return 1 + (m - 1) * r
end
local BLAST = 6.5                                            -- a burster's explosion reaches 6 m
local function blast_hits_mates(u, e)
	for i = 1, #W.players do local p = W.players[i] if p ~= u and not p.gone and E.dist(p, e) < BLAST then return true end end
	return false
end
local function pull(u, e, d)                                 -- how much an enemy asks to be dealt with now
	local w = danger(e)
	if u.old_targets then return w * w / (1 + d / 22) end
	return w * w * exp(-d / (u.sk.reach * (1 + 1.6 * u.marksman))) * (1 + 2 * focus(e, d)) * by_duty(u, e, w)
end
local function look(u, t)                                     -- one pass over the enemies: who is close, who is worth shooting
	local px, py = u.pos.x, u.pos.y
	local near, n = u.near, 0
	local close, front, press, back = 0, 0, 0, 0
	local cx, cy = 0, 0
	local best, bs = nil, 0
	local nearest, nd = nil, 1e9
	local pack, elites, asleep = 0, 0, 0
	local hazard, gunner, burster
	local gd, crowd = 1e9, 0
	local boss, bd = nil, 18
	local sb, sbs = nil, 0                                   -- best sleeping target, for opening a fight
	local lean = 0
	for i = 1, #W.enemies do
		local e = W.enemies[i]
		if HEALTH_ALIVE[e] and e.kind ~= "passive" then
			local dx, dy = e.pos.x - px, e.pos.y - py
			local d2 = dx * dx + dy * dy
			if d2 < 2500 then
				local d = sqrt(d2)
				local awake = e.bb.perception.aggro_state == "aggroed"
				if awake and abs(e.pos.x - (u.mid or W.anchor.x)) < 25 then lean = lean + (e.pos.x > (u.mid or W.anchor.x) and 1 or -1) * (e.breed.challenge_rating or 1) end
				local seen = W.notices(u, e, d) and (d < 7 or FL.on or awake or abs(e.pos.y) <= 6 or abs(dx) <= 9)
				if awake and (e.gun or e.kind == "flamer" or e.kind == "grenadier" or e.kind == "netgunner") and d < 40 and d < gd then gunner, gd = e, d end
				if awake and not e.gun and d < 9 and not e.breed.tags.special then crowd = crowd + 1 end
				if awake and seen and e.kind == "bomber" and d < 9 then
					if d < 7 then hazard = e end
					if e.target == u then burster = e end
				end
				if awake and seen and d < bd and (e.breed.tags.monster or e.kind == "captain") then boss, bd = e, d end
				if awake and seen and d < nd and e.kind ~= "bomber" then nearest, nd = e, d end
				if d < 6.5 and awake and (seen or not FL.on) then
					n = n + 1
					near[n] = e
					if d < 3.4 and not e.staggered_until then close = close + 1 cx, cy = cx + dx, cy + dy press = press + (e.breed.challenge_rating or 1) end
				end
				if seen and awake then
					local w = danger(e)
					if d < 14 then pack = pack + 1 if e.breed.tags.elite then elites = elites + 1 end end
					-- worth of shooting it: danger, nearness, how hurt it is, whether friends are on it
					local s = pull(u, e, d)
					if e.tagged and t - e.tagged < 8 and u.co.focus > 0.5 then s = s * 1.5 end
					if e.holding or e.state == "leap" then s = s * 3 end
					if e.breed.tags.monster or e.kind == "captain" then s = s * (d < 16 and 1.25 or 0.7) end      -- a boss on top of the group is everybody's target
					if e.kind == "bomber" and d >= 7.5 and d < 26 then s = s * 2.2 end      -- the one thing that must not arrive
					if e.kind == "bomber" and u.duty == "sniper" and u.co.roles > 0.05 and blast_hits_mates(u, e) then s = s * (1 - u.co.roles) end      -- not onto one's own team
					if e.kind == "bomber" and d < 7.5 then s = 0 end      -- too close: it would go off in one's face
					if s > bs and (d > 3 or w > 3) then best, bs = e, s end
				elseif seen and d < 27 then
					local w = danger(e)
					asleep = asleep + 1
					local s = pull(u, e, d)
					if s > sbs then sb, sbs = e, s end
				end
			end
		end
	end
	-- a pack that has not noticed anybody: the group opens on it once it is ready
	if sb and nd > 14 and (W.engage or 0) <= t then
		if not W.opening_t or t - W.opening_t > 12 then W.opening_t = t + 0.6 + random() end
		if t >= W.opening_t then best, bs, pack, elites = sb, sbs, pack + asleep, elites end
	end
	u.boss, u.boss_d, u.lean = boss, bd, lean
	u.burster = burster
	u.asleep, u.hazard, u.gunner, u.gunner_d, u.crowd = asleep, hazard, gunner, gd, crowd
	for i = n + 1, u.nnear do near[i] = nil end
	u.nnear, u.close, u.press = n, close, press
	u.cx, u.cy = close > 0 and cx / close or 0, close > 0 and cy / close or 0
	u.best, u.best_s, u.nearest, u.nearest_d, u.pack, u.elites = best, bs, nearest, nd, pack, elites
end

---------------------------------------------------------------- choosing attacks from the bench table
local function value(row, cls) local c = row.class[cls] or row.class.horde return c end
local function lasting(c) local h = c[6] or 0 return h > 0.02 and 1 / (1 + 3.5 * h) or 1 end      -- share of the time left for firing once venting is counted: about 2.6 s for every three quarters of the bar
local function best_row(u, group, mix, near)
	local list = u.policy and u.policy[group]
	if not list or #list == 0 then return nil, 0 end
	local br, bv, all = nil, -1, 0
	local hold = u.duty == "guard" and 1 + 1.5 * u.co.roles or 1      -- the guard wants them off their feet more than dead
	for i = 1, #list do
		local v = 0
		for cls, n in pairs(mix) do
			local c = value(list[i], near and group == "ranged" and "near_" .. cls or cls)
			if c then v = v + n * (c[1] * lasting(c) + (cls == "horde" and c[3] * 400 or c[3] * 150) * hold) end
		end
		if v > bv then br, bv = list[i], v end
	end
	return br, bv
end
local mix = {}
local function ammo_left(u)
	local s = u.ud:read_component("slot_secondary")
	if (s.max_ammunition_reserve or 0) <= 0 then return 1, 1 end
	local clip, cmax = 0, 0
	for k, v in pairs(s.current_ammunition_clip) do if type(v) == "number" then clip = clip + v end end
	for k, v in pairs(s.max_ammunition_clip) do if type(v) == "number" then cmax = cmax + v end end
	return (s.current_ammunition_reserve + clip) / (s.max_ammunition_reserve + cmax), cmax > 0 and clip / cmax or 1, s.current_ammunition_reserve
end
A.ammo_left = ammo_left
local function heat(u)
	local s = u.ud:read_component("slot_secondary")
	return max(s.overheat_current_percentage or 0, u.ud:read_component("warp_charge").current_percentage or 0)
end
A.heat = heat
local function use(u, slot, row, target, t)
	u.target = target
	if u.slot ~= slot then
		if t < (u.swap_ok or 0) and (u.slot == "slot_primary" or u.slot == "slot_secondary") and not (slot == "slot_primary" and u.close >= 1) then return end
		u.swap_ok = t + (u.role == "melee" and 2.6 or 1.6)
		if u.reloading then u.reloading = nil end
		P.wield(u, slot, t)
		u.input.q.weapon_action = nil
		u.row, u.seq_i, u.pre_i = nil, 1, 1
		u.next_attack = t + 0.05
	end
	if u.row ~= row then
		-- a combination once begun is finished: nobody drops a half-drawn charge because the target changed
		if u.row and (u.seq_i > 1 or u.pre_i > 1 and u.pre_i <= #u.row.prefix) and t - (u.pressed_at or 0) < 3.6 then return end
		if u.row and u.input.q.weapon_action then u.input.q.weapon_action = nil end
		u.row, u.seq_i, u.pre_i = row, 1, 1
	end
end
local function mix_near(u)
	for k in pairs(mix) do mix[k] = nil end
	for i = 1, u.nnear do local e = u.near[i] if E.dist(u, e) < 4 then local c = class_of(e.breed) mix[c] = (mix[c] or 0) + (c == "horde" and 0.15 or c == "monster" and 1.6 or 1) end end
	return mix
end
local gaps = {}
local function melee_target(u)                                -- faces where the most enemies stand, elites and attackers first
	local best, bs = nil, -1
	for i = 1, u.nnear do gaps[i] = E.dist(u, u.near[i]) end   -- his own distances, now: kept on the enemy, the last one to look overwrote everybody else's
	for i = 1, u.nnear do
		local e = u.near[i]
		local d = gaps[i]
		if d < 4.2 and HEALTH_ALIVE[e] and e.kind ~= "bomber" then
			local s = 1 + (danger(e) - 1) * 0.6 * u.sk.priority + (u.old_targets and 0 or 2.5 * u.sk.priority * focus(e, d)) + (e.attack and e.attack.target == u and 0.6 or 0) + (d < 2.6 and 1.5 or 0) - (e.staggered_until and 0.2 or 0)
			local ex, ey = e.pos.x - u.pos.x, e.pos.y - u.pos.y
			for j = 1, u.nnear do local o = u.near[j] if o ~= e and gaps[j] < 3 then local dot = (ex * (o.pos.x - u.pos.x) + ey * (o.pos.y - u.pos.y)) / max(0.3, d * gaps[j]) if dot > 0.6 then s = s + 0.35 end end end
			if (e.breed.tags.monster or e.kind == "captain") then s = s + 1.5 * (u.boss_pull - 1) end
			if u.duty == "boss" and (e.breed.tags.monster or e.kind == "captain") then s = s + 2 * u.co.roles
			elseif (u.duty == "guard" or u.duty == "boss") and e.attack and e.attack.target ~= u then s = s + 1.2 * u.co.roles end
			if e == u.target then s = s + 0.6 end
			if s > bs then best, bs = e, s end
		end
	end
	return best
end
A.look, A.melee_target = look, melee_target
-- next to a Veteran everybody else goes easy on the gun: they act as if they had less left, so hordes and riflemen are for the blade and
-- the ammunition goes to what is dangerous. What one really has still counts for bosses, disablers and the like
A.THRIFT = 0.25
function A.felt_ammo(u, ammo)
	if u.build.archetype == "veteran" or u.caster then return ammo end
	for i = 1, #W.players do local p = W.players[i] if p ~= u and p.build.archetype == "veteran" and (p.ud:read_component("slot_secondary").max_ammunition_reserve or 0) > 0 then return ammo - A.THRIFT end end
	return ammo
end
-- weapons that need no ammunition or cooling can be used freely; the rest is saved as it runs low
local function decide(u, t)
	local sk = u.sk
	local ammo, clip = ammo_left(u)
	local felt = A.felt_ammo(u, ammo)
	local saves = felt < ammo
	local hot = heat(u)
	local mt = melee_target(u)
	-- a burster right on its way to him: no time for the gun any more
	local b = u.burster
	if b and HEALTH_ALIVE[b] and E.dist(u, b) < 7.5 and A.shoves(u, b) then
		if u.slot ~= "slot_primary" then u.reloading, u.vent, u.want_reload = nil, nil, nil P.wield(u, "slot_primary", t) u.input.q.weapon_action, u.row = nil, nil end
		if u.close == 0 then u.target = b u.row = nil return end
	end
	local locked = u.close >= 1 or u.nearest_d < (u.frail and 2.4 or 3.6)
	-- somebody is being held: that comes first
	local h = u.rescue_target
	if h and HEALTH_ALIVE[h] then
		local d = E.dist(u, h)
		if d < 3.2 then for k in pairs(mix) do mix[k] = nil end mix[class_of(h.breed)] = 1 local row = best_row(u, "melee", mix, true) if row then use(u, "slot_primary", row, h, t) return end end
		if ammo > 0.02 and hot < 0.95 then for k in pairs(mix) do mix[k] = nil end mix.special = 1 local row = best_row(u, "ranged", mix) if row then use(u, "slot_secondary", row, h, t) return end end
	end
	if u.reloading and not locked then return end
	-- the sniper of a drilled group loads as soon as there is a little room, not only once all is quiet
	if u.duty == "sniper" and u.co.roles > 0.25 and not u.caster and clip <= 0.12 and ammo > 0.03 and u.close <= 1 and u.nearest_d > 2 and not u.in_cover then
		if u.reloading then return end
		if u.slot ~= "slot_secondary" then P.wield(u, "slot_secondary", t) u.row = nil end
		u.want_reload = true
		return
	end
	if not u.nearest and u.best and (clip < 0.4 or hot > 0.6) then u.best = nil end      -- not with an empty gun
	local tgt = u.best
	-- the sniper of a drilled group shoots what is his with more of them around him, and sees it through: the others keep the crowd off
	local his = tgt and u.duty == "sniper" and not u.caster and SNIPERS[tgt.breed.name] or false
	local room = his and 1 + floor(3 * u.co.roles + 0.3) or 1
	if tgt and random() > sk.priority and not (room > 1 and u.target == tgt and u.slot == "slot_secondary") then tgt = u.nearest his, room = false, 1 end
	local far = tgt and not u.old_targets and E.dist(u, tgt) > 14 and (u.close > room or room == 1 and u.marksman < 0.6 and (u.close >= 1 or u.nearest_d < 5))      -- with somebody at one's throat, what is far away waits
	local urgent = tgt and not far and (danger(tgt) >= 5 and u.nearest_d > (room > 1 and 1.5 or 2.4) and u.close <= max(2, room) or tgt.kind == "bomber" and u.close <= 1)
	-- a staff's owner who runs hot lets the peril out and goes on casting; drawing a sword is for the very worst
	if u.caster and hot > 0.8 and u.close <= 4 and not u.reloading then
		if u.slot ~= "slot_secondary" then P.wield(u, "slot_secondary", t) u.row = nil end
		u.vent = true
		return
	end
	-- a boss in range and a gun that hurts it more than the blade does: that is what the ammunition was saved for
	if u.boss_gun and not u.caster and u.boss and HEALTH_ALIVE[u.boss] and u.close <= 3 and ammo > 0.02 and clip > 0 and hot < 0.8 and not u.reloading and not u.in_cover then
		for k in pairs(mix) do mix[k] = nil end
		mix.monster = 1
		local row = best_row(u, "ranged", mix, u.boss_d < 5)
		local short = row and row.class.special[1] < 0.35 * row.class.near_horde[1]
		if row and u.boss_d < (short and 8 or 18) and not u.boss.masked and W.view(u.pos, u.boss.pos) then use(u, "slot_secondary", row, u.boss, t) return end
	end
	if locked and not (urgent and u.close <= room) then
		local m = mix_near(u)
		local row, v = best_row(u, "melee", m, true)
		-- With somebody at arm's length the blade comes out, whatever the gun would do: it blocks, it shoves, and its kills give toughness back. Good Veterans with a
		-- plasma gun, shotgun or boltgun deal two thirds of their damage with the sword, Zealots with a flamer nearly all. Only a staff stays in the hand, and
		-- a gun just drawn for somebody is used first
		local rr = best_row(u, "ranged", m, true)
		if rr and ammo > 0.12 and hot < (u.caster and 0.88 or 0.8) and clip > 0 and not u.reloading then
			local drawn = u.slot == "slot_secondary" and t < (u.swap_ok or 0) - 1.4 and u.close <= 1
			if drawn or u.caster or u.frail then use(u, "slot_secondary", rr, mt or tgt, t) return end
		end
		if row and mt then
			if u.slot == "slot_primary" and u.row and random() < sk.sloppy * 0.3 then return end
			if random() < sk.sloppy then row = u.policy.melee[random(#u.policy.melee)] if row.name:find("S") then row = u.policy.melee[1] end end
			if u.row and u.slot == "slot_primary" and u.row_until and t < u.row_until and u.target and HEALTH_ALIVE[u.target] and E.dist(u, u.target) < 4 then u.target = mt return end
			u.row_until = t + 1.2 + random() * 1.5
			use(u, "slot_primary", row, mt, t)
			return
		end
	end
	-- a horde walking up is what a flamer is carried for
	if u.role == "melee" and u.crowd_gun and not u.caster and (u.crowd or 0) >= 6 and u.close <= 1 and u.nearest and u.nearest_d > 1.8 and u.nearest_d < 9 and felt > 0.6 and clip > 0 and hot < 0.8 and not u.in_cover then
		for k in pairs(mix) do mix[k] = nil end
		mix.horde = 1
		local row = best_row(u, "ranged", mix, u.nearest_d < 4)
		if row then use(u, "slot_secondary", row, u.nearest, t) return end
	end
	-- blade fighters draw the gun for what matters or while nothing is near, not for every rifleman
	if tgt and u.role == "melee" and not u.frail and not u.caster and not (room > 1 and urgent) and u.slot ~= "slot_secondary" and (danger(tgt) < 5 and u.nearest_d < 11 or u.nearest_d < 5 and (u.crowd or 0) >= 3) then tgt = nil end
	if tgt and u.role == "melee" and not u.caster and clip <= 0.05 and u.nearest_d < 11 then tgt = nil end      -- no reloading in the thick of it
	if tgt and not u.in_cover then
		local d = E.dist(u, tgt)
		local cls = class_of(tgt.breed)
		for k in pairs(mix) do mix[k] = nil end
		mix[danger(tgt) >= 6 and cls == "flak" and "special" or cls] = 1
		local row, v = best_row(u, "ranged", mix)
		local w = danger(tgt)
		-- ammunition is scarce at Havoc 40: common enemies are left for the blade unless the gun runs on heat or peril
		local free = row and row.class.horde[4] <= 0.01
		local worth = free or w >= 4 and ammo > 0.03 or w >= 2.5 and felt > 0.3 or (u.role == "ranged" or u.frail) and felt > 0.35 or felt > 0.9
		-- flamers, purgatus and the like only reach a few metres
		local short = row and row.class.special[1] < 0.2 * row.class.near_horde[1]
		if row and v > 40 and worth and hot < (u.caster and 0.88 or 0.82) and d > 2.2 and (not short or d < 9) and not tgt.masked and W.view(u.pos, tgt.pos) then use(u, "slot_secondary", row, tgt, t) return end
	end
	if mt then local m = mix_near(u) local row = best_row(u, "melee", m, true) if row then use(u, "slot_primary", row, mt, t) return end end
	-- nothing in reach: look at the nearest one, tidy up. The gun's last order ends here, or it would go on firing at whoever is looked at
	u.target = u.nearest
	if u.slot == "slot_secondary" and not u.reloading then u.row, u.input.q.weapon_action, u.seq_i, u.pre_i = nil, nil, 1, 1 end
	if hot > 0.35 and u.nearest_d > 6 or hot > 0.8 then u.vent = true end
	if clip < 0.55 and ammo > 0.02 and u.nearest_d > (u.role == "melee" and 14 or 7) and (select(3, ammo_left(u)) or 1) > 0 then u.want_reload = true end
	if u.slot == "slot_secondary" and u.nearest_d < 8 and not u.reloading and not u.caster then P.wield(u, "slot_primary", t) u.row = nil end
end

---------------------------------------------------------------- pressing the buttons
-- a short fixed series of presses (block, push, follow-up); anything the weapon does not accept in time is dropped
local function run_macro(u, t)
	local m = u.macro
	local q = u.input.q
	if q.weapon_action and t - m.at > 0.55 then q.weapon_action = nil u.macro = nil return end
	if q.weapon_action then return end
	if t < m.at + (m.wait or 0) then return end
	m.i = m.i + 1
	local tok = m[m.i]
	if not tok then u.macro = nil u.seq_i, u.pre_i = 1, 1 return end
	u.input:press("weapon_action", tok, tok)
	m.at, m.wait = t, tok == "push" and 0.25 or 0
end
local function wants_push(u, t)
	if u.slot ~= "slot_primary" or t < (u.push_at or 0) or u.close < 3 then return false end
	local inputs = WT[u.build.melee.template].action_inputs
	if not inputs.push or u.ud:read_component("stamina").current_fraction < 0.35 then return false end
	local tight = 0
	for i = 1, u.nnear do local e = u.near[i] if E.dist(u, e) < 2.5 and not e.staggered_until and not e.breed.tags.monster then tight = tight + 1 end end
	if tight < 3 then return false end
	u.push_at = t + ((random() < u.sk.push and 1.6 or 4) + random()) * (u.duty == "guard" and 1 - 0.45 * u.co.roles or 1)
	return true
end
-- a blow or shot the weapon has taken, not only one that was asked for: that is what the count, the clock of a burst and the breather go by
local function struck(u, t, row, melee)
	if not melee then u.stat.shots = u.stat.shots + 1 return end
	u.stat.swings = u.stat.swings + 1
	if t - (u.struck_t or -9) > 2 then u.burst = nil end      -- the last fight's clock has run out: this one starts fresh
	u.struck_t = t
	u.burst = u.burst or t + u.sk.burst * (0.4 - log(max(0.05, random())) * 0.6)
	if t >= u.burst then
		u.burst, u.rest_until = nil, t + 0.6 - log(max(0.03, random())) * u.sk.rest
		u.seq_i, u.pre_i = 1, 1
		u.power_up = #row.prefix == 0 and row.loop[1] == "special_action" and t + 0.35 or nil      -- the breather is when a weapon gets powered up
	end
end
local function press_attack(u, t)
	if u.macro then return run_macro(u, t) end
	if wants_push(u, t) then u.input.q.weapon_action = nil u.macro = { "block", "push", WT[u.build.melee.template].action_inputs.push_follow_up and "push_follow_up" or nil, i = 0, at = t } E.count("push") return run_macro(u, t) end
	local row = u.row
	local q = u.input.q
	if u.slot ~= "slot_secondary" then u.reloading = nil end
	-- venting or reloading that a held charge does not let through: put the weapon away and take it out again
	if (u.vent or u.reloading) and u.slot == "slot_secondary" then
		if q.weapon_action and u.ud:read_component("weapon_action").current_action_name ~= "action_wield" then u.stuck_t = u.stuck_t or t else u.stuck_t = nil end
		if u.stuck_t and t - u.stuck_t > 1 then u.stuck_t = nil q.weapon_action = nil P.wield(u, "slot_primary", t) P.wield(u, "slot_secondary", t) E.count("unstuck hands") return end
	else u.stuck_t = nil end
	if u.slot == "slot_secondary" then
		local ammo, clip, reserve = ammo_left(u)
		if reserve and reserve <= 0 then                                   -- nothing left to load
			u.want_reload, u.reloading = nil, nil
			if clip <= 0.001 and q.weapon_action == nil then P.wield(u, "slot_primary", t) u.row = nil return end
		end
		if (clip <= 0.001 or u.want_reload) and ammo > 0.01 and (reserve or 1) > 0 and not u.reloading then u.reloading, u.want_reload = t, nil q.weapon_action = nil end
		if u.reloading then
			local cur = u.ud:read_component("weapon_action").current_action_name
			local rin = B.reload_input(WT[u.build.ranged.template])
			if clip > 0.98 or t - u.reloading > 8 or not rin or clip > 0 and cur == "none" and t - u.reloading > 1.2 then u.reloading = nil q.weapon_action = nil u.seq_i, u.pre_i = 1, 1
			elseif not q.weapon_action and not cur:find("reload") then u.input:press("weapon_action", rin, rin) end
			return
		end
		if u.vent then
			if heat(u) < (u.caster and u.pack > 0 and 0.5 or 0.12) or u.close >= (u.caster and 5 or 2) then u.vent = nil q.weapon_action = nil if u.input.last == "vent" then u.input:press("weapon_action", "vent_release", "vent_release") end return end
			if not q.weapon_action and not u.ud:read_component("weapon_action").current_action_name:find("vent") then u.input:press("weapon_action", "vent", "vent") end
			return
		end
	elseif u.want_reload or u.vent then
		if u.nearest_d > 7 then P.wield(u, "slot_secondary", t) u.row = nil return else u.want_reload, u.vent = nil, nil end
	end
	local tg = u.target
	if u.in_cover and u.slot == "slot_secondary" and not u.reloading then local _, clip = ammo_left(u) if clip < 0.6 then u.want_reload = true end if heat(u) > 0.4 then u.vent = true end end
	-- only enemies have a size: a friend the syringe was for is nobody to strike
	if not row or not tg or not tg.size or not HEALTH_ALIVE[tg] or u.in_cover then
		local off = B.trigger(u)                                 -- off the trigger: a gun that fires as long as the button is held would go on without a target
		if off then if q.weapon_action ~= off then u.input:press("weapon_action", off, off) end
		elseif q.weapon_action and not u.blocking then q.weapon_action = nil end
		return
	end
	local melee = u.slot == "slot_primary"
	if u.asked and not q.weapon_action then
		if u.input.last == u.asked and (u.input.last_t or -1) >= u.asked_t then struck(u, t, u.asked_row, u.asked_melee) end
		u.asked = nil
	end
	if melee and E.dist(u, tg) > D.blade_reach(u) + tg.size then return end
	if q.weapon_action then
		if t - (u.pressed_at or 0) > 1.7 then q.weapon_action = nil u.seq_i, u.pre_i = 1, 1 end
		return
	end
	if melee and u.power_up and t >= u.power_up then
		u.power_up = nil
		if row.loop[1] == "special_action" and u.seq_i == 1 and u.close <= 4 and not u.blocking and not B.powered(u, "special_action") then u.input:press("weapon_action", "special_action", "special_action") u.pressed_at, u.seq_i = t, 2 return end
	end
	if t < u.next_attack or melee and t < (u.rest_until or 0) and not u.rescue_target then return end
	local tok
	if u.pre_i <= #row.prefix then tok = row.prefix[u.pre_i] else tok = row.loop[u.seq_i] end
	if B.powered(u, tok) then
		if u.pre_i <= #row.prefix then u.pre_i = u.pre_i + 1 else u.seq_i = u.seq_i % #row.loop + 1 end
		if u.pre_i <= #row.prefix then tok = row.prefix[u.pre_i] else tok = row.loop[u.seq_i] end
	end
	local how = B.hands(u, tok)
	if how == "on" then
		if u.pre_i <= #row.prefix then u.pre_i = u.pre_i + 1 else u.seq_i = u.seq_i % #row.loop + 1 end
		u.pressed_at = t
		return
	elseif how == "lost" then
		if u.seq_i > 1 or u.pre_i > 1 then u.seq_i, u.pre_i = 1, 1 return end
	elseif how then u.input:press("weapon_action", how, how) u.pressed_at = t return end
	if tok:sub(1, 1) == "~" and not B.waited(u, tok, t - (u.pressed_at or t)) then return end
	if u.pre_i <= #row.prefix then u.pre_i = u.pre_i + 1
	else
		u.seq_i = u.seq_i + 1
		if u.seq_i > #row.loop then u.seq_i = 1 if melee then u.next_attack = t + u.sk.idle * -log(max(0.05, random())) * 0.5 end end
	end
	if tok:sub(1, 1) ~= "~" then u.input:press("weapon_action", tok, tok) end
	u.pressed_at = t
	if tok:find("light_attack") or tok:find("heavy_attack") or not melee and tok:find("shoot") and not tok:find("release") then u.asked, u.asked_t, u.asked_row, u.asked_melee = tok, t, row, melee end
end

---------------------------------------------------------------- answering attacks
-- Who takes cover, and until when: with toughness below the one, until it is above the other. Good players move at 3.3 m/s on average with nobody
-- within 5 m and shooters about, so they do not sit behind walls for long
A.COVER = { below = 0.5, enough = 0.8 }
-- Cover is a place: the nearest floor within a few steps that the shooters do not see. Without one there is no cover, only keeping on the move
function A.shelter(u, by)
	local eyes = { by }
	for i = 1, #W.enemies do local e = W.enemies[i] if e ~= by and e.gun and HEALTH_ALIVE[e] and (e.state == "shoot" or e.state == "aim") and e.target == u and #eyes < 4 then eyes[#eyes + 1] = e end end
	for r = 1, 6 do
		local n = r * 6
		for i = 1, n do
			local a = (i + u.index * 0.3) / n * 2 * pi
			local x, y = u.pos.x + cos(a) * r, u.pos.y + sin(a) * r
			if FL.ok(x, y) and FL.clear(u.pos.x, u.pos.y, x, y) and not T.fire_at({ x = x, y = y }) then
				local safe = true
				for k = 1, #eyes do if FL.sight(eyes[k].pos.x, eyes[k].pos.y, x, y) then safe = false break end end
				if safe then return { x = x, y = y } end
			end
		end
	end
end
local function take_cover(u, by, from, till, side)           -- answers whether there is any
	if FL.on then
		if u.tough:current_toughness_percent() > A.COVER.below then return false end
		u.shelter = A.shelter(u, by)
		if not u.shelter then return false end
	end
	u.cover_from, u.cover_until, u.cover_side = from, till, side
	return true
end
local function crammed(u, x, y)                              -- how many stand about a spot, the nearer the more
	local n = 0
	for i = 1, u.nnear do local o = u.near[i] if HEALTH_ALIVE[o] then local d = sqrt((o.pos.x - x) ^ 2 + (o.pos.y - y) ^ 2) if d < 2.5 then n = n + 2.5 - d end end end
	return n
end
local function away_from(u, e, side)
	local dx, dy = u.pos.x - e.pos.x, u.pos.y - e.pos.y
	local d = max(0.1, sqrt(dx * dx + dy * dy))
	dx, dy = dx / d, dy / d
	local s = side or (u.pos.y > 8 and -1 or u.pos.y < -8 and 1 or (random() < 0.5 and 1 or -1))
	if FL.on then                                            -- to the side where there is room
		if not side then s = random() < 0.5 and 1 or -1 end
		if not FL.clear(u.pos.x, u.pos.y, u.pos.x - dy * s * 2.5, u.pos.y + dx * s * 2.5) and FL.clear(u.pos.x, u.pos.y, u.pos.x + dy * s * 2.5, u.pos.y - dx * s * 2.5) then s = -s end
	end
	-- to the side with fewer of them, if he looks
	if u.nnear > 1 and random() < 0.5 + 0.5 * u.sk.look then
		local a, b = crammed(u, u.pos.x - dy * s * 2.5, u.pos.y + dx * s * 2.5), crammed(u, u.pos.x + dy * s * 2.5, u.pos.y - dx * s * 2.5)
		if b < a - 0.5 and (not FL.on or FL.clear(u.pos.x, u.pos.y, u.pos.x + dy * s * 2.5, u.pos.y - dx * s * 2.5)) then s = -s end
	end
	local lx, ly = -dy * s, dx * s
	return dx, dy, lx, ly
end
-- A blow no block stops (Crushers, Maulers). Everybody knows its wind-up, and knows that a dodge already under way when it comes down to it does
-- not count (BtMeleeAttackAction: one window, half a second, closed for whoever enters it dodging)
local function crushing(a)
	local k = a.attack
	if not k then return false end
	if k.crushing == nil then
		local o = k.override and k.override[k.i]
		local p = o and o.override_damage_profile or k.a.damage_profile
		k.crushing = type(p) == "table" and p.unblockable or false
	end
	return k.crushing
end
-- A flurry or a swing that takes in everybody in front: stepping aside leaves one within its reach, and the next blow of a flurry turns along. Away from it
local function wide(k) return k.sweep or #k.times > 1 end
-- A burster that got through is met by the one it is after: blade out while it still runs, shoved as it lunges. Thought of once for each of them
function A.shoves(u, e)
	local plans = u.shove_plans
	if not plans then plans = setmetatable({}, { __mode = "k" }) u.shove_plans = plans end
	if plans[e] == nil then
		if e.target ~= u or u.casting or u.using or u.helping then return false end
		plans[e] = u.ud:read_component("stamina").current_fraction > 0.15 and random() < u.sk.avoid_blast * 0.8
	end
	return plans[e] and e.target == u
end
local function react(u, t)
	local inc = u.incoming
	local sk = u.sk
	local n = 0
	-- a grab, a sniper or an overhead on its way: the dodge is kept for that one, smaller blows are blocked instead
	local big
	for i = 1, #inc do local a = inc[i] if a.act and (a.grab or a.sniper or a.crush) and a.at > t and a.at - t < (a.crush and 1.1 or 0.9) then big = a end end
	u.big_at = big and big.at or nil
	for i = 1, #inc do
		local a = inc[i]
		local e = a.e
		local live = t <= a.at + 0.05 and (HEALTH_ALIVE[e] or a.ground) and not (a.attack and e.attack ~= a.attack) and not (e.staggered_until and not a.ground)
		if live then
			if not a.done and t >= a.seen + sk.react * (0.8 + 0.4 * random()) then
				a.done = true
				local tags = e.breed.tags
				local p = a.grab and sk.avoid_grab or a.sniper and sk.avoid_sniper or a.burst and sk.avoid_shot or a.blast and sk.avoid_blast or a.ground and sk.avoid_blast or (tags.elite or tags.ogryn or tags.monster or e.kind == "captain") and sk.avoid_heavy or sk.avoid_light
				-- attention is limited: a crowd, an attacker behind one's back, being busy
				local dx, dy = e.pos.x - u.pos.x, e.pos.y - u.pos.y
				local d = max(0.1, sqrt(dx * dx + dy * dy))
				local away = t - (u.turned_t or -9) < 0.12                  -- on the run, with his back to them
				local dot = (dx * (away and u.turned_x or u.face_x or 1) + dy * (away and u.turned_y or u.face_y or 0)) / d
				local load = max(0, u.close - 2) * 0.05 + (dot < -0.2 and 0.5 or dot < 0.4 and 0.2 or 0) + (u.helping and 0.35 or 0) + (u.casting and 0.3 or 0)
				load = load + (A.FRONT[u.build.archetype] or 0) * (W.cfg.front_load or 1)
				if a.grab or a.sniper then load = load * 0.35 end             -- hounds, trappers, mutants and snipers announce themselves loudly
				local kind = a.grab and "grab" or a.sniper and "sniper" or a.burst and "burst" or a.blast and "blast" or a.ground and "ground" or tags.monster and "monster" or (tags.elite or tags.ogryn or e.kind == "captain") and "heavy" or "light"
				E.count("seen " .. kind)
				if a.attack then a.attack.kind = kind end
				if random() < sigm(logit(p) - load) then
					-- answered means in time: early enough to be out of reach when it lands, late enough to count
					a.act, a.crush = true, crushing(a) or nil
					a.lead = e.kind == "mutant" and 0.24 + 0.1 * random() or (a.crush or a.attack and wide(a.attack)) and 0.22 + 0.2 * random() or 0.17 + 0.18 * random()
					if a.attack then a.attack.answered = true end else E.count("missed " .. kind) end
			end
			if a.act then
				if a.blast then
					-- with a blade in hand it is met and shoved away as it lands; otherwise away from it at once
					local d = E.dist(u, e)
					if not a.plan then a.plan = A.shoves(u, e) and u.slot == "slot_primary" and not u.casting and "shove" or "flee" end
					if a.plan == "shove" and u.slot ~= "slot_primary" then a.plan = "flee" end      -- he has drawn the gun meanwhile
					if a.plan == "shove" and d >= 3 and t < a.at - 0.3 then u.stands_for = e u.stands_until = a.at
					else
						a.act = nil
						u.stands_for = nil
						if a.plan == "shove" and d < 3.4 then
							local dx, dy = (e.pos.x - u.pos.x) / max(d, 0.3), (e.pos.y - u.pos.y) / max(d, 0.3)
							FL.put(e.pos, e.pos.x + dx * 4.5, e.pos.y + dy * 4.5, 13)
							E.interrupt(e, "pushed") Stamina.drain(u, 1, t) E.count("burster shoved")
							u.flee, u.flee_from = t + 1.1, e.pos
						else
							u.flee, u.flee_from = a.at + 0.05, e.pos
							local ax, ay = away_from(u, e) PL.dodge(u, ax, ay)
						end
					end
				elseif a.ground then
					if t >= a.at - 1 then u.flee, u.flee_from = t + 1.4, a.ground a.act = nil end
				elseif a.burst then
					if t >= a.at - 0.25 then
						a.act = nil
						local d = E.dist(u, e)
						if not a.flame and d > 6 and u.close == 0 and random() < sk.cover and take_cover(u, e, t + 0.35 + random() * 0.4, t + 1.8 + random() * 1.8) then
						else u.strafe_until, u.strafe_side = t + 1.4, random() < 0.5 and 1 or -1 local _, _, lx, ly = away_from(u, e) if PL.dodge(u, lx, ly) then u.slide_until = t + 1.15 end end
					end
				elseif t >= a.at - a.lead then
					a.act = nil
					local side = u.dodge_side
					if a.beside then                                  -- meant for somebody else: out of the line between the two, whichever way is shorter
						local fx, fy = a.beside.pos.x - e.pos.x, a.beside.pos.y - e.pos.y
						side = fx * (u.pos.y - e.pos.y) - fy * (u.pos.x - e.pos.x) >= 0 and 1 or -1
					end
					local ax, ay, lx, ly = away_from(u, e, side)
					local ok
					if big and a ~= big and not a.grab and not a.sniper and not a.crush then ok = false
					elseif a.pushable and u.slot == "slot_primary" and a.lead < 0.5 and random() < 0.35 then u.pushing_until = a.at + 0.15 if a.blast then require("scripts/utilities/attack/stagger").force_stagger(e, "medium", V3(-ax, -ay, 0), 1.5, 1, 0.3, u) u.flee, u.flee_from = t + 1, e.pos end ok = true
					elseif a.grab or a.sniper then ok = PL.dodge(u, lx, ly)
					elseif a.blast then ok = PL.dodge(u, ax, ay) u.flee, u.flee_from = t + 0.8, e.pos
					elseif a.attack and wide(a.attack) then ok = PL.dodge(u, ax + lx * 0.3, ay + ly * 0.3)
					elseif u.close >= 3 then ok = PL.dodge(u, ax * 0.85 + lx * 0.5, ay * 0.85 + ly * 0.5)
					else ok = PL.dodge(u, lx * 0.85 + ax * 0.5, ly * 0.85 + ay * 0.5) end
					if not ok and (a.grab or a.sniper or a.crush) and t < a.at - 0.03 then a.act = true a.lead = 1      -- not possible this instant: again at once
					elseif ok then u.dodge_side = random() < 0.65 and u.dodge_side or (random() < 0.5 and 1 or -1)
					-- the dodge under way covers this one too, but only if it began after the blow's window opened
					elseif u.mv.is_dodging and not (big and a ~= big) and (not a.attack or (u.dodge_from or -9) >= a.at - (a.attack.a.dodge_window or 0.5)) then
					elseif u.slot == "slot_primary" and not a.grab and not a.blast and u.ud:read_component("stamina").current_fraction > 0.12 then u.blocking = a.at + 0.12 u.stat.blocks = u.stat.blocks + 1
					elseif a.attack and t < a.at - 0.05 then a.act, a.lead = true, 1 end      -- nothing to block with: a new dodge as soon as his feet let him
				end
			end
			n = n + 1
			inc[n] = a
		end
	end
	for i = #inc, n + 1, -1 do inc[i] = nil end
	if u.blocking then
		local cur = u.ud:read_component("block").is_blocking
		if t > u.blocking then if cur or u.input.q.weapon_action == "block" then u.input:press("weapon_action", "block_release", "block_release") end u.blocking = nil u.seq_i, u.pre_i = 1, 1
		elseif not cur and u.input.q.weapon_action ~= "block" then u.input:press("weapon_action", "block", "block") end
	end
end

-- being shot at: get behind something if nothing is at one's throat, otherwise keep dodging and sliding
local function under_fire(u, t)
	local by = u.fired_by
	if not by or t - (u.fired_on or -9) > 0.45 or not HEALTH_ALIVE[by] or t < (u.fire_think or 0) then return end
	u.fire_think = t + 0.25 + 0.2 * random()
	if (u.big_at or 0) > t then return end                            -- the dodge is kept for the grab that is coming
	if u.in_cover or u.cover_until or E.dist(u, by) < 4.5 or random() > u.sk.avoid_shot then return end
	if not (u.close == 0 and not u.helping and not u.using and not u.casting and random() < u.sk.cover and take_cover(u, by, t + 0.3 + random() * 0.5, t + 1.6 + random() * 2, random() < 0.5 and 1 or -1)) then
		local _, _, lx, ly = away_from(u, by, u.strafe_side)
		if PL.dodge(u, lx, ly) then u.slide_until = t + 1.15 u.strafe_side = -(u.strafe_side or 1) end
	end
end

---------------------------------------------------------------- when to use the ability and the blitz
local function charges_left(u) return u.ability:remaining_ability_charges("grenade_ability") end
local function abilities(u, t)
	if u.blitz_look and t >= u.blitz_look then
		u.blitz_look = nil
		if u.ability:remaining_ability_charges("grenade_ability") < u.blitz_left then u.stat.blitz_spent = u.stat.blitz_spent + 1 end
	end
	if u.casting or t < u.ability_at then return end
	u.ability_at = t + 0.25
	local sk = u.sk
	local sight = U.look(u, t)
	local c = u.combat
	if u.lifts then                                              -- somebody is down within reach of the shout: seen, thought of, shouted
		local mate = c and A.ready(u, c) and A.lying(u, A.lift_reach(u) - 0.3)
		if not mate then u.lift_at = nil
		elseif not u.lift_at then u.lift_at = t + 0.3 + u.co.help_delay * 0.6 * -log(max(0.05, random()))
		elseif t >= u.lift_at then
			u.lift_at, c.think_at, u.lifted_mate = nil, nil, t
			A.fire(u, c, t)
			W.team_ability_t, W.team_ability_by = t, u
			E.count("shout lifts")
			return
		end
	end
	if c then
		local tg, _, note = U.moment(u, c, sight, t)
		if tg then
			if tg ~= true then u.target = tg elseif u.nearest then u.target = u.nearest end
			c.think_at, c.used_t = sight.boss_d < 5 and c.name == "cryptic_transonic_claw" and t or nil, t      -- the claw's charges go into a boss one after the other
			A.fire(u, c, t)
			if note then E.count(note .. " for others") end
			W.team_ability_t, W.team_ability_by = t, u
			return
		end
	end
	local b = u.blitz
	if u.medic and A.ready(u, b) and (sight.elites > 0 or sight.boss or sight.around >= 6) then      -- the Medicae skull: seen, thought of, sent. With little about, a hand does it as well
		local mate = A.fallen(u, 25)
		if not mate then u.mate_at = nil
		elseif not u.mate_at then u.mate_at = t + 0.6 + sk.ability_think * 0.3 * -log(max(0.05, random()))
		elseif t >= u.mate_at then
			u.mate_at, u.order_ally = nil, true
			A.fire(u, b, t)
			u.stat.blitzes = u.stat.blitzes + 1
			return
		end
	end
	if b and u.medic and (not u.purgator or charges_left(u) <= 1 and u.co.help > 0.5) then b = nil end      -- the last one is kept for whoever falls
	if b and t >= u.blitz_at and not u.in_cover then
		local tg, need, note = U.moment(u, b, sight, t)
		-- not with somebody at one's throat, unless it is that bad; a long wind-up needs room
		if tg and (need >= 2 or u.close <= (b.steps and b.steps[1][2] > 0.5 and 0 or 2) and not (b.steps and A.shot_at(u, t) and b.name ~= "smoke_grenade")) then
			if tg ~= true then u.target = tg elseif u.nearest then u.target = u.nearest end
			b.think_at, b.used_t = nil, t
			A.fire(u, b, t)
			if note then E.count(note .. " for others") end
			u.stat.blitzes = u.stat.blitzes + 1
			u.blitz_at = t + sk.blitz_every * (0.5 + random())
		end
	end
end
function A.cluster(u)                                         -- the enemy with the most others round it, in throwing range
	local best, bs
	for i = 1, #W.enemies do
		local e = W.enemies[i]
		if HEALTH_ALIVE[e] and (e.id + floor(W.t)) % 3 == 0 then
			local d = E.dist(u, e)
			if d < 20 and W.view(u.pos, e.pos) then
				local s = 0
				for j = 1, #W.enemies do local o = W.enemies[j] if HEALTH_ALIVE[o] and abs(o.pos.x - e.pos.x) < 5 and abs(o.pos.y - e.pos.y) < 5 then s = s + (o.breed.challenge_rating or 1) end end
				if not bs or s > bs then best, bs = e, s end
			end
		end
	end
	return best
end

---------------------------------------------------------------- walking
-- The guard stands in front: between the group and where most of them come from, near enough for the others to fight over his shoulder.
A.AHEAD = 3.5
-- With one health segment left the next knockdown is death. Those who can do their work from afar then stay behind the others until they are healed:
-- never the closest one, gun or staff in hand, the blade only for what gets to them, and no running into a crowd to help while others can.
A.BEHIND = 4
local HANGS_BACK = { veteran = "any", psyker = "any", broker = "ranged" }      -- a Hive Scum only if he lives off his gun; the front line and Martyrdom fight on
local function frail(u, t)
	local who = HANGS_BACK[u.build.archetype]
	local others = 0
	for i = 1, #W.players do local p = W.players[i] if p ~= u and not (p.gone or p.downed or p.disabled) then others = others + 1 end end
	if not who or who ~= "any" and u.role ~= who or u.health:max_wounds() < 2 or u.health:num_wounds() > 1 then
		if u.frail_at then u.frail, u.frail_at, u.mid = nil, nil, nil end
		return
	end
	if t >= (u.frail_at or 0) then u.frail_at, u.minds = t + 10 + 10 * random(), random() < u.sk.careful end
	local now = u.minds and others > 0 or nil                -- the last one standing has nobody to stand behind
	if now and not u.frail then E.count("hangs back") end
	u.frail = now
end
A.frail = frail
local function post(u)                                       -- the guard's place and that of somebody hanging back, or nil for everybody else
	if u.frail and W.leader and u.co.place > 0.5 then return A.place(u, W.t) end
	local ahead = u.frail and -A.BEHIND or u.duty == "guard" and A.AHEAD or 0
	if ahead == 0 then return nil end
	local n = u.lean or 0                                    -- weight of what is awake ahead of the group less what is behind it
	if n > 1 then u.side = 1 elseif n < -2 then u.side = -1 elseif not u.side or (u.crowd or 0) == 0 then u.side = 1 end
	local x, k = 0, 0                                        -- in front of the others where they are, not of where they are heading
	for i = 1, #W.players do local p = W.players[i] if p ~= u and not (p.gone or p.downed) then x, k = x + p.pos.x, k + 1 end end
	-- The better the others keep their places behind him, the more he has to go by where the group is heading: measured from each other alone, he and
	-- they once drifted back together until nobody went anywhere
	u.mid = k > 0 and x / k + (W.anchor.x - x / k) * u.co.place or W.anchor.x
	return u.mid + ahead * u.side, sin(u.off_a) * u.co.spread * 0.4
end
A.post = post
-- An Ogryn with the taunt gives no ground: whatever he has on him would come along to the others. He leaves only fire, blasts and vomit.
function A.holds_ground(u) return u.build.archetype == "ogryn" and u.combat and u.combat.name:find("taunt") and true or false end
-- Places are measured from the Ogryn, who is in front. A Veteran keeps 10 to 12 m behind him while there are specials to look for, 5 to 10 with a boss
-- on them or no special about; a Psyker 10 to 12; everybody else about 5, going back as far as the Psyker when something turns up behind.
A.PLACE = { sniper = 11, close = 7.5, psyker = 11, others = 5, behind = 9 }
local function leader() for i = 1, #W.players do local p = W.players[i] if p.duty == "guard" and not (p.gone or p.downed) then return p end end end
local function look_round(t)                                 -- twice a second for all four: specials, bosses, somebody at the back
	if t < (W.round_at or 0) then return end
	W.round_at = t + 0.5
	local l = leader()
	W.leader, W.specials_near, W.boss_near, W.at_back = l, false, false, nil
	local psy
	for i = 1, #W.players do local p = W.players[i] if not (p.gone or p.downed) and p.build.archetype == "psyker" then psy = p end end
	local n = 0
	for i = 1, #W.enemies do
		local e = W.enemies[i]
		if HEALTH_ALIVE[e] and e.kind ~= "passive" and e.bb.perception.aggro_state == "aggroed" then
			local dx = abs(e.pos.x - W.anchor.x)
			if e.breed.tags.special and dx < 40 then W.specials_near = true end
			if (e.breed.tags.monster or e.kind == "captain") and dx < 20 then W.boss_near = true end
			if l and not e.gun and l.side and (l.pos.x - e.pos.x) * l.side > A.PLACE.behind then n = n + (e.breed.tags.elite and 3 or 1) end
		end
	end
	if n >= 4 then W.at_back = psy or true end
end
function A.place(u, t)                                       -- one's place behind the Ogryn, or nil without one
	look_round(t)
	local l = W.leader
	if not l or l == u then return nil end
	local arch, d = u.build.archetype, A.PLACE.others
	if arch == "psyker" then d = A.PLACE.psyker
	elseif arch == "veteran" then d = W.specials_near and not W.boss_near and A.PLACE.sniper or A.PLACE.close
	elseif W.at_back then d = A.PLACE.psyker - 1 end
	if u.frail then d = max(d, A.PLACE.sniper) end
	return l.pos.x - d * (l.side or 1), sin(u.off_a) * u.co.spread * 0.6
end
-- Real players never stand still: 3.3 m/s on average whether nobody or half a dozen enemies are at them, and 20 to 30 dodges a minute as soon as
-- something is within 5 m, most of them not an answer to any one blow. speed, hold: share of walking speed in a melee and while holding a
-- spot; hop: seconds between such dodges; near: how close the nearest one has to be; pull: metres from one's place before it draws one back.
-- crowd: with this many within 9 m nobody walks up to them; they come by themselves, and one gives way before they are at arm's length.
-- far: the same distance for somebody hanging back.
A.WALKS_IN = { ogryn = true, zealot = true, dauntless = true }      -- they break up a crowd; everybody else goes at the Ogryn's pace
A.KITE = { speed = 1, hold = .6, hop = 3.4, near = 5, far = 7, pull = 6, crowd = 4 }
local function crowd_dir(u)                                  -- away from those around, the nearest counting most
	local x, y = 0, 0
	for i = 1, u.nnear do
		local e = u.near[i]
		if HEALTH_ALIVE[e] then local dx, dy = u.pos.x - e.pos.x, u.pos.y - e.pos.y local d2 = max(0.5, dx * dx + dy * dy) x, y = x + dx / d2, y + dy / d2 end
	end
	local l = sqrt(x * x + y * y)
	if l < 1e-3 then return 0, 0 end
	return x / l, y / l
end
-- Enemies without a place at anybody wait some 4.5 m off (slots.lua), so somebody has to go to them: with a blade out one steps up while
-- swinging and gives way in the breaks between. The ones who break up crowds do so anywhere, the others beside the front man and only as far as the blade needs
function A.steps_up(u, t)
	local e = u.nearest
	if not W.cfg.step_up or u.slot ~= "slot_primary" or u.frail or u.in_cover or not e or not HEALTH_ALIVE[e] or t < (u.rest_until or 0) or W.anchor.fall_back then return false end
	if u.nearest_d >= 9 or u.tough:current_toughness_percent() < 0.3 then return false end
	if A.WALKS_IN[u.build.archetype] then return true end
	local l = leader()
	return l and l ~= u and E.dist(l, e) < 6 and (e.pos.x - l.pos.x) * (l.side or 1) < 5 or false      -- 5: a blade reaches 3.3 m, so they stay about level with him
end
local function hop(u, t)                                     -- a dodge just to stay out of reach
	if (u.nearest_d or 99) > (u.frail and A.KITE.far or A.KITE.near) or t < (u.hop_t or 0) or u.casting or u.using or u.in_cover or (u.big_at or 0) > t then return end
	u.hop_t = t + A.KITE.hop * (0.5 + random()) * exp(-0.2 * (u.z or 0))
	local x, y = crowd_dir(u)
	if x == 0 and y == 0 then return end
	local s = random() < 0.5 and 1 or -1
	local b = A.holds_ground(u) and 0 or u.frail and 1 or post(u) and 0.2 or 0.7
	if PL.dodge(u, x * b - y * s * 0.8, y * b + x * s * 0.8) then E.count("free dodge") end
end
local SPEED = 4.0
local function sprint_cost(u)                               -- stamina a second, by the weapon in hand
	local s = u.weapon_ext:stamina_template()
	return (s and s.sprint_cost_per_second or 1) * (u.buffs:stat_buffs().sprinting_cost_multiplier or 1)
end
local function step(u, tx, ty, speed, dt, stop, key)         -- key: this is a place to get to, round corners if need be; without it only a direction
	local dx, dy = tx - u.pos.x, ty - u.pos.y
	local d = sqrt(dx * dx + dy * dy)
	if d <= (stop or 0.1) and not (FL.on and key and d > 1 and not FL.clear(u.pos.x, u.pos.y, tx, ty)) then return end
	local s = min(d, speed * dt)
	u.top = max(u.top, speed)
	if FL.on then
		if key then
			local wx, wy, round = FL.way(u, tx, ty, key)
			if round then dx, dy = wx - u.pos.x, wy - u.pos.y d = max(0.05, sqrt(dx * dx + dy * dy)) s = min(d, speed * dt) end
		else
			local ax, ay = FL.steer(u.pos, dx / d, dy / d, u.index % 2 == 0)
			dx, dy = ax * d, ay * d
		end
	end
	u.mx, u.my = u.mx + dx / d * s, u.my + dy / d * s
end
-- The shortest way out of everything that burns: the nearest floor outside all pools that can be walked to in a straight line, else just the nearest
function A.out_of_fire(u, t)
	local w = u.fire_way
	if w and t < w.t and not T.fire_at(w) then return w.x, w.y end
	local spare
	for r = 0.5, 9, 0.5 do
		local n = max(8, floor(r * 6))
		local from = u.index * 0.7
		for i = 1, n do
			local a = from + i / n * 2 * pi
			local x, y = u.pos.x + cos(a) * r, u.pos.y + sin(a) * r
			if (not FL.on or FL.ok(x, y)) and not T.fire_at({ x = x, y = y }) then
				if not FL.on or FL.clear(u.pos.x, u.pos.y, x, y) then
					local k = (r + 0.5) / r                            -- half a metre further, so as not to stand in its edge
					local fx, fy = u.pos.x + (x - u.pos.x) * k, u.pos.y + (y - u.pos.y) * k
					if not T.fire_at({ x = fx, y = fy }) and (not FL.on or FL.clear(u.pos.x, u.pos.y, fx, fy)) then x, y = fx, fy end
					u.fire_way = { x = x, y = y, t = t + 0.5 }
					return x, y
				end
				spare = spare or { x = x, y = y, t = t + 0.5 }
			end
		end
	end
	u.fire_way = spare
	if spare then return spare.x, spare.y end
end
function A.stop_sprint(u)
	local sc = u.ud:write_component("sprint_character_state")
	if sc.is_sprinting then sc.is_sprinting = false Stamina.set_regeneration_paused(u.ud:write_component("stamina"), false) end
end
-- What the legs make of it (player_character_state_walking, _sprinting, accelerated_local_space_movement): several wishes at once never add up to more
-- than one goes at, backwards it is half as fast, swinging, aiming and charging have their own pace, and a sprint without stamina is worth half.
-- So nobody walks backwards for long: good players make 3 m/s and more in any crowd. Whoever has his hands free turns round and goes, his back to them
local BACK = PCC.backward_move_scale
local FREE = { reload_state = true, reload_shotgun = true, vent_warp_charge = true, vent_overheat = true, wield = true, unwield = true }
local function busy(u)                                       -- do the hands need the eyes on the enemy?
	if u.blocking or u.macro or u.slot == "slot_secondary" and u.ud:read_component("alternate_fire").is_active then return true end
	local name = u.ud:read_component("weapon_action").current_action_name
	if name == "none" then return false end
	local tpl = WT[u.slot == "slot_primary" and u.build.melee.template or u.slot == "slot_secondary" and u.build.ranged.template or ""]
	local a = tpl and tpl.actions[name]
	return not (a and FREE[a.kind])
end
local function may_sprint(u, t)                              -- the game's own conditions (Sprint.check), as far as they are not about the keyboard
	if u.input.q.weapon_action or u.blocking or u.ud:read_component("alternate_fire").is_active or u.buffs:has_keyword("no_sprint") then return false end
	local w = u.ud:read_component("weapon_action")
	if w.current_action_name == "none" then return true end
	if t < (w.sprint_ready_time or 0) then return false end
	local tpl = WT[w.template_name]
	local a = tpl and tpl.actions[w.current_action_name]
	return not (a and Sprint.prevent_sprint(a))
end
local function breathless(u)                                 -- seconds run without stamina: within one of them the extra speed falls to its share
	local st = u.archetype.stamina
	local over = u.ud:read_component("sprint_character_state").sprint_overtime or 0
	return 1 + (st.no_stamina_sprint_speed_multiplier - 1) * min(1, over / st.no_stamina_sprint_speed_deceleration_time)
end
local function legs(u, t, dt, sprint, v)
	local l = sqrt(u.mx * u.mx + u.my * u.my)
	if l < 1e-6 then return false end
	local s = min(l / dt, u.top)
	local sprints = sprint and s > v and may_sprint(u, t)      -- a button pressed ends a sprint, or the weapon would refuse it all the way
	if not sprints then s = min(s, v) end
	if sprints then s = v + (s - v) * breathless(u)
	else
		local ahead, side = (u.mx * (u.face_x or 1) + u.my * (u.face_y or 0)) / l, abs(u.mx * (u.face_y or 0) - u.my * (u.face_x or 1)) / l
		if ahead < 0 then
			if busy(u) then s = s * (1 + (BACK - 1) * sqrt(cos(atan2(side, -ahead))))
			else u.turned_t, u.turned_x, u.turned_y = t, u.mx / l, u.my / l end
		end
	end
	s = s * (u.weapon_ext:move_speed_modifier(t) or 1)
	u.mx, u.my = u.mx / l * s * dt, u.my / l * s * dt
	return sprints
end
A.OFF_BOSS = 8                                               -- metres a gun or staff keeps from a boss: a stomp reaches 4.3, a combination steps after one
-- Where somebody goes. One wish at a time, the first on the list that applies: several at once used to add up to speeds and ways nobody had wanted.
-- Each answers with a place (x, y), how fast, how near is near enough, whose map of ways round corners to use, and whether it is a sprint; "stay" stands still.
local order = {}
local function go(x, y, speed, stop, key, sprint) order.x, order.y, order.speed, order.stop, order.key, order.sprint = x, y, speed, stop, key, sprint or false return order end
local function towards(u, dx, dy, speed, sprint) return go(u.pos.x + dx * 5, u.pos.y + dy * 5 + 0.01, speed, nil, nil, sprint) end      -- only a direction
local function hunts(u)                                      -- shooters left standing are run down, if nothing else is at hand
	return u.gunner and HEALTH_ALIVE[u.gunner] and not u.frail and (u.crowd or 0) <= 3 and u.close == 0 and not W.anchor.fall_back and u.health:current_health_percent() > 0.3 and u.tough:current_toughness_percent() > 0.35
		and u.gunner_d > (u.role == "ranged" and 9 or 1.9) and u.gunner_d < 34 or false
end
local WISHES = {
	{ "blast", function (u, t, c)
		if u.hazard and HEALTH_ALIVE[u.hazard] and not (u.stands_for == u.hazard and t < (u.stands_until or 0)) and not A.shoves(u, u.hazard) and not (u.flee and t < u.flee) and E.dist(u, u.hazard) < 6.5 then u.flee, u.flee_from = t + 0.2, u.hazard.pos end
		if not u.flee or t >= u.flee then return end
		local dx, dy = u.pos.x - u.flee_from.x, u.pos.y - u.flee_from.y
		local d = max(0.1, sqrt(dx * dx + dy * dy))
		return towards(u, dx / d, dy / d, c.run, true)
	end },
	{ "fire", function (u, t, c)                              -- before helping, unless that is as good as done
		if not u.in_fire or u.using and u.using.ends - t < 1 then return end
		local x, y = A.out_of_fire(u, t)
		return x and go(x, y, c.run, 0.05, u.way_there, true)
	end },
	{ "help", function (u, t, c) return u.helping and u.goal and go(u.goal.pos.x, u.goal.pos.y, c.run, u.reach_goal or 1.2, u.goal, true) end },
	{ "cover", function (u, t, c)
		if u.in_cover then return "stay" end
		if u.shelter then return go(u.shelter.x, u.shelter.y, c.run, 0.3, u.way_there, true) end
		if not (u.cover_until and t < u.cover_from and u.fired_by and u.close == 0) then return end
		local _, _, lx, ly = away_from(u, u.fired_by, u.cover_side)
		return towards(u, lx, ly, c.run, true)
	end },
	{ "give ground", function (u, t, c)                       -- toughness gone: out of reach for a moment, blade up, towards the others, until it has come back a little
		if c.tough < 0.25 and not c.stays and t >= (u.back_ok or 0) and (u.close >= 1 or t - (u.fired_on or -9) < 0.6) then
			u.back_ok = t + 3.5
			if random() < u.sk.give_ground then u.back_until = t + 1.3 + random() E.count("backed off") if u.close >= 1 and u.nearest then local ax, ay = away_from(u, u.nearest) PL.dodge(u, ax, ay) end end
		end
		if not (u.back_until and t < u.back_until and c.tough < 0.6) then return end
		local d = max(0.1, sqrt(u.cx * u.cx + u.cy * u.cy))
		local bx, by = u.close >= 1 and -u.cx / d or -1, u.close >= 1 and -u.cy / d or 0
		local hx, hy = W.anchor.x - 3 - u.pos.x, -u.pos.y
		local h = max(0.1, sqrt(hx * hx + hy * hy))
		if u.slot == "slot_primary" and u.close >= 1 and u.ud:read_component("stamina").current_fraction > 0.1 then u.blocking = max(u.blocking or 0, t + 0.12) end
		return towards(u, bx + hx / h * 0.5, by + hy / h * 0.5, c.run, true)
	end },
	{ "catch up", function (u, t, c)                          -- too far from the others
		if u.close == 0 and (c.off > 12 or W.anchor.fall_back and c.off > 5) and not (hunts(u) and c.off < 22) then return go(c.x, c.y, c.run, nil, u.way_home, true) end
	end },
	{ "sidestep", function (u, t, c)                          -- shot at, with nobody near
		if u.close > 0 or not u.target or not u.strafe_until or t >= u.strafe_until then return end
		local _, _, lx, ly = away_from(u, u.target, u.strafe_side)
		return towards(u, lx, ly, c.walk)
	end },
	{ "off the boss", function (u, t, c)                      -- a gun or a staff works from afar: with one in his hands nobody stays within a boss's reach, least of all the one it is after
		local b = u.boss
		if not b or not HEALTH_ALIVE[b] or c.stays or u.slot ~= "slot_secondary" and not u.caster then return end
		local after = b.target == u
		if u.boss_d > (after and A.OFF_BOSS or A.OFF_BOSS - 1.5) then return end
		local dx, dy = (u.pos.x - b.pos.x) / max(u.boss_d, 0.1), (u.pos.y - b.pos.y) / max(u.boss_d, 0.1)
		local hx, hy = c.x0 - u.pos.x, c.y0 - u.pos.y
		local h = max(0.1, sqrt(hx * hx + hy * hy))
		local pull = after and 0.25 or 0.5
		return towards(u, dx + hx / h * pull, dy + hy / h * pull, c.run, true)
	end },
	{ "boss", function (u, t, c)                              -- somebody built for bosses walks over to one
		return u.boss and HEALTH_ALIVE[u.boss] and not u.frail and u.boss_pull >= 1.5 and u.role == "melee" and u.boss_d > 2.6 and u.close <= 4 and c.tough > 0.2 and not W.anchor.fall_back and go(u.boss.pos.x, u.boss.pos.y, c.walk, 2.2, u.way_there)
	end },
	{ "hold a spot", function (u, t, c)                       -- only side steps; without real floors only
		if u.close < 1 or not u.arc or u.arc >= 3 then return end
		if t > (u.circle_t or 0) then u.circle_t, u.circle = t + 0.6 + random(), random() < 0.5 and 1 or -1 end
		hop(u, t)
		return towards(u, -sin(u.arc_dir) * u.circle, cos(u.arc_dir) * u.circle, c.walk * A.KITE.hold)
	end },
	{ "step up", function (u, t, c) return u.nearest_d > 2.3 and A.steps_up(u, t) and go(u.nearest.pos.x, u.nearest.pos.y, c.walk, A.WALKS_IN[u.build.archetype] and 1.9 or 3, u.way_there) end },
	{ "circle", function (u, t, c)                            -- never standing still in a melee: giving way and going round them, drawn back to one's place once far out
		if (u.nearest_d or 9) >= (u.frail and A.KITE.far or (u.slot == "slot_secondary" or (u.crowd or 0) >= A.KITE.crowd) and A.KITE.near or 3.6) then return end
		hop(u, t)
		local bx, by = crowd_dir(u)
		if t > (u.circle_t or 0) then u.circle_t, u.circle = t + 1.2 + 2 * random(), random() < 0.5 and 1 or -1 end
		local lx, ly = -by * u.circle, bx * u.circle
		local hx, hy = c.x0 - u.pos.x, c.y0 - u.pos.y
		local h = max(0.1, sqrt(hx * hx + hy * hy))
		local pull = c.post and max(0, min(1.2, (h - 1.5) / 4)) or max(0, min(1.2, (h - A.KITE.pull) / 6))
		local give, round = c.stays and 0 or (c.holds or A.steps_up(u, t)) and 0.3 or 0.8, 0.6
		if busy(u) then give, round = give * 0.4, 1 end        -- while he swings he goes round them, not backwards
		return towards(u, bx * give + lx * round + hx / h * pull, by * give + ly * round + hy / h * pull, c.walk * A.KITE.speed * (0.8 + 0.25 * u.sk.footwork))
	end },
	{ "hunt", function (u, t, c) return hunts(u) and go(u.gunner.pos.x, u.gunner.pos.y, c.run, u.role == "ranged" and 9 or 1.9, u.way_there, true) end },
	{ "go at them", function (u, t, c)
		local e = u.nearest
		return e and u.target and HEALTH_ALIVE[u.target] and HEALTH_ALIVE[e] and not u.frail and u.slot == "slot_primary" and u.nearest_d > 2.3 and u.nearest_d < 9 and ((u.crowd or 0) < A.KITE.crowd or A.WALKS_IN[u.build.archetype])
			and (c.tough > 0.2 or e.gun) and go(e.pos.x, e.pos.y, c.walk, 1.9, u.way_there)
	end },
	{ "one's place", function (u, t, c)
		if c.off <= 1.2 then return end
		if c.post and u.nearest_d > 8 then return go(c.x, c.y, c.run * min(1, c.off / 2), nil, u.way_home, true) end
		return go(c.x, c.y, c.walk * (u.nearest_d < 6 and 0.5 or 1) * min(1, c.off / 3), nil, u.way_home)
	end },
}
A.WISHES = WISHES
local ctx = {}
local function circumstances(u, t)                            -- what all wishes look at: how fast he is, and where his place is
	local c = ctx
	local px, py = post(u)
	c.post = px ~= nil
	c.holds = px and not u.frail or false                     -- the guard gives way less than the others
	c.stays = A.holds_ground(u)
	c.tough = u.tough:current_toughness_percent()
	local x0, y0 = px, py                                    -- where one wants to be: one's post, one's place behind the Ogryn, or with the others
	if not px then
		local x, y = A.place(u, t)
		local w = x and u.co.place or 0
		local bx, by = W.anchor.x + cos(u.off_a) * u.co.spread * (u.role == "ranged" and 1.1 or 1) - (u.role == "ranged" and 1.5 or 0), sin(u.off_a) * u.co.spread
		if W.anchor.fall_back then w = w * 0.5 end
		x0, y0 = max(1, x and bx + (x - bx) * w or bx), y and by + (y - by) * w or by
		if W.med and not c.stays and u.health:current_health_percent() < 0.6 then x0, y0 = W.med.x, 0 end      -- the med crate heals only next to it
	end
	u.behind = max(0, min(14, W.anchor.x - x0))                -- whose place is further back is not a straggler
	if FL.on then x0, y0 = FL.near(x0, y0) u.way_home, u.way_there = u.way_home or {}, u.way_there or {} end
	c.x0, c.y0, c.x, c.y = x0, y0, x0, y0
	if (u.duty == "guard" or u.duty == "boss") and not u.frail and u.co.roles > 0.05 and not W.anchor.fall_back then      -- next to whoever is pressed hardest; the boss hunter lends the guard a hand
		local m, mc = nil, px and max(1.5, u.close) or 1.5      -- the guard leaves his post only for somebody worse off than he is
		for i = 1, #W.players do local p = W.players[i] if p ~= u and not p.gone and p.close + (p.downed and 3 or 0) > mc and E.dist(u, p) < 16 then m, mc = p, p.close + (p.downed and 3 or 0) end end
		if m then local r = u.co.roles * (u.duty == "guard" and 0.8 or 0.4) c.x, c.y = x0 + (m.pos.x - x0) * r, y0 + (m.pos.y - y0) * r end
	end
	c.off = sqrt((c.x - u.pos.x) ^ 2 + (c.y - u.pos.y) ^ 2)
	local sb = u.buffs:stat_buffs()
	local light = u.weapon_ext:sprint_template()               -- a light weapon is run with faster than a heavy one
	c.walk = SPEED * (sb.movement_speed or 1)
	c.run = c.walk * (u.archetype.sprint.sprint_move_speed + (light and light.sprint_speed_mod or 0)) / SPEED * (sb.sprint_movement_speed or 1)
	return c
end
local function move(u, t, dt)
	u.mx, u.my, u.top = 0, 0, 0
	frail(u, t)
	local c = circumstances(u, t)
	if u.cover_until then
		if t >= u.cover_until or u.close > 0 or u.in_cover and u.shelter and c.tough > A.COVER.enough and not u.reloading then u.cover_until, u.in_cover, u.shelter = nil, nil, nil
		elseif u.shelter then                                -- behind a real wall: once he is there
			if not u.in_cover then u.in_cover = (u.pos.x - u.shelter.x) ^ 2 + (u.pos.y - u.shelter.y) ^ 2 < 0.25 if t > u.cover_from + 2 and not u.in_cover then u.cover_until, u.shelter = nil, nil end end
		else u.in_cover = t >= u.cover_from end
	end
	local sprint, v = false, c.walk
	u.wish = nil
	for i = 1, #WISHES do
		local o = WISHES[i][2](u, t, c)
		if o then
			u.wish = WISHES[i][1]
			if o ~= "stay" then step(u, o.x, o.y, o.speed, dt, o.stop, o.key) sprint = o.sprint end
			break
		end
	end
	if u.cs.state_name == "walking" and (u.busy_until or 0) <= t then
		if (u.mx ~= 0 or u.my ~= 0) and #T.list > 0 and not u.in_fire then
			local nx, ny = u.pos.x + u.mx * 4, u.pos.y + u.my * 4            -- looking a few steps ahead
			local l = T.fire_at({ x = nx, y = ny })
			if l and t >= (u.fire_seen or 0) then
				if random() < 0.004 / max(0.05, u.sk.look) then u.fire_seen = t + 1      -- overlooked it
				else
					local ox, oy = u.pos.x - l.pos.x, u.pos.y - l.pos.y
					local d = max(0.1, sqrt(ox * ox + oy * oy))
					ox, oy = ox / d, oy / d
					local inward = -(u.mx * ox + u.my * oy)
					if inward > 0 then u.mx, u.my = u.mx + ox * inward, u.my + oy * inward end      -- along its edge
				end
			end
		end
		local sprints = legs(u, t, dt, sprint, v)
		local x0, y0 = u.pos.x, u.pos.y
		FL.put(u.pos, x0 + u.mx, y0 + u.my, 12.5)
		u.mx, u.my = u.pos.x - x0, u.pos.y - y0                   -- a wall in the way: what others see is how far he really got
		local s = sqrt(u.mx * u.mx + u.my * u.my) / dt
		u.loc.velocity_current = V3(u.mx / dt, u.my / dt, 0)
		local sliding = u.slide_until and t < u.slide_until
		u.mv.method = sliding and "sliding" or sprints and "sprint" or s > 0.3 and "walking" or "idle"
		u.mv.is_dodging = sliding and true or false                -- a slide counts as dodging in the game
		local sc = u.ud:write_component("sprint_character_state")
		local on = u.mv.method == "sprint"                       -- also without stamina: nothing comes back while one runs
		if on ~= (sc.is_sprinting or false) then
			Stamina.set_regeneration_paused(u.ud:write_component("stamina"), on)
			if on then sc.sprint_overtime = 0 Interrupt.ability_and_action(t, u, "started_sprint", nil, true) end
		end
		sc.is_sprinting = on
		if on then
			if Stamina.drain(u, dt * sprint_cost(u), t) <= 0 then sc.sprint_overtime = sc.sprint_overtime + dt end
			sc.last_sprint_time = t                             -- some weapons need a moment after it
			if s > 0.1 then u.ud:write_component("first_person").rotation = Quaternion.look(V3(u.mx, u.my, 0)) end
		end
	end
end

A.legs, A.move = legs, move

---------------------------------------------------------------- one tick of one player's mind
function A.think(u, dt, t)
	if u.gone then return end
	if not u.duty then A.duties() end
	if u.downed or u.disabled or (u.busy_until or 0) > t then A.stop_sprint(u) u.macro = nil if #u.incoming > 12 then u.incoming = {} end u.casting = nil u.in_cover = nil u.reloading = nil return end
	if u.cs.state_name ~= "walking" then A.stop_sprint(u) end
	if u.cs.state_name == "stunned" then u.seq_i, u.pre_i = 1, 1 end
	if floor(t * 20 + 0.5) % 2 == u.index % 2 then look(u, t) end
	react(u, t)
	under_fire(u, t)
	if u.using then                                              -- reviving, freeing, healing: hands are busy
		u.input.q.weapon_action = nil
		move(u, t, dt)
		return
	end
	if u.casting then cast(u, t)
	else
		abilities(u, t)
		if not u.casting then
			-- a throw broken off by a blow: the grenade goes back into the bag
			if u.slot ~= "slot_primary" and u.slot ~= "slot_secondary" then P.wield(u, u.main_slot or "slot_primary", t) u.input.q.weapon_action, u.row, u.seq_i, u.pre_i = nil, nil, 1, 1 end
			if t >= u.think_at or not (u.target and HEALTH_ALIVE[u.target]) then u.think_at = t + 0.2 + 0.15 * random() if t >= (u.look_until or 0) then decide(u, t) end end
			if u.wish == "blast" or u.wish == "fire" or u.wish == "off the boss" and u.boss and u.boss_d < 5 and u.boss.target == u or u.wish == "cover" and not u.in_cover then B.hands_off(u)      -- first away from here: no blow, no shot, no aiming would let him run
			elseif not u.blocking and not (u.cover_until and t < u.cover_from) then press_attack(u, t) end
		end
	end
	if u.target and u.target.minion and danger(u.target) >= 4 and not u.target.tagged and random() < u.co.focus * 0.1 then u.target.tagged = t end
	move(u, t, dt)
end
