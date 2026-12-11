-- Route graph persistence, workplace selection, and mapped pedestrian targets.
return function(deps)
local MAX_ROUTE_RANK_PENDING = deps.MAX_ROUTE_RANK_PENDING
local ROUTE_GRAPH_BATCH_LIMIT = deps.ROUTE_GRAPH_BATCH_LIMIT
local ROUTE_GRAPH_LOCAL_ANCHOR_LIMIT = deps.ROUTE_GRAPH_LOCAL_ANCHOR_LIMIT
local ROUTE_GRAPH_RADIUS = deps.ROUTE_GRAPH_RADIUS
local batches = deps.batches
local bounded_integer_setting = deps.bounded_integer_setting
local cache_identity = deps.cache_identity
local clear_storage = deps.clear_storage
local earth_async_jobs_enabled = deps.earth_async_jobs_enabled
local local_calendar = deps.local_calendar
local native_mob_route_costs = deps.native_mob_route_costs
local nearby_anchors = deps.nearby_anchors
local nearby_parks = deps.nearby_parks
local nearby_persistent_batches = deps.nearby_persistent_batches
local nearby_street_anchors = deps.nearby_street_anchors
local next_route_rank = deps.next_route_rank
local position_key = deps.position_key
local read_spawn_record = deps.read_spawn_record
local route_actors = deps.route_actors
local route_graph = deps.route_graph
local route_graph_anchor_limit = deps.route_graph_anchor_limit
local route_graph_cache = deps.route_graph_cache
local route_graph_persistent_batch_limit = deps.route_graph_persistent_batch_limit
local route_graph_persistent_radius = deps.route_graph_persistent_radius
local route_graph_route_limit = deps.route_graph_route_limit
local route_rank_cache = deps.route_rank_cache
local route_rank_pending = deps.route_rank_pending
local same_pos = deps.same_pos
local schedule_state = deps.schedule_state
local source_counts = deps.source_counts
local source_key = deps.source_key
local storage = deps.storage
local work_start_time = deps.work_start_time
local write_spawn_record = deps.write_spawn_record
local write_storage = deps.write_storage
local find_indoor_rest_target = deps.find_indoor_rest_target
local market_trading

local persistent_route_graph_keys
local function route_graph_storage_key(key)
	return "anchor_route:" .. key
end

local function route_anchor_fingerprint(street_anchors)
	local hash, count = 5381, 0
	local function add(value)
		value = tostring(value)
		for i = 1, #value do
			hash = (hash * 33 + value:byte(i)) % 2147483647
		end
		hash = (hash * 33 + 124) % 2147483647
	end
	for _, entry in ipairs(street_anchors) do
		local anchor = entry.anchor
		count = count + 1
		add(entry.key)
		add(anchor.pos.x)
		add(anchor.pos.y)
		add(anchor.pos.z)
		add(anchor.route_id or "")
		add(anchor.route_layer == nil and "" or anchor.route_layer)
		add(anchor.source_node_id or "")
		for _, route_id in ipairs(anchor.connected_routes or {}) do add(route_id) end
	end
	return count .. ":" .. hash
end

local function load_persistent_route_graph_index()
	if persistent_route_graph_keys then return persistent_route_graph_keys end
	persistent_route_graph_keys = {}
	local ok, raw = pcall(storage.get_string, storage, "anchor_route:index")
	if not ok or type(raw) ~= "string" or raw == "" then return persistent_route_graph_keys end
	local decoded, saved = pcall(core.deserialize, raw, true)
	if decoded and type(saved) == "table" and saved.version == 1 and
			saved.identity == cache_identity and type(saved.keys) == "table" and
