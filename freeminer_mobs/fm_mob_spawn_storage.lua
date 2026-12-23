-- Spawn marker and cooldown persistence. The load, retry, recovery and save
-- state machine lives in C++; this file only binds the native controller to the
-- existing Lua-facing storage surface.
return function(core, mob_storage, NATIVE_MOB_POSITION_LIMIT,
		NATIVE_MOB_MAPBLOCK_LIMIT)
	local context = core.native_mob_spawn_storage_context(
		mob_storage, NATIVE_MOB_POSITION_LIMIT, NATIVE_MOB_MAPBLOCK_LIMIT)
	assert(type(context) == "userdata",
		"native spawn storage controller is unavailable")
	local function call(name, ...)
		return core[name](context, ...)
	end
	local function step(dtime)
		core.native_mob_spawn_storage_step(context, dtime)
	end
	local periodic = type(core.register_native_periodic_step) == "function" and
		core.register_native_periodic_step(1, step, 1) == true
	if not periodic then core.register_globalstep(step) end
	core.register_on_shutdown(function()
		core.native_mob_spawn_storage_save_all(context)
	end)

	return {
		native_context = context,
		valid_gametime = core.native_mob_spawn_storage_valid_gametime,
		cooldown_key = core.native_mob_spawn_storage_key,
		step = step,
		get_cooldown_context = function()
			return call("native_mob_spawn_storage_get_cooldown_context")
		end,
		remove_cooldown = function(key)
			call("native_mob_spawn_storage_remove_cooldown", key)
		end,
		ensure_cooldowns_loaded = function(now)
			return call("native_mob_spawn_storage_ensure_cooldowns", now)
		end,
		ensure_markers_loaded = function(now)
			return call("native_mob_spawn_storage_ensure_markers", now)
		end,
		recover_cooldowns = function(param)
			return call("native_mob_spawn_storage_recover_cooldowns", param)
		end,
		markers_loaded = function()
			return call("native_mob_spawn_storage_markers_loaded")
		end,
		get_markers = function()
			return call("native_mob_spawn_storage_get_markers")
		end,
		get_marker_scan_state = function()
			return call("native_mob_spawn_storage_marker_scan_state")
		end,
		prune_markers = function(now)
			call("native_mob_spawn_storage_prune_markers", now)
		end,
		prune_cooldowns = function(now)
			return call("native_mob_spawn_storage_prune_cooldowns", now)
		end,
		resolve_marker = function(species, block, now)
			return call("native_mob_spawn_storage_resolve_marker",
				species, block, now)
		end,
		retire_guid = function(species, guid, now)
			return call("native_mob_spawn_storage_retire_guid",
				species, guid, now)
		end,
		begin_marker = function(species, block, cooldown, now,
				landmark_cell_size, key, with_transaction)
			return call("native_mob_spawn_storage_begin_marker", species, block,
				cooldown, now, landmark_cell_size, key, with_transaction)
		end,
		record_marker_position = function(species, block, position, key)
			return call("native_mob_spawn_storage_record_position",
				species, block, position, key)
		end,
		record_marker_guid = function(species, block, position, guid, key)
			return call("native_mob_spawn_storage_record_guid",
				species, block, position, guid, key)
		end,
		forget_marker_position = function(species, block, position, key)
			return call("native_mob_spawn_storage_forget_position",
				species, block, position, key)
		end,
		finish_marker = function(species, block, cooldown, now, key)
			return call("native_mob_spawn_storage_finish_marker",
				species, block, cooldown, now, key)
		end,
		store_cooldown = function(species, block, seconds, now, key)
			call("native_mob_spawn_storage_store_cooldown",
				species, block, seconds, now, key)
		end,
		remove_marker = function(key)
			return call("native_mob_spawn_storage_remove_marker", key)
		end,
		recover_markers = function(param)
			return call("native_mob_spawn_storage_recover_markers", param)
		end,
	}
end
