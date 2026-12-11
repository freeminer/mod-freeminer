-- Persistent Earth anchor cache and bounded background rebuild queue.
return function(deps)
local BACKGROUND_REBUILD_INTERVAL = deps.BACKGROUND_REBUILD_INTERVAL
local CACHE_INDEX_KEY = deps.CACHE_INDEX_KEY
local CACHE_LIMIT = deps.CACHE_LIMIT
local EAGER_CACHE_RESTORE_LIMIT = deps.EAGER_CACHE_RESTORE_LIMIT
local MAX_ADMIN_ANCHOR_REBUILD_CHUNKS = deps.MAX_ADMIN_ANCHOR_REBUILD_CHUNKS
local MEMORY_CACHE_LIMIT = deps.MEMORY_CACHE_LIMIT
local POPULATION_RADIUS = deps.POPULATION_RADIUS
local ROUTE_GRAPH_RADIUS = deps.ROUTE_GRAPH_RADIUS
local bounded_integer_setting = deps.bounded_integer_setting
local cache_identity = deps.cache_identity
local same_pos = deps.same_pos
local source_key = deps.source_key
local storage = deps.storage
local validate_batch = deps.validate_batch
local admin_rebuild_active = deps.admin_rebuild_active
local batches, order, source_counts = {}, {}, {}
local persistent_entries = {}
local background_rebuild_player_cursor = 0
local BACKGROUND_REBUILD_MAX_ATTEMPTS = 3
local BACKGROUND_REBUILD_RETRY_DELAY = 3600
local state = {
	background_rebuild_restore_checked = false,
	background_rebuild_restore_failed = false,
	background_rebuild_retry_queue = {},
}

local function clear_batch(key)
	if not batches[key] then return end
	for _, anchor in ipairs(batches[key]) do
		local source = source_key(anchor)
		source_counts[source] = source_counts[source] - 1
		if source_counts[source] == 0 then source_counts[source] = nil end
	end
	batches[key] = nil
	for i, old in ipairs(order) do
		if old == key then table.remove(order, i); break end
	end
end

local function chunk_key(minp)
	return minp.x .. ":" .. minp.y .. ":" .. minp.z
end

local function containing_mapgen_chunk_min_axis(value, chunksize)
	local block_pos = math.floor(value / 16)
	local chunk_offset = -math.floor(chunksize / 2)
	local chunk_block = math.floor((block_pos - chunk_offset) / chunksize) *
		chunksize + chunk_offset
	return chunk_block * 16
end

local function containing_mapgen_chunk_min(position, chunksize)
	return {
		x = containing_mapgen_chunk_min_axis(position.x, chunksize),
		y = containing_mapgen_chunk_min_axis(position.y, chunksize),
		z = containing_mapgen_chunk_min_axis(position.z, chunksize),
	}
end

local function valid_bounds(minp, maxp)
	if type(minp) ~= "table" or type(maxp) ~= "table" then return false end
	for _, axis in ipairs({"x", "y", "z"}) do
		local low, high = minp[axis], maxp[axis]
		if type(low) ~= "number" or type(high) ~= "number" or low % 1 ~= 0 or high % 1 ~= 0 or
				low < -2147483648 or high > 2147483647 or low > high then return false end
	end
	return true
end

local function write_storage(key, value)
	local ok, result = pcall(storage.set_string, storage, key, value)
	if not ok or result == false then return false end
	local read_ok, stored = pcall(storage.get_string, storage, key)
	return read_ok and stored == value
end

local STORAGE_DELETE_RETRY_LIMIT = CACHE_LIMIT + 128
local STORAGE_DELETE_RETRY_KEY = "anchor_cache:delete_retry_v1"
local pending_storage_deletes, pending_storage_delete_set = {}, {}
local storage_delete_overflow_warned = false
local storage_delete_queue_ready, storage_delete_queue_dirty = false, false
local function persist_storage_delete_queue()
	if not storage_delete_queue_ready or not storage_delete_queue_dirty then return false end
	local raw = ""
	if #pending_storage_deletes > 0 then
		local ok, serialized = pcall(core.serialize, {
			version = 1, keys = pending_storage_deletes})
		if not ok or type(serialized) ~= "string" or #serialized > 131072 then
			return false
		end
		raw = serialized
	end
	if write_storage(STORAGE_DELETE_RETRY_KEY, raw) then
		storage_delete_queue_dirty = false
		return true
	end
	return false
