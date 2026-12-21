-- Spawn marker and cooldown persistence for native mob spawning.
return function(core, mob_storage, NATIVE_MOB_POSITION_LIMIT,
		NATIVE_MOB_MAPBLOCK_LIMIT)
local spawn_cooldowns_loaded = false
local spawn_cooldown_context
local spawn_cooldown_load_warned = false
local spawn_cooldown_save_warned = false
local spawn_cooldown_recovery_raw
local spawn_cooldown_load_retry_elapsed = 5
local MAX_SPAWN_COOLDOWNS = 4096
local spawn_markers = {}
local spawn_markers_loaded = false
local spawn_marker_load_warned = false
local spawn_marker_load_retry_elapsed = 5
local spawn_marker_scan_warned = false
local spawn_marker_recovery_raw
local spawn_marker_recovery_ready = false
local spawn_marker_recovery_accepted = 0
local spawn_marker_index
local MAX_SPAWN_MARKERS = 4096
local SPAWN_MARKER_RETRY_SECONDS = 30
local function rebuild_spawn_marker_index()
	spawn_marker_index = nil
	if type(core.native_mob_spawn_marker_index) ~= "function" then return end
	local ok, index = pcall(core.native_mob_spawn_marker_index, spawn_markers)
	if ok and type(index) == "userdata" then spawn_marker_index = index end
end
local function valid_spawn_gametime(now)
	return type(now) == "number" and now == now and now ~= math.huge and
		now ~= -math.huge
end
local function spawn_cooldown_key(species, block)
	return species .. "@" .. block.x .. ":" .. block.y .. ":" .. block.z
end
local function marker_has_spawn_identity(marker)
	return #(marker.positions or {}) > 0
end
local function save_spawn_markers()
	if not spawn_markers_loaded then return false, "storage_unverified" end
	local save_ok, saved, failure = pcall(
		core.native_mob_spawn_marker_save_verified, mob_storage, spawn_markers)
	if not save_ok or saved ~= true then
		if failure == "oversized" then
			core.log("warning", "[freeminer_mobs] spawn marker storage exceeds size limit")
		elseif failure == "storage_unverified" then
			spawn_markers_loaded = false
			core.log("warning", "[freeminer_mobs] spawn marker write could not be verified; " ..
				"natural spawning paused until storage is reloaded")
		elseif not spawn_marker_scan_warned then
			core.log("error", "[freeminer_mobs] native marker serialization failed; natural spawning paused")
			spawn_marker_scan_warned = true
		end
		return false, type(failure) == "string" and failure or "storage_unverified"
	end
	return true
end
local function try_native_spawn_marker_mutation(key, operation, arguments)
	local call_ok, committed, rolled_back, failure = pcall(
		core.native_mob_spawn_marker_mutate_and_save, mob_storage,
		spawn_markers, key, operation, arguments, spawn_marker_index)
	if not call_ok or type(committed) ~= "boolean" or
			type(rolled_back) ~= "boolean" then
		spawn_marker_index = nil
		spawn_markers_loaded = false
		return false
	end
	if committed then return true end
	if not rolled_back then
		spawn_marker_index = nil
		spawn_markers_loaded = false
	end
	if failure == "storage_unverified" or failure == "mutation_failed" or
			failure == "invalid_journal" then
		spawn_markers_loaded = false
	end
	return false
end
local function handle_native_spawn_marker_mutation_failure(_, rolled_back, failure)
	if rolled_back ~= true then
		spawn_marker_index = nil
		spawn_markers_loaded = false
	end
	if failure == "storage_unverified" or failure == "mutation_failed" or
		failure == "invalid_journal" then
		spawn_markers_loaded = false
	end
	return spawn_markers_loaded
end
local function try_native_spawn_marker_resolve(key, species, now)
	local ok, blocked, rolled_back = pcall(
		core.native_mob_spawn_marker_resolve_and_save, spawn_markers, key, species,
		now, SPAWN_MARKER_RETRY_SECONDS, spawn_marker_index, save_spawn_markers)
	if not ok or type(blocked) ~= "boolean" or type(rolled_back) ~= "boolean" then
		spawn_markers_loaded = false
		return true
	end
	if not rolled_back then
		spawn_marker_index = nil
		spawn_markers_loaded = false
	end
	spawn_marker_scan_warned = false
	return blocked
