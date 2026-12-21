-- Runtime counters, recent spawn-block memory, and scheduler status summaries.
return function(core, spawn_storage)
local spawn_state = {
	elapsed = 0, cursor = 0, attempts = 0, successes = 0, mob_count = 0,
	cycle = 0,
	probe_columns_last_cycle = 0, probe_limit_last_cycle = 0,
	probe_budget_exhaustions = 0, block_checks_last_cycle = 0,
	block_limit_last_cycle = 0, block_budget_exhaustions = 0,
	cycle_time_ms = 0, cycle_time_max_ms = 0,
	evaluation_time_ms = 0, evaluation_time_max_ms = 0,
}
local recent_spawn_state = {
	region_blocks = 0, region_block_limit = 0,
}
local MAX_RECENT_SPAWN_BLOCKS = 4096
local native_recent_context = assert(
		core.native_mob_recent_spawn_context(MAX_RECENT_SPAWN_BLOCKS),
		"native mob recent-spawn context is unavailable")
recent_spawn_state.native_context = native_recent_context
local function prune_recent_spawn_blocks(cycle)
	local count = core.native_mob_recent_spawn_prune(native_recent_context, cycle)
	assert(type(count) == "number", "native mob recent-spawn prune failed")
end
local function has_recent_spawn_block(key)
	return core.native_mob_recent_spawn_contains(native_recent_context, key)
end
local scheduler_context
local function rejection_snapshot()
	assert(scheduler_context, "native mob spawn scheduler context is unavailable")
	local summary, recent = core.native_mob_spawn_scheduler_rejection_snapshot(
		scheduler_context)
	assert(type(summary) == "string" and type(recent) == "table",
		"native mob spawn rejection snapshot is unavailable")
	return summary, recent
end
local function summarize_spawn_rejections()
	return rejection_snapshot()
end

local function summarize_spawn_markers()
	if not spawn_storage.markers_loaded() then return "markers=unloaded" end
	local ok, pending, active = pcall(core.native_mob_spawn_marker_counts,
		spawn_storage.get_markers())
	if not ok or type(pending) ~= "number" or type(active) ~= "number" then
		return "markers=unavailable"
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
		set_scheduler_context = function(context) scheduler_context = context end,
		rejection_snapshot = rejection_snapshot,
		recent_state = recent_spawn_state,
		prune_recent_spawn_blocks = prune_recent_spawn_blocks,
		has_recent_spawn_block = has_recent_spawn_block,
		summarize_spawn_rejections = summarize_spawn_rejections,
		summarize_spawn_markers = summarize_spawn_markers,
		summarize_spawn_probe_budget = summarize_spawn_probe_budget,
		max_recent_spawn_blocks = MAX_RECENT_SPAWN_BLOCKS,
	}
end
