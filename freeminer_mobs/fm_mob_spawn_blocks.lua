-- Select active candidate mapblocks through the native mob spawn scheduler.
return function(core, spawn_rules, spawn_storage, spawn_block_size,
		recent_spawn_state, remember_recent_spawn_block)
	local max_spawn_distance = 0
	for _, name in ipairs(spawn_rules) do
		local rule = core.registered_native_mob_spawns[name]
		if rule then
			max_spawn_distance = math.max(max_spawn_distance,
					rule.max_player_distance or 48)
		end
	end

	local ok, native_scan_context = pcall(core.native_mob_spawn_block_context,
			max_spawn_distance, spawn_block_size)
	if not ok or type(native_scan_context) ~= "userdata" then
		native_scan_context = nil
	end

	local function next_spawn_block(pos, species, budget, spawn_cycle,
			player_positions, rule)
		if not native_scan_context then
			budget.native_unavailable = true
			return nil
		end
		if type(player_positions) ~= "table" or #player_positions == 0 then
			return nil
		end
		local now = core.get_gametime()
		if not spawn_storage.valid_gametime(now) then return nil end
		local refreshed, refresh_ok = pcall(core.native_mob_spawn_block_context_refresh,
				native_scan_context, player_positions, spawn_cycle)
		if not refreshed or refresh_ok ~= true then
			budget.native_unavailable = true
			return nil
		end

		while budget.block_checks < budget.block_limit do
			local remaining = budget.block_limit - budget.block_checks
			local ok, valid, x, y, z, reservation_x, reservation_y,
					reservation_z, spawn_key, player_index, checks, exhausted, complete,
					region_count = pcall(core.native_mob_next_spawn_block,
					native_scan_context, nil,
					recent_spawn_state.native_context or recent_spawn_state.blocks,
					species, remaining,
					rule and rule.landmark_cell_size or 0,
					(spawn_storage.get_cooldown_context and
						spawn_storage.get_cooldown_context()) or
					(spawn_storage.get_cooldowns and spawn_storage.get_cooldowns() or nil))
			if not ok or valid ~= true or type(checks) ~= "number" or checks < 0 or
					checks ~= math.floor(checks) or type(exhausted) ~= "boolean" or
					type(complete) ~= "boolean" or type(region_count) ~= "number" or
					region_count < 0 or region_count ~= math.floor(region_count) then
				budget.native_unavailable = true
				return nil
			end
			budget.block_checks = budget.block_checks + checks
			recent_spawn_state.region_blocks = region_count

			if x ~= nil then
				if type(x) ~= "number" or type(y) ~= "number" or
						type(z) ~= "number" or type(reservation_x) ~= "number" or
						type(reservation_y) ~= "number" or
						type(reservation_z) ~= "number" or
						type(spawn_key) ~= "string" or
						type(player_index) ~= "number" or
						x ~= math.floor(x) or y ~= math.floor(y) or
						z ~= math.floor(z) or reservation_x ~= math.floor(reservation_x) or
						reservation_y ~= math.floor(reservation_y) or
						reservation_z ~= math.floor(reservation_z) or
						player_index ~= math.floor(player_index) or
						player_index < 1 or player_index > #player_positions or
						type(player_positions[player_index]) ~= "table" then
					budget.native_unavailable = true
					return nil
				end
				local block = {x=x, y=y, z=z}
				local reserved = {x=reservation_x, y=reservation_y, z=reservation_z}
				if not spawn_storage.resolve_marker(species, reserved, now) then
					remember_recent_spawn_block(spawn_key, spawn_cycle + 1)
					return block, player_positions[player_index], reserved
				end
				if complete then return nil end
			elseif complete then
				return nil
			elseif exhausted or checks == 0 then
				budget.block_budget_exhausted = exhausted
				return nil
			end
		end
		budget.block_budget_exhausted = true
		return nil
	end

	return next_spawn_block
end