end
local function load_spawn_markers(now)
	if not valid_spawn_gametime(now) then return false end
	spawn_markers = {}
	spawn_marker_index = nil
	spawn_marker_recovery_raw = nil
	spawn_marker_recovery_ready = false
	spawn_marker_recovery_accepted = 0
	local native_ok, native_markers, loaded, rejected, expired, raw, failure = pcall(
		core.native_mob_spawn_marker_load, mob_storage, now,
		NATIVE_MOB_POSITION_LIMIT, NATIVE_MOB_MAPBLOCK_LIMIT)
	if not native_ok or failure ~= nil then
		failure = native_ok and failure or "storage_read_failed"
		if failure == "oversized" then
			if not spawn_marker_load_warned then
				core.log("warning", "[freeminer_mobs] ignoring oversized spawn marker storage")
				spawn_marker_load_warned = true
			end
		elseif failure == "storage_read_failed" or failure == "invalid_storage" then
			if not spawn_marker_load_warned then
				core.log("warning", "[freeminer_mobs] could not read spawn marker storage")
				spawn_marker_load_warned = true
			end
		else
			if not spawn_marker_scan_warned then
				core.log("error", "[freeminer_mobs] native marker deserialization failed; natural spawning paused")
				spawn_marker_scan_warned = true
			end
		end
		return false
	end
	if raw == "" then
		spawn_marker_load_warned = false
		spawn_marker_recovery_raw = nil
		spawn_marker_recovery_ready = false
		rebuild_spawn_marker_index()
		return true
	end
	if #raw > 1048576 then
		if not spawn_marker_load_warned then
			core.log("warning", "[freeminer_mobs] ignoring oversized spawn marker storage")
			spawn_marker_load_warned = true
		end
		return false
	end
	if not native_ok or type(native_markers) ~= "table" or
			type(loaded) ~= "number" or type(rejected) ~= "number" or
			type(expired) ~= "number" then
		if not spawn_marker_scan_warned then
			core.log("error", "[freeminer_mobs] native marker deserialization failed; natural spawning paused")
			spawn_marker_scan_warned = true
		end
		return false
	end
	spawn_markers = native_markers
	if rejected > 0 then
		spawn_marker_recovery_raw = raw
		spawn_marker_recovery_ready = true
		spawn_marker_recovery_accepted = loaded
		if not spawn_marker_load_warned then
			core.log("warning", "[freeminer_mobs] found " .. rejected ..
				" invalid, expired, or over-limit spawn markers; natural spawning paused")
			spawn_marker_load_warned = true
		end
		return false
	end
	spawn_marker_load_warned = false
	spawn_markers_loaded = true
	rebuild_spawn_marker_index()
	if expired > 0 and not save_spawn_markers() then
		core.log("warning", "[freeminer_mobs] could not save expired spawn marker cleanup")
		return false
	end
	return true
end
local function resolve_spawn_marker(species, block, now)
	local key = spawn_cooldown_key(species, block)
	local native_result = try_native_spawn_marker_resolve(key, species, now)
	return native_result
end

local function get_marker_transaction(key)
	return {
		storage=mob_storage, markers=spawn_markers, key=key,
		index=spawn_marker_index, save=save_spawn_markers,
		failed=handle_native_spawn_marker_mutation_failure,
	}
end

local function begin_spawn_marker(species, block, cooldown, now, landmark_cell_size, key,
		with_transaction)
	key = key or spawn_cooldown_key(species, block)
	local index_reserved = false
	if spawn_marker_index and
			type(core.native_mob_spawn_marker_index_reserve) == "function" then
		local ok, reserved = pcall(core.native_mob_spawn_marker_index_reserve,
			spawn_marker_index, key, MAX_SPAWN_MARKERS)
		if ok and type(reserved) == "boolean" then
			if not reserved then return false end
			index_reserved = true
		else
			spawn_marker_index = nil
		end
	end
	if not index_reserved then return false end
	local native_result = try_native_spawn_marker_mutation(key, "begin", {
		created=now, cooldown=math.max(0, cooldown or 0),
		landmark=(type(landmark_cell_size) == "number" and
			landmark_cell_size > 0) or species == "freeminer:stone_guardian"})
	if native_result and with_transaction then
		return true, get_marker_transaction(key)
	end
	return native_result
end
local function record_spawn_marker_position(species, block, position, key)
	key = key or spawn_cooldown_key(species, block)
	local native_result = try_native_spawn_marker_mutation(key, "position", position)
	return native_result
end
local function record_spawn_marker_guid(species, block, position, guid, key)
	key = key or spawn_cooldown_key(species, block)
	local arguments = {x=position.x, y=position.y, z=position.z, guid=guid}
	local native_result = try_native_spawn_marker_mutation(key, "guid", arguments)
	return native_result
