-- Natural spawning scheduler and its rolling runtime counters.
return function(core, deps)
	local state = deps.state
	local get_us_time = core.get_us_time or function() return 0 end
	local periodic = type(core.register_native_periodic_step) == "function"
	local function run_cycle(dtime)
	if #deps.spawn_rules == 0 or not deps.natural_spawning_enabled() then
		return
	end
	local now = core.get_gametime()
	if not deps.spawn_storage.valid_gametime(now) then return end
	if not deps.spawn_storage.ensure_cooldowns_loaded(now) then return end
	if not deps.spawn_storage.ensure_markers_loaded(now) then return end
	deps.spawn_storage.prune_markers(now)
	if not deps.spawn_storage.markers_loaded() then return end
	if not periodic then
		state.elapsed = state.elapsed + math.min(dtime, 1)
		if state.elapsed < 10 then return end
		state.elapsed = state.elapsed % 10
	else
		state.elapsed = 0
	end
	state.cycle = state.cycle + 1
	deps.spawn_storage.prune_cooldowns(now)
	deps.prune_recent_spawn_blocks(state.cycle)
	local player_positions = {}
	for _, player in ipairs(core.get_connected_players()) do
		local pos = player:get_pos()
		if pos then player_positions[#player_positions + 1] = pos end
	end
	if #player_positions == 0 then
		state.rejections.player_unavailable =
				(state.rejections.player_unavailable or 0) + 1
		state.recent_rejections[#state.recent_rejections + 1] =
			"scheduler:player_unavailable"
		if #state.recent_rejections > 12 then
			table.remove(state.recent_rejections, 1)
		end
		return
	end
	local attempt_budget = tonumber(core.settings:get("fm_mob_spawn_attempts_per_cycle")) or 3
	attempt_budget = math.min(math.max(math.floor(attempt_budget), 1), 16)
	local probe_limit = tonumber(core.settings:get("fm_mob_spawn_probes_per_cycle")) or 64
	probe_limit = math.min(math.max(math.floor(probe_limit), 8), 512)
	local block_limit = math.min(1024, math.max(128, attempt_budget * 64))
	local probe_budget = {used=0, limit=probe_limit, block_checks=0,
		block_limit=block_limit}
	local climate_cache = {}
	if type(core.native_mob_spawn_climate_context) == "function" then
		local ok, context = pcall(core.native_mob_spawn_climate_context)
		if ok and type(context) == "userdata" then
			climate_cache = context
		end
	end
	local cycle_started_us = get_us_time()
	local evaluation_time_us = 0
	for _ = 1, attempt_budget do
		local reason, population_detail
		state.cursor = state.cursor % #player_positions + 1
		local player_pos = player_positions[state.cursor]
		local name, rule = deps.choose_rule()
		if name then
			local block, block_player_pos, reservation_block = deps.next_spawn_block(
				player_pos, name, probe_budget, state.cycle,
				player_positions, rule)
			if block_player_pos then player_pos = block_player_pos end
			if not deps.spawn_storage.markers_loaded() then break end
			local spawned_group, desired_group = 0, 0
			local marker_started = false
			reason = probe_budget.native_unavailable and
				"native_block_scan_unavailable" or
				(probe_budget.block_budget_exhausted and
					"block_scan_budget" or "no_candidate_block")
			if block then
				reservation_block = reservation_block or block
				if not deps.spawn_storage.begin_marker(
						name, reservation_block, rule.cooldown or 0, now,
						rule.landmark_cell_size) then
					reason = "spawn_marker_storage"
				else
					marker_started = true
					desired_group = math.random(rule.group_min or 1, rule.group_max or 1)
					for _ = 1, desired_group do
						local evaluation_started_us = get_us_time()
						local success, member_reason, cap_detail = deps.try_spawn_near(
							player_pos, player_positions, name, rule, block, climate_cache,
							probe_budget,
							function(position)
								return deps.spawn_storage.record_marker_position(
									name, reservation_block, position)
							end,
							function(position, succeeded, mob)
								if succeeded then
									local identity_query = core.get_native_mob_identity or
										core.get_native_mob_info
									local identity_ok, identity =
										pcall(identity_query, mob)
									if not identity_ok or type(identity) ~= "table" or
											type(identity.guid) ~= "string" or
											not deps.spawn_storage.record_marker_guid(
												name, reservation_block, position, identity.guid) then
										reason = "spawn_marker_identity"
									end
								else
									deps.spawn_storage.forget_marker_position(
										name, reservation_block, position)
								end
								end)
						evaluation_time_us = evaluation_time_us +
							(get_us_time() - evaluation_started_us)
						if not success then
							reason = member_reason
							population_detail = cap_detail
							break
						end
						spawned_group = spawned_group + 1
						if not deps.spawn_storage.markers_loaded() then break end
					end
				end
			end
			if spawned_group > 0 then
				deps.spawn_storage.store_cooldown(
					name, reservation_block, rule.cooldown or 0, now)
				deps.remember_recent_spawn_block(
					deps.spawn_storage.cooldown_key(name, reservation_block),
					state.cycle + deps.success_holdoff_cycles)
				local marker_finished = deps.spawn_storage.finish_marker(
					name, reservation_block, rule.cooldown or 0, now)
				if marker_finished then
					state.successes = state.successes + 1
					state.mob_count = state.mob_count + spawned_group
				else
					reason = "spawn_marker_commit"
					state.rejections[reason] = (state.rejections[reason] or 0) + 1
					state.recent_rejections[#state.recent_rejections + 1] =
						name .. ":" .. reason
					if #state.recent_rejections > 12 then
						table.remove(state.recent_rejections, 1)
					end
				end
				if spawned_group < desired_group and marker_finished then
					state.rejections[reason] = (state.rejections[reason] or 0) + 1
					state.recent_rejections[#state.recent_rejections + 1] =
						name .. ":group_shortfall:" .. reason ..
						(population_detail and ":" .. population_detail or "")
					if #state.recent_rejections > 12 then
						table.remove(state.recent_rejections, 1)
					end
				end
			else
				if block then
					deps.remember_recent_spawn_block(
						deps.spawn_storage.cooldown_key(name, reservation_block or block),
						state.cycle + deps.failure_holdoff_cycles)
				end
				if marker_started then
					local key = deps.spawn_storage.cooldown_key(
						name, reservation_block or block)
					deps.spawn_storage.remove_marker(key)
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
				state.rejections[reason] = (state.rejections[reason] or 0) + 1
				state.recent_rejections[#state.recent_rejections + 1] = name .. ":" .. reason ..
					(population_detail and ":" .. population_detail or "")
				if #state.recent_rejections > 12 then
					table.remove(state.recent_rejections, 1)
				end
			end
		end
		state.attempts = state.attempts + 1
		if not deps.spawn_storage.markers_loaded() then break end
		if population_detail and population_detail:find("world_active=", 1, true) then break end
		if reason == "cycle_probe_budget" or probe_budget.block_budget_exhausted or
				probe_budget.native_unavailable then break end
	end
	state.cycle_time_ms = (get_us_time() - cycle_started_us) / 1000
	state.cycle_time_max_ms = math.max(state.cycle_time_max_ms, state.cycle_time_ms)
	state.evaluation_time_ms = evaluation_time_us / 1000
	state.evaluation_time_max_ms = math.max(
		state.evaluation_time_max_ms, state.evaluation_time_ms)
	state.probe_columns_last_cycle = probe_budget.used
	state.probe_limit_last_cycle = probe_budget.limit
	state.block_checks_last_cycle = probe_budget.block_checks
	state.block_limit_last_cycle = probe_budget.block_limit
	if probe_budget.exhausted and state.probe_budget_exhaustions < 2147483647 then
		state.probe_budget_exhaustions = state.probe_budget_exhaustions + 1
	end
	if probe_budget.block_budget_exhausted and state.block_budget_exhaustions < 2147483647 then
		state.block_budget_exhaustions = state.block_budget_exhaustions + 1
	end
	end
	if periodic then
		periodic = core.register_native_periodic_step(10, run_cycle, 1) == true
	end
	if not periodic then core.register_globalstep(run_cycle) end

	return {
		state = state,
		recent_rejections = state.recent_rejections,
		get_successes = function() return state.successes end,
		get_attempts = function() return state.attempts end,
		get_mob_count = function() return state.mob_count end,
	}
end