end
local function remove_pending_storage_delete(key)
	if not pending_storage_delete_set[key] then return end
	pending_storage_delete_set[key] = nil
	storage_delete_queue_dirty = true
	for index = #pending_storage_deletes, 1, -1 do
		if pending_storage_deletes[index] == key then
			table.remove(pending_storage_deletes, index)
		end
	end
end
local function clear_storage(key)
	if write_storage(key, "") then
		remove_pending_storage_delete(key)
		persist_storage_delete_queue()
		return true
	end
	if pending_storage_delete_set[key] then return false end
	if #pending_storage_deletes >= STORAGE_DELETE_RETRY_LIMIT then
		if not storage_delete_overflow_warned then
			core.log("error", "[freeminer_earth_mobs] storage cleanup retry queue is full")
			storage_delete_overflow_warned = true
		end
		return false
	end
	pending_storage_deletes[#pending_storage_deletes + 1] = key
	pending_storage_delete_set[key] = true
	storage_delete_queue_dirty = true
	persist_storage_delete_queue()
	core.log("warning", "[freeminer_earth_mobs] storage cleanup deferred for " .. key)
	return false
end

local function retry_storage_deletes(limit)
	limit = math.max(0, math.min(math.floor(limit or 4), STORAGE_DELETE_RETRY_LIMIT))
	local attempted = 0
	local index = 1
	while attempted < limit and index <= #pending_storage_deletes do
		local key = pending_storage_deletes[index]
		attempted = attempted + 1
		if write_storage(key, "") then
			remove_pending_storage_delete(key)
		else
			index = index + 1
		end
	end
	persist_storage_delete_queue()
	if #pending_storage_deletes < STORAGE_DELETE_RETRY_LIMIT then
		storage_delete_overflow_warned = false
	end
end

local function valid_storage_delete_key(key)
	if key == CACHE_INDEX_KEY or key == "anchor_route:index" then return true end
	local coordinates = key:match("^anchor_cache:batch:(.+)$")
	if coordinates and coordinates:match("^%-?%d+:%-?%d+:%-?%d+$") then return true end
	local route = key:match("^anchor_route:(.+)$")
	return route ~= nil and #route <= 128 and
		route:match("^%d+@%-?%d+:%-?%d+:%-?%d+$") ~= nil
end

local function load_storage_delete_queue()
	local ok, raw = pcall(storage.get_string, storage, STORAGE_DELETE_RETRY_KEY)
	if not ok or type(raw) ~= "string" then
		core.log("error", "[freeminer_earth_mobs] could not read storage cleanup queue")
		return false
	end
	if raw == "" then
		storage_delete_queue_ready = true
		return true
	end
	if #raw > 131072 then
		core.log("error", "[freeminer_earth_mobs] storage cleanup queue exceeds size limit")
		return false
	end
	local decoded, saved = pcall(core.deserialize, raw, true)
	if not decoded or type(saved) ~= "table" or saved.version ~= 1 or
			type(saved.keys) ~= "table" or #saved.keys > STORAGE_DELETE_RETRY_LIMIT then
		core.log("error", "[freeminer_earth_mobs] invalid storage cleanup queue")
		return false
	end
	local key_count = 0
	for index in pairs(saved.keys) do
		if type(index) ~= "number" or index % 1 ~= 0 or index < 1 or
				index > STORAGE_DELETE_RETRY_LIMIT then
			core.log("error", "[freeminer_earth_mobs] invalid storage cleanup queue index")
			return false
		end
		key_count = key_count + 1
	end
	if key_count ~= #saved.keys then
		core.log("error", "[freeminer_earth_mobs] sparse storage cleanup queue")
		return false
	end
	for _, key in ipairs(saved.keys) do
		if type(key) ~= "string" or not valid_storage_delete_key(key) or
				pending_storage_delete_set[key] then
			core.log("error", "[freeminer_earth_mobs] invalid key in storage cleanup queue")
			pending_storage_deletes = {}
			pending_storage_delete_set = {}
			return false
		end
		pending_storage_deletes[#pending_storage_deletes + 1] = key
		pending_storage_delete_set[key] = true
	end
	storage_delete_queue_ready = true
	return true
end

load_storage_delete_queue()

local function persist_index(entries)
	local ok, serialized = pcall(core.serialize, {version=1,
		identity=cache_identity, entries=entries or persistent_entries})
	return ok and type(serialized) == "string" and
			write_storage(CACHE_INDEX_KEY, serialized)
end

local function remove_persistent(key)
	local entries, found = {}, false
	for _, entry in ipairs(persistent_entries) do
		if entry.key == key then
			found = true
		else
			entries[#entries + 1] = entry
		end
	end
	if not found then return true end
	if not persist_index(entries) then return false end
	persistent_entries = entries
	clear_storage("anchor_cache:batch:" .. key)
	return true
end

local function add_cached_batch(key, anchors)
	clear_batch(key)
	order[#order + 1] = key
	batches[key] = anchors
	for _, anchor in ipairs(anchors) do
		local source = source_key(anchor)
		source_counts[source] = (source_counts[source] or 0) + 1
	end
	while #order > MEMORY_CACHE_LIMIT do clear_batch(order[1]) end
end

local function save_persistent_batch(key, minp, maxp, anchors)
	local entry = {
	key = key, minp = {x = minp.x, y = minp.y, z = minp.z}, maxp = {
		x = maxp.x,
		y = maxp.y,
		z = maxp.z
	}}
	local ok, serialized = pcall(core.serialize, {version=1,
		identity=cache_identity, minp=entry.minp, maxp=entry.maxp, anchors=anchors})
	if not ok or type(serialized) ~= "string" or
			not write_storage("anchor_cache:batch:" .. key, serialized) then
		return false
	end
	local entries, old_keys = {}, {}
	for _, old in ipairs(persistent_entries) do
		if old.key ~= key then
			entries[#entries + 1] = old
		end
	end
	entries[#entries + 1] = entry
	while #entries > CACHE_LIMIT do
		old_keys[#old_keys + 1] = table.remove(entries, 1).key
	end
	if not persist_index(entries) then return false end
	persistent_entries = entries
	for _, old_key in ipairs(old_keys) do
		clear_storage("anchor_cache:batch:" .. old_key)
	end
	return true
end

local function load_persistent_batch(entry)
	local raw = storage:get_string("anchor_cache:batch:" .. entry.key)
	if raw == "" then return false end
	local ok, saved = pcall(core.deserialize, raw, true)
	if not ok or type(saved) ~= "table" or saved.version ~= 1 or
			saved.identity ~= cache_identity or not valid_bounds(saved.minp, saved.maxp) or
			chunk_key(saved.minp) ~= entry.key or saved.minp.x ~= entry.minp.x or
			saved.minp.y ~= entry.minp.y or saved.minp.z ~= entry.minp.z or
			saved.maxp.x ~= entry.maxp.x or saved.maxp.y ~= entry.maxp.y or
			saved.maxp.z ~= entry.maxp.z then return false end
	local anchors = validate_batch({version=1, anchors=saved.anchors}, saved.minp, saved.maxp)
	if not anchors then return false end
	add_cached_batch(entry.key, anchors)
	return true
end

local function nearby_persistent_batches(center, radius, load_limit, radius_cap,
		spread_radius)
	radius = tonumber(radius) or POPULATION_RADIUS
	radius = math.max(0, math.min(radius, radius_cap or ROUTE_GRAPH_RADIUS))
	if type(load_limit) ~= "number" then
		local i = 1
		while i <= #persistent_entries do
			local entry = persistent_entries[i]
			if not batches[entry.key] then
				local dx = math.max(entry.minp.x - center.x, 0, center.x - entry.maxp.x)
				local dz = math.max(entry.minp.z - center.z, 0, center.z - entry.maxp.z)
				if dx * dx + dz * dz <= (radius + 32) ^ 2 and
						not load_persistent_batch(entry) then
					if not remove_persistent(entry.key) then i = i + 1 end
				else
					i = i + 1
				end
			else
				i = i + 1
			end
		end
		return
	end
	local candidates = {}
	local i = 1
	while i <= #persistent_entries do
		local entry = persistent_entries[i]
		if not batches[entry.key] then
			local dx = math.max(entry.minp.x - center.x, 0, center.x - entry.maxp.x)
			local dz = math.max(entry.minp.z - center.z, 0, center.z - entry.maxp.z)
			local distance2 = dx * dx + dz * dz
			if distance2 <= (radius + 32) ^ 2 then
				candidates[#candidates + 1] = {entry=entry, distance2=distance2}
			end
		end
		i = i + 1
	end
	table.sort(candidates, function(a, b)
		if a.distance2 ~= b.distance2 then return a.distance2 < b.distance2 end
		return a.entry.key < b.entry.key
	end)
	local count = #candidates
	if type(load_limit) == "number" and load_limit >= 0 then
		count = math.min(count, load_limit)
	end
	local selected, selected_indices = {}, {}
	if type(spread_radius) == "number" and spread_radius > 0 and count > 0 then
		local band_size = math.max(32, spread_radius / 8)
		local per_band = math.ceil(count / 8)
		for band = 0, 7 do
			local minimum = (band * band_size) ^ 2
			local maximum = ((band + 1) * band_size) ^ 2
			local band_count = 0
			for index, candidate in ipairs(candidates) do
				if band_count >= per_band or #selected >= count then break end
				if candidate.distance2 >= minimum and candidate.distance2 < maximum then
					selected[#selected + 1] = candidate
					selected_indices[index] = true
					band_count = band_count + 1
				end
			end
		end
	end
	for index, candidate in ipairs(candidates) do
		if #selected >= count then break end
		if not selected_indices[index] then selected[#selected + 1] = candidate end
	end
	table.sort(selected, function(a, b)
		if a.distance2 ~= b.distance2 then return a.distance2 < b.distance2 end
		return a.entry.key < b.entry.key
	end)
	local failed = {}
	for _, candidate in ipairs(selected) do
		local entry = candidate.entry
		if not load_persistent_batch(entry) then failed[#failed + 1] = entry.key end
	end
	for _, key in ipairs(failed) do
		remove_persistent(key)
	end
end

local function load_persistent_index()
	local raw = storage:get_string(CACHE_INDEX_KEY)
	if raw == "" then return end
	local ok, saved = pcall(core.deserialize, raw, true)
	if not ok or type(saved) ~= "table" or saved.version ~= 1 or
			type(saved.entries) ~= "table" or #saved.entries > CACHE_LIMIT then
		clear_storage(CACHE_INDEX_KEY)
		return
	end
	if saved.identity ~= cache_identity then
		for _, entry in ipairs(saved.entries) do
			if type(entry) == "table" and type(entry.key) == "string" and
					entry.key:match("^%-?%d+:%-?%d+:%-?%d+$") then
				clear_storage("anchor_cache:batch:" .. entry.key)
			end
		end
		clear_storage(CACHE_INDEX_KEY)
		return
	end
	local seen = {}
	for _, entry in ipairs(saved.entries) do
		if type(entry) ~= "table" or type(entry.key) ~= "string" or
				not valid_bounds(entry.minp, entry.maxp) or chunk_key(entry.minp) ~= entry.key or
				seen[entry.key] then
			clear_storage(CACHE_INDEX_KEY)
			persistent_entries = {}
			return
		end
		seen[entry.key] = true
		persistent_entries[#persistent_entries + 1] = {
	key = entry.key, minp = {x = entry.minp.x, y = entry.minp.y, z = entry.minp.z},
	maxp = {
		x = entry.maxp.x,
		y = entry.maxp.y,
		z = entry.maxp.z
	}}
	end
	local first, valid_entries = math.max(1,
		#persistent_entries - EAGER_CACHE_RESTORE_LIMIT + 1), {}
	for i, entry in ipairs(persistent_entries) do
		if i < first or load_persistent_batch(entry) then
			valid_entries[#valid_entries + 1] = entry
		else
			clear_storage("anchor_cache:batch:" .. entry.key)
		end
	end
	persistent_entries = valid_entries
	if #persistent_entries ~= #saved.entries then persist_index() end
end

load_persistent_index()

function freeminer_earth_mobs.get_chunk_anchors(minp)
	if type(minp) ~= "table" or type(minp.x) ~= "number" or type(minp.y) ~= "number" or
			type(minp.z) ~= "number" then return nil end
	local key = minp.x .. ":" .. minp.y .. ":" .. minp.z
	local anchors = batches[key]
	if not anchors then return nil end
	local result = {}
	for _, anchor in ipairs(anchors) do
		if source_counts[source_key(anchor)] == 1 then
			local p = anchor.pos
			local copy = {
	kind = anchor.kind, source_type = anchor.source_type, source_id = anchor.source_id,
	pos = {
		x = p.x,
		y = p.y,
		z = p.z
	}}
			if anchor.latitude ~= nil then
				copy.latitude, copy.longitude = anchor.latitude, anchor.longitude
			end
			if anchor.opening_hours then copy.opening_hours = anchor.opening_hours end
			if anchor.route_id then copy.route_id = anchor.route_id end
			if anchor.route_layer ~= nil then copy.route_layer = anchor.route_layer end
			if anchor.connected_routes then
				copy.connected_routes = {}
				for _, route_id in ipairs(anchor.connected_routes) do
					copy.connected_routes[#copy.connected_routes + 1] = route_id
				end
			end
			if anchor.workplace_kind then copy.workplace_kind = anchor.workplace_kind end
			result[#result+1] = copy
		end
	end
	return result
end
local function accept_anchor_batch(minp, maxp, batch, key)
	key = key or chunk_key(minp)
	-- No notification means this generated chunk contains no semantic anchors.
	-- Persist that empty result so background backfill does not rebuild it forever.
	if type(batch) ~= "table" then batch = {
	version = 1, anchors = {}} end
	local anchors = validate_batch(batch, minp, maxp)
	if not anchors then
		core.log("warning", "[freeminer_earth_mobs] invalid anchor batch")
		return false, "invalid anchor batch"
	end
	if not save_persistent_batch(key, minp, maxp, anchors) then
		-- A regenerated chunk may have replaced previously cached terrain hints.
		-- Keep stale entries out of the live memory cache if its new record fails.
		clear_batch(key)
		return false, "anchor storage write failed"
	end
	add_cached_batch(key, anchors)
	return true, #anchors
end

core.register_on_generated(function(minp, maxp)
	local notify = core.get_mapgen_object("gennotify")
	local batch = notify and notify.custom and notify.custom["freeminer:earth_mob_anchors"]
	local key = minp.x .. ":" .. minp.y .. ":" .. minp.z
	if not batch then
		accept_anchor_batch(minp, maxp, nil, key)
		return
	end
	local ok, err = accept_anchor_batch(minp, maxp, batch, key)
	if not ok and err == "anchor storage write failed" then
		core.log("warning", "[freeminer_earth_mobs] failed to persist generated " ..
			"anchor batch " .. key)
	end
end)

local function anchor_chunk_is_cached(key)
	if batches[key] ~= nil then return true end
	for index, entry in ipairs(persistent_entries) do
		if entry.key == key then
			if load_persistent_batch(entry) then return true end
			if not remove_persistent(key) then
				core.log("warning", "[freeminer_earth_mobs] failed to remove damaged " ..
					"anchor cache entry " .. key .. "; background rebuild will replace it")
			end
			return false
		end
	end
	return false
end

local function save_background_rebuild_state(batch)
	local ok, serialized = pcall(core.serialize, {
		version=2, identity=cache_identity, queue=batch.queue,
		next_index=batch.next_index, completed=batch.completed, failed=batch.failed,
		retry_queue=state.background_rebuild_retry_queue})
	if not ok or type(serialized) ~= "string" then return false end
	pcall(storage.set_string, storage,
		"anchor_background_rebuild:state", serialized)
	local read_ok, stored = pcall(storage.get_string, storage,
		"anchor_background_rebuild:state")
	return read_ok and stored == serialized
end

local function clear_background_rebuild_state()
	pcall(storage.set_string, storage, "anchor_background_rebuild:state", "")
	local read_ok, stored = pcall(storage.get_string, storage,
		"anchor_background_rebuild:state")
	return read_ok and stored == ""
end

local function dense_array_size(value, maximum)
	if type(value) ~= "table" then return nil end
	local count = 0
	for key in pairs(value) do
		if type(key) ~= "number" or key % 1 ~= 0 or key < 1 or key > maximum then
			return nil
		end
		count = count + 1
	end
	if count > maximum then return nil end
	for index = 1, count do
		if rawget(value, index) == nil then return nil end
	end
	for key in pairs(value) do
		if key > count then return nil end
	end
	return count
end

local function enqueue_background_anchor_rebuilds(players)
	if not core.settings:get_bool("fm_earth_mob_anchor_background_rebuild", false) or
			state.background_rebuild_restore_failed or admin_rebuild_active() or
			state.background_rebuild_batch or
		type(core.request_earth_mob_anchor_rebuild) ~= "function" then
		return
	end
	local chunksize = tonumber(core.get_mapgen_setting("chunksize"))
	if not chunksize or chunksize < 1 or chunksize > 64 then return end
	local span = math.floor(chunksize * 16)
	local radius = bounded_integer_setting(
		"fm_earth_mob_anchor_background_radius", 3, 0, 10)
	local center
	if #players == 0 then return end
	background_rebuild_player_cursor = background_rebuild_player_cursor % #players + 1
	for offset = 0, #players - 1 do
		local player_index = (background_rebuild_player_cursor + offset - 1) %
			#players + 1
		local player = players[player_index]
		local pos = player:get_pos()
		if pos then
			center = containing_mapgen_chunk_min(pos, chunksize)
			background_rebuild_player_cursor = player_index
			break
		end
	end
	if not center then return end
	local queue, included, claimed_retries = {}, {}, {}
	local now = os.time()
	for _, retry in ipairs(state.background_rebuild_retry_queue) do
		local key = chunk_key(retry.position)
		if anchor_chunk_is_cached(key) then
			-- A manual or foreground rebuild may have repaired this chunk while
			-- its deferred retry was waiting.
			included[key] = true
			claimed_retries[key] = true
		elseif retry.retry_after <= now then
			queue[#queue + 1] = {x=retry.position.x, y=retry.position.y,
				z=retry.position.z, distance=-1, attempts=0, retry=true}
			included[key] = true
		else
			-- Keep waiting retries out of the ordinary nearby scan so it cannot
			-- bypass the configured failure cooldown.
			included[key] = true
		end
	end
	for dx = -radius, radius do
		for dz = -radius, radius do
			local minp = {x=center.x + dx * span, y=center.y, z=center.z + dz * span}
			local key = chunk_key(minp)
			-- The rebuild worker generates only a temporary voxel buffer. It can
			-- recover hints for old or currently-unloaded chunks without loading
			-- mapblocks or applying generated nodes to the world.
			if not included[key] and not anchor_chunk_is_cached(key) then
				queue[#queue + 1] = {x=minp.x,y=minp.y,z=minp.z,
					distance=dx*dx + dz*dz, attempts=0}
				included[key] = true
			end
		end
	end
	table.sort(queue, function(a, b)
		if a.distance ~= b.distance then return a.distance < b.distance end
		if a.x ~= b.x then return a.x < b.x end
		return a.z < b.z
	end)
	while #queue > 64 do table.remove(queue) end
	for _, position in ipairs(queue) do
		position.distance = nil
		if position.retry then
			claimed_retries[chunk_key(position)] = true
			position.retry = nil
		end
	end
	if #queue == 0 then
		local remaining_retries = {}
		for _, retry in ipairs(state.background_rebuild_retry_queue) do
			if not claimed_retries[chunk_key(retry.position)] then
				remaining_retries[#remaining_retries + 1] = retry
			end
		end
		if #remaining_retries ~= #state.background_rebuild_retry_queue then
			local previous_retries = state.background_rebuild_retry_queue
			state.background_rebuild_retry_queue = remaining_retries
			local empty_batch = {
	queue = {}, next_index = 1, completed = 0, failed = 0}
			if not save_background_rebuild_state(empty_batch) then
				state.background_rebuild_retry_queue = previous_retries
				core.log("warning", "[freeminer_earth_mobs] could not persist " ..
					"pruned background anchor retries")
			end
		end
		return
	end
	local batch = {queue=queue, next_index=1, completed=0, failed=0}
	local previous_retries = state.background_rebuild_retry_queue
	local remaining_retries = {}
	for _, retry in ipairs(state.background_rebuild_retry_queue) do
		if not claimed_retries[chunk_key(retry.position)] then
			remaining_retries[#remaining_retries + 1] = retry
		end
	end
	state.background_rebuild_retry_queue = remaining_retries
	if not save_background_rebuild_state(batch) then
		state.background_rebuild_retry_queue = previous_retries
		core.log("warning", "[freeminer_earth_mobs] could not persist background " ..
			"anchor rebuild queue")
		return
	end
	state.background_rebuild_batch = batch
end

local function poll_background_anchor_rebuilds()
	if not state.background_rebuild_restore_checked then
		state.background_rebuild_restore_checked = true
		local ok, raw = pcall(storage.get_string, storage,
			"anchor_background_rebuild:state")
		if ok and type(raw) == "string" and raw ~= "" then
			local decoded, saved = pcall(core.deserialize, raw, true)
			local queue_size = type(saved) == "table" and
				dense_array_size(saved.queue, 64) or nil
			local retry_queue_size = type(saved) == "table" and
				saved.version == 2 and dense_array_size(saved.retry_queue, 64) or nil
			local mapgen_chunksize = tonumber(core.get_mapgen_setting("chunksize"))
			local valid = decoded and type(saved) == "table" and
				(saved.version == 1 or saved.version == 2) and
				saved.identity == cache_identity and queue_size ~= nil and
				mapgen_chunksize ~= nil and mapgen_chunksize >= 1 and
				mapgen_chunksize <= 64 and
				type(saved.next_index) == "number" and saved.next_index % 1 == 0 and
				saved.next_index >= 1 and saved.next_index <= #saved.queue + 1 and
				type(saved.completed) == "number" and saved.completed % 1 == 0 and
				saved.completed >= 0 and saved.completed <= #saved.queue and
				type(saved.failed) == "number" and saved.failed % 1 == 0 and
				saved.failed >= 0 and saved.failed <= #saved.queue and
				saved.completed + saved.failed == saved.next_index - 1 and
				(saved.version == 1 or retry_queue_size ~= nil)
			if valid and saved.version == 2 then
				local retry_seen = {}
				for index = 1, retry_queue_size do
					local retry = saved.retry_queue[index]
					if type(retry) ~= "table" or type(retry.position) ~= "table" or
							not valid_bounds(retry.position, retry.position) or
							type(retry.retry_after) ~= "number" or
							retry.retry_after % 1 ~= 0 or retry.retry_after < 0 then
						valid = false
						break
					end
					retry.position = containing_mapgen_chunk_min(
						retry.position, mapgen_chunksize)
					local key = chunk_key(retry.position)
					if retry_seen[key] then
						valid = false
						break
					end
					retry_seen[key] = true
				end
			end
			if valid then
				state.background_rebuild_retry_queue = saved.version == 2 and
					saved.retry_queue or {}
				local queued_chunks = {}
				for index = 1, queue_size do
					local position = saved.queue[index]
					if type(position) ~= "table" or not valid_bounds(position, position) or
							(position.attempts ~= nil and (type(position.attempts) ~= "number" or
							position.attempts % 1 ~= 0 or position.attempts < 0 or
							position.attempts >= BACKGROUND_REBUILD_MAX_ATTEMPTS)) then
						valid = false
						break
					end
					position.x = containing_mapgen_chunk_min_axis(
						position.x, mapgen_chunksize)
					position.y = containing_mapgen_chunk_min_axis(
						position.y, mapgen_chunksize)
					position.z = containing_mapgen_chunk_min_axis(
						position.z, mapgen_chunksize)
					local key = chunk_key(position)
					if queued_chunks[key] then
						valid = false
						break
					end
					queued_chunks[key] = true
				end
			end
			if valid then
				state.background_rebuild_batch = {
	queue = saved.queue, next_index = saved.next_index, completed = saved.completed,
	failed = saved.failed, next_attempt = os.time() + 1}
				if #saved.queue == 0 then state.background_rebuild_batch = nil end
			else
				core.log("warning", "[freeminer_earth_mobs] discarding invalid " ..
					"background anchor rebuild state")
				if not clear_background_rebuild_state() then
					state.background_rebuild_restore_failed = true
					core.log("warning", "[freeminer_earth_mobs] could not clear invalid " ..
						"background anchor rebuild state; automatic resume is disabled")
				end
			end
		elseif not ok then
			state.background_rebuild_restore_failed = true
			core.log("warning", "[freeminer_earth_mobs] cannot read background " ..
				"anchor rebuild state; automatic resume is disabled for this session")
		end
	end
	local batch = state.background_rebuild_batch
	if not batch then return end
	local now = os.time()
	local function fail_current_chunk()
		batch.failed = batch.failed + 1
		local position = batch.queue[batch.next_index]
		position.attempts = (position.attempts or 0) + 1
		if position.attempts >= BACKGROUND_REBUILD_MAX_ATTEMPTS then
			local retry_key = chunk_key(position)
			local retry = {position={x=position.x,y=position.y,z=position.z},
				retry_after=now + BACKGROUND_REBUILD_RETRY_DELAY}
			local replaced = false
			for i, old in ipairs(state.background_rebuild_retry_queue) do
				if chunk_key(old.position) == retry_key then
					state.background_rebuild_retry_queue[i] = retry
					replaced = true
					break
				end
			end
			if not replaced and #state.background_rebuild_retry_queue < 64 then
				state.background_rebuild_retry_queue[#state.background_rebuild_retry_queue + 1] = retry
			elseif not replaced then
				-- Keep the backlog bounded and give newly failed chunks a retry slot.
				-- The displaced uncached chunk can be rediscovered by a later local
				-- pass when its area is near a connected player.
				local soonest_index, soonest_retry_after = 1, math.huge
				for i, old in ipairs(state.background_rebuild_retry_queue) do
					if old.retry_after < soonest_retry_after then
						soonest_index, soonest_retry_after = i, old.retry_after
					end
				end
				local evicted = state.background_rebuild_retry_queue[soonest_index]
				state.background_rebuild_retry_queue[soonest_index] = retry
				core.log("warning", "[freeminer_earth_mobs] background anchor retry " ..
					"queue full; replaced deferred chunk " .. chunk_key(evicted.position) ..
					" with " .. retry_key)
			end
			batch.next_index = batch.next_index + 1
		else
			batch.failed = batch.failed - 1
		end
		batch.active = nil
		batch.persist_dirty = true
		batch.next_attempt = now + 2
	end
	if batch.active then
		local polled, result = pcall(core.poll_earth_mob_anchor_rebuild, batch.active.id)
		if not polled then
			core.log("warning", "[freeminer_earth_mobs] background anchor rebuild " ..
				"poll failed: " .. tostring(result))
			result = nil
		end
		if result then
			local requested_position = batch.queue[batch.next_index]
			local chunksize = tonumber(core.get_mapgen_setting("chunksize"))
			local span = chunksize and chunksize * 16
			local expected_position = chunksize and
				containing_mapgen_chunk_min(requested_position, chunksize)
			local ok, count = false, result.error or "invalid result bounds"
			if not result.error and valid_bounds(result.minp, result.maxp) and span and
					same_pos(result.minp, expected_position) and
					result.maxp.x == result.minp.x + span - 1 and
					result.maxp.y == result.minp.y + span - 1 and
					result.maxp.z == result.minp.z + span - 1 then
				ok, count = accept_anchor_batch(result.minp, result.maxp,
					{version=1, anchors=result.anchors})
			elseif not result.error and valid_bounds(result.minp, result.maxp) then
				count = "rebuild result does not match the requested mapgen chunk"
			end
			if ok then
				batch.completed = batch.completed + 1
				batch.next_index = batch.next_index + 1
				batch.active = nil
				batch.persist_dirty = true
				batch.next_attempt = now + 2
			elseif count == "anchor storage write failed" then
				batch.active = nil
				batch.next_attempt = now + 2
			else
				core.log("warning", "[freeminer_earth_mobs] background anchor " ..
					"rebuild failed: " .. tostring(count))
				fail_current_chunk()
			end
		elseif now - batch.active.started > 300 then
			core.log("warning", "[freeminer_earth_mobs] background anchor rebuild " ..
				"timed out; applying the bounded retry policy")
			if type(core.cancel_earth_mob_anchor_rebuild) == "function" then
				pcall(core.cancel_earth_mob_anchor_rebuild, batch.active.id)
			end
			fail_current_chunk()
		end
	end
	if batch.active then return end
	if batch.persist_dirty then
		if not save_background_rebuild_state(batch) then
			batch.next_attempt = now + 2
			return
		end
		batch.persist_dirty = false
	end
	if batch.next_index > #batch.queue then
		batch.queue, batch.next_index, batch.completed, batch.failed = {}, 1, 0, 0
		if #state.background_rebuild_retry_queue == 0 then
			if clear_background_rebuild_state() then state.background_rebuild_batch = nil end
		else
			batch.persist_dirty = true
			if save_background_rebuild_state(batch) then
				batch.persist_dirty = false
				state.background_rebuild_batch = nil
			end
		end
		return
	end
	if not core.settings:get_bool("fm_earth_mob_anchor_background_rebuild", false) then
		return
	end
	if admin_rebuild_active() or now < (batch.next_attempt or 0) then return end
	while batch.next_index <= #batch.queue do
		local position = batch.queue[batch.next_index]
		if not anchor_chunk_is_cached(chunk_key(position)) then break end
		batch.completed = batch.completed + 1
		batch.next_index = batch.next_index + 1
		batch.persist_dirty = true
	end
	if batch.persist_dirty then
		if not save_background_rebuild_state(batch) then
			batch.next_attempt = now + 2
			return
		end
		batch.persist_dirty = false
	end
	if batch.next_index > #batch.queue then return end
	local position = batch.queue[batch.next_index]
	local requested, id = pcall(core.request_earth_mob_anchor_rebuild, position)
	if requested and type(id) == "number" then
		batch.active = {
	id = id, started = now}
	else
		batch.next_attempt = now + 2
		if not requested then
			core.log("warning", "[freeminer_earth_mobs] background anchor rebuild " ..
				"request failed: " .. tostring(id))
		end
	end
end


return {
	batches = batches,
	source_counts = source_counts,
	state = state,
	chunk_key = chunk_key,
	containing_mapgen_chunk_min = containing_mapgen_chunk_min,
	valid_bounds = valid_bounds,
	write_storage = write_storage,
	clear_storage = clear_storage,
	retry_storage_deletes = retry_storage_deletes,
	nearby_persistent_batches = nearby_persistent_batches,
	accept_anchor_batch = accept_anchor_batch,
	enqueue_background_anchor_rebuilds = enqueue_background_anchor_rebuilds,
	poll_background_anchor_rebuilds = poll_background_anchor_rebuilds,
}
end
