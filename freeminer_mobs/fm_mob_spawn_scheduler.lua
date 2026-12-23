-- Natural spawning scheduler and its rolling runtime counters.
return function(core, deps)
	local state = deps.state
	local get_us_time = core.get_us_time or function() return 0 end
	local periodic = type(core.register_native_periodic_step) == "function"
	local native_scheduler = core.native_mob_spawn_scheduler_context()
	assert(type(core.native_mob_spawn_commit_group) == "function" and
		type(core.native_mob_spawn_abort_group) == "function" and
		type(core.native_mob_spawn_scheduler_record_rejection) == "function" and
		type(deps.recent_state.native_context) == "userdata",
		"native mob spawn scheduler APIs are unavailable")
	if deps.set_scheduler_context then deps.set_scheduler_context(native_scheduler) end
	local function record_rejection(reason, message)
		assert(core.native_mob_spawn_scheduler_record_rejection(native_scheduler,
			reason, message) == true, "native mob spawn rejection recording failed")
	end
	local function run_cycle(dtime)
	local native_cycle = not deps.spawn_rejection_trace.enabled() and
		type(core.native_mob_spawn_scheduler_run_cycle) == "function" and
		type(deps.spawn_block_context) == "userdata" and
		type(deps.spawn_center) == "table" and
		type(deps.progression_band_width) == "number"
	if native_cycle then
		core.native_mob_spawn_scheduler_run_cycle(native_scheduler, dtime, periodic,
			deps.spawn_rule_context, deps.spawn_storage, deps.spawn_block_context,
			deps.spawn_center, deps.progression_band_width, deps.recent_state,
			deps.natural_spawning_enabled(), state)
		return
	end
	if core.native_mob_spawn_rule_context_has_rules(deps.spawn_rule_context) ~= true or
			not deps.natural_spawning_enabled() then
		return
	end
	local now = core.get_gametime()
	if not deps.spawn_storage.valid_gametime(now) then return end
	if not deps.spawn_storage.ensure_cooldowns_loaded(now) then return end
	if not deps.spawn_storage.ensure_markers_loaded(now) then return end
	deps.spawn_storage.prune_markers(now)
	if not deps.spawn_storage.markers_loaded() then return end
	local due, elapsed = core.native_mob_spawn_scheduler_due(
		native_scheduler, dtime, periodic)
	state.elapsed = elapsed
	if not due then return end
	local cycle = core.native_mob_spawn_scheduler_cycle(native_scheduler)
	state.cycle = cycle
	deps.spawn_storage.prune_cooldowns(now)
	deps.prune_recent_spawn_blocks(cycle)
	local player_positions = core.get_native_mob_player_positions()
	if #player_positions == 0 then
		record_rejection("player_unavailable", "scheduler:player_unavailable")
		return
	end
	local attempt_budget, probe_limit, block_limit =
		core.native_mob_spawn_cycle_limits()
	local climate_cache = {}
	if type(core.native_mob_spawn_climate_context) == "function" then
		local ok, context = pcall(core.native_mob_spawn_climate_context)
		if ok and type(context) == "userdata" then
			climate_cache = context
		end
	end
	local cycle_started_us = get_us_time()
	local evaluation_time_us = 0
	local native_attempts = not deps.spawn_rejection_trace.enabled() and
		type(core.native_mob_spawn_scheduler_run_native_attempts) == "function" and
		type(deps.spawn_block_context) == "userdata" and
		type(deps.recent_state.native_context) == "userdata" and
		type(deps.spawn_center) == "table" and
		type(deps.progression_band_width) == "number"
	if native_attempts then
		local executed
		executed, evaluation_time_us =
			core.native_mob_spawn_scheduler_run_native_attempts(
			native_scheduler, attempt_budget, probe_limit, block_limit,
			player_positions, deps.spawn_rule_context, deps.spawn_block_context,
			deps.spawn_storage, deps.recent_state.native_context, climate_cache,
			now, cycle, deps.spawn_center, deps.progression_band_width,
			deps.recent_state)
		assert(type(executed) == "number" and type(evaluation_time_us) == "number",
			"native mob spawn attempt loop failed")
	else
	local function run_attempt(player_index, player_pos, name, cooldown,
			landmark_cell_size, group_min, group_max)
		local reason, population_detail, stop_cycle
		local native_transaction_handled, marker_finished
		local rejection_reason, rejection_message
		local committed_spawned_count = 0
		if name then
			local trace_enabled = deps.spawn_rejection_trace.enabled()
			local block, block_player_pos, reservation_block, marker_key,
				selection_reason = deps.next_spawn_block(
				player_pos, name, native_scheduler, cycle,
				player_positions, landmark_cell_size)
			if block_player_pos then player_pos = block_player_pos end
			if not deps.spawn_storage.markers_loaded() then return true end
			local spawned_group, desired_group = 0, 0
			local marker_started = false
			reason = "no_candidate_block"
			if not block then
				reason = selection_reason or reason
			end
			if block then
				local select_group_size =
					(trace_enabled or not deps.try_spawn_group)
				local marker_begun, marker_transaction
				marker_begun, desired_group, marker_transaction =
					core.native_mob_spawn_begin_group(
					deps.spawn_storage, deps.spawn_rule_context,
					name, reservation_block, cooldown or 0, now,
					landmark_cell_size or 0, marker_key,
					select_group_size, group_min or 1,
					group_max or 1)
				if marker_begun ~= true then
					reason = "spawn_marker_storage"
				else
					marker_started = true
					local before_insert = type(marker_transaction) == "table" and
						marker_transaction or nil
					local after_insert
					if not before_insert then
					before_insert = function(position)
						return deps.spawn_storage.record_marker_position(
							name, reservation_block, position, marker_key)
					end
					after_insert = function(position, succeeded, mob, guid)
						if succeeded then
							if type(guid) ~= "string" or
									not deps.spawn_storage.record_marker_guid(
										name, reservation_block, position, guid, marker_key) then
								reason = "spawn_marker_identity"
							end
							return deps.spawn_storage.markers_loaded()
						end
						deps.spawn_storage.forget_marker_position(
							name, reservation_block, position, marker_key)
					end
					end
					if deps.try_spawn_group then
						local evaluation_started_us = get_us_time()
						spawned_group, reason, population_detail, stop_cycle,
							desired_group, native_transaction_handled,
							marker_finished =
							deps.try_spawn_group(player_pos, player_positions, name,
								block, climate_cache, native_scheduler, desired_group,
								before_insert, after_insert, deps.spawn_rule_context,
								deps.spawn_storage, deps.recent_state.native_context,
								marker_key, cycle, reservation_block,
								cooldown or 0, now)
						evaluation_time_us = evaluation_time_us +
							(get_us_time() - evaluation_started_us)
						stop_cycle = stop_cycle == true
					else
						for _ = 1, desired_group do
							local evaluation_started_us = get_us_time()
							local success, member_reason, cap_detail, population_stop_cycle =
								deps.try_spawn_near(player_pos, player_positions, name,
									block, climate_cache, native_scheduler,
									before_insert, after_insert, deps.spawn_rule_context)
							evaluation_time_us = evaluation_time_us +
								(get_us_time() - evaluation_started_us)
							if not success then
								reason = member_reason
								population_detail = cap_detail
								stop_cycle = population_stop_cycle == true
								break
							end
							spawned_group = spawned_group + 1
							if not deps.spawn_storage.markers_loaded() then break end
						end
					end
				end
			end
			if spawned_group > 0 then
				if native_transaction_handled ~= true then
					marker_finished = core.native_mob_spawn_commit_group(
						deps.spawn_storage, deps.recent_state.native_context,
						marker_key, cycle, name, reservation_block,
						cooldown or 0, now)
				end
				if marker_finished then
					committed_spawned_count = spawned_group
				else
					reason = "spawn_marker_commit"
					rejection_reason = reason
					rejection_message = name .. ":" .. reason
				end
				if spawned_group > 0 and spawned_group < desired_group and marker_finished then
					rejection_reason = reason
					rejection_message = name .. ":group_shortfall:" .. reason ..
						(population_detail and ":" .. population_detail or "")
				end
			else
				if native_transaction_handled ~= true then
					core.native_mob_spawn_abort_group(deps.spawn_storage,
						deps.recent_state.native_context, marker_key, cycle,
						block ~= nil, marker_started)
				end
				if deps.spawn_rejection_trace.enabled() then
					local size = core.MAP_BLOCKSIZE or 16
					local position = block and {
						x = block.x * size, y = block.y * size + math.floor(size / 2),
						z = block.z * size,
					} or player_pos
					deps.spawn_rejection_trace.emit({
						species = name, position = position, reason = reason,
						gate = block and "attempt_summary" or "candidate_selection",
						detail = population_detail or (not block and "no_candidate_block" or nil),
					})
				end
				rejection_reason = reason
				rejection_message = name .. ":" .. reason ..
					(population_detail and ":" .. population_detail or "")
			end
		end
		local stop = not deps.spawn_storage.markers_loaded() or stop_cycle == true or
			reason == "cycle_probe_budget"
		return stop, rejection_reason, rejection_message, committed_spawned_count
	end
	core.native_mob_spawn_scheduler_run_attempts(native_scheduler, attempt_budget,
		probe_limit, block_limit, #player_positions, player_positions,
		deps.spawn_rule_context, nil, run_attempt)
	end
	state.cycle_time_ms = (get_us_time() - cycle_started_us) / 1000
	state.cycle_time_max_ms = math.max(state.cycle_time_max_ms, state.cycle_time_ms)
	state.evaluation_time_ms = evaluation_time_us / 1000
	state.evaluation_time_max_ms = math.max(
		state.evaluation_time_max_ms, state.evaluation_time_ms)
	state.attempts, state.successes, state.mob_count,
		state.probe_columns_last_cycle, state.probe_limit_last_cycle,
		state.block_checks_last_cycle, state.block_limit_last_cycle,
		state.probe_budget_exhaustions, state.block_budget_exhaustions =
		core.native_mob_spawn_scheduler_finish_cycle(native_scheduler)
	end
	if periodic then
		periodic = core.register_native_periodic_step(10, run_cycle, 1) == true
	end
	if not periodic then core.register_globalstep(run_cycle) end

	return {
		state = state,
		get_rejection_snapshot = deps.rejection_snapshot,
		get_successes = function() return state.successes end,
		get_attempts = function() return state.attempts end,
		get_mob_count = function() return state.mob_count end,
	}
end
