-- Spawn marker and cooldown persistence for native mob spawning.
return function(core, mob_storage, NATIVE_MOB_POSITION_LIMIT,
		NATIVE_MOB_MAPBLOCK_LIMIT)
local spawn_cooldowns = {}
local spawn_cooldown_count = 0
local spawn_cooldowns_dirty = false
local spawn_cooldown_save_elapsed = 0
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
local spawn_marker_index
local MAX_SPAWN_MARKERS = 4096
local MAX_SPAWN_MARKER_POSITIONS = 16
local SPAWN_MARKER_RETRY_SECONDS = 30
local spawn_identity_cache = {}
local spawn_identity_cache_count = 0
local MAX_SPAWN_IDENTITY_CACHE = 4096
local SPAWN_IDENTITY_CACHE_SECONDS = 5
local function rebuild_spawn_marker_index()
	spawn_marker_index = nil
	if type(core.native_mob_spawn_marker_index) ~= "function" then return end
	local ok, index = pcall(core.native_mob_spawn_marker_index, spawn_markers)
	if ok and type(index) == "userdata" then spawn_marker_index = index end
end
local function set_spawn_marker(key, marker, sync_index)
	spawn_markers[key] = marker
	if sync_index ~= false and spawn_marker_index and
			type(core.native_mob_spawn_marker_index_sync) == "function" then
		local ok, count = pcall(core.native_mob_spawn_marker_index_sync,
			spawn_marker_index, key, marker ~= nil)
		if not ok or type(count) ~= "number" then spawn_marker_index = nil end
	end
end
local function valid_spawn_gametime(now)
	return type(now) == "number" and now == now and now ~= math.huge and
		now ~= -math.huge
end
local function valid_spawn_guid(guid)
	return type(guid) == "string" and #guid >= 2 and #guid <= 128 and
		guid:match("^@?[%w%+/_%-]+=*$") ~= nil
end
local function spawn_cooldown_key(species, block)
	return species .. "@" .. block.x .. ":" .. block.y .. ":" .. block.z
end
local function marker_has_guid(marker, guid)
	for _, home in ipairs(marker.positions or {}) do
		if home.guid and (guid == nil or home.guid == guid) then return true end
	end
	return false
end
local function marker_has_spawn_identity(marker)
	return #(marker.positions or {}) > 0
end
local function save_spawn_markers()
	if not spawn_markers_loaded then return false end
	local raw
	if type(core.native_mob_spawn_marker_serialize) == "function" then
		local ok, serialized, failure = pcall(core.native_mob_spawn_marker_serialize,
			spawn_markers)
		if not ok or type(serialized) ~= "string" then
			if failure == "oversized" then
				core.log("warning", "[freeminer_mobs] spawn marker storage exceeds size limit")
			end
			return false
		end
		raw = serialized
	else
		local rows = {}
		for key, marker in pairs(spawn_markers) do
			local positions = {}
			for _, pos in ipairs(marker.positions or {}) do
				local encoded = pos.x .. "," .. pos.y .. "," .. pos.z
				if pos.guid then encoded = encoded .. "," .. pos.guid end
				positions[#positions + 1] = encoded
			end
			rows[#rows + 1] = table.concat({key, marker.state,
				marker.created or 0, marker.cooldown or 0, marker.expires or 0,
				marker.death_confirmed and 1 or 0,
				marker.landmark and 1 or 0,
				table.concat(positions, ";")}, "\t")
		end
		table.sort(rows)
		raw = table.concat(rows, "\n")
	end
	if #raw > 1048576 then
		core.log("warning", "[freeminer_mobs] spawn marker storage exceeds size limit")
		return false
	end
	local ok, result = pcall(mob_storage.set_string, mob_storage,
		"spawn_markers_v1", raw)
	local read_ok, stored = pcall(mob_storage.get_string, mob_storage,
		"spawn_markers_v1")
	if not ok or result == false or not read_ok or stored ~= raw then
		-- The write may have taken effect even when it reports failure. Reload
		-- the authoritative value before allowing another spawn attempt.
		spawn_markers_loaded = false
		core.log("warning", "[freeminer_mobs] spawn marker write could not be verified; " ..
			"natural spawning paused until storage is reloaded")
		return false
	end
	return true