end
local function forget_spawn_marker_position(species, block, position, key)
	key = key or spawn_cooldown_key(species, block)
	local native_result = try_native_spawn_marker_mutation(key, "forget", position)
	return native_result
end
local function finish_spawn_marker(species, block, cooldown, now, key)
	key = key or spawn_cooldown_key(species, block)
	local native_result = try_native_spawn_marker_mutation(key, "finish", {
		now=now, cooldown=cooldown or 0, retry=SPAWN_MARKER_RETRY_SECONDS})
	return native_result
end

local function prune_spawn_markers(now)
	if type(core.native_mob_spawn_marker_prune_and_save) ~= "function" then
		spawn_markers_loaded = false
		if not spawn_marker_scan_warned then
			core.log("error", "[freeminer_mobs] native marker prune transaction unavailable; natural spawning paused")
			spawn_marker_scan_warned = true
		end
		return
	end
	local call_ok, transaction_ok, candidates, count, rolled_back, failure = pcall(
		core.native_mob_spawn_marker_prune_and_save, mob_storage, spawn_markers, now,
		spawn_marker_index)
	if not call_ok or type(transaction_ok) ~= "boolean" then
		spawn_markers_loaded = false
		if not spawn_marker_scan_warned then
			core.log("error", "[freeminer_mobs] native marker pruning failed; natural spawning paused")
			spawn_marker_scan_warned = true
		end
		return
	end
	if not transaction_ok then
		if failure == "storage_unverified" then spawn_markers_loaded = false end
		if rolled_back ~= true then spawn_markers_loaded = false end
		if not spawn_marker_scan_warned then
			core.log("warning", "[freeminer_mobs] marker prune failed (" ..
				tostring(failure or "unknown") .. "); changes rolled back")
			spawn_marker_scan_warned = true
		end
		return
	end
	if type(candidates) ~= "table" or type(count) ~= "number" or count < 0 or
			count > #candidates then
		spawn_markers_loaded = false
		return
	end
end

local function retire_spawn_guid(species, guid, now)
	if not spawn_markers_loaded or type(species) ~= "string" or
			type(guid) ~= "string" or guid == "" or #guid > 128 or
			not valid_spawn_gametime(now) then
		return false
	end
	local call_ok, retired, count, rolled_back, failure = pcall(
		core.native_mob_spawn_marker_retire_and_save, mob_storage,
		spawn_markers, species, guid, now, SPAWN_MARKER_RETRY_SECONDS)
	if not call_ok or type(retired) ~= "boolean" or type(count) ~= "number" or
			type(rolled_back) ~= "boolean" then
		spawn_markers_loaded = false
		return false
	end
	if not retired and (failure == "storage_unverified" or rolled_back ~= true) then
		spawn_markers_loaded = false
	end
	return retired and count > 0
end
local function save_spawn_cooldowns()
	if not spawn_cooldowns_loaded then return false end
	local ok, result, failure
	if type(core.native_mob_spawn_cooldown_save) == "function" then
		ok, result, failure = pcall(core.native_mob_spawn_cooldown_save,
			mob_storage, spawn_cooldown_context)
	else
		ok, result, failure = false, false, "native_cooldown_save_unavailable"
	end
	if not ok or result == false then
		if not spawn_cooldown_save_warned then
			core.log("warning", "[freeminer_mobs] failed to save spawn cooldowns: " ..
				tostring(ok and (failure or "storage rejected the write") or result))
			spawn_cooldown_save_warned = true
		end
		return false
	end
	spawn_cooldown_save_warned = false
	return true
end
local function load_spawn_cooldowns(now)
	if not valid_spawn_gametime(now) then return false end
	local call_ok, native_context, loaded, rejected, raw, failure = pcall(
		core.native_mob_spawn_cooldown_load, mob_storage, now,
		MAX_SPAWN_COOLDOWNS)
	if not call_ok or failure ~= nil then
		failure = call_ok and failure or "storage_read_failed"
		if failure == "oversized" or failure == "malformed" then
			spawn_cooldown_recovery_raw = raw
		end
		if not spawn_cooldown_load_warned then
			local message = failure == "storage_read_failed" and
				"could not read spawn cooldown storage; natural spawning paused" or
				failure == "invalid_storage" and
				"invalid spawn cooldown storage; natural spawning paused" or
				failure == "oversized" and
				"oversized spawn cooldown storage; natural spawning paused" or
				failure == "malformed" and
				"malformed spawn cooldown storage; natural spawning paused" or
				"native spawn cooldown loading failed; natural spawning paused"
			core.log(failure == "filter_failed" and "error" or "warning",
				"[freeminer_mobs] " .. message)
			spawn_cooldown_load_warned = true
		end
		return false
	end
	if type(native_context) ~= "userdata" or type(loaded) ~= "number" or
			type(rejected) ~= "number" then
		if not spawn_cooldown_load_warned then
			core.log("error", "[freeminer_mobs] native spawn cooldown filtering failed; natural spawning paused")
			spawn_cooldown_load_warned = true
		end
		return false
	end
	spawn_cooldown_load_warned = false
	spawn_cooldown_context = native_context
	if rejected > 0 then
		core.log("warning", "[freeminer_mobs] ignored " .. rejected ..
			" invalid, expired, or over-limit spawn cooldown entries")
	end
	return true
