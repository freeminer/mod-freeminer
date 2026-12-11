local route_graph = {}
local MAX_ANCHOR_ROUTES = 64
local MAX_GRAPH_LINKS = 65536
local MAX_CACHED_ANCHOR_SCAN = 16384
local ANCHOR_DISTANCE_BANDS = 8
local ANCHOR_DISTANCE_BAND_SIZE = 128
local route_anchor_cache = setmetatable({}, {__mode="k"})
local route_distance_cache = setmetatable({}, {__mode="k"})
local route_layer_conflict_cache = setmetatable({}, {__mode="k"})

local function conflicting_route_layers(street_anchors)
	local cached = route_layer_conflict_cache[street_anchors]
	if cached then return cached end
	local layers, conflicts = {}, {}
	for index = 1, math.min(#street_anchors, 4096) do
		local anchor = street_anchors[index].anchor
		local layer = anchor.route_layer
		if type(layer) == "number" and layer == math.floor(layer) and
				layer >= -5 and layer <= 5 then
			local connected = anchor.connected_routes or
				(anchor.route_id and {anchor.route_id}) or {}
			for _, route_id in ipairs(connected) do
				if layers[route_id] == nil then
					layers[route_id] = layer
				elseif layers[route_id] ~= layer then
					conflicts[route_id] = true
				end
			end
		end
	end
	route_layer_conflict_cache[street_anchors] = conflicts
	return conflicts
end

local function route_anchors_for(street_anchors)
	local cached = route_anchor_cache[street_anchors]
	if cached then return cached end
	local routes, link_count, node_layers = {}, 0, {}
	local layer_conflicts = conflicting_route_layers(street_anchors)
	for index = 1, math.min(#street_anchors, 4096) do
		if link_count >= MAX_GRAPH_LINKS then break end
		local entry = street_anchors[index]
		local anchor = entry.anchor
		local connected = anchor.connected_routes or
			(anchor.route_id and {anchor.route_id}) or {}
		local unique, junction = {}, {}
		for _, route_id in ipairs(connected) do
			if type(route_id) == "string" and not layer_conflicts[route_id] and
					not unique[route_id] and
					#junction < MAX_ANCHOR_ROUTES and
					link_count + #junction < MAX_GRAPH_LINKS then
				unique[route_id] = true
				junction[#junction + 1] = route_id
			end
		end
		local attachable = {}
		for _, route_id in ipairs(junction) do
			local attached = routes[route_id]
			if (not attached or #attached < 512) and
					link_count + #attachable < MAX_GRAPH_LINKS then
				attachable[#attachable + 1] = route_id
			end
		end
		if type(anchor.source_node_id) == "string" and
				type(anchor.route_layer) == "number" and
				anchor.route_layer == math.floor(anchor.route_layer) and
				anchor.route_layer >= -5 and anchor.route_layer <= 5 and
				#junction > 0 then
			local layers = node_layers[anchor.source_node_id]
			if not layers then
				layers = {}
				node_layers[anchor.source_node_id] = layers
			end
			layers[#layers + 1] = {entry=entry, layer=anchor.route_layer,
				routes=junction}
		end
		if #attachable > 1 then
			local link = {routes=attachable, entry=entry}
			for _, route_id in ipairs(attachable) do
				local attached = routes[route_id]
				if not attached then
					attached = {}
					routes[route_id] = attached
				end
				if #attached < 512 then
					attached[#attached + 1] = link
					link_count = link_count + 1
				end
			end
		end
	end
	-- Treat a shared OSM node on different layers as a connector only when the
	-- generated standing positions meet at the same X/Z and at most one node apart.
	-- Actual waypoint admission still requires a native ground-path check.
	for _, layers in pairs(node_layers) do
		for first = 1, #layers - 1 do
			local a = layers[first]
			local pa = a.entry.anchor.pos
			for second = first + 1, #layers do
				local b = layers[second]
				local pb = b.entry.anchor.pos
				if a.layer ~= b.layer and pa.x == pb.x and pa.z == pb.z and
						math.abs(pa.y - pb.y) <= 1 and link_count < MAX_GRAPH_LINKS then
					local connected, seen = {}, {}
					for _, route_id in ipairs(a.routes) do
						if not seen[route_id] then
							seen[route_id] = true
							connected[#connected + 1] = route_id
						end
					end
					for _, route_id in ipairs(b.routes) do
						if not seen[route_id] and #connected < MAX_ANCHOR_ROUTES then
							seen[route_id] = true
							connected[#connected + 1] = route_id
						end
					end
					if #connected > 1 then
						local link = {routes=connected, entry=a.entry, layer_transition=true}
						for _, route_id in ipairs(connected) do
							local attached = routes[route_id]
							if not attached then
								attached = {}
								routes[route_id] = attached
							end
							if #attached < 512 and link_count < MAX_GRAPH_LINKS then
								attached[#attached + 1] = link
								link_count = link_count + 1
							end
						end
					end
				end
			end
		end
	end
	route_anchor_cache[street_anchors] = routes
	return routes
end

function route_graph.route_distances(street_anchors, goal_route_ids, route_limit)
	if type(street_anchors) ~= "table" or type(goal_route_ids) ~= "table" then
		return nil
	end
	local goals, signature_parts = {}, {}
	for _, route_id in ipairs(goal_route_ids) do
		if type(route_id) == "string" and #route_id > 0 and not goals[route_id] then
			goals[route_id] = true
			signature_parts[#signature_parts + 1] = route_id
		end
	end
	if next(goals) == nil then return nil end
	table.sort(signature_parts)
	local signature = table.concat(signature_parts, "|")
	local cached = route_distance_cache[street_anchors]
	if cached and cached[signature] then return cached[signature] end
	local graph = route_anchors_for(street_anchors)
	route_limit = math.max(1, math.min(math.floor(route_limit or 2048), 4096))
	local distances, queue, expanded = {}, {}, {}
	for route_id in pairs(goals) do
		if graph[route_id] then
			distances[route_id] = 0
			queue[#queue + 1] = route_id
		end
	end
	local head = 1
	while head <= #queue and head <= route_limit do
		local route_id = queue[head]
		head = head + 1
		for _, link in ipairs(graph[route_id] or {}) do
			if not expanded[link] then
				expanded[link] = true
				local distance = distances[route_id] + 1
				for _, connected_id in ipairs(link.routes) do
					if distances[connected_id] == nil and
							#queue < route_limit then
						distances[connected_id] = distance
						queue[#queue + 1] = connected_id
					end
				end
			end
		end
	end
	if not cached then
		cached = {}
		route_distance_cache[street_anchors] = cached
	end
	local cache_count, oldest = 0, nil
	for key in pairs(cached) do
		cache_count = cache_count + 1
		oldest = oldest or key
	end
	if cache_count >= 64 and oldest then cached[oldest] = nil end
	cached[signature] = distances
	return distances
end

function route_graph.collect_cached(local_anchors, batches, source_counts,
		source_key, limit, center, chunk_size, distance_band_size)
	limit = math.max(0, math.min(math.floor(limit or 1024), 4096))
	distance_band_size = math.max(128, math.min(
		math.floor(tonumber(distance_band_size) or ANCHOR_DISTANCE_BAND_SIZE),
		2048))
	local candidates, seen = {}, {}
	if limit == 0 then return candidates end
	local scanned = 0
	local center_pos = center and center.pos or center
	local function distance_squared(anchor)
		if type(center_pos) ~= "table" or type(anchor.pos) ~= "table" then
			return math.huge
		end
		local dx = (anchor.pos.x or 0) - (center_pos.x or 0)
		local dy = (anchor.pos.y or 0) - (center_pos.y or 0)
		local dz = (anchor.pos.z or 0) - (center_pos.z or 0)
		return dx * dx + dy * dy + dz * dz
	end
	local function append(entry)
		if scanned >= MAX_CACHED_ANCHOR_SCAN then return true end
		scanned = scanned + 1
		local anchor = entry and entry.anchor
		if not anchor or anchor.kind ~= 1 or
			(type(anchor.route_id) ~= "string" and
				type(anchor.connected_routes) ~= "table") or
			type(entry.key) ~= "string" or
			source_counts[entry.key] ~= 1 or seen[entry.key] then
			return
		end
		seen[entry.key] = true
		candidates[#candidates + 1] = {
			key=entry.key, anchor=anchor,
			distance=distance_squared(anchor),
		}
	end
	for _, entry in ipairs(local_anchors or {}) do
		if append(entry) then return candidates end
	end
	local batch_keys = {}
	chunk_size = math.max(16, math.floor(tonumber(chunk_size) or 80))
	local function batch_distance_squared(key)
		local x, y, z = key:match("^(-?%d+):(-?%d+):(-?%d+)$")
		if not x or type(center_pos) ~= "table" then return math.huge end
		local minimum = {tonumber(x), tonumber(y), tonumber(z)}
		local center_values = {center_pos.x, center_pos.y, center_pos.z}
		local distance = 0
		for axis = 1, 3 do
			local delta = 0
			if center_values[axis] < minimum[axis] then
				delta = minimum[axis] - center_values[axis]
			elseif center_values[axis] > minimum[axis] + chunk_size then
				delta = center_values[axis] - minimum[axis] - chunk_size
			end
			distance = distance + delta * delta
		end
		return distance
	end
	for key in pairs(batches or {}) do
		batch_keys[#batch_keys + 1] = {key=key, distance=batch_distance_squared(key)}
	end
	table.sort(batch_keys, function(a, b)
		if a.distance ~= b.distance then return a.distance < b.distance end
		return a.key < b.key
	end)
	local processed_batches = {}
	local band_scan_limit = math.ceil(MAX_CACHED_ANCHOR_SCAN / ANCHOR_DISTANCE_BANDS)
	for band = 0, ANCHOR_DISTANCE_BANDS - 1 do
		local minimum = (band * distance_band_size) ^ 2
		local maximum = ((band + 1) * distance_band_size) ^ 2
		local band_scanned = 0
		for _, batch in ipairs(batch_keys) do
			if band_scanned >= band_scan_limit or scanned >= MAX_CACHED_ANCHOR_SCAN then
				break
			end
			if batch.distance >= minimum and batch.distance < maximum then
				processed_batches[batch.key] = true
				for _, anchor in ipairs(batches[batch.key]) do
					band_scanned = band_scanned + 1
					local source = source_key(anchor)
					if append({key=source, anchor=anchor}) then return candidates end
					if band_scanned >= band_scan_limit then break end
				end
			end
		end
	end
	-- Fill unused band budgets with the nearest remaining cached batches.
	for _, batch in ipairs(batch_keys) do
		if not processed_batches[batch.key] then
			for _, anchor in ipairs(batches[batch.key]) do
				local source = source_key(anchor)
				if append({key=source, anchor=anchor}) then return candidates end
			end
			if scanned >= MAX_CACHED_ANCHOR_SCAN then break end
		end
	end
	table.sort(candidates, function(a, b)
		if a.distance ~= b.distance then return a.distance < b.distance end
		return a.key < b.key
	end)
	local result = {}
	local selected, selected_keys = {}, {}
	local band_limit = math.ceil(limit / ANCHOR_DISTANCE_BANDS)
	for band = 0, ANCHOR_DISTANCE_BANDS - 1 do
		if #selected >= limit then break end
		local band_count = 0
		local minimum = (band * distance_band_size) ^ 2
		local maximum = ((band + 1) * distance_band_size) ^ 2
		for _, entry in ipairs(candidates) do
			if band_count >= band_limit or #selected >= limit then break end
			if entry.distance >= minimum and entry.distance < maximum then
				selected[#selected + 1] = entry
				selected_keys[entry.key] = true
				band_count = band_count + 1
			end
		end
	end
	for _, entry in ipairs(candidates) do
		if #selected >= limit then break end
		if not selected_keys[entry.key] then
			selected[#selected + 1] = entry
			selected_keys[entry.key] = true
		end
	end
	table.sort(selected, function(a, b)
		if a.distance ~= b.distance then return a.distance < b.distance end
		return a.key < b.key
	end)
	for index, entry in ipairs(selected) do
		result[index] = {key=entry.key, anchor=entry.anchor}
	end
	return result
end

function route_graph.compute(street_anchors, start_route_id, route_limit)
	if type(start_route_id) ~= "string" then return nil end
	route_limit = math.max(1, math.min(math.floor(route_limit or 512), 4096))
	local layer_conflicts = conflicting_route_layers(street_anchors)
	if layer_conflicts[start_route_id] then return {} end
	local route_anchors = route_anchors_for(street_anchors)
	local routes, queue = {[start_route_id]=true}, {start_route_id}
	local route_count, head, expanded_junctions = 1, 1, {}
	while head <= #queue and route_count < route_limit do
		local route_id = queue[head]
		head = head + 1
		for _, link in ipairs(route_anchors[route_id] or {}) do
			if not expanded_junctions[link] then
				expanded_junctions[link] = true
				for _, linked_id in ipairs(link.routes) do
					if not routes[linked_id] and route_count < route_limit then
						routes[linked_id] = true
						route_count = route_count + 1
						queue[#queue + 1] = linked_id
					end
				end
			end
		end
	end
	return routes
end

return route_graph
