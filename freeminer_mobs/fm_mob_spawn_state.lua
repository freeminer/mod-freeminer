-- Runtime counters, recent spawn-block memory, and scheduler status summaries.
return function(core, spawn_storage)
local spawn_state = {
	elapsed = 0, cursor = 0, attempts = 0, successes = 0, mob_count = 0,
	rejections = {}, recent_rejections = {}, cycle = 0,
	probe_columns_last_cycle = 0, probe_limit_last_cycle = 0,
	probe_budget_exhaustions = 0, block_checks_last_cycle = 0,
	block_limit_last_cycle = 0, block_budget_exhaustions = 0,
	cycle_time_ms = 0, cycle_time_max_ms = 0,
	evaluation_time_ms = 0, evaluation_time_max_ms = 0,
}
local recent_spawn_state = {
	blocks = {}, count = 0, region_blocks = 0, region_block_limit = 0,
}
local MAX_RECENT_SPAWN_BLOCKS = 4096
local native_recent_context
if type(core.native_mob_recent_spawn_context) == "function" then
	local ok, context = pcall(core.native_mob_recent_spawn_context,
		MAX_RECENT_SPAWN_BLOCKS)
	if ok and type(context) == "userdata" then
		native_recent_context = context
		recent_spawn_state.native_context = context
	end
end
local function disable_native_recent_context()
	if native_recent_context and
			type(core.native_mob_recent_spawn_export) == "function" then
		local ok, entries = pcall(core.native_mob_recent_spawn_export,
			native_recent_context)
		if ok and type(entries) == "table" then
			recent_spawn_state.blocks = entries
			recent_spawn_state.count = 0
			for _ in pairs(entries) do
				recent_spawn_state.count = recent_spawn_state.count + 1
			end
		end
	end
	native_recent_context = nil
	recent_spawn_state.native_context = nil
end
local SUCCESS_SPAWN_BLOCK_HOLDOFF_CYCLES = 6
local FAILED_SPAWN_BLOCK_HOLDOFF_CYCLES = 3
local function remember_recent_spawn_block(key, expires)
	if native_recent_context then
		local ok, count = pcall(core.native_mob_recent_spawn_remember,
			native_recent_context, key, expires)
		if ok and type(count) == "number" then
			recent_spawn_state.count = count
			return
		end
		disable_native_recent_context()
	end
	local blocks = recent_spawn_state.blocks
	if blocks[key] == nil then
		if recent_spawn_state.count >= MAX_RECENT_SPAWN_BLOCKS then
			local oldest_key, oldest_expiry
			for existing_key, existing_expiry in pairs(blocks) do
				if not oldest_expiry or existing_expiry < oldest_expiry or
						(existing_expiry == oldest_expiry and existing_key < oldest_key) then
					oldest_key, oldest_expiry = existing_key, existing_expiry
				end
			end
			if oldest_key then
				blocks[oldest_key] = nil
				recent_spawn_state.count = recent_spawn_state.count - 1
			end
		end
		recent_spawn_state.count = recent_spawn_state.count + 1
	end
	blocks[key] = expires
end
local function prune_recent_spawn_blocks(cycle)
	if native_recent_context then
		local ok, count = pcall(core.native_mob_recent_spawn_prune,
			native_recent_context, cycle)
		if ok and type(count) == "number" then
			recent_spawn_state.count = count
			return
		end
		disable_native_recent_context()
	end
	for key, expires in pairs(recent_spawn_state.blocks) do
		if expires < cycle then
			recent_spawn_state.blocks[key] = nil
			recent_spawn_state.count = math.max(0, recent_spawn_state.count - 1)
		end
	end
end
local function has_recent_spawn_block(key)
	if native_recent_context then
		local ok, present = pcall(core.native_mob_recent_spawn_contains,
			native_recent_context, key)
		if ok and type(present) == "boolean" then return present end
		disable_native_recent_context()
	end
	return recent_spawn_state.blocks[key] ~= nil
end
local function summarize_spawn_rejections()
	local summary = {}
	for reason, count in pairs(spawn_state.rejections) do
		summary[#summary + 1] = reason .. "=" .. count
	end
	table.sort(summary)
	return #summary > 0 and table.concat(summary, " ") or "none"
end

local function summarize_spawn_markers()
	if not spawn_storage.markers_loaded() then return "markers=unloaded" end
	local pending, active = 0, 0
	for _, marker in pairs(spawn_storage.get_markers()) do
		if marker.state == "pending" then
			pending = pending + 1
		elseif marker.state == "active" then
			active = active + 1
		end
	end
	return string.format("markers=pending:%d,active:%d", pending, active)
end

local function summarize_spawn_probe_budget()
	return string.format("blocks=%d/%d block_budget_exhaustions=%d probes=%d/%d probe_budget_exhaustions=%d regions=%d/%d spawn_ms=%.2f/%.2f eval_ms=%.2f/%.2f",
		spawn_state.block_checks_last_cycle, spawn_state.block_limit_last_cycle,
		spawn_state.block_budget_exhaustions,
		spawn_state.probe_columns_last_cycle, spawn_state.probe_limit_last_cycle,
		spawn_state.probe_budget_exhaustions, recent_spawn_state.region_blocks,
		recent_spawn_state.region_block_limit,
		spawn_state.cycle_time_ms, spawn_state.cycle_time_max_ms,
		spawn_state.evaluation_time_ms, spawn_state.evaluation_time_max_ms)
end


	return {
		state = spawn_state,
		recent_state = recent_spawn_state,
		remember_recent_spawn_block = remember_recent_spawn_block,
		prune_recent_spawn_blocks = prune_recent_spawn_blocks,
		has_recent_spawn_block = has_recent_spawn_block,
		summarize_spawn_rejections = summarize_spawn_rejections,
		summarize_spawn_markers = summarize_spawn_markers,
		summarize_spawn_probe_budget = summarize_spawn_probe_budget,
		max_recent_spawn_blocks = MAX_RECENT_SPAWN_BLOCKS,
		success_holdoff_cycles = SUCCESS_SPAWN_BLOCK_HOLDOFF_CYCLES,
		failure_holdoff_cycles = FAILED_SPAWN_BLOCK_HOLDOFF_CYCLES,
	}
end