end
local function ensure_spawn_cooldowns_loaded(now)
	if spawn_cooldowns_loaded then return true end
	if spawn_cooldown_load_retry_elapsed < 5 then return false end
	spawn_cooldown_load_retry_elapsed = 0
	spawn_cooldowns_loaded = load_spawn_cooldowns(now)
	if not spawn_cooldowns_loaded then return false end
	return true
end
local function ensure_spawn_markers_loaded(now)
	if spawn_markers_loaded then return true end
	if spawn_marker_load_retry_elapsed < 5 then return false end
	spawn_marker_load_retry_elapsed = 0
	spawn_markers_loaded = load_spawn_markers(now)
	return spawn_markers_loaded
end
local function prune_spawn_cooldowns(now)
	if not valid_spawn_gametime(now) then return false end
	assert(spawn_cooldown_context, "native spawn cooldown context is unavailable")
	local ok, removed, count = pcall(core.native_mob_spawn_cooldown_prune,
		spawn_cooldown_context, now)
	assert(ok and type(removed) == "number" and type(count) == "number",
		"native spawn cooldown prune failed")
	return removed > 0
end
local function store_spawn_cooldown(species, block, seconds, now, key)
	if seconds <= 0 or not valid_spawn_gametime(now) then return end
	key = key or spawn_cooldown_key(species, block)
	assert(spawn_cooldown_context, "native spawn cooldown context is unavailable")
	local ok, count = pcall(core.native_mob_spawn_cooldown_store,
		spawn_cooldown_context, key, now + seconds, now,
		MAX_SPAWN_COOLDOWNS)
	assert(ok and type(count) == "number", "native spawn cooldown store failed")
end
-- Load on the first server step, when get_gametime() is guaranteed to be
-- backed by the initialized environment. A failed clock read is retried.
local function spawn_storage_step(dtime)
	spawn_cooldown_load_retry_elapsed = math.min(5,
		spawn_cooldown_load_retry_elapsed + math.min(dtime, 1))
	spawn_marker_load_retry_elapsed = math.min(5,
		spawn_marker_load_retry_elapsed + math.min(dtime, 1))
	if not spawn_cooldowns_loaded then
		local time_ok, now = pcall(core.get_gametime)
		if not time_ok or not valid_spawn_gametime(now) then return end
		ensure_spawn_cooldowns_loaded(now)
		if not spawn_cooldowns_loaded then return end
	end
	if core.native_mob_spawn_cooldown_save_due(spawn_cooldown_context, dtime) then
		save_spawn_cooldowns()
	end
end
local periodic = type(core.register_native_periodic_step) == "function" and
	core.register_native_periodic_step(1, spawn_storage_step, 1) == true
