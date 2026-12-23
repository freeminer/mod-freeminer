-- Select active candidate mapblocks through the native mob spawn scheduler.
return function(core, spawn_rule_context, spawn_storage, spawn_block_size,
		recent_spawn_state)
	local ok, native_scan_context = pcall(
		core.native_mob_spawn_block_context_from_rules,
		spawn_rule_context, spawn_block_size)
	if not ok or type(native_scan_context) ~= "userdata" then
		native_scan_context = nil
	end

	local function next_spawn_block(pos, species, scheduler_context, spawn_cycle,
			player_positions, landmark_cell_size)
		if not native_scan_context then
			core.native_mob_spawn_scheduler_mark_unavailable(scheduler_context)
			return nil
		end
		local now = core.get_gametime()
		local cooldowns = spawn_storage.get_cooldown_context()
		local marker_table, marker_retry, marker_index, save_markers =
			spawn_storage.get_marker_scan_state()
		local block, player_pos, reservation_block, spawn_key, region_count,
			selection_reason =
			core.native_mob_select_spawn_block(native_scan_context, player_positions,
				spawn_cycle, recent_spawn_state.native_context, species, scheduler_context,
				landmark_cell_size or 0, cooldowns, marker_table, now,
				marker_retry, marker_index, save_markers)
		recent_spawn_state.region_blocks = region_count
		return block, player_pos, reservation_block, spawn_key, selection_reason
	end

	return next_spawn_block, native_scan_context
end