end
local function try_native_spawn_marker_mutation(key, operation, arguments)
	if type(core.native_mob_spawn_marker_mutate) ~= "function" or
			type(core.native_mob_spawn_marker_rollback) ~= "function" then
		return nil
	end
	local ok, changed, journal = pcall(core.native_mob_spawn_marker_mutate,
		spawn_markers, key, operation, arguments)
	if not ok or type(changed) ~= "boolean" then
		spawn_marker_index = nil
		return false
	end
	if not changed then return false end
	if journal == nil then return true end
	if type(journal) ~= "table" or type(journal.exists) ~= "boolean" or
			(journal.exists and type(journal.marker) ~= "table") then
		spawn_marker_index = nil
		return false
	end
	if save_spawn_markers() then return true end
	local rollback_ok, rolled_back = pcall(core.native_mob_spawn_marker_rollback,
		spawn_markers, key, journal)
	if not rollback_ok or rolled_back ~= true then
		spawn_marker_index = nil
	elseif spawn_marker_index and
			type(core.native_mob_spawn_marker_index_sync) == "function" then
		local sync_ok, count = pcall(core.native_mob_spawn_marker_index_sync,
			spawn_marker_index, key, journal.exists)
		if not sync_ok or type(count) ~= "number" then spawn_marker_index = nil end
	end
	return false
end
local function sync_spawn_marker_index(key, present)
	if not spawn_marker_index or
			type(core.native_mob_spawn_marker_index_sync) ~= "function" then
		return
	end
	local ok, count = pcall(core.native_mob_spawn_marker_index_sync,
		spawn_marker_index, key, present)
	if not ok or type(count) ~= "number" then spawn_marker_index = nil end
end
local function try_native_spawn_marker_resolve(key, species, now)
	if type(core.native_mob_spawn_marker_resolve) ~= "function" or
			type(core.native_mob_spawn_marker_rollback) ~= "function" then
		return nil
	end
	local ok, blocked, journal, present, reason = pcall(
		core.native_mob_spawn_marker_resolve, spawn_markers, key, species, now,
		SPAWN_MARKER_RETRY_SECONDS)
	if not ok or type(blocked) ~= "boolean" or type(present) ~= "boolean" then
		return nil
	end
	if journal == nil then
		spawn_marker_scan_warned = false
		return blocked
	end
	if type(journal) ~= "table" or type(journal.exists) ~= "boolean" or
			(journal.exists and type(journal.marker) ~= "table") then
		return nil
	end
	if not save_spawn_markers() then
		local rollback_ok, rolled_back = pcall(core.native_mob_spawn_marker_rollback,
			spawn_markers, key, journal)
		if rollback_ok and rolled_back == true then
			sync_spawn_marker_index(key, journal.exists)
		else
			spawn_marker_index = nil
		end
		return true
	end
	sync_spawn_marker_index(key, present)
	spawn_marker_scan_warned = false
	return blocked