if not periodic then core.register_globalstep(spawn_storage_step) end
core.register_on_shutdown(save_spawn_cooldowns)
core.register_on_shutdown(save_spawn_markers)

	return {
		valid_gametime = valid_spawn_gametime,
		cooldown_key = spawn_cooldown_key,
		get_cooldown_context = function() return spawn_cooldown_context end,
		remove_cooldown = function(key)
			assert(spawn_cooldown_context,
				"native spawn cooldown context is unavailable")
			local ok, count, removed = pcall(core.native_mob_spawn_cooldown_remove,
				spawn_cooldown_context, key)
			assert(ok and type(count) == "number" and type(removed) == "boolean",
				"native spawn cooldown remove failed")
		end,
		ensure_cooldowns_loaded = function(now)
			return ensure_spawn_cooldowns_loaded(now)
		end,
		ensure_markers_loaded = function(now)
			return ensure_spawn_markers_loaded(now)
		end,
		recover_cooldowns = function(param)
			if param ~= "quarantine" then
				return false, "Usage: /mob_spawn_cooldowns_recover quarantine"
			end
			if spawn_cooldowns_loaded then
				return false, "Spawn cooldowns are already loaded; no recovery is needed"
			end
			if type(spawn_cooldown_recovery_raw) ~= "string" then
				return false, "No corrupt spawn cooldown data is available to recover"
			end
			local time_ok, now = pcall(core.get_gametime)
			if not time_ok or not valid_spawn_gametime(now) then
				return false, "World time is unavailable; retry after the server starts"
			end
			local call_ok, recovered, archive_key, failure = pcall(
				core.native_mob_spawn_cooldown_recover, mob_storage,
				spawn_cooldown_recovery_raw, now)
			if not call_ok or type(recovered) ~= "boolean" or
					(recovered and type(archive_key) ~= "string") then
				return false, "Could not reserve a unique quarantine archive key"
			end
			if not recovered then
				if failure == "archive_unverified" then
					return false, "Could not verify the original cooldown archive; no recovery applied"
				elseif failure == "clear_unverified" then
					return false, "Original data archived, but cooldown storage could not be cleared"
				end
				return false, "Could not reserve a unique quarantine archive key"
			end
			spawn_cooldown_context = nil
			local context_ok, context = pcall(core.native_mob_spawn_cooldown_context)
			if not context_ok or type(context) ~= "userdata" then
				return false, "Cooldown recovery succeeded, but native cooldown indexing failed"
			end
			spawn_cooldown_context = context
			spawn_cooldowns_loaded = true
			spawn_cooldown_recovery_raw = nil
			spawn_cooldown_load_warned = false
			return true, "Archived original data as " .. archive_key ..
				"; cleared invalid legacy cooldowns and resumed natural spawning"
		end,
		markers_loaded = function() return spawn_markers_loaded end,
		get_markers = function() return spawn_markers end,
		get_marker_scan_state = function()
			return spawn_markers, SPAWN_MARKER_RETRY_SECONDS, spawn_marker_index,
				save_spawn_markers
		end,
		prune_markers = prune_spawn_markers,
		prune_cooldowns = prune_spawn_cooldowns,
		resolve_marker = resolve_spawn_marker,
		retire_guid = function(species, guid, now)
			if not ensure_spawn_markers_loaded(now) then return false end
			return retire_spawn_guid(species, guid, now)
		end,
		begin_marker = begin_spawn_marker,
		record_marker_position = record_spawn_marker_position,
		record_marker_guid = record_spawn_marker_guid,
		forget_marker_position = forget_spawn_marker_position,
		finish_marker = finish_spawn_marker,
		store_cooldown = store_spawn_cooldown,
		remove_marker = function(key)
			return try_native_spawn_marker_mutation(key, "remove", {})
		end,
		recover_markers = function(param)
			if param ~= "quarantine" then
				return false, "Usage: /mob_spawn_markers_recover quarantine"
			end
			if spawn_markers_loaded then
				return false, "Spawn markers are already loaded; no recovery is needed"
			end
			if not spawn_marker_recovery_ready or
					type(spawn_marker_recovery_raw) ~= "string" then
				return false, "No parsed corrupt marker set is available to recover"
			end
			local time_ok, now = pcall(core.get_gametime)
			if not time_ok or not valid_spawn_gametime(now) then
				return false, "World time is unavailable; retry after the server starts"
			end
			local archive_key = "spawn_markers_quarantine_" .. math.floor(now)
			local read_ok, existing = pcall(mob_storage.get_string, mob_storage,
				archive_key)
			if not read_ok or type(existing) ~= "string" or
					(existing ~= "" and existing ~= spawn_marker_recovery_raw) then
				return false, "Could not reserve a unique quarantine archive key"
			end
			local write_ok, write_result = true, true
			if existing == "" then
				write_ok, write_result = pcall(mob_storage.set_string, mob_storage,
					archive_key, spawn_marker_recovery_raw)
			end
			local verify_ok, archived = pcall(mob_storage.get_string, mob_storage,
				archive_key)
			if not write_ok or write_result == false or not verify_ok or
					archived ~= spawn_marker_recovery_raw then
				return false, "Could not verify the original marker archive; no recovery applied"
			end
			local accepted = spawn_marker_recovery_accepted
			spawn_markers_loaded = true
			rebuild_spawn_marker_index()
			if not save_spawn_markers() then
				spawn_markers_loaded = false
				spawn_marker_index = nil
				return false, "Original data archived, but recovered markers could not be saved"
			end
			spawn_marker_recovery_raw = nil
			spawn_marker_recovery_ready = false
			spawn_marker_recovery_accepted = 0
			spawn_marker_load_warned = false
			return true, string.format(
				"Archived original data as %s; restored %d valid markers and resumed natural spawning",
				archive_key, accepted)
		end,
	}
end
