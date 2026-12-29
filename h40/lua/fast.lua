-- Speed only, same results: the game adds up every buff of a unit from scratch each time. Most buffs (talent nodes, perks,
-- curios, Havoc modifiers) are unconditional, so their sum is kept and only the conditional ones are recomputed.
-- tests/test_core.py checks this against the game's own routine.
local Buff = require("scripts/extension_systems/buff/buffs/buff")
local Base = require("scripts/extension_systems/buff/buff_extension_base")
local base_values = require("scripts/settings/buff/buff_settings").stat_buff_type_base_values
FAST = { original = Base._update_stat_buffs_and_keywords }
local B_stats, B_keys, B_count, B_update = Buff.update_stat_buffs, Buff.update_keywords, Buff.stat_buff_stacking_count, Buff.update
local function constant(b)
	local t, o = b._template, b._template_override_data
	return b.update_stat_buffs == B_stats and b.update_keywords == B_keys and b.stat_buff_stacking_count == B_count
		and not (t.conditional_stat_buffs or t.conditional_lerped_stat_buffs or t.lerp_t_func or t.stat_buff_multiplier or t.stat_buff_multipliers or t.post_update_keywords_and_stats_func)
		and not (o and o.conditional_stat_buffs) and (b._num_conditional_keywords or 0) == 0
end
local scratch_meta = { __index = base_values }
local function rebuild(self, t, on_remove)
	local buffs, stats, keywords = self._buffs, self._stat_buffs, self._keywords
	local n = #buffs
	local c = self._const
	local ok = c ~= nil and c.n == n
	if ok then
		local list, count = c.list, c.count
		for i = 1, n do
			local b = buffs[i]
			if list[i] ~= b or count[i] and count[i] ~= b:stat_buff_stacking_count() then ok = false break end
		end
	end
	if not ok then
		c = { n = n, list = {}, count = {}, dyn = {}, k = {}, v = {}, kw = {} }
		local s, kw = setmetatable({ _modified_stats = {} }, scratch_meta), {}
		for i = 1, n do
			local b = buffs[i]
			c.list[i] = b
			if b and constant(b) then c.count[i] = b:stat_buff_stacking_count() b:update_stat_buffs(s, t) b:update_keywords(kw, t)
			elseif b then c.dyn[#c.dyn + 1] = b end
		end
		for key in pairs(s._modified_stats) do c.k[#c.k + 1] = key c.v[#c.v + 1] = s[key] end
		for key in pairs(kw) do c.kw[#c.kw + 1] = key end
		self._const = c
	end
	local modified = stats._modified_stats
	for key in pairs(modified) do stats[key] = base_values[key] end
	table.clear(modified)
	if on_remove then for key in pairs(keywords) do self._had_keywords[key] = t end end
	table.clear(keywords)
	local k, v, kw, dyn = c.k, c.v, c.kw, c.dyn
	for i = 1, #k do local key = k[i] stats[key] = v[i] modified[key] = true end
	for i = 1, #kw do keywords[kw[i]] = true end
	for i = 1, #dyn do
		local b = dyn[i]
		b:update_stat_buffs(stats, t)
		b:update_keywords(keywords, t)
		b:post_update_keywords_and_stats_func(t)
	end
end
FAST.rebuild = rebuild
local function update_buffs(self, dt, t, frame)
	local buffs, rnd = self._buffs, self._portable_random
	for i = 1, #buffs do local b = buffs[i] if b._num_update_funcs ~= 0 or b.update ~= B_update then b:update(dt, t, rnd, frame) end end
	self:_remove_finished_buffs()
end
for _, m in ipairs({ "buff_extension_base", "player_unit_buff_extension", "minion_buff_extension" }) do
	local C = require("scripts/extension_systems/buff/" .. m)
	if C._update_stat_buffs_and_keywords == FAST.original then C._update_stat_buffs_and_keywords = rebuild end
	if C._update_buffs == Base._update_buffs or m == "buff_extension_base" then C._update_buffs = update_buffs end
end