#saved.keys <= 64 then
		local seen = {}
		for _, key in ipairs(saved.keys) do
			if type(key) ~= "string" or #key == 0 or #key > 128 or seen[key] then
				persistent_route_graph_keys = {}
				clear_storage("anchor_route:index")
				return persistent_route_graph_keys
			end
			seen[key] = true
			persistent_route_graph_keys[#persistent_route_graph_keys + 1] = key
		end
	elseif decoded and type(saved) == "table" and type(saved.keys) == "table" and
#saved.keys <= 64 then
		-- Remove records from the previous source identity to keep stale graph
		-- components from accumulating after an import or projection change.
		for _, key in ipairs(saved.keys) do
			if type(key) == "string" and #key <= 128 then
				clear_storage(route_graph_storage_key(key))
			end
		end
		clear_storage("anchor_route:index")
	end
	return persistent_route_graph_keys
end

local function load_persistent_route_component(key, fingerprint)
	local keys = load_persistent_route_graph_index()
	local found = false
	for _, saved_key in ipairs(keys) do
		if saved_key == key then found = true; break end
	end
	if not found then return nil end
	local ok, raw = pcall(storage.get_string, storage, route_graph_storage_key(key))
	if not ok or type(raw) ~= "string" or raw == "" then return nil end
	local decoded, saved = pcall(core.deserialize, raw, true)
	if not decoded or type(saved) ~= "table" or saved.version ~= 2 or
			saved.identity ~= cache_identity or saved.key ~= key or
			saved.fingerprint ~= fingerprint or type(saved.routes) ~= "table" then
		return nil
	end
	local start_route_id = key:match("^([^@]+)@")
	if not start_route_id or saved.routes[start_route_id] ~= true then return nil end
	local routes, count = {}, 0
	for route_id, present in pairs(saved.routes) do
		if type(route_id) ~= "string" or #route_id == 0 or #route_id > 20 or
				not route_id:match("^%d+$") or present ~= true then
			return nil
		end
		count = count + 1
		if count > route_graph_route_limit() then return nil end
		routes[route_id] = true
	end
	return routes
end

local function save_persistent_route_component(key, routes, fingerprint)
	if type(routes) ~= "table" then return false end
	local keys = load_persistent_route_graph_index()
	local saved, serialized = pcall(core.serialize, {
		version=2, identity=cache_identity, key=key,
		fingerprint=fingerprint, routes=routes})
	if not saved or type(serialized) ~= "string" or
			not write_storage(route_graph_storage_key(key), serialized) then
		return false
	end
	local next_keys = {}
	local already_indexed = false
	for _, old_key in ipairs(keys) do
		if old_key == key then
			already_indexed = true
		else
			next_keys[#next_keys + 1] = old_key
		end
	end
	next_keys[#next_keys + 1] = key
	local evicted = {}
	while #next_keys > 64 do evicted[#evicted + 1] = table.remove(next_keys, 1) end
	local index_ok, index = pcall(core.serialize, {
		version=1, identity=cache_identity, keys=next_keys})
	if not index_ok or type(index) ~= "string" or
			not write_storage("anchor_route:index", index) then
		if not already_indexed then
			clear_storage(route_graph_storage_key(key))
		end
		return false
	end
	persistent_route_graph_keys = next_keys
	for _, old_key in ipairs(evicted) do
		clear_storage(route_graph_storage_key(old_key))
	end
	return true
end

local function route_is_compatible(component, route_id, destination_y, home_y)
	return not component or component[route_id] == true or destination_y == home_y
end

local function route_component_for(home, route_id)
	if type(route_id) ~= "string" then return nil end
	local key = route_id .. "@" .. position_key(home)
	local now = core.get_us_time() / 1000000
	local cached = route_graph_cache[key]
	if cached and cached.expires > now then
		return cached.routes, cached.anchors
	end
	-- Seed the bounded memory cache with nearby persistent districts before
	-- assembling this component. This makes restart-loaded routes discoverable
	-- without scanning the full anchor index or emerging distant terrain.
	local persistent_radius = route_graph_persistent_radius()
	nearby_persistent_batches(home, persistent_radius,
		route_graph_persistent_batch_limit(), persistent_radius,
		persistent_radius)
	local local_anchors = nearby_street_anchors(
		home, ROUTE_GRAPH_RADIUS, ROUTE_GRAPH_LOCAL_ANCHOR_LIMIT,
		ROUTE_GRAPH_BATCH_LIMIT)
	local street_anchors = route_graph.collect_cached(local_anchors, batches,
		source_counts, source_key, route_graph_anchor_limit(), home,
		16 * (tonumber(core.get_mapgen_setting("chunksize")) or 5),
		math.ceil(persistent_radius / 8))
	local fingerprint = route_anchor_fingerprint(street_anchors)
	local routes = load_persistent_route_component(key, fingerprint)
	if not routes then
		routes = route_graph.compute(street_anchors, route_id,
			route_graph_route_limit())
		if routes then save_persistent_route_component(key, routes, fingerprint) end
	end
	local count, oldest_key, oldest_expiry = 0, nil, nil
	for cache_key, entry in pairs(route_graph_cache) do
		if entry.expires <= now then
			route_graph_cache[cache_key] = nil
		else
			count = count + 1
			if not oldest_expiry or entry.expires < oldest_expiry then
				oldest_key, oldest_expiry = cache_key, entry.expires
			end
		end
	end
	if count >= 64 and oldest_key then route_graph_cache[oldest_key] = nil end
	route_graph_cache[key] = {
	routes = routes, anchors = street_anchors, expires = now + 10,
	}
	return routes, street_anchors
end

local opening_day_numbers = {Mo=0, Tu=1, We=2, Th=3, Fr=4, Sa=5, Su=6}

local function venue_is_open(anchor, day, timeofday)
	local schedule = anchor.opening_hours
	if type(schedule) ~= "string" or schedule == "" then return true end
	local weekday_origin = bounded_integer_setting(
		"fm_earth_mob_weekday_origin", 0, 0, 6)
	local weekday = ((day + weekday_origin) % 7)
	local decision, parsed_any = nil, false
	for rule in schedule:gmatch("[^;]+") do
		rule = rule:match("^%s*(.-)%s*$")
		if rule == "24/7" then
			decision, parsed_any = true, true
		else
			local tokens, hours, status = {}, nil, nil
			for token in rule:gmatch("%S+") do
				if token:find("%d") then
					hours = token
				elseif token == "off" or token == "closed" or token == "open" then
					status = token
				else
					tokens[#tokens + 1] = token
				end
			end
			local day_spec = table.concat(tokens, " ")
			local days, valid_days = {}, true
			if day_spec == "" then
				for d = 0, 6 do days[d] = true end
			else
				for item in day_spec:gmatch("[^, ]+") do
					local first, last = item:match("^(%a%a)%-(%a%a)$")
					first = first or item:match("^(%a%a)$")
					last = last or first
					local from, to = opening_day_numbers[first], opening_day_numbers[last]
					if from == nil or to == nil then
						valid_days = false
						break
					end
					local current = from
					while true do
						days[current] = true
						if current == to then break end
						current = (current + 1) % 7
					end
				end
			end
			local valid_hours, is_open = true, false
			if hours then
				for range in hours:gmatch("[^,]+") do
					local sh, sm, eh, em = range:match("^(%d%d?):(%d%d)%-(%d%d?):(%d%d)$")
					sh, sm, eh, em = tonumber(sh), tonumber(sm), tonumber(eh), tonumber(em)
					if not sh or sh > 24 or eh > 24 or sm > 59 or em > 59 or
							(sh == 24 and sm ~= 0) or (eh == 24 and em ~= 0) then
						valid_hours = false
						break
					end
					local minute = timeofday * 1440
					local start_minute, end_minute = sh * 60 + sm, eh * 60 + em
					if end_minute > start_minute then
						if days[weekday] and minute >= start_minute and minute < end_minute then
							is_open = true
						end
					elseif end_minute < start_minute then
						local previous_day = (weekday + 6) % 7
						if (days[weekday] and minute >= start_minute) or
								(days[previous_day] and minute < end_minute) then
							is_open = true
						end
					end
				end
			end
		local recognized_status = status == "off" or status == "closed" or status == "open"
		if valid_days and (recognized_status or (hours and valid_hours)) then
			parsed_any = true
				if status == "off" or status == "closed" then
					if days[weekday] then decision = false end
				elseif status == "open" then
					if days[weekday] then decision = true end
				elseif hours and is_open then
					decision = true
				end
		end
		end
	end
	-- Unsupported OSM syntax does not make an otherwise mapped venue unusable.
	if not parsed_any then return true end
	return decision == true
end

local function market_seller_at(self)
	local object = self and self.object
	local route = object and route_actors[object]
	local pos = object and object:get_pos()
	if not route or not pos or route.workplace_kind ~= 7 or
			type(route.workplace_key) ~= "string" or
			type(route.workplace_goal_pos) ~= "table" or
			not core.settings:get_bool("fm_earth_mob_schedule", true) or
			not core.settings:get_bool("fm_earth_mob_workplaces", true) then
		return nil
	end
	local day, timeofday = local_calendar(route.longitude)
	local weekday = (day + bounded_integer_setting(
		"fm_earth_mob_weekday_origin", 0, 0, 6)) % 7
	local market_day = bounded_integer_setting("fm_earth_mob_market_day", 6, 0, 6)
	local schedule, _, rain_shelter = schedule_state(pos, route.longitude)
	if weekday ~= market_day or schedule == "home" or rain_shelter or
			timeofday < work_start_time(route, day) or timeofday >= 0.541667 or
			not venue_is_open({opening_hours=route.workplace_opening_hours}, day, timeofday) then
		return nil
	end
	local goal = route.workplace_goal_pos
	local dx, dy, dz = pos.x-goal.x, pos.y-goal.y, pos.z-goal.z
	if dx*dx+dy*dy+dz*dz > 2.5*2.5 then return nil end
	for _, anchors in pairs(batches) do
		for _, anchor in ipairs(anchors) do
			if source_key(anchor) == route.workplace_key and anchor.kind == 7 and
					anchor.workplace_kind == 7 and source_counts[route.workplace_key] == 1 and
					same_pos(anchor.pos, goal) and
					freeminer_earth_mobs.check_site(anchor, "") then
				return route.workplace_key, anchor
			end
		end
	end
	return nil
end

local function nearby_market(pos)
	local nearest, nearest_distance
	for _, entry in ipairs(nearby_anchors(pos, 7, 8, 32, 4, 8)) do
		local anchor = entry.anchor
		local dx, dy, dz = anchor.pos.x-pos.x, anchor.pos.y-pos.y,
			anchor.pos.z-pos.z
		local distance = dx*dx+dy*dy+dz*dz
		if anchor.workplace_kind == 7 and distance <= 8*8 and
				source_counts[entry.key] == 1 and
				freeminer_earth_mobs.check_site(anchor, "") and
				(not nearest_distance or distance < nearest_distance) then
			nearest, nearest_distance = entry.key, distance
		end
	end
	return nearest
end

market_trading = dofile(core.get_modpath("freeminer_earth_mobs") ..
	"/fm_market_trading.lua")(core, storage, market_seller_at, nearby_market)

local function nearby_open_parks(center, day, timeofday)
	local open = {}
	for _, entry in ipairs(nearby_parks(center)) do
		if venue_is_open(entry.anchor, day, timeofday) then
			open[#open + 1] = entry
		end
	end
	return open
end

local function nearby_workplaces(center, workplace_kind, day, timeofday)
	local matches, legacy, has_typed_match = {}, {}, false
	for _, entry in ipairs(nearby_anchors(center, 7)) do
		if entry.anchor.workplace_kind == workplace_kind then
			has_typed_match = true
			if venue_is_open(entry.anchor, day, timeofday) then
				matches[#matches + 1] = entry
			end
		elseif entry.anchor.workplace_kind == nil then
			if venue_is_open(entry.anchor, day, timeofday) then
				legacy[#legacy + 1] = entry
			end
		end
	end
	return has_typed_match and matches or legacy
end

local function work_shift_preference(home_key)
	if not core.settings:get_bool("fm_earth_mob_evening_workplaces", true) then
		return "day"
	end
	local hash = 5381
	for index = 1, #home_key do
		hash = (hash * 33 + home_key:byte(index)) % 2147483647
	end
	local percent = bounded_integer_setting(
		"fm_earth_mob_evening_worker_percent", 20, 0, 100)
	return hash % 100 < percent and "evening" or "day"
end

local function work_shift_for(home_key, workplace_kind, typed_workplace_available)
	if (workplace_kind ~= 2 and workplace_kind ~= 5) or
			typed_workplace_available ~= true then
		return "day"
	end
	return work_shift_preference(home_key)
end

local function citizen_workplace_kind(home_key, home, route_id, component)
	local saved = tonumber(read_spawn_record("citizen_workplace_kind:" .. home_key))
	if saved and (saved % 1 ~= 0 or saved < 1 or saved > 7) then saved = nil end
	local hash = 5381
	for index = 1, #home_key do
		hash = (hash * 33 + home_key:byte(index)) % 2147483647
	end
	local available, seen = {}, {}
	if home then
		for _, entry in ipairs(nearby_anchors(home, 7)) do
			local anchor = entry.anchor
			local kind = anchor.workplace_kind
			if kind and not seen[kind] and route_is_compatible(component,
					anchor.route_id, anchor.pos.y, home.y) then
				seen[kind] = true
				available[#available + 1] = kind
			end
		end
	end
	table.sort(available)
	local wants_evening = work_shift_preference(home_key) == "evening"
	if saved and (#available == 0 or seen[saved]) and
			(not wants_evening or saved == 2 or saved == 5) then
		return saved, seen[saved] == true
	end
	if #available > 0 then
		local choices = available
		if wants_evening then
			local evening_choices = {}
			for _, kind in ipairs(available) do
				if kind == 2 or kind == 5 then
					evening_choices[#evening_choices + 1] = kind
				end
			end
			if #evening_choices > 0 then
				choices = evening_choices
			else
				wants_evening = false
			end
		end
		local selected = choices[hash % #choices + 1]
		if not write_spawn_record("citizen_workplace_kind:" .. home_key,
				tostring(selected)) then
			core.log("warning", "[freeminer_earth_mobs] could not persist workplace " ..
				"preference for " .. home_key)
		end
		return selected, seen[selected] == true
	end
	-- Keep a deterministic preference for worlds whose workplace hints have
	-- not been indexed yet; the legacy and newly loaded typed anchors remain
	-- available as fallbacks in the route scheduler.
	local selected = saved or (hash % 6 + 1)
	return selected, seen[selected] == true
end

local function route_target(origin, anchors, exclude, home, roam_radius, route_id,
		component)
	component = component or route_component_for(home, route_id)
	local candidates = {}
	for _, candidate in ipairs(anchors) do
		local destination = candidate.anchor.pos
		local dx, dy, dz = destination.x-origin.x, destination.y-origin.y,
			destination.z-origin.z
		local distance2 = dx*dx+dy*dy+dz*dz
		local hx, hy, hz = destination.x-home.x, destination.y-home.y, destination.z-home.z
		local home_distance2 = hx*hx+hy*hy+hz*hz
		if candidate.key ~= exclude and
				route_is_compatible(component, candidate.anchor.route_id,
					destination.y, home.y) and
				distance2 >= 3*3 and distance2 <= 32*32 and
				home_distance2 <= roam_radius*roam_radius and #candidates < 128 then
			candidates[#candidates+1] = {entry=candidate, distance2=distance2}
		end
	end
	if #candidates == 0 then return nil end
	local snapshot = {
	origin = {x = origin.x, y = origin.y, z = origin.z}, candidates = {}}
	local signature = {tostring(math.floor(origin.x)), tostring(math.floor(origin.y)),
		tostring(math.floor(origin.z)), tostring(math.floor(home.x)),
		tostring(math.floor(home.y)), tostring(math.floor(home.z)),
		tostring(roam_radius), tostring(exclude or ""), tostring(route_id or "")}
	local component_ids = {}
	for connected_id in pairs(component or {}) do
		component_ids[#component_ids + 1] = connected_id
	end
	table.sort(component_ids)
	for _, connected_id in ipairs(component_ids) do
		signature[#signature + 1] = "route:" .. connected_id
	end
	for index, candidate in ipairs(candidates) do
		local pos = candidate.entry.anchor.pos
		snapshot.candidates[index] = {
	pos = { x = pos.x, y = pos.y, z = pos.z }}
		signature[#signature + 1] = candidate.entry.key
		signature[#signature + 1] = position_key(pos)
	end
	signature = table.concat(signature, "|")
	local now = core.get_us_time() / 1000000
	for key, cached in pairs(route_rank_cache) do
		if cached.expires <= now then route_rank_cache[key] = nil end
	end
	for key, pending in pairs(route_rank_pending) do
		if pending.expires <= now then
			if pending.job and pending.job.cancel then pending.job:cancel() end
			route_rank_pending[key] = nil
		end
	end
	local ranked
	local cached = route_rank_cache[signature]
	if cached then
		ranked = cached.indices
		route_rank_cache[signature] = nil
	else
		local pending = route_rank_pending[signature]
		local pending_count = 0
		for _ in pairs(route_rank_pending) do pending_count = pending_count + 1 end
		local rank = freeminer_earth_mobs_async and
				freeminer_earth_mobs_async.rank_route_anchors
		if earth_async_jobs_enabled and type(core.handle_async) == "function" and
			type(rank) == "function" and
				not pending and pending_count < MAX_ROUTE_RANK_PENDING then
			next_route_rank = next_route_rank + 1
			local token = next_route_rank
			pending = {token=token, expires=now + 30}
			route_rank_pending[signature] = pending
			local ok, job = pcall(core.handle_async, rank, function(indices)
				local live = route_rank_pending[signature]
				if not live or live.token ~= token then return end
				route_rank_pending[signature] = nil
				if type(indices) ~= "table" or #indices == 0 or
#indices> #candidates then
					core.log("warning", "[freeminer_earth_mobs] invalid async route ranking")
					return
				end
				local validated, seen = {}, {}
				for _, index in ipairs(indices) do
					if type(index) ~= "number" or index % 1 ~= 0 or index < 1 or
							index > #candidates or seen[index] then
						core.log("warning", "[freeminer_earth_mobs] malformed async route ranking")
						return
					end
					seen[index] = true
					validated[#validated + 1] = index
				end
				local cache_count, oldest_key, oldest_expiry = 0, nil, nil
				for key, value in pairs(route_rank_cache) do
					cache_count = cache_count + 1
					if not oldest_expiry or value.expires < oldest_expiry then
						oldest_key, oldest_expiry = key, value.expires
					end
				end
				if cache_count >= 128 and oldest_key then
					route_rank_cache[oldest_key] = nil
				end
				route_rank_cache[signature] = {indices=validated, expires=now + 10}
				core.log("verbose", "[freeminer_earth_mobs] route ranking completed candidates=" ..
#validated)
			end, snapshot)
			if ok and job then
				pending.job = job
				return nil, nil, "ranking pending"
			end
			route_rank_pending[signature] = nil
			core.log("warning", "[freeminer_earth_mobs] async route ranking rejected or unavailable: " ..
				tostring(job))
		elseif pending or pending_count >= MAX_ROUTE_RANK_PENDING then
			return nil, nil, "ranking pending"
		end
		local inline_ok, inline_indices = pcall(rank, snapshot)
		if inline_ok and type(inline_indices) == "table" then
			ranked = inline_indices
		else
			core.log("warning", "[freeminer_earth_mobs] route ranking failed: " ..
				tostring(inline_indices))
			return nil
		end
	end
	local candidate_checks, examined = 0, 0
	local route_candidates = {}
	for _, index in ipairs(ranked) do
		local candidate = candidates[index]
		if not candidate or candidate_checks >= 8 or examined >= 32 then break end
		examined = examined + 1
		local anchor = candidate.entry.anchor
		if freeminer_earth_mobs.check_site(anchor, "") then
			candidate_checks = candidate_checks + 1
			route_candidates[#route_candidates + 1] = candidate
		end
	end
	if #route_candidates == 0 then return nil end
	local route_targets = {}
	for index, candidate in ipairs(route_candidates) do
		route_targets[index] = candidate.entry.anchor.pos
	end
	local route_costs = native_mob_route_costs(origin, route_targets)
	if not route_costs then return nil, nil, "route pending" end
	for index, candidate in ipairs(route_candidates) do
		local cost = route_costs[index]
		if cost == nil then return nil, nil, "route pending" end
		if cost >= 0 then
			local anchor = candidate.entry.anchor
			return anchor.pos, candidate.entry.key, nil, anchor.route_id
		end
	end
end

local function commute_radius()
	return bounded_integer_setting("fm_earth_mob_commute_radius", 128, 18,
		route_graph_persistent_radius())
end

local function anchor_in_route_component(anchor, component)
	if type(component) ~= "table" then return false end
	if anchor.route_id and component[anchor.route_id] then return true end
	for _, route_id in ipairs(anchor.connected_routes or {}) do
		if component[route_id] then return true end
	end
	return false
end

local function anchor_route_ids(anchor)
	local ids, seen = {}, {}
	if type(anchor.route_id) == "string" and anchor.route_id ~= "" then
		ids[#ids + 1] = anchor.route_id
		seen[anchor.route_id] = true
	end
	for _, route_id in ipairs(anchor.connected_routes or {}) do
		if type(route_id) == "string" and route_id ~= "" and not seen[route_id] then
			ids[#ids + 1] = route_id
			seen[route_id] = true
		end
	end
	return ids
end

local function next_workplace_leg(origin, destination, home, component,
		graph_anchors, goal_routes, failed_legs)
	local dx, dy, dz = destination.x-origin.x, destination.y-origin.y,
		destination.z-origin.z
	local destination_distance2 = dx*dx + dy*dy + dz*dz
	local targets, target_entries = {}, {}
	local direct_target = math.max(math.abs(dx), math.abs(dy), math.abs(dz)) <= 18 and
			(not failed_legs or not failed_legs[position_key(destination)])
	if direct_target then
		targets[#targets + 1] = destination
		target_entries[#target_entries + 1] = false
	end
	local local_anchors = nearby_street_anchors(origin, 18, 128, 8)
	local path_checks = 0
	for _, entry in ipairs(local_anchors) do
		local anchor = entry.anchor
		local p = anchor.pos
		if anchor_in_route_component(anchor, component) and
				(not failed_legs or not failed_legs[position_key(p)]) and
			path_checks < (direct_target and 15 or 16) and
			freeminer_earth_mobs.check_site(anchor, "") then
			targets[#targets + 1] = p
			target_entries[#target_entries + 1] = entry
			path_checks = path_checks + 1
		end
	end
	if #targets == 0 then return nil end
	local costs = native_mob_route_costs(origin, targets)
	if not costs then return nil end
	if direct_target and costs[1] >= 0 then return destination end
	local reachable = {}
	for index, entry in ipairs(target_entries) do
		if entry and costs[index] >= 0 then
			reachable[#reachable + 1] = entry
		end
	end
	-- Prefer a checked junction that decreases the shortest route-hop distance
	-- to the destination. This permits a street bend to move temporarily away
	-- from the workplace without losing the mapped route connection.
	if graph_anchors and type(goal_routes) == "table" then
		local distances = route_graph.route_distances(graph_anchors, goal_routes,
			route_graph_route_limit())
		local current_distance
		for _, entry in ipairs(reachable) do
			for _, route_id in ipairs(anchor_route_ids(entry.anchor)) do
				local distance = distances and distances[route_id]
				if distance and (not current_distance or distance < current_distance) then
					current_distance = distance
				end
			end
		end
		if distances and current_distance and current_distance > 0 then
			for _, entry in ipairs(reachable) do
				local has_current, advances = false, false
				for _, route_id in ipairs(anchor_route_ids(entry.anchor)) do
					local distance = distances[route_id]
					if distance == current_distance then has_current = true end
					if distance and distance < current_distance then advances = true end
				end
				if has_current and advances then return entry.anchor.pos end
			end
		end
	end
	-- Along a single long way there may be no route junction nearby. Retain the
	-- bounded geometric progress fallback until the next mapped junction enters
	-- the local path query.
	local best, best_distance2
	for _, entry in ipairs(reachable) do
		local p = entry.anchor.pos
		local tx, ty, tz = destination.x-p.x, destination.y-p.y,
			destination.z-p.z
		local remaining2 = tx*tx+ty*ty+tz*tz
		if remaining2 + 1 < destination_distance2 and
				(not best_distance2 or remaining2 < best_distance2) then
			best, best_distance2 = p, remaining2
		end
	end
	return best
end

local function find_workplace(origin, home, workplace_kind, day, timeofday,
		component, graph_anchors, route)
	local radius = commute_radius()
	local candidates = nearby_anchors(home, 7, radius, 512,
		route_graph_persistent_batch_limit(), route_graph_persistent_radius())
	local has_typed_match = false
	for _, entry in ipairs(candidates) do
		local anchor = entry.anchor
		if anchor.workplace_kind == workplace_kind and
				anchor_in_route_component(anchor, component) then
			has_typed_match = true
			break
		end
	end
	local considered = 0
	for _, entry in ipairs(candidates) do
		local anchor = entry.anchor
		local leg
		if anchor_in_route_component(anchor, component) and
				(has_typed_match and anchor.workplace_kind == workplace_kind or
				not has_typed_match and anchor.workplace_kind == nil) and
				venue_is_open(anchor, day, timeofday) and considered < 16 then
			considered = considered + 1
			if freeminer_earth_mobs.check_site(anchor, "") then
				local goal_routes = anchor_route_ids(anchor)
				leg = next_workplace_leg(origin, anchor.pos, home, component,
					graph_anchors, goal_routes, route.failed_workplace_legs)
				if leg then route.workplace_goal_routes = goal_routes end
			end
		end
		if leg then
			return entry, leg
		end
	end
end

local function remember_failed_leg(route, field, pos, expires)
	if type(pos) ~= "table" then return end
	local failed = route[field] or {}
	route[field] = failed
	local key = position_key(pos)
	if failed[key] then
		failed[key] = expires
		return
	end
	local count, oldest_key, oldest_expiry = 0, nil, nil
	for failed_key, failed_expiry in pairs(failed) do
		count = count + 1
		if not oldest_expiry or failed_expiry < oldest_expiry then
			oldest_key, oldest_expiry = failed_key, failed_expiry
		end
	end
	if count >= 16 and oldest_key then failed[oldest_key] = nil end
	failed[key] = expires
end

local function remember_failed_workplace_leg(route, pos, expires)
	remember_failed_leg(route, "failed_workplace_legs", pos, expires)
end

local function remember_failed_home_leg(route, pos, expires)
	remember_failed_leg(route, "failed_home_legs", pos, expires)
end


return {
	route_is_compatible = route_is_compatible,
	route_component_for = route_component_for,
	venue_is_open = venue_is_open,
	market_seller_at = market_seller_at,
	market_trading = market_trading,
	nearby_market = nearby_market,
	nearby_open_parks = nearby_open_parks,
	nearby_workplaces = nearby_workplaces,
	work_shift_preference = work_shift_preference,
	work_shift_for = work_shift_for,
	citizen_workplace_kind = citizen_workplace_kind,
	route_target = route_target,
	commute_radius = commute_radius,
	anchor_in_route_component = anchor_in_route_component,
	anchor_route_ids = anchor_route_ids,
	next_workplace_leg = next_workplace_leg,
	find_workplace = find_workplace,
	remember_failed_workplace_leg = remember_failed_workplace_leg,
	remember_failed_home_leg = remember_failed_home_leg,
}
end