end
local function load_spawn_markers(now)
	if not valid_spawn_gametime(now) then return false end
	spawn_markers = {}
	spawn_marker_index = nil
	spawn_marker_recovery_raw = nil
	spawn_marker_recovery_ready = false
	local ok, raw = pcall(mob_storage.get_string, mob_storage, "spawn_markers_v1")
	if not ok or type(raw) ~= "string" then
		if not spawn_marker_load_warned then
			core.log("warning", "[freeminer_mobs] could not read spawn marker storage")
			spawn_marker_load_warned = true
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
	local loaded, rejected, expired
	local native_ok, native_markers, native_loaded, native_rejected, native_expired
	if type(core.native_mob_spawn_marker_deserialize) == "function" then
		native_ok, native_markers, native_loaded, native_rejected, native_expired =
			pcall(core.native_mob_spawn_marker_deserialize, raw, now,
				NATIVE_MOB_POSITION_LIMIT, NATIVE_MOB_MAPBLOCK_LIMIT)
	end
	if native_ok and type(native_markers) == "table" and
			type(native_loaded) == "number" and type(native_rejected) == "number" and
			type(native_expired) == "number" then
		spawn_markers = native_markers
		loaded, rejected, expired = native_loaded, native_rejected, native_expired
	else
		loaded, rejected, expired = 0, 0, 0
		local seen_keys, seen_guids = {}, {}
	for row in raw:gmatch("[^\n]+") do
		local key, state, created_s, cooldown_s, expires_s, death_s, landmark_s, positions_s =
			row:match("^([^\t]+)\t([^\t]+)\t([^\t]+)\t([^\t]+)\t([^\t]+)\t([01])\t([01])\t(.*)$")
		if not key then
			key, state, created_s, cooldown_s, expires_s, death_s, positions_s =
				row:match("^([^\t]+)\t([^\t]+)\t([^\t]+)\t([^\t]+)\t([^\t]+)\t([01])\t(.*)$")
			landmark_s = nil
		end
		if not key then
			key, state, created_s, cooldown_s, expires_s, positions_s =
				row:match("^([^\t]+)\t([^\t]+)\t([^\t]+)\t([^\t]+)\t([^\t]+)\t(.*)$")
			death_s, landmark_s = "0", nil
		end
		local created, cooldown, expires = tonumber(created_s), tonumber(cooldown_s),
		 tonumber(expires_s)
		local species, bx_s, by_s, bz_s
		if key then
			species, bx_s, by_s, bz_s =
				key:match("^([^@]+)@(-?%d+):(-?%d+):(-?%d+)$")
		end
		local bx, by, bz = tonumber(bx_s), tonumber(by_s), tonumber(bz_s)
		local duplicate_key = key and seen_keys[key]
		if key then seen_keys[key] = true end
		local marker = {state=state, created=created, cooldown=cooldown,
			landmark=landmark_s == "1" or
				(landmark_s == nil and species == "freeminer:stone_guardian"),
			death_confirmed=death_s == "1",
			expires=expires, positions={}}
		local valid = species and not duplicate_key and #key <= 128 and bx and by and bz and
			key == spawn_cooldown_key(species, {x=bx, y=by, z=bz}) and
			math.abs(bx) <= NATIVE_MOB_MAPBLOCK_LIMIT and
			math.abs(by) <= NATIVE_MOB_MAPBLOCK_LIMIT and
			math.abs(bz) <= NATIVE_MOB_MAPBLOCK_LIMIT and
			(state == "pending" or state == "active") and
			(death_s == "0" or death_s == "1") and
			(landmark_s == nil or landmark_s == "0" or landmark_s == "1") and
			(state == "active" or death_s == "0") and
			valid_spawn_gametime(created) and valid_spawn_gametime(cooldown) and
			valid_spawn_gametime(expires) and cooldown >= 0 and cooldown <= 604800
		if valid then
			local seen_positions = {}
			for entry in positions_s:gmatch("[^;]+") do
				local x, y, z, guid =
					entry:match("^(-?%d+),(-?%d+),(-?%d+),?([^,]*)$")
				x, y, z = tonumber(x), tonumber(y), tonumber(z)
				if not x or not y or not z or math.abs(x) > NATIVE_MOB_POSITION_LIMIT or
						math.abs(y) > NATIVE_MOB_POSITION_LIMIT or
						math.abs(z) > NATIVE_MOB_POSITION_LIMIT or
						(guid ~= "" and (not valid_spawn_guid(guid) or seen_guids[guid])) or
						#marker.positions >= MAX_SPAWN_MARKER_POSITIONS then
					valid = false
					break
				end
				local position_key = x .. "," .. y .. "," .. z
				if seen_positions[position_key] then
					valid = false
					break
				end
				seen_positions[position_key] = true
				local position = {x=x, y=y, z=z}
				if guid ~= "" then
					position.guid = guid
					seen_guids[guid] = true
				end
				marker.positions[#marker.positions + 1] = position
			end
			local canonical_positions = {}
			for _, pos in ipairs(marker.positions) do
				local encoded = pos.x .. "," .. pos.y .. "," .. pos.z
				if pos.guid then encoded = encoded .. "," .. pos.guid end
				canonical_positions[#canonical_positions + 1] = encoded
			end
			if table.concat(canonical_positions, ";") ~= positions_s then
				valid = false
			end
		end
		if valid then
			if state == "pending" and created > now + 604800 then
				rejected = rejected + 1
			elseif state == "pending" and #marker.positions == 0 and
					created < now - 604800 then
				expired = expired + 1
			elseif state == "active" and (expires > now + 604800 or
					expires < created) then
				rejected = rejected + 1
			elseif state == "active" and expires <= now and
					(marker.death_confirmed or
						not (marker.landmark and marker_has_spawn_identity(marker))) then
				expired = expired + 1
			elseif loaded >= MAX_SPAWN_MARKERS then
				rejected = rejected + 1
			else
				spawn_markers[key] = marker
				loaded = loaded + 1
			end
		else
			rejected = rejected + 1
		end
	end
	end
	if rejected > 0 then
		spawn_marker_recovery_raw = raw
		spawn_marker_recovery_ready = true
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
local function native_mob_identity(object)
	local query = core.get_native_mob_identity or core.get_native_mob_info
	if type(query) ~= "function" then return nil end
	return query(object)
end

local function marker_has_spawned_mob(species, marker, now)
	local function defer_scan(reason)
		if not spawn_marker_scan_warned then
			core.log("warning", "[freeminer_mobs] spawn marker recovery deferred: " ..
				reason)
			spawn_marker_scan_warned = true
		end
		return nil
	end
	if type(core.native_mob_spawn_marker_has_identity) == "function" then
		local ok, found, reason = pcall(core.native_mob_spawn_marker_has_identity,
			species, marker)
		if ok and type(found) == "boolean" then
			spawn_marker_scan_warned = false
			return found
		end
		if ok and reason == "crowded" then
			return defer_scan("object query exceeded scan limit")
		end
	end
	if (type(core.get_native_mob_identity) ~= "function" and
		type(core.get_native_mob_info) ~= "function") or
		(type(core.get_objects_inside_radius) ~= "function" and
			type(core.find_native_mob_by_guid) ~= "function") then return nil end
	for _, home in ipairs(marker.positions or {}) do
		if home.guid and type(core.find_native_mob_by_guid) == "function" then
			local cache_key = species .. "\0" .. home.guid
			local cached = spawn_identity_cache[cache_key]
			if cached and cached.expires > now then
				if cached.found then
					spawn_marker_scan_warned = false
					return true
				end
			else
				local find_ok, object = pcall(core.find_native_mob_by_guid, home.guid)
				if not find_ok then return defer_scan("mob identity query failed") end
				local found = false
				if object then
					local info_ok, info = pcall(native_mob_identity, object)
					if not info_ok or type(info) ~= "table" then
						return defer_scan("mob identity details unavailable")
					end
					found = info.guid == home.guid and info.name == species
				end
				if not cached then
					if spawn_identity_cache_count >= MAX_SPAWN_IDENTITY_CACHE then
						local oldest_key, oldest_expiry
						for key, value in pairs(spawn_identity_cache) do
							if not oldest_expiry or value.expires < oldest_expiry or
									(value.expires == oldest_expiry and key < oldest_key) then
								oldest_key, oldest_expiry = key, value.expires
							end
						end
						if oldest_key then
							spawn_identity_cache[oldest_key] = nil
							spawn_identity_cache_count = spawn_identity_cache_count - 1
						end
					end
					spawn_identity_cache_count = spawn_identity_cache_count + 1
				end
				spawn_identity_cache[cache_key] = {
					found=found, expires=now + SPAWN_IDENTITY_CACHE_SECONDS}
				if found then
					spawn_marker_scan_warned = false
					return true
				end
				end
			end
		if type(core.get_objects_inside_radius) ~= "function" then
			return defer_scan("home query unavailable")
		end
		local query_ok, objects = pcall(core.get_objects_inside_radius, home, 64)
		if not query_ok then return defer_scan("object query failed") end
		if type(objects) ~= "table" then return defer_scan("invalid object query result") end
		if #objects > 64 then return defer_scan("object query exceeded scan limit") end
		for _, object in ipairs(objects) do
			local info_ok, info = pcall(native_mob_identity, object)
			if not info_ok or (info ~= nil and type(info) ~= "table") then
				return defer_scan("native mob info query failed")
			end
			local saved_home = info and info.home
			if saved_home ~= nil and type(saved_home) ~= "table" then
				return defer_scan("invalid saved home")
			end
			if saved_home and (not valid_spawn_gametime(saved_home.x) or
					not valid_spawn_gametime(saved_home.y) or
					not valid_spawn_gametime(saved_home.z)) then
				return defer_scan("invalid saved home coordinates")
			end
			if info and info.name == species and saved_home and
					math.floor(saved_home.x + 0.5) == home.x and
					math.floor(saved_home.y + 0.5) == home.y and
					math.floor(saved_home.z + 0.5) == home.z then
				spawn_marker_scan_warned = false
				return true
			end
		end
	end
	spawn_marker_scan_warned = false
	return false
end
local function native_mob_home_coordinate(position)
	-- Match C++ oposToPos rounding, including its negative-coordinate behavior.
	local shifted = position + (position > 0 and 0.5 or -0.5)
	return shifted < 0 and math.ceil(shifted) or math.floor(shifted)
end
local function resolve_spawn_marker(species, block, now)
	local key = spawn_cooldown_key(species, block)
	local native_result = try_native_spawn_marker_resolve(key, species, now)
	if native_result ~= nil then return native_result end
	local marker = spawn_markers[key]
	if not marker then
		return false
	end

	if marker.state == "active" then
		if marker.expires > now then return true end
		if marker.death_confirmed then
			-- A removal callback established that this identity no longer exists.
		elseif marker.landmark and marker_has_spawn_identity(marker) then
			local found = marker_has_spawned_mob(species, marker, now)
			if found ~= false then
				if found == true then
					local previous_expires = marker.expires
					marker.expires = now + math.max(marker.cooldown or 0,
						SPAWN_MARKER_RETRY_SECONDS)
					if not save_spawn_markers() then marker.expires = previous_expires end
				end
				return true
			end
			-- An absent active-object GUID does not prove death: the entity may
			-- be stored in an unloaded mapblock. Keep stable landmark identities.
			return true
		else
			local found = marker_has_spawned_mob(species, marker, now)
			if found ~= false then return true end
		end
	end

	if marker.state == "pending" then
		local found = marker_has_spawned_mob(species, marker, now)
		if found then
			local previous_state, previous_expires = marker.state, marker.expires
			marker.state = "active"
			marker.expires = now + math.max(marker.cooldown,
				SPAWN_MARKER_RETRY_SECONDS)
			if not save_spawn_markers() then
				marker.state, marker.expires = previous_state, previous_expires
			end
			return true
		end

		-- A recorded spawn may have moved away or been unloaded before recovery.
		-- An empty active-object query cannot prove that its static record is absent.
		if found == nil or #marker.positions > 0 or
				now - marker.created < SPAWN_MARKER_RETRY_SECONDS then
			return true
		end
	end

	set_spawn_marker(key, nil)
	if not save_spawn_markers() then
		set_spawn_marker(key, marker)
		return true
	end
	return false
end

local function begin_spawn_marker(species, block, cooldown, now, landmark_cell_size)
	local key = spawn_cooldown_key(species, block)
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
	if not index_reserved then
		if spawn_markers[key] then return false end
		local count = 0
		for _ in pairs(spawn_markers) do count = count + 1 end
		if count >= MAX_SPAWN_MARKERS then return false end
	end
	local native_result = try_native_spawn_marker_mutation(key, "begin", {
		created=now, cooldown=math.max(0, cooldown or 0),
		landmark=(type(landmark_cell_size) == "number" and
			landmark_cell_size > 0) or species == "freeminer:stone_guardian"})
	if native_result ~= nil then
		if not native_result and index_reserved and spawn_marker_index then
			local ok, count = pcall(core.native_mob_spawn_marker_index_sync,
				spawn_marker_index, key, false)
			if not ok or type(count) ~= "number" then spawn_marker_index = nil end
		end
		return native_result
	end
	set_spawn_marker(key, {state="pending", created=now,
		landmark=(type(landmark_cell_size) == "number" and
			landmark_cell_size > 0) or species == "freeminer:stone_guardian",
		cooldown=math.max(0, cooldown or 0), positions={}}, not index_reserved)
	if save_spawn_markers() then return true end
	set_spawn_marker(key, nil)
	return false
end
local function record_spawn_marker_position(species, block, position)
	local key = spawn_cooldown_key(species, block)
	local native_result = try_native_spawn_marker_mutation(key, "position", position)
	if native_result ~= nil then return native_result end
	local marker = spawn_markers[key]
	if not marker or marker.state ~= "pending" then return false end
	local home = {x=native_mob_home_coordinate(position.x),
		y=native_mob_home_coordinate(position.y),
		z=native_mob_home_coordinate(position.z)}
	for _, saved in ipairs(marker.positions) do
		if saved.x == home.x and saved.y == home.y and saved.z == home.z then
			return true
		end
	end
	if #marker.positions >= MAX_SPAWN_MARKER_POSITIONS then return false end
	marker.positions[#marker.positions + 1] = home
	if save_spawn_markers() then return true end
	table.remove(marker.positions)
	return false
end
local function record_spawn_marker_guid(species, block, position, guid)
	if not valid_spawn_guid(guid) then
		return false
	end
	local key = spawn_cooldown_key(species, block)
	local arguments = {x=position.x, y=position.y, z=position.z, guid=guid}
	local native_result = try_native_spawn_marker_mutation(key, "guid", arguments)
	if native_result ~= nil then return native_result end
	local marker = spawn_markers[key]
	if not marker or marker.state ~= "pending" then return false end
	local x, y, z = native_mob_home_coordinate(position.x),
		native_mob_home_coordinate(position.y), native_mob_home_coordinate(position.z)
	for _, saved in ipairs(marker.positions) do
		if saved.x == x and saved.y == y and saved.z == z then
			local previous = saved.guid
			saved.guid = guid
			if save_spawn_markers() then return true end
			saved.guid = previous
			return false
		end
	end
	return false
end
local function forget_spawn_marker_position(species, block, position)
	local key = spawn_cooldown_key(species, block)
	local native_result = try_native_spawn_marker_mutation(key, "forget", position)
	if native_result ~= nil then return native_result end
	local marker = spawn_markers[key]
	if not marker or marker.state ~= "pending" then return false end
	local x, y, z = native_mob_home_coordinate(position.x),
		native_mob_home_coordinate(position.y),
		native_mob_home_coordinate(position.z)
	for i, saved in ipairs(marker.positions) do
		if saved.x == x and saved.y == y and saved.z == z then
			table.remove(marker.positions, i)
			if save_spawn_markers() then return true end
			table.insert(marker.positions, i, saved)
			return false
		end
	end
	return true
end
local function finish_spawn_marker(species, block, cooldown, now)
	local key = spawn_cooldown_key(species, block)
	local native_result = try_native_spawn_marker_mutation(key, "finish", {
		now=now, cooldown=cooldown or 0, retry=SPAWN_MARKER_RETRY_SECONDS})
	if native_result ~= nil then return native_result end
	local marker = spawn_markers[key]
	if not marker then
		return false
	end

	local previous_state, previous_expires = marker.state, marker.expires
	marker.state = "active"
	marker.expires = now + math.max(cooldown or 0,
		SPAWN_MARKER_RETRY_SECONDS)
	if save_spawn_markers() then
		return true
	end

	marker.state, marker.expires = previous_state, previous_expires
	return false
end

local function prune_spawn_markers(now)
	local changed = false
	local removed = {}
	local candidates
	if type(core.native_mob_spawn_marker_prune_candidates) == "function" then
		local ok, result = pcall(core.native_mob_spawn_marker_prune_candidates,
			spawn_markers, now)
		local valid = ok and type(result) == "table"
		if valid then
			local count = #result
			for key, value in pairs(result) do
				if type(key) ~= "number" or key % 1 ~= 0 or key < 1 or key > count or
						type(value) ~= "string" then
					valid = false
					break
				end
			end
			if valid then candidates = result end
		end
	end
	if not candidates then
		candidates = {}
		for key in pairs(spawn_markers) do candidates[#candidates + 1] = key end
	end
	for _, key in ipairs(candidates) do
		local marker = spawn_markers[key]
		if marker then
			local active_expired = marker.state == "active" and marker.expires <= now
			local pending_expired = marker.state == "pending" and
					#(marker.positions or {}) == 0 and marker.created < now - 604800
			if (active_expired and
					(marker.death_confirmed or
						not (marker.landmark and marker_has_spawn_identity(marker)))) or
					pending_expired then
				set_spawn_marker(key, nil)
				removed[#removed + 1] = {key=key, marker=marker}
				changed = true
			end
		end
	end
	if changed and not save_spawn_markers() then
		for _, entry in ipairs(removed) do
			set_spawn_marker(entry.key, entry.marker)
		end
	end
end

local function retire_spawn_guid(species, guid, now)
	if not spawn_markers_loaded or type(species) ~= "string" or
			type(guid) ~= "string" or guid == "" or #guid > 128 or
			not valid_spawn_gametime(now) then
		return false
	end
	if type(core.native_mob_spawn_marker_retire_guid) == "function" then
		local ok, journal, count = pcall(core.native_mob_spawn_marker_retire_guid,
			spawn_markers, species, guid, now, SPAWN_MARKER_RETRY_SECONDS)
		if ok and type(journal) == "table" and type(count) == "number" and
				count == #journal then
			if count == 0 then return false end
			spawn_identity_cache[species .. "\0" .. guid] = nil
			if save_spawn_markers() then return true end
			for _, entry in ipairs(journal) do
				local marker = entry.marker or spawn_markers[entry.key]
				if marker then
					marker.state = entry.state
					marker.death_confirmed = entry.death_confirmed
					marker.expires = entry.expires
				end
			end
			return false
		end
	end
	local changed = {}
	for key, marker in pairs(spawn_markers) do
		if key:sub(1, #species + 1) == species .. "@" and
				(marker.state == "active" or marker.state == "pending") and
				marker_has_guid(marker, guid) then
			changed[#changed + 1] = {key=key, marker=marker,
				state=marker.state, death_confirmed=marker.death_confirmed,
				expires=marker.expires}
			marker.state = "active"
			marker.death_confirmed = true
			marker.expires = now + math.max(marker.cooldown or 0,
				SPAWN_MARKER_RETRY_SECONDS)
		end
	end
	if #changed == 0 then return false end
	spawn_identity_cache[species .. "\0" .. guid] = nil
	if save_spawn_markers() then return true end
	for _, entry in ipairs(changed) do
		entry.marker.state = entry.state
		entry.marker.death_confirmed = entry.death_confirmed
		entry.marker.expires = entry.expires
	end
	return false
end
local function save_spawn_cooldowns()
	if not spawn_cooldowns_loaded then return false end
	local ok, result = pcall(function()
		return mob_storage:set_string(
			"spawn_cooldowns_v1", core.serialize(spawn_cooldowns))
	end)
	if not ok or result == false then
		if not spawn_cooldown_save_warned then
			core.log("warning", "[freeminer_mobs] failed to save spawn cooldowns: " ..
				tostring(ok and "storage rejected the write" or result))
			spawn_cooldown_save_warned = true
		end
		return false
	end
	spawn_cooldowns_dirty = false
	spawn_cooldown_save_elapsed = 0
	spawn_cooldown_save_warned = false
	return true
end
local function load_spawn_cooldowns(now)
	if not valid_spawn_gametime(now) then return false end
	local storage_ok, raw = pcall(mob_storage.get_string, mob_storage,
		"spawn_cooldowns_v1")
	if not storage_ok then
		if not spawn_cooldown_load_warned then
			core.log("warning", "[freeminer_mobs] could not read spawn cooldown " ..
					"storage; natural spawning paused")
			spawn_cooldown_load_warned = true
		end
		return false
	end
	if type(raw) ~= "string" then
		if not spawn_cooldown_load_warned then
			core.log("warning", "[freeminer_mobs] invalid spawn cooldown storage; natural spawning paused")
			spawn_cooldown_load_warned = true
		end
		return false
	end
	if raw == "" then
		spawn_cooldown_load_warned = false
		return true
	end
	if #raw > 1048576 then
		spawn_cooldown_recovery_raw = raw
		if not spawn_cooldown_load_warned then
			core.log("warning", "[freeminer_mobs] oversized spawn cooldown storage; natural spawning paused")
			spawn_cooldown_load_warned = true
		end
		return false
	end
	local ok, value = pcall(core.deserialize, raw, true)
	if not ok or type(value) ~= "table" then
		spawn_cooldown_recovery_raw = raw
		if not spawn_cooldown_load_warned then
			core.log("warning", "[freeminer_mobs] malformed spawn cooldown storage; natural spawning paused")
			spawn_cooldown_load_warned = true
		end
		return false
	end
	spawn_cooldown_load_warned = false
	local loaded, rejected = 0, 0
	local native_filter = core.native_mob_spawn_cooldown_filter
	local filter_ok, filtered, native_loaded, native_rejected = false
	if type(native_filter) == "function" then
		filter_ok, filtered, native_loaded, native_rejected =
			pcall(native_filter, value, now, MAX_SPAWN_COOLDOWNS)
	end
	if filter_ok and type(filtered) == "table" and
			type(native_loaded) == "number" and type(native_rejected) == "number" then
		spawn_cooldowns = filtered
		loaded, rejected = native_loaded, native_rejected
	else
		local candidates = {}
		for key, expires in next, value do
			if type(key) == "string" and #key <= 128 and
					type(expires) == "number" and valid_spawn_gametime(expires) then
				if expires > now and expires <= now + 604800 then
					candidates[#candidates + 1] = {key=key, expires=expires}
				else
					rejected = rejected + 1
				end
			else
				rejected = rejected + 1
			end
		end
		table.sort(candidates, function(a, b)
			if a.expires ~= b.expires then return a.expires > b.expires end
			return a.key < b.key
		end)
		for i, candidate in ipairs(candidates) do
			if i <= MAX_SPAWN_COOLDOWNS then
				spawn_cooldowns[candidate.key] = candidate.expires
				loaded = loaded + 1
			else
				rejected = rejected + 1
			end
		end
	end
	spawn_cooldown_count = loaded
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
	if spawn_cooldowns_loaded and type(core.native_mob_spawn_cooldown_context) == "function" then
		local ok, context = pcall(core.native_mob_spawn_cooldown_context,
			spawn_cooldowns)
		if ok and type(context) == "userdata" then
			spawn_cooldown_context = context
		end
	end
	return spawn_cooldowns_loaded
end
local function ensure_spawn_markers_loaded(now)
	if spawn_markers_loaded then return true end
	if spawn_marker_load_retry_elapsed < 5 then return false end
	spawn_marker_load_retry_elapsed = 0
	spawn_markers_loaded = load_spawn_markers(now)
	return spawn_markers_loaded
end
local function recount_spawn_cooldowns()
	local count = 0
	for _ in pairs(spawn_cooldowns) do count = count + 1 end
	spawn_cooldown_count = count
end
local function prune_spawn_cooldowns(now)
	if not valid_spawn_gametime(now) then return false end
	if spawn_cooldown_context and
			type(core.native_mob_spawn_cooldown_prune) == "function" then
		local ok, removed, count = pcall(core.native_mob_spawn_cooldown_prune,
			spawn_cooldown_context, spawn_cooldowns, now)
		if ok and type(removed) == "number" and type(count) == "number" then
			spawn_cooldown_count = count
			if removed > 0 then spawn_cooldowns_dirty = true end
			return removed > 0
		end
		spawn_cooldown_context = nil
		recount_spawn_cooldowns()
	end
	local changed = false
	for key, expires in pairs(spawn_cooldowns) do
		if not valid_spawn_gametime(expires) or expires <= now then
			spawn_cooldowns[key] = nil
			spawn_cooldown_count = math.max(0, spawn_cooldown_count - 1)
			changed = true
		end
	end
	if changed then spawn_cooldowns_dirty = true end
	return changed
end
local function store_spawn_cooldown(species, block, seconds, now)
	if seconds <= 0 or not valid_spawn_gametime(now) then return end
	local key = spawn_cooldown_key(species, block)
	if spawn_cooldown_context and
			type(core.native_mob_spawn_cooldown_store) == "function" then
		local ok, count = pcall(core.native_mob_spawn_cooldown_store,
			spawn_cooldown_context, spawn_cooldowns, key, now + seconds, now,
			MAX_SPAWN_COOLDOWNS)
		if ok and type(count) == "number" then
			spawn_cooldown_count = count
			spawn_cooldowns_dirty = true
			return
		end
		spawn_cooldown_context = nil
		recount_spawn_cooldowns()
	end
	prune_spawn_cooldowns(now)
	if spawn_cooldowns[key] == nil and spawn_cooldown_count >= MAX_SPAWN_COOLDOWNS then
		local oldest_key, oldest_expiry
		for existing_key, expires in pairs(spawn_cooldowns) do
			if valid_spawn_gametime(expires) and
					(not oldest_expiry or expires < oldest_expiry) then
				oldest_key, oldest_expiry = existing_key, expires
			end
		end
		if oldest_key then
			spawn_cooldowns[oldest_key] = nil
			spawn_cooldown_count = spawn_cooldown_count - 1
		end
	end
	if spawn_cooldowns[key] == nil then
		spawn_cooldown_count = spawn_cooldown_count + 1
	end
	spawn_cooldowns[key] = now + seconds
	spawn_cooldowns_dirty = true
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
	if not spawn_cooldowns_dirty then return end
	spawn_cooldown_save_elapsed = spawn_cooldown_save_elapsed + math.min(dtime, 1)
	if spawn_cooldown_save_elapsed >= 60 then
		save_spawn_cooldowns()
	end
end
local periodic = type(core.register_native_periodic_step) == "function" and
	core.register_native_periodic_step(0.25, spawn_storage_step, 1) == true
if not periodic then core.register_globalstep(spawn_storage_step) end
core.register_on_shutdown(save_spawn_cooldowns)
core.register_on_shutdown(save_spawn_markers)

	return {
		valid_gametime = valid_spawn_gametime,
		cooldown_key = spawn_cooldown_key,
		get_cooldown = function(key) return spawn_cooldowns[key] end,
		get_cooldown_context = function() return spawn_cooldown_context end,
		get_cooldowns = function() return spawn_cooldowns end,
		remove_cooldown = function(key)
			if spawn_cooldown_context and
					type(core.native_mob_spawn_cooldown_remove) == "function" then
				local ok, count, removed = pcall(core.native_mob_spawn_cooldown_remove,
					spawn_cooldown_context, spawn_cooldowns, key)
				if ok and type(count) == "number" and type(removed) == "boolean" then
					spawn_cooldown_count = count
					if removed then spawn_cooldowns_dirty = true end
					return
				end
				spawn_cooldown_context = nil
				recount_spawn_cooldowns()
			end
			if spawn_cooldowns[key] ~= nil then
				spawn_cooldowns[key] = nil
				spawn_cooldown_count = math.max(0, spawn_cooldown_count - 1)
				spawn_cooldowns_dirty = true
			end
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
			local archive_key = "spawn_cooldowns_quarantine_" .. math.floor(now)
			local read_ok, existing = pcall(mob_storage.get_string, mob_storage,
				archive_key)
			if not read_ok or type(existing) ~= "string" or
					(existing ~= "" and existing ~= spawn_cooldown_recovery_raw) then
				return false, "Could not reserve a unique quarantine archive key"
			end
			local write_ok, write_result = true, true
			if existing == "" then
				write_ok, write_result = pcall(mob_storage.set_string, mob_storage,
					archive_key, spawn_cooldown_recovery_raw)
			end
			local verify_ok, archived = pcall(mob_storage.get_string, mob_storage,
				archive_key)
			if not write_ok or write_result == false or not verify_ok or
					archived ~= spawn_cooldown_recovery_raw then
				return false, "Could not verify the original cooldown archive; no recovery applied"
			end
			local clear_ok, clear_result = pcall(mob_storage.set_string,
				mob_storage, "spawn_cooldowns_v1", "")
			local cleared_ok, cleared = pcall(mob_storage.get_string, mob_storage,
				"spawn_cooldowns_v1")
			if not clear_ok or clear_result == false or not cleared_ok or cleared ~= "" then
				return false, "Original data archived, but cooldown storage could not be cleared"
			end
			spawn_cooldowns = {}
			spawn_cooldown_count = 0
			spawn_cooldowns_loaded = true
			spawn_cooldown_context = nil
			if type(core.native_mob_spawn_cooldown_context) == "function" then
				local context_ok, context = pcall(core.native_mob_spawn_cooldown_context,
					spawn_cooldowns)
				if context_ok and type(context) == "userdata" then
					spawn_cooldown_context = context
				end
			end
			spawn_cooldown_recovery_raw = nil
			spawn_cooldown_load_warned = false
			return true, "Archived original data as " .. archive_key ..
				"; cleared invalid legacy cooldowns and resumed natural spawning"
		end,
		markers_loaded = function() return spawn_markers_loaded end,
		get_markers = function() return spawn_markers end,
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
			local previous = spawn_markers[key]
			set_spawn_marker(key, nil)
			if not save_spawn_markers() then set_spawn_marker(key, previous) end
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
			local accepted = 0
			for _ in pairs(spawn_markers) do accepted = accepted + 1 end
			spawn_markers_loaded = true
			rebuild_spawn_marker_index()
			if not save_spawn_markers() then
				spawn_markers_loaded = false
				spawn_marker_index = nil
				return false, "Original data archived, but recovered markers could not be saved"
			end
			spawn_marker_recovery_raw = nil
			spawn_marker_recovery_ready = false
			spawn_marker_load_warned = false
			return true, string.format(
				"Archived original data as %s; restored %d valid markers and resumed natural spawning",
				archive_key, accepted)
		end,
	}
end
