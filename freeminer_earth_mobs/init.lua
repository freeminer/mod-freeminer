-- Earth population policy is isolated from ordinary natural spawning.
local game = core.get_game_info and core.get_game_info() or {}
if game.id ~= "earth" or core.get_mapgen_setting("mg_name") ~= "earth" then return end

local earth_rabbit_scheduler_ready = false
local earth_snow_hare_scheduler_ready = false
local earth_dune_hare_scheduler_ready = false
local earth_desert_fox_scheduler_ready = false
local earth_cliff_goat_scheduler_ready = false
local earth_reed_bird_scheduler_ready = false
local earth_gull_scheduler_ready = false
local earth_reed_fish_scheduler_ready = false
local earth_clownfish_scheduler_ready = false
local earth_sheep_scheduler_ready = false
local earth_cow_scheduler_ready = false
local earth_rat_scheduler_ready = false
local earth_bird_scheduler_ready = false
local earth_async_jobs_enabled = false
local market_trading
local function anchor_export_available()
	local raw_earth = core.get_mapgen_setting("mg_earth")
	if type(raw_earth) ~= "string" or type(core.parse_json) ~= "function" then
		return false
	end
	local ok, earth = pcall(core.parse_json, raw_earth)
	if not ok or type(earth) ~= "table" then return false end
	local projection = earth.projection
	if type(projection) == "table" then projection = projection.type end
	if projection ~= nil and projection ~= "flat" then return false end
	local mode = core.settings:get("arnis.mode")
	return mode == nil or mode == "" or mode == "geo-terrain" or mode == "geo-only"
end
core.register_on_mods_loaded(function()
	if not anchor_export_available() then
		core.log("info", "[freeminer_earth_mobs] mapped wildlife anchors are not " ..
			"available for this Earth projection or Arnis generation mode; generic " ..
			"cow, rabbit, sheep, hare, desert fox, cliff goat, reed bird, gull, fish, rat, and bird spawn rules remain enabled")
		return
	end
	local set_rule_enabled = core.set_native_mob_spawn_rule_enabled
	if type(set_rule_enabled) ~= "function" then
		core.log("error", "[freeminer_earth_mobs] mapped wildlife anchors " ..
			"disabled: native spawn-rule policy API is unavailable")
		return
	end
	for _, entry in ipairs({
		{"freeminer:rat", "street rat", "rat"},
		{"freeminer:rabbit", "pasture rabbit", "rabbit"},
		{"freeminer:snow_hare", "regional snow hare", "snow_hare"},
		{"freeminer:dune_hare", "regional dune hare", "dune_hare"},
		{"freeminer:desert_fox", "regional desert fox", "desert_fox"},
		{"freeminer:cliff_goat", "highland cliff goat", "cliff_goat"},
		{"freeminer:reed_bird", "wetland reed bird", "reed_bird"},
		{"freeminer:gull", "coastal gull", "gull"},
		{"freeminer:reed_fish", "wetland fish", "reed_fish"},
		{"freeminer:clownfish", "coastal clownfish", "clownfish"},
		{"freeminer:sheep", "pasture sheep", "sheep"},
		{"freeminer:cow", "pasture cow", "cow"},
		{"freeminer:bird", "park bird", "bird"},
	}) do
		local call_ok, spawn_rule_disabled, spawn_rule_error = pcall(set_rule_enabled,
			entry[1], false)
		if call_ok and spawn_rule_disabled then
			if entry[3] == "rat" then
				earth_rat_scheduler_ready = true
			elseif entry[3] == "rabbit" then
				earth_rabbit_scheduler_ready = true
			elseif entry[3] == "snow_hare" then
				earth_snow_hare_scheduler_ready = true
			elseif entry[3] == "dune_hare" then
				earth_dune_hare_scheduler_ready = true
			elseif entry[3] == "desert_fox" then
				earth_desert_fox_scheduler_ready = true
			elseif entry[3] == "cliff_goat" then
				earth_cliff_goat_scheduler_ready = true
			elseif entry[3] == "reed_bird" then
				earth_reed_bird_scheduler_ready = true
			elseif entry[3] == "gull" then
				earth_gull_scheduler_ready = true
			elseif entry[3] == "reed_fish" then
				earth_reed_fish_scheduler_ready = true
			elseif entry[3] == "clownfish" then
				earth_clownfish_scheduler_ready = true
			elseif entry[3] == "sheep" then
				earth_sheep_scheduler_ready = true
			elseif entry[3] == "cow" then
				earth_cow_scheduler_ready = true
			else
				earth_bird_scheduler_ready = true
			end
		else
			core.log("error", "[freeminer_earth_mobs] " .. entry[2] ..
				" anchors disabled: cannot disable generic spawn rule: " ..
				tostring(call_ok and spawn_rule_error or spawn_rule_disabled))
		end
	end
end)

if core.get_modpath then
	local mod_path = core.get_modpath("freeminer_earth_mobs")
	if mod_path then
		local async_jobs_path = mod_path .. DIR_DELIM .. "fm_async_jobs.lua"
		if core.register_async_dofile then
			local ok, result = pcall(core.register_async_dofile, async_jobs_path)
			earth_async_jobs_enabled = ok and result ~= false
			if not earth_async_jobs_enabled then
				core.log("warning", "[freeminer_earth_mobs] async route ranking " ..
					"unavailable; using inline ranking: " .. tostring(result))
			end
		end
		dofile(async_jobs_path)
end end

		core.set_gen_notify("custom", nil, {"freeminer:earth_mob_anchors"})

				local function source_key(anchor)
	local key = anchor.kind .. ":" .. anchor.source_type .. ":" .. anchor.source_id
	if anchor.source_type ~= "n" then
		local p = anchor.pos
		key = key .. ":" .. p.x .. ":" .. p.y .. ":" .. p.z
	end
	return key
end

local function validate_batch(batch, minp, maxp)
	if type(batch) ~= "table" or (batch.version ~= 1 and batch.version ~= 2 and
			batch.version ~= 3 and batch.version ~= 4 and batch.version ~= 5) or
			type(batch.anchors) ~= "table" or
#batch.anchors> 256 then return nil end
	for key in pairs(batch.anchors) do
		if type(key) ~= "number" or key % 1 ~= 0 or key < 1 or key > #batch.anchors then
			return nil
		end
	end
	local result, seen = {},
	{
	}
	local function valid_osm_id(value)
		return type(value) == "string" and #value > 0 and #value <= 20 and
			value:match("^%d+$") and
			(#value == 1 or value:sub(1, 1) ~= "0") and
			(#value < 20 or value <= "18446744073709551615")
	end
	for _, anchor in ipairs(batch.anchors) do
		local p = type(anchor) == "table" and anchor.pos
		local latitude, longitude = type(anchor) == "table" and anchor.latitude,
			type(anchor) == "table" and anchor.longitude
		local opening_hours = type(anchor) == "table" and anchor.opening_hours
		local route_id = type(anchor) == "table" and anchor.route_id
		local route_layer = type(anchor) == "table" and anchor.route_layer
		local connected_routes = type(anchor) == "table" and anchor.connected_routes
		local source_node_id = type(anchor) == "table" and anchor.source_node_id
		local workplace_kind = type(anchor) == "table" and anchor.workplace_kind
		if type(p) ~= "table" or type(anchor.kind) ~= "number" or anchor.kind % 1 ~= 0 or
			anchor.kind < 1 or anchor.kind > 9 or type(anchor.source_id) ~= "string" or
#anchor.source_id> 20 or not anchor.source_id : match("^%d+$") or
				(#anchor.source_id > 1 and anchor.source_id:sub(1, 1) == "0") or
				(#anchor.source_id == 20 and anchor.source_id > "18446744073709551615") or
				(anchor.source_type ~= "n" and anchor.source_type ~= "w" and
				 anchor.source_type ~= "r" and anchor.source_type ~= "f") then return nil end
		if (latitude == nil) ~= (longitude == nil) or
				(latitude ~= nil and (type(latitude) ~= "number" or latitude ~= latitude or
					latitude < -90 or latitude > 90 or type(longitude) ~= "number" or
					longitude ~= longitude or longitude < -180 or longitude > 180)) then
			return nil
		end
		if opening_hours ~= nil and
				((anchor.kind ~= 3 and anchor.kind ~= 6 and anchor.kind ~= 7) or
				type(opening_hours) ~= "string" or #opening_hours > 128 or
				opening_hours:find("[^%g ]")) then
			return nil
		end
		if route_id ~= nil and (type(route_id) ~= "string" or
#route_id == 0 or #route_id> 20 or not route_id : match("^%d+$")) then
			return nil
		end
		if route_layer ~= nil and (anchor.kind ~= 1 or
				type(route_layer) ~= "number" or route_layer % 1 ~= 0 or
				route_layer < -5 or route_layer > 5) then
			return nil
		end
		if batch.version >= 3 and anchor.kind == 1 and route_layer == nil then
			return nil
		end
		if source_node_id ~= nil and (anchor.kind ~= 1 or
				not valid_osm_id(source_node_id)) then
			return nil
		end
		if batch.version == 4 and anchor.kind == 1 and source_node_id == nil then
			return nil
		end
		if connected_routes ~= nil then
			if anchor.kind ~= 1 or type(connected_routes) ~= "table" or
#connected_routes == 0 or #connected_routes> 8 then return nil end
			for index in pairs(connected_routes) do
				if type(index) ~= "number" or index % 1 ~= 0 or index < 1 or
						index > #connected_routes then return nil end
			end
			local route_seen = {}
			for _, connected_route in ipairs(connected_routes) do
				if not valid_osm_id(connected_route) or route_seen[connected_route] then
					return nil
				end
				route_seen[connected_route] = true
			end
			if route_id and not route_seen[route_id] then return nil end
		end
		if workplace_kind ~= nil and (anchor.kind ~= 7 or
				type(workplace_kind) ~= "number" or workplace_kind % 1 ~= 0 or
				workplace_kind < 1 or workplace_kind > 9) then
			return nil
		end
		for _, axis in ipairs({"x", "y", "z"}) do
			local n = p[axis]
			if type(n) ~= "number" or n ~= n or n % 1 ~= 0 or
					n < minp[axis] or n > maxp[axis] then return nil end
		end
		local key = source_key(anchor)
		if seen[key] then return nil end
		seen[key] = true
		local checked = {
	kind = anchor.kind, source_type = anchor.source_type, source_id = anchor.source_id,
	pos = {
		x = p.x,
		y = p.y,
		z = p.z
	}}
		if latitude ~= nil then
			checked.latitude, checked.longitude = latitude, longitude
		end
		if opening_hours and (anchor.kind == 3 or anchor.kind == 6 or anchor.kind == 7) then
			checked.opening_hours = opening_hours
		end
		if route_id then checked.route_id = route_id end
		if route_layer ~= nil then checked.route_layer = route_layer end
		if source_node_id ~= nil then checked.source_node_id = source_node_id end
		if connected_routes then
			checked.connected_routes = {}
			for _, connected_route in ipairs(connected_routes) do
				checked.connected_routes[#checked.connected_routes + 1] = connected_route
			end
		end
		if workplace_kind then checked.workplace_kind = workplace_kind end
		result[#result+1] = checked
	end
	return result
end

freeminer_earth_mobs = {
	validate_batch = validate_batch}

-- Hints are not spawn approvals: validate loaded terrain immediately before use.
local MOB_ANCHOR_POSITION_LIMIT = core.get_native_mob_position_limit()
assert(type(MOB_ANCHOR_POSITION_LIMIT) == "number" and MOB_ANCHOR_POSITION_LIMIT > 0,
	"native mob position limit API is unavailable")
local DEFAULT_MOB_COLLISIONBOX = {-0.3, -0.5, -0.3, 0.3, 0.5, 0.3}
local function valid_collisionbox(box)
	if type(box) ~= "table" or #box ~= 6 then return false end
	for i = 1, 6 do
		if type(box[i]) ~= "number" or box[i] ~= box[i] or
				box[i] < -8 or box[i] > 8 then
			return false
		end
	end
	return box[1] <= box[4] and box[2] <= box[5] and box[3] <= box[6]
end

local function collisionbox_for_species(species)
	local definitions = core.registered_native_mobs
	local definition = type(definitions) == "table" and definitions[species]
	local properties = definition and definition.initial_properties
	local box = properties and properties.collisionbox
	if not valid_collisionbox(box) then
		return DEFAULT_MOB_COLLISIONBOX
	end
	return box
end

local function boxes_overlap(a, b)
	return a[1] < b[4] and a[4] > b[1] and a[2] < b[5] and a[5] > b[2] and
			a[3] < b[6] and a[6] > b[3]
end

function freeminer_earth_mobs.check_site(anchor, actor, species, spawn_pos)
	if type(anchor) ~= "table" or type(anchor.pos) ~= "table" or type(actor) ~= "string" then
		return false, "invalid anchor"
	end
	local p = anchor.pos
	for _, axis in ipairs({"x", "y", "z"}) do
		if type(p[axis]) ~= "number" or p[axis] ~= p[axis] or p[axis] % 1 ~= 0 or
			p[axis] < -MOB_ANCHOR_POSITION_LIMIT or
			p[axis] > MOB_ANCHOR_POSITION_LIMIT then return false, "outside mob range" end
	end
	if p.y <= -MOB_ANCHOR_POSITION_LIMIT or p.y >= MOB_ANCHOR_POSITION_LIMIT then
		return false, "outside mob range"
	end
	local box = collisionbox_for_species(species)
	local position = spawn_pos or p
	if type(position) ~= "table" then return false, "invalid position" end
	for _, axis in ipairs({"x", "y", "z"}) do
		local value = position[axis]
		if type(value) ~= "number" or value ~= value or value == math.huge or
				value == -math.huge or value < -MOB_ANCHOR_POSITION_LIMIT or
				value > MOB_ANCHOR_POSITION_LIMIT then
			return false, "outside mob range"
		end
	end
	local node_pos = {x=math.floor(position.x + 0.5),
		y=math.floor(position.y + 0.5), z=math.floor(position.z + 0.5)}
	if node_pos.x < -MOB_ANCHOR_POSITION_LIMIT or
			node_pos.x > MOB_ANCHOR_POSITION_LIMIT or
			node_pos.y <= -MOB_ANCHOR_POSITION_LIMIT or
			node_pos.y >= MOB_ANCHOR_POSITION_LIMIT or
			node_pos.z < -MOB_ANCHOR_POSITION_LIMIT or
			node_pos.z > MOB_ANCHOR_POSITION_LIMIT then
		return false, "outside mob range"
	end
	local min_cell = {x=math.floor(position.x + box[1] + 0.5),
		y=math.floor(position.y + box[2] + 0.5),
		z=math.floor(position.z + box[3] + 0.5)}
	local max_cell = {x=math.floor(position.x + box[4] + 0.5),
		y=math.floor(position.y + box[5] + 0.5),
		z=math.floor(position.z + box[6] + 0.5)}
	if min_cell.x < -MOB_ANCHOR_POSITION_LIMIT or
			max_cell.x > MOB_ANCHOR_POSITION_LIMIT or
			min_cell.y <= -MOB_ANCHOR_POSITION_LIMIT or
			max_cell.y >= MOB_ANCHOR_POSITION_LIMIT or
			min_cell.z < -MOB_ANCHOR_POSITION_LIMIT or
			max_cell.z > MOB_ANCHOR_POSITION_LIMIT then
		return false, "outside mob range"
	end
	if max_cell.x - min_cell.x > 15 or max_cell.y - min_cell.y > 15 or
			max_cell.z - min_cell.z > 15 then
		return false, "collisionbox exceeds native spawn extent"
	end
	local cell_count = (max_cell.x - min_cell.x + 1) *
		(max_cell.y - min_cell.y + 1) * (max_cell.z - min_cell.z + 1)
	if cell_count < 1 or cell_count > 256 then
		return false, "collisionbox probe exceeds cell budget"
	end
	local candidate_box = {position.x + box[1], position.y + box[2],
		position.z + box[3], position.x + box[4], position.y + box[5],
		position.z + box[6]}
	local node_box = {-0.5, -0.5, -0.5, 0.5, 0.5, 0.5}
	for x = min_cell.x, max_cell.x do
		for y = min_cell.y, max_cell.y do
			for z = min_cell.z, max_cell.z do
				local cell = {x=x, y=y, z=z}
				local local_box = {candidate_box[1] - x, candidate_box[2] - y,
					candidate_box[3] - z, candidate_box[4] - x,
					candidate_box[5] - y, candidate_box[6] - z}
				if boxes_overlap(local_box, node_box) then
					local node = core.get_node_or_nil(cell)
					local def = node and core.registered_nodes[node.name]
					if not def or node.name == "ignore" then return false, "unloaded" end
					if core.is_protected(cell, actor) then return false, "protected" end
					if (def.damage_per_second or 0) > 0 or
							(def.liquidtype and def.liquidtype ~= "none") then
						return false, "hazard"
					end
					if def.walkable then
						for _, part in ipairs(core.get_node_boxes("collision_box", cell, node)) do
							if boxes_overlap(local_box, part) then
								return false, "obstructed"
							end
						end
					end
				end
			end
		end
	end
	local function foot_supported(x, z, bottom)
		local node_x, node_z = math.floor(x + 0.5), math.floor(z + 0.5)
		local center_y = math.floor(bottom + 0.5)
		local sample_y = bottom - 0.02
		local unknown = false
		for dy = -1, 1 do
			local support_pos = {x=node_x, y=center_y + dy, z=node_z}
			local support_node = core.get_node_or_nil(support_pos)
			local support_def = support_node and core.registered_nodes[support_node.name]
			if not support_def or support_node.name == "ignore" then
				unknown = true
			else
				local local_x, local_y, local_z = x - node_x,
					sample_y - support_pos.y, z - node_z
				if support_def.walkable and (support_def.damage_per_second or 0) <= 0 and
						(not support_def.liquidtype or support_def.liquidtype == "none") then
					for _, part in ipairs(core.get_node_boxes("collision_box", support_pos,
							support_node)) do
						if local_x >= part[1] and local_x <= part[4] and
								local_z >= part[3] and local_z <= part[6] and
								local_y >= part[5] - 0.08 and local_y <= part[5] + 0.08 then
							if core.is_protected(support_pos, actor) then
								return false, "protected"
							end
							return true
						end
					end
				end
			end
		end
		return false, unknown and "unloaded" or "no support"
	end
	local margin = 0.02
	local bottom = position.y + box[2]
	for _, x in ipairs({position.x + box[1] + margin,
			position.x + box[4] - margin}) do
		for _, z in ipairs({position.z + box[3] + margin,
				position.z + box[6] - margin}) do
			local supported, reason = foot_supported(x, z, bottom)
			if not supported then return false, reason end
		end
	end
	-- Reject only actual physical overlap. Nonphysical drops and nearby objects
	-- outside this species' collision box must not suppress an otherwise valid site.
	local radius = math.max(math.abs(box[1]), math.abs(box[3]),
		math.abs(box[4]), math.abs(box[6])) + 8.1
	local candidate_box = {
	position.x + box[1], position.y + box[2], position.z + box[3], position.x + box[4],
			position.y + box[5], position.z + box[6]}
	for _, object in ipairs(core.get_objects_inside_radius(position, radius)) do
		local object_pos = object:get_pos()
		local properties
		if object_pos then
			properties = type(object.get_properties) == "function" and object:get_properties() or
					{physical=true, collisionbox=DEFAULT_MOB_COLLISIONBOX}
		end
		if properties and properties.physical then
			local object_box = properties.collisionbox or DEFAULT_MOB_COLLISIONBOX
			if not valid_collisionbox(object_box) then object_box = DEFAULT_MOB_COLLISIONBOX end
			local world_box = {
	object_pos.x + object_box[1], object_pos.y + object_box[2],
			object_pos.z + object_box[3], object_pos.x + object_box[4],
			object_pos.y + object_box[5], object_pos.z + object_box[6]}
			if boxes_overlap(candidate_box, world_box) then return false, "occupied" end
		end
	end
	return true
end

local storage = core.get_mod_storage()
local CACHE_INDEX_KEY = "anchor_cache:index"
local CACHE_LIMIT = 512
local MEMORY_CACHE_LIMIT = 256
local EAGER_CACHE_RESTORE_LIMIT = 128
local source_revision = core.settings:get("fm_earth_mob_source_revision") or "3"
local function setting_fingerprint(value)
	local digest
	if type(core.sha256) == "function" then
		digest = core.sha256(value)
	else
		local hash = 2166136261
		for i = 1, #value do
			hash = (hash * 65599 + value:byte(i)) % 4294967296
		end
		digest = string.format("%08x", hash)
	end
	return tostring(#value) .. ":" .. digest
end
local function setting_value(name)
	return core.settings:get(name) or ""
end
local cache_identity = table.concat({"earth-anchor-cache-v9",
		"source=" .. setting_fingerprint(source_revision),
		"earth=" .. setting_fingerprint(core.get_mapgen_setting("mg_earth") or ""),
		"chunksize=" .. setting_fingerprint(core.get_mapgen_setting("chunksize") or ""),
		"seed=" .. setting_fingerprint(core.get_mapgen_setting("seed") or ""),
		"scale=" .. setting_fingerprint(setting_value("arnis.scale")),
		"height_multiplier=" .. setting_fingerprint(setting_value("arnis.height_multiplier")),
		"latitude=" .. setting_fingerprint(setting_value("arnis.celestial_latitude_degrees")),
		"ground_level=" .. setting_fingerprint(setting_value("arnis.ground_level")),
		"rotation=" .. setting_fingerprint(setting_value("arnis.rotation")),
		"min_y=" .. setting_fingerprint(setting_value("arnis.min_y")),
		"max_y=" .. setting_fingerprint(setting_value("arnis.max_y")),
		"path=" .. setting_fingerprint(setting_value("arnis.path")),
		"file=" .. setting_fingerprint(setting_value("arnis.file")),
		"world_name=" .. setting_fingerprint(setting_value("arnis.world_name")),
		"mode=" .. setting_fingerprint(setting_value("arnis.mode")),
		"projection=" .. setting_fingerprint(setting_value("arnis.projection")),
		"road_detail=" .. setting_fingerprint(setting_value("arnis.road_detail")),
		"terrain=" .. setting_fingerprint(setting_value("arnis.terrain")),
		"body=" .. setting_fingerprint(setting_value("arnis.body")),
		"vanilla_height=" .. setting_fingerprint(setting_value("arnis.vanilla_height")),
		"use_3d=" .. setting_fingerprint(setting_value("arnis.use_3d"))}, "\n")
local spawn_elapsed = 0
local mob_route_cache = {}
local mob_route_batch_cache = {}
local function cancel_route_request(entry)
	if type(entry) == "table" and type(entry.request) == "number" and
			type(core.native_mob_cancel_ground_path_costs) == "function" then
		pcall(core.native_mob_cancel_ground_path_costs, entry.request)
	end
end
local function native_mob_route_costs(origin, targets, first_reachable)
	local function result_for_call(costs)
		if not first_reachable then return costs end
		for index = 1, #targets do
			local cost = costs[index]
			if cost == nil then return nil end
			if cost >= 0 then return index end
		end
		return false
	end
	if first_reachable and #targets > 16 then
		for first = 1, #targets, 16 do
			local batch = {}
			local last = math.min(#targets, first + 15)
			for index = first, last do
				batch[#batch + 1] = targets[index]
			end
			local selected = native_mob_route_costs(origin, batch, true)
			if selected == nil then return nil end
			if selected ~= false then return first + selected - 1 end
		end
		return false
	end
	if type(core.native_mob_ground_path_costs) ~= "function" then
		if type(core.native_mob_has_ground_path) ~= "function" then return nil end
		local costs = {}
		for index, target in ipairs(targets) do
			local reachable, length =
					core.native_mob_has_ground_path(origin, target, 1, 2)
			costs[index] = reachable and length or -1
		end
		return result_for_call(costs)
	end
	local key_parts = {math.floor(origin.x + 0.5), math.floor(origin.y + 0.5),
		math.floor(origin.z + 0.5)}
	for _, target in ipairs(targets) do
		key_parts[#key_parts + 1] = math.floor(target.x + 0.5)
		key_parts[#key_parts + 1] = math.floor(target.y + 0.5)
		key_parts[#key_parts + 1] = math.floor(target.z + 0.5)
	end
	local key = table.concat(key_parts, ":")
	local now = core.get_us_time() / 1000000
	local entry = mob_route_batch_cache[key]
	if entry and entry.expires > now then
		if entry.complete then return result_for_call(entry.costs) end
		local raw_costs, status = core.native_mob_ground_path_costs(entry.request)
		if not raw_costs then
			if status == "pending" then return nil end
			mob_route_batch_cache[key] = nil
			if status == "failed" then return nil end
		elseif type(raw_costs) ~= "table" or
				#raw_costs ~= #entry.pending_indices then
			mob_route_batch_cache[key] = nil
			return nil
		else
			local unresolved, query_targets = {}, {}
			for offset, target_index in ipairs(entry.pending_indices) do
				local cost = rawget(raw_costs, offset)
				if type(cost) ~= "number" or cost ~= cost or cost % 1 ~= 0 or
						cost < -2 or cost > 8192 or
						(cost >= 0 and cost % 2 ~= 0) then
					mob_route_batch_cache[key] = nil
					return nil
				end
				if cost == -2 then
					unresolved[#unresolved + 1] = target_index
					query_targets[#query_targets + 1] = entry.targets[target_index]
				else
					entry.costs[target_index] = cost == -1 and -1 or cost / 2
				end
			end
			if #unresolved == 0 then
				entry.complete = true
				entry.request = nil
				entry.pending_indices = nil
				return result_for_call(entry.costs)
			end
			local request = core.native_mob_ground_path_costs(origin,
				query_targets, 1, 2)
			if type(request) ~= "number" then
				mob_route_batch_cache[key] = nil
				return nil
			end
			entry.request = request
			entry.pending_indices = unresolved
			return nil
		end
	elseif entry then
		cancel_route_request(entry)
		mob_route_batch_cache[key] = nil
	end
	local count = 0
	for cached_key, cached in pairs(mob_route_batch_cache) do
		if cached.expires <= now then
			cancel_route_request(cached)
			mob_route_batch_cache[cached_key] = nil
		else
			count = count + 1
		end
	end
	if count >= 128 then
		local evict_key, evict_expiry
		for cached_key, cached in pairs(mob_route_batch_cache) do
			if not cached.request and
					(not evict_expiry or cached.expires < evict_expiry) then
				evict_key, evict_expiry = cached_key, cached.expires
			end
		end
		if not evict_key then return nil end
		mob_route_batch_cache[evict_key] = nil
	end
	local request = core.native_mob_ground_path_costs(origin, targets, 1, 2)
	if type(request) ~= "number" then return nil end
	local pending_indices = {}
	for index = 1, #targets do
		pending_indices[index] = index
	end
	mob_route_batch_cache[key] = {request=request, expires=now + 30,
		targets=targets, pending_indices=pending_indices, costs={}}
	return nil
end
local function native_mob_route_ready(origin, target)
	if type(core.native_mob_ground_path_costs) ~= "function" then
		return core.native_mob_has_ground_path and
				core.native_mob_has_ground_path(origin, target, 1, 2) or false
	end
	local key = table.concat({math.floor(origin.x + 0.5), math.floor(origin.y + 0.5),
		math.floor(origin.z + 0.5), math.floor(target.x + 0.5),
		math.floor(target.y + 0.5), math.floor(target.z + 0.5)}, ":")
	local now = core.get_us_time() / 1000000
	local entry = mob_route_cache[key]
	if entry and entry.expires > now then
		if entry.reachable ~= nil then return entry.reachable end
		local costs, status = core.native_mob_ground_path_costs(entry.request)
		if costs then
			entry.reachable = type(costs[1]) == "number" and costs[1] >= 0
			entry.request = nil
			return entry.reachable
		end
		if status == "pending" then return false end
		mob_route_cache[key] = nil
		if status == "failed" then return false end
	elseif entry then
		cancel_route_request(entry)
		mob_route_cache[key] = nil
	end
	local count = 0
	for cached_key, cached in pairs(mob_route_cache) do
		if cached.expires <= now then
			cancel_route_request(cached)
			mob_route_cache[cached_key] = nil
		else
			count = count + 1
		end
	end
	if count >= 512 then
		local evict_key, evict_expiry
		for cached_key, cached in pairs(mob_route_cache) do
			if not cached.request and
					(not evict_expiry or cached.expires < evict_expiry) then
				evict_key, evict_expiry = cached_key, cached.expires
			end
		end
		if not evict_key then return false end
		mob_route_cache[evict_key] = nil
	end
	local request = core.native_mob_ground_path_costs(origin, {target}, 1, 2)
	if type(request) ~= "number" then return false end
	mob_route_cache[key] = {request=request, expires=now + 30}
	return false
end
local storage_delete_elapsed = 0
local player_cursor = 0
local POPULATION_RADIUS = 64
local ROUTE_GRAPH_RADIUS = 256
local DEFAULT_ROUTE_GRAPH_PERSISTENT_RADIUS = 1024
local ROUTE_GRAPH_LOCAL_ANCHOR_LIMIT = 512
local ROUTE_GRAPH_BATCH_LIMIT = 64
local MAX_ROUTE_ACTORS = 64
local WILDLIFE_MARKER_RETRY_SECONDS = 30
local function bounded_integer_setting(name, default_value, minimum, maximum)
	local value = tonumber(core.settings:get(name))
	if type(value) ~= "number" or value ~= value or value == math.huge or
			value == -math.huge then
		value = default_value
	end
	return math.max(minimum, math.min(maximum, math.floor(value)))
end
local function bounded_count_setting(name, default_value, maximum)
	return bounded_integer_setting(name, default_value, 0, maximum)
end
local function route_graph_anchor_limit()
	return bounded_integer_setting("fm_earth_mob_route_graph_anchor_limit",
		2048, 512, 4096)
end
local function route_graph_route_limit()
	return math.min(2048, math.max(512,
		math.floor(route_graph_anchor_limit() / 2)))
end
local function route_graph_persistent_batch_limit()
	return bounded_integer_setting("fm_earth_mob_route_graph_batch_limit",
		128, 16, 256)
end
local function route_graph_persistent_radius()
	return bounded_integer_setting("fm_earth_mob_route_graph_search_radius",
		DEFAULT_ROUTE_GRAPH_PERSISTENT_RADIUS, 256, 4096)
end
local route_actors = {}
local route_actor_count = 0
function freeminer_earth_mobs.release_route_actor(object, route)
	local query = route and route.indoor_rest_route_query
	if query and type(query.request) == "number" and
			type(core.native_mob_cancel_ground_path_costs) == "function" then
		pcall(core.native_mob_cancel_ground_path_costs, query.request)
	end
	if route then route.indoor_rest_route_query = nil end
	if object and route_actors[object] == route then
		route_actors[object] = nil
		route_actor_count = math.max(0, route_actor_count - 1)
	end
end
local citizen_death_retry_elapsed = 0
local find_citizen_record_by_home
local route_rank_cache = {}
local route_rank_pending = {}
local route_graph_cache = {}
local next_route_rank = 0
local MAX_ROUTE_RANK_PENDING = 32
local MAX_WEEKEND_VENUES = 64
local anchor_rebuild_batch
local anchor_rebuild_restore_checked = false
local background_rebuild_elapsed = 0
local BACKGROUND_REBUILD_INTERVAL = 30
local MAX_ADMIN_ANCHOR_REBUILD_CHUNKS = 256
local MAX_WEEKEND_SEATS = 16
local weekend_seat_cache = {}
local function position_key(pos)
	return pos.x .. ":" .. pos.y .. ":" .. pos.z
end

local function write_spawn_record(key, value)
	local ok, matches = pcall(function()
		storage:set_string(key, value)
		return storage:get_string(key) == value
	end)
	return ok and matches == true
end

local function read_spawn_record(key)
	local ok, value = pcall(storage.get_string, storage, key)
	if not ok or type(value) ~= "string" then return nil end
	return value
end

local function local_calendar(longitude)
	local day = core.get_day_count and core.get_day_count() or 0
	local timeofday = core.get_timeofday and core.get_timeofday() or 0.5
	if type(longitude) ~= "number" or longitude ~= longitude or
			longitude < -180 or longitude > 180 or
			not core.settings:get_bool("fm_earth_mob_local_solar_time", true) then
		return day, timeofday
	end
	local reference = tonumber(core.settings:get("fm_earth_mob_clock_longitude")) or 0
	if reference ~= reference or reference < -180 or reference > 180 then reference = 0 end
	local longitude_delta = (longitude - reference + 180) % 360 - 180
	local shifted = timeofday + longitude_delta / 360
	local day_offset = math.floor(shifted)
	return day + day_offset, shifted - day_offset
end

local function schedule_state(position, longitude)
	if not core.settings:get_bool("fm_earth_mob_schedule", true) then
		return "day", 9
	end
	if position and core.settings:get_bool("fm_earth_mob_rain_shelter", true) then
		local get_rain = rawget(_G, "get_rain")
		if type(get_rain) == "function" then
			local ok, intensity = pcall(get_rain, position, false)
			local threshold = tonumber(core.settings:get("fm_earth_mob_rain_threshold"))
			if type(threshold) ~= "number" or threshold ~= threshold or
					threshold == math.huge or threshold == -math.huge then
				threshold = 0.6
			end
			threshold = math.max(0, math.min(1, threshold))
			if ok and type(intensity) == "number" and intensity == intensity and
					intensity >= threshold then
				return "home", 0, true
			end
		end
	end
	local day_count, timeofday = local_calendar(longitude)
	local weekday_origin = bounded_integer_setting(
		"fm_earth_mob_weekday_origin", 0, 0, 6)
	local day = (day_count + weekday_origin) % 7
	local weekend_mask = bounded_integer_setting(
		"fm_earth_mob_weekend_mask", 65, 0, 127)
	local weekend = math.floor(weekend_mask / (2 ^ day)) % 2 == 1
	local start_time, end_time = weekend and 0.333 or 0.25, weekend and 0.708 or 0.75
	if timeofday < start_time or timeofday >= end_time then return "home", 0 end
	return weekend and "weekend" or "day", weekend and 6 or 9
end

local function work_start_time(route, day)
	if route.work_start_day ~= day then
		local hash = (day + 1) % 2147483647
		for i = 1, #route.home_key do
			hash = (hash * 131 + route.home_key:byte(i)) % 2147483647
		end
		local stagger_minutes = bounded_integer_setting(
			"fm_earth_mob_commute_stagger_minutes", 20, 0, 120)
		route.work_start_day = day
		route.work_start_delay = stagger_minutes > 0 and
			(hash % (stagger_minutes * 60 + 1)) / 86400 or 0
	end
	return 0.333333 + route.work_start_delay
end

local function resident_friend(route)
	local friend_key = read_spawn_record("friend:" .. route.home_key)
	if type(friend_key) ~= "string" or #friend_key == 0 or #friend_key > 128 or
			friend_key == route.home_key then return nil end
	if read_spawn_record("friend:" .. friend_key) == route.home_key then
		return friend_key
	end
	return nil
end

local function weekend_visit_open(route, day, timeofday)
	if route.weekend_visit_day ~= day then
		local friend_key = resident_friend(route)
		local hash = ((day + 1) * 131) % 2147483647
		local group_key
		if friend_key then
			group_key = route.home_key < friend_key and
				route.home_key .. "|" .. friend_key or friend_key .. "|" .. route.home_key
		else
			local home_hash = 0
			for i = 1, #route.home_key do
				home_hash = (home_hash * 131 + route.home_key:byte(i)) % 2147483647
			end
			-- Homes on a mapped street segment form four stable outing cohorts.
			group_key = route.home_route_id or route.home_key
			hash = (hash + home_hash % 4) % 2147483647
		end
		for i = 1, #group_key do
			hash = (hash * 131 + group_key:byte(i)) % 2147483647
		end
		route.weekend_visit_day = day
		-- Spread cohort visits across the configured weekend window.
		route.weekend_visit_start = 0.375 + (hash % 121) / 1440
		route.weekend_visit_end = route.weekend_visit_start + 0.125
	end
	return timeofday >= route.weekend_visit_start and timeofday < route.weekend_visit_end
end

local function market_visit_open(route, day, timeofday)
	if route.market_visit_day ~= day then
		local hash = ((day + 1) * 131) % 2147483647
		local group_key = route.home_route_id or route.home_key
		for i = 1, #route.home_key do
			hash = (hash * 131 + route.home_key:byte(i)) % 2147483647
		end
		for i = 1, #group_key do
			hash = (hash * 131 + group_key:byte(i)) % 2147483647
		end
		route.market_visit_day = day
		-- Spread shoppers across 08:00-10:45, before the lunch window starts.
		route.market_visit_start = 0.333333 + (hash % 61) / 1440
		route.market_visit_end = route.market_visit_start + 105 / 1440
	end
	return timeofday >= route.market_visit_start and
		timeofday < route.market_visit_end
end

local function make_resident_friends(first, second)
	if type(first) ~= "string" or type(second) ~= "string" or
			#first == 0 or #second == 0 or #first > 128 or #second > 128 or
			first == second then return false end
	local first_key, second_key = "friend:" .. first, "friend:" .. second
	local old_first, old_second = read_spawn_record(first_key), read_spawn_record(second_key)
	if old_first == nil or old_second == nil then return false end
	if old_first == second and old_second == first then return true end
	if (old_first and old_first ~= "" and old_first ~= second) or
			(old_second and old_second ~= "" and old_second ~= first) then return false end
	if not write_spawn_record(first_key, second) then return false end
	if not write_spawn_record(second_key, first) then
		write_spawn_record(first_key, old_first or "")
		return false
	end
	return true
end

local function weekend_seats(day)
	local bucket = math.floor(day) % 2
	local cached = weekend_seat_cache[bucket]
	if cached and cached.day == day then return cached end
	local state = {
	version = 1, day = day, venues = {}}
	local raw = storage:get_string("weekend_seats:" .. bucket)
	if raw ~= "" then
		if #raw > 131072 then return nil end
		local ok, saved = pcall(core.deserialize, raw, true)
		if not ok or type(saved) ~= "table" or saved.version ~= 1 or
				type(saved.day) ~= "number" or saved.day % 1 ~= 0 or
				type(saved.venues) ~= "table" then return nil end
		if saved.day == day then
			local venue_count = 0
			for venue_key, homes in pairs(saved.venues) do
				venue_count = venue_count + 1
				if venue_count > MAX_WEEKEND_VENUES or type(venue_key) ~= "string" or
#venue_key> 128 or type(homes) ~= "table" then return nil end
				local seat_count, seen = 0, {}
				for index, home_key in pairs(homes) do
					seat_count = seat_count + 1
					if type(index) ~= "number" or index % 1 ~= 0 or index < 1 or
							index > MAX_WEEKEND_SEATS or seat_count > MAX_WEEKEND_SEATS or
						type(home_key) ~= "string" or
#home_key> 128 or seen[home_key] then return nil end
					seen[home_key] = true
				end
				for index = 1, seat_count do
					if type(homes[index]) ~= "string" then return nil end
				end
				state.venues[venue_key] = homes
			end
		end
	end
	weekend_seat_cache[bucket] = state
	return state
end

local function weekend_seat_count(venue_key, day)
	local state = weekend_seats(day)
	if not state then return nil end
	local homes, count = {}, 0
	for _, home_key in ipairs(state.venues[venue_key] or {}) do
		homes[home_key] = true
	end
	for _, route in pairs(route_actors) do
		if route.weekend_venue_key == venue_key and route.weekend_venue_day == day then
			homes[route.home_key] = true
		end
	end
	for _ in pairs(homes) do count = count + 1 end
	return count
end

local function change_weekend_seat(venue_key, home_key, day, reserve)
	if type(venue_key) ~= "string" or #venue_key > 128 or
			type(home_key) ~= "string" or #home_key > 128 then return false end
	local state = weekend_seats(day)
	if not state then return false end
	local old_venues = {}
	for key, entries in pairs(state.venues) do old_venues[key] = table.copy(entries) end
	local venues = state.venues
	local homes = venues[venue_key] or {}
	local present = false
	for i, key in ipairs(homes) do
		if key == home_key then present = i; break end
	end
	if reserve then
		if present then return true end
		if #homes >= MAX_WEEKEND_SEATS then return false end
		local venue_count = 0
		for _ in pairs(venues) do venue_count = venue_count + 1 end
		if not venues[venue_key] and venue_count >= MAX_WEEKEND_VENUES then return false end
		for key, entries in pairs(venues) do
			if key ~= venue_key then
				for index = #entries, 1, -1 do
					if entries[index] == home_key then table.remove(entries, index) end
				end
				if #entries == 0 then venues[key] = nil end
			end
		end
		homes[#homes + 1] = home_key
		venues[venue_key] = homes
	elseif present then
		table.remove(homes, present)
		if #homes == 0 then venues[venue_key] = nil end
	else
		return true
	end
	local encoded = core.serialize(state)
	if type(encoded) ~= "string" or #encoded > 131072 then
		state.venues = old_venues
		return false
	end
	local ok = pcall(storage.set_string, storage, "weekend_seats:" .. (math.floor(day) % 2), encoded)
	if not ok then
		state.venues = old_venues
		return false
	end
	return true
end

local function same_pos(a, b)
	return a and b and a.x == b.x and a.y == b.y and a.z == b.z
end

local meal_stock

local function meal_hunger_limit(setting, fallback)
	local value = tonumber(core.settings:get(setting))
	if type(value) ~= "number" or value ~= value or value == math.huge or
			value == -math.huge then
		return fallback
	end
	return math.max(0, math.min(100, math.floor(value)))
end

local function maybe_feed_ambient_meal(object, route, pos)
	local info = (core.get_native_mob_identity or core.get_native_mob_info)(object)
	if not info or info.name ~= "freeminer:npc" or type(info.guid) ~= "string" or
#info.guid == 0 then return end
	local pending_key = "meal_pending:" .. route.home_key
	local pending_raw = storage:get_string(pending_key)
	local function valid_venue_key(key)
		return type(key) == "string" and #key > 0 and #key <= 128 and
				key:match("^[%d:nwrf]+$") ~= nil
	end
	local function release_meal_seat(pending)
		if pending.slot ~= "lunch" then return true end
		local venue_key = pending.venue_key
		if not venue_key and not pending.early_meal and route.meal_venue_key and
				not route.meal_venue_key:match("^home:") then
			venue_key = route.meal_venue_key
		end
		if not venue_key then return true end
		if not valid_venue_key(venue_key) then return false end
		return change_weekend_seat("lunch:" .. venue_key, route.home_key,
			pending.day, false)
	end
	local function commit_meal(day, slot)
		local meal_key = "meal:" .. route.home_key
		local previous = storage:get_string(meal_key)
		local previous_day, previous_slots = previous:match("^(-?%d+):(.*)$")
		if tonumber(previous_day) == day and type(previous_slots) == "string" and
				previous_slots:find(slot .. ",", 1, true) then
				pcall(storage.set_string, storage, pending_key, "")
				return true
		end
		if tonumber(previous_day) ~= day then previous_slots = "" end
		local ok = pcall(storage.set_string, storage, meal_key,
			tostring(day) .. ":" .. (previous_slots or "") .. slot .. ",")
		if not ok then return false end
		pcall(storage.set_string, storage, pending_key, "")
		return true
	end
	if pending_raw ~= "" then
		if #pending_raw > 2048 then return end
		local ok, pending = pcall(core.deserialize, pending_raw, true)
		if not ok or type(pending) ~= "table" or pending.version ~= 1 or
				type(pending.day) ~= "number" or pending.day % 1 ~= 0 or
				(pending.slot ~= "breakfast" and pending.slot ~= "lunch" and
					pending.slot ~= "dinner") or type(pending.guid) ~= "string" or
#pending.guid == 0 or #pending.guid> 128 or
				type(pending.receipt) ~= "string" or #pending.receipt == 0 or
				#pending.receipt > 128 or type(pending.item) ~= "string" or
				#pending.item == 0 or #pending.item > 256 or
				ItemStack(pending.item):is_empty() or
				ItemStack(pending.item):get_count() ~= 1 or
				(pending.stock ~= nil and (type(pending.stock) ~= "table" or
					pending.slot ~= "lunch" or
					pending.stock.food ~= pending.item or
					pending.stock.venue_key ~= pending.venue_key)) or
				(pending.venue_key ~= nil and not valid_venue_key(pending.venue_key)) then
			return
		end
		if pending.guid ~= info.guid then
			-- A replacement citizen cannot finish another actor's per-mob receipt.
			-- Settle a stock-backed meal as spent before retiring its receipt, then
			-- let this identity use its own receipt and the shared meal ledger.
			if not release_meal_seat(pending) then return end
			if not settle_pending_meal_on_retirement(route.home_key, pending.guid) then
				return
			end
		else
			if type(core.feed_native_mob_once) == "function" and
					(pending.stock == nil or
						(meal_stock and meal_stock.withdraw(pending.stock))) and
					core.feed_native_mob_once(object, ItemStack(pending.item), pending.receipt) then
				if not release_meal_seat(pending) or
						not commit_meal(pending.day, pending.slot) then return end
				if pending.slot == "lunch" then
					core.set_native_mob_task_target(object, nil)
					route.meal_venue_key, route.meal_venue_pos = nil, nil
					route.destination = nil
				end
			end
			return
		end
	end
	if not core.settings:get_bool("fm_earth_mob_meals", true) then return end
	local meal_limit = meal_hunger_limit("fm_earth_mob_meal_hunger_limit", 70)
	local early_meal_limit = math.min(meal_limit,
		meal_hunger_limit("fm_earth_mob_early_meal_hunger_limit", 30))
	local day, timeofday = local_calendar(route.longitude)
	local low_satiety = type(info.hunger) == "number" and
		info.hunger <= early_meal_limit
	local slot, early_meal
	if timeofday >= 0.22 and timeofday < 0.27 then
		slot = "breakfast"
	elseif timeofday >= 0.45 and timeofday < 0.55 then
		slot = "lunch"
	elseif timeofday >= 0.75 and timeofday < 0.82 then
		slot = "dinner"
	elseif low_satiety then
		-- Bring forward a missed meal only at home. This lets a resident eat
		-- during a safe pause without canceling a workplace or venue route.
		early_meal = true
		if timeofday < 0.45 then
			slot = "breakfast"
		elseif timeofday < 0.75 then
			slot = "lunch"
		else
			slot = "dinner"
		end
	end
	if not slot then return end
	local meal_pos = slot == "lunch" and not early_meal and
		route.meal_venue_pos or route.home
	if not meal_pos then return end
	local dx, dy, dz = pos.x-meal_pos.x, pos.y-meal_pos.y, pos.z-meal_pos.z
	if dx*dx+dy*dy+dz*dz > 1.5*1.5 then return end
	if type(info.hunger) ~= "number" or
			info.hunger > meal_limit then return end
	local meal_key = "meal:" .. route.home_key
	local previous = storage:get_string(meal_key)
	local previous_day, previous_slots = previous:match("^(-?%d+):(.*)$")
	if tonumber(previous_day) == day and type(previous_slots) == "string" and
			previous_slots:find(slot .. ",", 1, true) then return end
	local meal = ItemStack("freeminer_mobs:ambient_meal")
	local stock_withdrawal
	if slot == "lunch" and not early_meal and route.meal_venue_key and
			not route.meal_venue_key:match("^home:") and meal_stock and
			meal_stock.has_stock(route.meal_venue_key) then
		local food
		stock_withdrawal, food = meal_stock.prepare(route.meal_venue_key, object)
		if not stock_withdrawal then return end
		meal = food
	end
	if not core.can_feed_native_mob(object, meal) then return end
	local receipt = "earthmeal:" .. route.home_key .. ":" .. day .. ":" .. slot
	if #receipt > 128 then return end
	local pending = {
	version = 1, day = day, slot = slot, guid = info.guid, receipt = receipt,
	item = meal:to_string(), stock = stock_withdrawal,
	early_meal = early_meal == true}
	if slot == "lunch" and not early_meal and route.meal_venue_key and
			not route.meal_venue_key:match("^home:") then
		if not valid_venue_key(route.meal_venue_key) then return end
		pending.venue_key = route.meal_venue_key
	end
	local encoded = core.serialize(pending)
	if type(encoded) ~= "string" or #encoded > 2048 then return end
	local saved = write_spawn_record(pending_key, encoded)
	if not saved or (pending.stock ~= nil and
			(not meal_stock or not meal_stock.withdraw(pending.stock))) or
		type(core.feed_native_mob_once) ~= "function" or
			not core.feed_native_mob_once(object, ItemStack(pending.item), receipt) then return end
	if release_meal_seat(pending) and commit_meal(day, slot) then
		if slot == "lunch" then
			core.set_native_mob_task_target(object, nil)
			route.meal_venue_key, route.meal_venue_pos = nil, nil
			route.destination = nil
		end
	end
end

local function has_ambient_meal(route, slot)
	local previous = storage:get_string("meal:" .. route.home_key)
	local previous_day, previous_slots = previous:match("^(-?%d+):(.*)$")
	local day = local_calendar(route.longitude)
	return tonumber(previous_day) == day and
		previous_slots:find(slot .. ",", 1, true) ~= nil
end

local earth_anchor_cache = dofile(core.get_modpath("freeminer_earth_mobs") ..
	"/fm_anchor_cache.lua")({
	BACKGROUND_REBUILD_INTERVAL = BACKGROUND_REBUILD_INTERVAL,
	CACHE_INDEX_KEY = CACHE_INDEX_KEY,
	CACHE_LIMIT = CACHE_LIMIT,
	EAGER_CACHE_RESTORE_LIMIT = EAGER_CACHE_RESTORE_LIMIT,
	MAX_ADMIN_ANCHOR_REBUILD_CHUNKS = MAX_ADMIN_ANCHOR_REBUILD_CHUNKS,
	MEMORY_CACHE_LIMIT = MEMORY_CACHE_LIMIT,
	POPULATION_RADIUS = POPULATION_RADIUS,
	ROUTE_GRAPH_RADIUS = ROUTE_GRAPH_RADIUS,
	bounded_integer_setting = bounded_integer_setting,
	cache_identity = cache_identity,
	same_pos = same_pos,
	source_key = source_key,
	storage = storage,
	validate_batch = validate_batch,
	admin_rebuild_active = function() return anchor_rebuild_batch ~= nil end,
})
local batches = earth_anchor_cache.batches
local source_counts = earth_anchor_cache.source_counts
local chunk_key = earth_anchor_cache.chunk_key
local containing_mapgen_chunk_min = earth_anchor_cache.containing_mapgen_chunk_min
local valid_bounds = earth_anchor_cache.valid_bounds
local write_storage = earth_anchor_cache.write_storage
local clear_storage = earth_anchor_cache.clear_storage
local retry_storage_deletes = earth_anchor_cache.retry_storage_deletes
local nearby_persistent_batches = earth_anchor_cache.nearby_persistent_batches
local accept_anchor_batch = earth_anchor_cache.accept_anchor_batch
local enqueue_background_anchor_rebuilds = earth_anchor_cache.enqueue_background_anchor_rebuilds
local poll_background_anchor_rebuilds = earth_anchor_cache.poll_background_anchor_rebuilds

local function nearby_anchors(center, kind, radius, limit, batch_limit, radius_cap)
	radius = tonumber(radius) or POPULATION_RADIUS
	radius_cap = tonumber(radius_cap) or ROUTE_GRAPH_RADIUS
	radius_cap = math.max(0, math.min(radius_cap,
		route_graph_persistent_radius()))
	radius = math.max(0, math.min(radius, radius_cap))
	nearby_persistent_batches(center, radius, batch_limit, radius_cap)
	local found, seen = {}, {}
	for _, anchors in pairs(batches) do
		for _, anchor in ipairs(anchors) do
			local key = source_key(anchor)
			local p = anchor.pos
			local dx, dy, dz = p.x-center.x, p.y-center.y, p.z-center.z
			local d2 = dx*dx+dy*dy+dz*dz
			if anchor.kind == kind and not seen[key] and source_counts[key] == 1 and
				d2 <= radius*radius then
				seen[key] = true
				found[#found+1] = {anchor=anchor, distance2=d2, key=key}
			end
		end
	end
	table.sort(found, function(a, b)
		if a.distance2 ~= b.distance2 then return a.distance2 < b.distance2 end
		return a.key < b.key
	end)
	if type(limit) == "number" and limit >= 0 and #found > limit then
		for index = #found, limit + 1, -1 do found[index] = nil end
	end
	return found
end

local function nearby_street_anchors(center, radius, limit, batch_limit)
	return nearby_anchors(center, 1, radius, limit, batch_limit)
end

find_citizen_record_by_home = function(home, guid)
	local matches, record_key = 0, nil
	for _, entry in ipairs(nearby_street_anchors(home, 2, 32, 4)) do
		if same_pos(entry.anchor.pos, home) then
			local candidate = "citizen:" .. entry.key
			if read_spawn_record(candidate) == "citizen:v1:" .. guid then
				matches = matches + 1
				record_key = candidate
			end
		end
	end
	if matches == 1 then return record_key end
	return nil
end

local function nearby_pasture_anchors(center)
	return nearby_anchors(center, 5)
end

local function nearby_food_venues(center, radius, limit, batch_limit)
	return nearby_anchors(center, 6, radius, limit, batch_limit)
end

meal_stock = dofile(core.get_modpath("freeminer_earth_mobs") .. "/fm_meal_stock.lua")(
	core, storage, nearby_food_venues, write_spawn_record)
meal_stock.register_commands()
local citizen_lifecycle = dofile(core.get_modpath("freeminer_earth_mobs") ..
	"/fm_citizen_lifecycle.lua")({
	core = core,
	storage = storage,
	read_spawn_record = read_spawn_record,
	write_spawn_record = write_spawn_record,
	find_citizen_record_by_home = find_citizen_record_by_home,
	meal_stock = meal_stock,
})
local settle_pending_meal_on_retirement = citizen_lifecycle.settle_pending_meal_on_retirement
local find_native_mob_at_home = citizen_lifecycle.find_native_mob_at_home
local write_wildlife_active_marker = citizen_lifecycle.write_wildlife_active_marker
local finalize_wildlife_spawn = citizen_lifecycle.finalize_wildlife_spawn
local persist_citizen_identity = citizen_lifecycle.persist_citizen_identity
local rollback_citizen_spawn = citizen_lifecycle.rollback_citizen_spawn
local retry_citizen_spawn_rollbacks = citizen_lifecycle.retry_citizen_spawn_rollbacks
local retry_citizen_death_records = citizen_lifecycle.retry_citizen_death_records

local function nearby_parks(center, radius, limit, batch_limit)
	return nearby_anchors(center, 3, radius, limit, batch_limit)
end

local function nearby_shore_anchors(center, kind)
	return nearby_anchors(center, kind, POPULATION_RADIUS, 128, 32)
end

-- Earth-mapped residents can point visitors toward public destinations that
-- are both currently valid and reachable through the native ground path API.
function freeminer_earth_mobs.on_citizen_interact(self, clicker)
	local origin = clicker and clicker.get_pos and clicker:get_pos()
	local player_name = clicker and clicker.get_player_name and clicker:get_player_name()
	if not origin or type(player_name) ~= "string" then return false end
	if market_trading and market_trading.open(self, clicker) then return true end
	local route = self and self.object and route_actors[self.object]
	local hours
	if route and core.settings:get_bool("fm_earth_mob_schedule", true) then
		if route.workplace_kind == 7 then
			local market_day = bounded_integer_setting("fm_earth_mob_market_day", 6, 0, 6)
			local weekdays = {"Monday", "Tuesday", "Wednesday", "Thursday", "Friday",
				"Saturday", "Sunday"}
			hours = string.format("I usually work at the market on %s from 08:00 to 13:00, " ..
				"and stay near home overnight.", weekdays[market_day + 1])
		elseif route.work_shift == "evening" then
			hours = "I usually work weekdays from 16:00 to 22:00, and stay near home overnight."
		elseif route.workplace_kind == 8 then
			hours = "I usually travel to the station weekdays from 08:00 to 16:00, then return home."
		elseif route.workplace_kind == 9 then
			hours = "I usually work in the field weekdays from 06:00 to 18:00, then return home."
		else
			hours = "I usually work weekdays from 08:00 to 16:00, and stay near home overnight."
		end
	elseif core.settings:get_bool("fm_earth_mob_schedule", true) then
		hours = "I usually walk around during the day and stay near home overnight."
	end

	local destinations = {}
	local route_candidates = {}
	local function consider(anchor, label)
		if not anchor or not freeminer_earth_mobs.check_site(anchor, "") then return end
		local p = anchor.pos
		local dx, dy, dz = p.x - origin.x, p.y - origin.y, p.z - origin.z
		if math.abs(dx) > 24 or math.abs(dy) > 24 or math.abs(dz) > 24 then return end
		route_candidates[#route_candidates + 1] = {
			label = label,
			distance = math.sqrt(dx * dx + dy * dy + dz * dz),
			dx = dx,
			dz = dz,
			position = p,
		}
	end

	for _, entry in ipairs(nearby_parks(origin, 128, 24, 4)) do
		consider(entry.anchor, "park")
	end
	for _, entry in ipairs(nearby_food_venues(origin, 128, 24, 4)) do
		consider(entry.anchor, "food place")
	end
	for _, entry in ipairs(nearby_anchors(origin, 7, 128, 24, 4)) do
		local workplace = entry.anchor.workplace_kind
		if workplace == 2 or workplace == 7 or workplace == 8 or workplace == 9 then
			local label = workplace == 9 and "field" or (workplace == 8 and "station" or
				(workplace == 7 and "market" or "shop"))
			consider(entry.anchor, label)
		end
	end

	local routes
	if #route_candidates > 0 and
			type(core.native_mob_has_ground_paths) == "function" then
		local targets = {}
		for _, candidate in ipairs(route_candidates) do
			targets[#targets + 1] = candidate.position
		end
		local ok, result = pcall(core.native_mob_has_ground_paths,
			origin, targets, 1, 2)
		if ok and type(result) == "table" and #result == #targets then
			local valid = true
			for index = 1, #targets do
				if type(result[index]) ~= "boolean" then
					valid = false
					break
				end
			end
			if valid then routes = result end
		end
	end
	if not routes then
		if type(core.native_mob_has_ground_path) == "function" then
			routes = {}
			for index, candidate in ipairs(route_candidates) do
				local ok, reachable = pcall(core.native_mob_has_ground_path,
					origin, candidate.position, 1, 2)
				routes[index] = ok and reachable == true
			end
		else
			routes = {}
		end
	end
	for index, candidate in ipairs(route_candidates) do
		if routes[index] then
			destinations[#destinations + 1] = {
				label = candidate.label,
				distance = candidate.distance,
				dx = candidate.dx,
				dz = candidate.dz,
			}
		end
	end

	table.sort(destinations, function(a, b)
		if a.distance ~= b.distance then return a.distance < b.distance end
		return a.label < b.label
	end)
	local name = type(self.display_name) == "string" and self.display_name or "Resident"
	if #destinations == 0 then
		local reply = name .. ": I don't know a nearby public place I can guide you to."
		if hours then reply = hours .. " " .. reply end
		core.chat_send_player(player_name, reply)
		return true
	end
	local destination = destinations[1]
	local directions = string.format(
		"%s: The nearest reachable %s is about %.0f nodes away (X %+.0f, Z %+.0f).",
		name, destination.label, destination.distance, destination.dx, destination.dz)
	core.chat_send_player(player_name, hours and (hours .. " " .. directions) or directions)
	return true
end

local route_graph = dofile(core.get_modpath("freeminer_earth_mobs") ..
	"/fm_route_graph.lua")
local find_indoor_rest_target = dofile(core.get_modpath("freeminer_earth_mobs") ..
	"/fm_indoor_rest.lua")(core)

local citizen_routes = dofile(core.get_modpath("freeminer_earth_mobs") ..
	"/fm_citizen_routes.lua")({
	MAX_ROUTE_RANK_PENDING = MAX_ROUTE_RANK_PENDING,
	ROUTE_GRAPH_BATCH_LIMIT = ROUTE_GRAPH_BATCH_LIMIT,
	ROUTE_GRAPH_LOCAL_ANCHOR_LIMIT = ROUTE_GRAPH_LOCAL_ANCHOR_LIMIT,
	ROUTE_GRAPH_RADIUS = ROUTE_GRAPH_RADIUS,
	batches = batches,
	bounded_integer_setting = bounded_integer_setting,
	cache_identity = cache_identity,
	clear_storage = clear_storage,
	earth_async_jobs_enabled = earth_async_jobs_enabled,
	local_calendar = local_calendar,
	native_mob_route_costs = native_mob_route_costs,
	nearby_anchors = nearby_anchors,
	nearby_parks = nearby_parks,
	nearby_persistent_batches = nearby_persistent_batches,
	nearby_street_anchors = nearby_street_anchors,
	next_route_rank = next_route_rank,
	position_key = position_key,
	read_spawn_record = read_spawn_record,
	route_actors = route_actors,
	route_graph = route_graph,
	route_graph_anchor_limit = route_graph_anchor_limit,
	route_graph_cache = route_graph_cache,
	route_graph_persistent_batch_limit = route_graph_persistent_batch_limit,
	route_graph_persistent_radius = route_graph_persistent_radius,
	route_graph_route_limit = route_graph_route_limit,
	route_rank_cache = route_rank_cache,
	route_rank_pending = route_rank_pending,
	same_pos = same_pos,
	schedule_state = schedule_state,
	source_counts = source_counts,
	source_key = source_key,
	storage = storage,
	work_start_time = work_start_time,
	write_spawn_record = write_spawn_record,
	write_storage = write_storage,
	find_indoor_rest_target = find_indoor_rest_target,
})
local route_is_compatible = citizen_routes.route_is_compatible
local route_component_for = citizen_routes.route_component_for
local venue_is_open = citizen_routes.venue_is_open
local market_seller_at = citizen_routes.market_seller_at
market_trading = citizen_routes.market_trading
local nearby_market = citizen_routes.nearby_market
local nearby_open_parks = citizen_routes.nearby_open_parks
local nearby_workplaces = citizen_routes.nearby_workplaces
local work_shift_preference = citizen_routes.work_shift_preference
local work_shift_for = citizen_routes.work_shift_for
local citizen_workplace_kind = citizen_routes.citizen_workplace_kind
local route_target = citizen_routes.route_target
local commute_radius = citizen_routes.commute_radius
local anchor_in_route_component = citizen_routes.anchor_in_route_component
local anchor_route_ids = citizen_routes.anchor_route_ids
local next_workplace_leg = citizen_routes.next_workplace_leg
local find_workplace = citizen_routes.find_workplace
local remember_failed_workplace_leg = citizen_routes.remember_failed_workplace_leg
local remember_failed_home_leg = citizen_routes.remember_failed_home_leg


local function spawn_pedestrian(entry, anchors)
	local anchor, key = entry.anchor, entry.key
	local record_key = "citizen:" .. key
	local saved_record = read_spawn_record(record_key)
	if saved_record == nil then return false end
	local now = math.floor(core.get_gametime and core.get_gametime() or os.time())
	local respawn_delay = tonumber(
			core.settings:get("fm_earth_mob_wildlife_respawn_seconds")) or 1800
	respawn_delay = math.max(60, math.min(604800, math.floor(respawn_delay)))
	local recovered = find_native_mob_at_home(anchor.pos, "freeminer:npc", anchor.pos)
	if recovered == nil then return false end
	local rollback_guid = saved_record:match("^rollback:v1:([^:]+)$")
	if rollback_guid then
		if recovered then
			local recovered_guid = recovered.guid
			if rollback_guid ~= "-" and rollback_guid ~= recovered_guid then
				return false
			end
			if type(recovered_guid) ~= "string" or #recovered_guid == 0 or
					#recovered_guid > 128 then
				return false
			end
			persist_citizen_identity(record_key, recovered_guid)
			return false
		end
		if rollback_guid ~= "-" then
			local mapping_key = "citizen_guid:" .. rollback_guid
			local mapping = read_spawn_record(mapping_key)
			if mapping == nil then
				return false
			end
			if mapping ~= "" and mapping ~= record_key then
				core.log("error", "[freeminer_earth_mobs] rollback GUID index conflict for " ..
					rollback_guid .. " at " .. key .. "; retaining rollback intent")
				return false
			end
			if mapping == record_key and not write_spawn_record(mapping_key, "") then
				return false
			end
		end
		if not write_spawn_record(record_key, "") then return false end
		saved_record = ""
	end
	if recovered then
		if type(recovered.guid) == "string" and #recovered.guid > 0 and
				#recovered.guid <= 128 then
			persist_citizen_identity(record_key, recovered.guid)
		elseif saved_record == "" or saved_record:match("^pending:") then
			write_spawn_record(record_key, "1")
		end
		return false
	end
	local missing_since = tonumber(saved_record:match("^missing:(%d+)$"))
	if missing_since then
		if now < missing_since or now - missing_since < respawn_delay then return false end
		if not write_spawn_record(record_key, "") then return false end
		saved_record = ""
	elseif saved_record:match("^pending:(%d+)$") then
		local pending_since = tonumber(saved_record:match("^pending:(%d+)$"))
		if not pending_since or pending_since > now or
				now - pending_since < WILDLIFE_MARKER_RETRY_SECONDS then
			return false
		end
		if not write_spawn_record(record_key, "") then return false end
		saved_record = ""
	elseif saved_record ~= "" then
		return false
	end
	local pos = {x=anchor.pos.x, y=anchor.pos.y+0.4, z=anchor.pos.z}
	local valid = freeminer_earth_mobs.check_site(anchor, "", "freeminer:npc", pos)
	if not valid then return false end
	local schedule, roam_radius = schedule_state(pos, anchor.longitude)
	local target, target_key, target_route_id, route_status
	if schedule == "home" then
		target, target_key = anchor.pos, key
	else
		target, target_key, route_status, target_route_id = route_target(anchor.pos, anchors, key,
			anchor.pos, roam_radius, anchor.route_id,
			route_component_for(anchor.pos, anchor.route_id))
		if not target then return false end
	end
	local state = core.serialize({
		display_name = "Citizen " .. key,
		earth_citizen = true,
		earth_home_key = key,
	})
	local pending_marker = "pending:" .. tostring(now)
	if not write_spawn_record(record_key, pending_marker) then return false end
	local ok, object = pcall(core.add_native_mob, pos, "freeminer:npc",
		{staticdata=state, home=anchor.pos})
	if not ok then
		-- The call may have inserted the citizen before an activation callback
		-- threw. Keep the durable intent for the next anchor reconciliation.
		core.log("warning", "[freeminer_earth_mobs] uncertain citizen spawn at " ..
			key .. "; retaining pending marker")
		return false
	end
	if not object then
		if read_spawn_record(record_key) == pending_marker then
			if not write_spawn_record(record_key, "") then
				core.log("warning", "[freeminer_earth_mobs] could not clear rejected citizen " ..
					"spawn marker at " .. key)
			end
		end
		return false
	end
	if not same_pos(target, anchor.pos) and not core.set_native_mob_task_target(object, target, 1.5) then
		rollback_citizen_spawn(record_key, pending_marker, nil, object)
		return false
	end
	local info = (core.get_native_mob_identity or core.get_native_mob_info)(object)
	local guid = info and info.guid
	if type(guid) ~= "string" or #guid == 0 or #guid > 128 then
		rollback_citizen_spawn(record_key, pending_marker, nil, object)
		return false
	end
	if not write_spawn_record(record_key, "citizen:v1:" .. guid) or
			not write_spawn_record("citizen_guid:" .. guid, record_key) then
		rollback_citizen_spawn(record_key, pending_marker, guid, object)
		return false
	end
	if route_actor_count < MAX_ROUTE_ACTORS then
		local workplace_kind, typed_workplace_available = citizen_workplace_kind(
			key, anchor.pos, anchor.route_id,
			route_component_for(anchor.pos, anchor.route_id))
		route_actors[object] = {home=anchor.pos, home_key=key,
			home_route_id=anchor.route_id, route_id=target_route_id or anchor.route_id,
			longitude=anchor.longitude,
			workplace_kind=workplace_kind,
			work_shift=work_shift_for(key, workplace_kind, typed_workplace_available),
			anchor=target,
			key=target_key, destination=same_pos(target, anchor.pos) and nil or target,
			schedule=schedule, retry=0}
		route_actor_count = route_actor_count + 1
	end
	return true
end

local earth_aquatic = dofile(core.get_modpath("freeminer_earth_mobs") ..
	"/fm_aquatic_spawn.lua")(core)
local earth_wildlife = dofile(core.get_modpath("freeminer_earth_mobs") ..
	"/fm_wildlife_spawn.lua")({
	MOB_ANCHOR_POSITION_LIMIT = MOB_ANCHOR_POSITION_LIMIT,
	POPULATION_RADIUS = POPULATION_RADIUS,
	WILDLIFE_MARKER_RETRY_SECONDS = WILDLIFE_MARKER_RETRY_SECONDS,
	bounded_integer_setting = bounded_integer_setting,
	aquatic_habitat_reason = earth_aquatic.habitat_reason,
	finalize_wildlife_spawn = finalize_wildlife_spawn,
	find_native_mob_at_home = find_native_mob_at_home,
	nearby_anchors = nearby_anchors,
	read_spawn_record = read_spawn_record,
	write_spawn_record = write_spawn_record,
	write_wildlife_active_marker = write_wildlife_active_marker,
})
local active_pasture_species_count = earth_wildlife.active_pasture_species_count
local active_rabbit_count = earth_wildlife.active_rabbit_count
local finite_climate_value = earth_wildlife.finite_climate_value
local spawn_climate_bounds = earth_wildlife.spawn_climate_bounds
local spawn_climate_reason = earth_wildlife.spawn_climate_reason
local wildlife_latitude_reason = earth_wildlife.wildlife_latitude_reason
local shore_habitat_reason = earth_wildlife.shore_habitat_reason
local aquatic_habitat_reason = earth_aquatic.habitat_reason
local is_pasture_floor = earth_wildlife.is_pasture_floor
local pasture_spawn_candidate = earth_wildlife.pasture_spawn_candidate
local spawn_pasture_species = earth_wildlife.spawn_pasture_species
local spawn_pasture_rabbit = earth_wildlife.spawn_pasture_rabbit
local unmapped_pasture_entry = earth_wildlife.unmapped_pasture_entry
local spawn_pasture_sheep = earth_wildlife.spawn_pasture_sheep
local active_local_wildlife_count = earth_wildlife.active_local_wildlife_count
local spawn_anchor_wildlife = earth_wildlife.spawn_anchor_wildlife

local citizen_population_target = dofile(core.get_modpath("freeminer_earth_mobs") ..
	"/fm_population_budget.lua")({
		bounded_count_setting = bounded_count_setting,
		schedule_state = schedule_state,
	})

local function active_pedestrian_count(center, anchors)
	local count = 0
	local home_anchors = {}
	for _, entry in ipairs(anchors) do
		local record = read_spawn_record("citizen:" .. entry.key)
		if record and record ~= "" then
			local key = position_key(entry.anchor.pos)
			local candidates = home_anchors[key]
			if not candidates then
				candidates = {}
				home_anchors[key] = candidates
			end
			candidates[#candidates + 1] = {entry=entry, record=record}
		end
	end
	local objects
	local indexed_query = false
	if type(core.get_native_mob_identities_near) == "function" then
		local function finite_position_axis(value)
			return type(value) == "number" and value == value and
				value ~= math.huge and value ~= -math.huge
		end
		local function valid_position(position)
			if type(position) ~= "table" then return false end
			return finite_position_axis(position.x) and
				finite_position_axis(position.y) and finite_position_axis(position.z)
		end
		local ok, nearby = pcall(core.get_native_mob_identities_near,
			center, "freeminer:npc", POPULATION_RADIUS)
		local valid = ok and type(nearby) == "table"
		if valid then
			for _, record in ipairs(nearby) do
				if type(record) ~= "table" or type(record.object) ~= "userdata" or
						record.name ~= "freeminer:npc" or type(record.guid) ~= "string" or
						not valid_position(record.position) or not valid_position(record.home) then
					valid = false
					break
				end
			end
		end
		if valid then
			objects = nearby
			indexed_query = true
		end
	end
	if not objects then
		objects = core.get_objects_inside_radius(center, POPULATION_RADIUS)
		if #objects > 128 then return 128 end
	end
	for _, record in ipairs(objects) do
		local object = indexed_query and record.object or record
		local pos = indexed_query and record.position or object:get_pos()
		if pos and (indexed_query or not object:is_player()) then
			local info = indexed_query and record or (core.get_native_mob_identity or
				core.get_native_mob_info)(object)
			if info and info.name == "freeminer:npc" then
				count = count + 1
				local home = info.home
				local valid_home = type(home) == "table" and type(home.x) == "number" and
					type(home.y) == "number" and type(home.z) == "number"
				local candidates = valid_home and home_anchors[position_key(home)]
				local entry
				local mapping
				if candidates and type(info.guid) == "string" and
#info.guid> 0 and #info.guid <= 128 then
					mapping = read_spawn_record("citizen_guid:" .. info.guid)
					local recovery
					local mismatch
					local guid_matches = 0
					local rollback_entry
					local rollback_guid_matches = 0
					for _, candidate in ipairs(candidates) do
						local candidate_entry = candidate.entry
						local record_guid = candidate.record:match(
							"^citizen:v1:(.+)$")
						if record_guid == info.guid then
							guid_matches = guid_matches + 1
						elseif record_guid then
							mismatch = candidate_entry.key
						elseif candidate.record == "1" or
								candidate.record:match("^pending:%d+$") then
							recovery = candidate_entry
						end
						local rollback_guid = candidate.record:match(
							"^rollback:v1:([^:]+)$")
						if rollback_guid == info.guid then
							rollback_entry = candidate_entry
							rollback_guid_matches = rollback_guid_matches + 1
						elseif rollback_guid and rollback_guid ~= "-" then
							mismatch = candidate_entry.key
						elseif rollback_guid == "-" and #candidates == 1 then
							rollback_entry = candidate_entry
						elseif rollback_guid == "-" then
							mismatch = "ambiguous_rollback_home"
						end
					end
					if rollback_entry and mapping ~= nil then
						local record_key = "citizen:" .. rollback_entry.key
						if mapping ~= "" and mapping ~= record_key then
							mismatch = "rollback_guid_index_conflict"
						end
					end
					if guid_matches == 1 and mapping ~= nil and mapping ~= "" then
						for _, candidate in ipairs(candidates) do
							if candidate.record == "citizen:v1:" .. info.guid and
									mapping ~= "citizen:" .. candidate.entry.key then
								mismatch = "guid_index_conflict"
								break
							end
						end
					end
					if guid_matches + rollback_guid_matches > 1 then
						mismatch = "ambiguous_home_identity"
					elseif not mismatch and rollback_guid_matches == 1 then
						local record_key = "citizen:" .. rollback_entry.key
						if (mapping == "" or mapping == record_key) and
								persist_citizen_identity(record_key, info.guid) then
							entry = rollback_entry
						end
					elseif not mismatch and guid_matches == 1 then
						for _, candidate in ipairs(candidates) do
							if candidate.record == "citizen:v1:" .. info.guid then
								local record_key = "citizen:" .. candidate.entry.key
								if (mapping == "" or mapping == record_key) and
										persist_citizen_identity(record_key, info.guid) then
									entry = candidate.entry
								end
								break
							end
						end
					elseif not mismatch and rollback_entry and
							(mapping == "" or mapping == "citizen:" .. rollback_entry.key) then
						local record_key = "citizen:" .. rollback_entry.key
						if persist_citizen_identity(record_key, info.guid) then
							entry = rollback_entry
						end
					end
					if not entry and not mismatch and mapping == "" and recovery and
						#candidates == 1 then
						local record_key = "citizen:" .. recovery.key
						-- Recover a legacy marker only when position and source key
						-- identify exactly one citizen anchor.
						if persist_citizen_identity(record_key, info.guid) then
							entry = recovery
						end
					end
					if not entry and mismatch then
						core.log("warning", "[freeminer_earth_mobs] citizen identity " ..
							"mismatch at anchor " .. mismatch)
					end
				end
				local active_route = route_actors[object]
				local stale_route = active_route and entry and
					entry.key ~= active_route.home_key
				if active_route and candidates and type(info.guid) == "string" and
						mapping ~= nil then
					for _, candidate in ipairs(candidates) do
						if candidate.entry.key == active_route.home_key then
							local record_guid = candidate.record:match(
								"^citizen:v1:(.+)$")
							local record_key = "citizen:" .. active_route.home_key
							local legacy_record = candidate.record == "1" or
								candidate.record:match("^pending:%d+$") ~= nil
							local rollback_guid = candidate.record:match(
								"^rollback:v1:([^:]+)$")
							legacy_record = legacy_record or rollback_guid == info.guid or
								(rollback_guid == "-" and #candidates == 1)
							if (record_guid and record_guid ~= info.guid) or
								candidate.record:match("^missing:%d+$") or
								(not record_guid and not legacy_record) or
								(mapping ~= "" and mapping ~= record_key) then
								stale_route = true
							end
							break
						end
					end
				end
				if stale_route then
					core.set_native_mob_task_target(object, nil)
					if active_route.sleep_hidden then
						pcall(object.set_properties, object, {is_visible=true})
					end
					freeminer_earth_mobs.release_route_actor(object, active_route)
					active_route = nil
				end
				if entry and not active_route and route_actor_count < MAX_ROUTE_ACTORS then
					local schedule = schedule_state(object:get_pos(), entry.anchor.longitude)
					local workplace_kind, typed_workplace_available = citizen_workplace_kind(entry.key,
						entry.anchor.pos, entry.anchor.route_id,
						route_component_for(entry.anchor.pos, entry.anchor.route_id))
					route_actors[object] = {home=entry.anchor.pos, home_key=entry.key,
						anchor=entry.anchor.pos, key=entry.key,
						home_route_id=entry.anchor.route_id,
						route_id=entry.anchor.route_id, longitude=entry.anchor.longitude,
						schedule=schedule, retry=0,
						workplace_kind=workplace_kind,
						work_shift=work_shift_for(entry.key, workplace_kind,
							typed_workplace_available)}
					route_actor_count = route_actor_count + 1
				end
			end
		end
	end
	return count
end

local update_pedestrian_routes = dofile(core.get_modpath("freeminer_earth_mobs") ..
	"/fm_pedestrian_routes.lua")({
	MAX_ROUTE_ACTORS = MAX_ROUTE_ACTORS,
	MAX_WEEKEND_SEATS = MAX_WEEKEND_SEATS,
	bounded_count_setting = bounded_count_setting,
	bounded_integer_setting = bounded_integer_setting,
	change_weekend_seat = change_weekend_seat,
	find_indoor_rest_target = find_indoor_rest_target,
	find_workplace = find_workplace,
	has_ambient_meal = has_ambient_meal,
	local_calendar = local_calendar,
	make_resident_friends = make_resident_friends,
	market_visit_open = market_visit_open,
	maybe_feed_ambient_meal = maybe_feed_ambient_meal,
	meal_hunger_limit = meal_hunger_limit,
	native_mob_route_costs = native_mob_route_costs,
	native_mob_route_ready = native_mob_route_ready,
	nearby_anchors = nearby_anchors,
	nearby_food_venues = nearby_food_venues,
	nearby_open_parks = nearby_open_parks,
	nearby_street_anchors = nearby_street_anchors,
	next_workplace_leg = next_workplace_leg,
	remember_failed_workplace_leg = remember_failed_workplace_leg,
	remember_failed_home_leg = remember_failed_home_leg,
	venue_routes = assert(dofile(core.get_modpath("freeminer_earth_mobs") ..
		"/fm_venue_routes.lua"))({next_workplace_leg=next_workplace_leg}),
	resident_friend = resident_friend,
	route_actors = route_actors,
	route_component_for = route_component_for,
	route_is_compatible = route_is_compatible,
	route_target = route_target,
	same_pos = same_pos,
	schedule_state = schedule_state,
	venue_is_open = venue_is_open,
	weekend_seat_count = weekend_seat_count,
	weekend_visit_open = weekend_visit_open,
	work_start_time = work_start_time,
})

-- Earth citizens use mapped street access. This is a bounded pilot until the
-- exporter supplies route and district identities for persistent rosters.
local function poll_anchor_rebuilds()
	if type(core.poll_earth_mob_anchor_rebuild) ~= "function" then return end
	local function valid_rebuild_state(saved)
		if type(saved) ~= "table" or saved.version ~= 1 or
				saved.identity ~= cache_identity or
				type(saved.player) ~= "string" or #saved.player > 20 or
				type(saved.queue) ~= "table" or
				#saved.queue > MAX_ADMIN_ANCHOR_REBUILD_CHUNKS then
			return false
		end
		local total = #saved.queue
		local function bounded_counter(value, maximum)
			return type(value) == "number" and value == value and value % 1 == 0 and
					value >= 0 and value <= maximum
		end
		if not bounded_counter(saved.next_index, total + 1) or saved.next_index < 1 or
				not bounded_counter(saved.completed, total) or
				not bounded_counter(saved.failed, total) or
				not bounded_counter(saved.anchors, total * 256) or
				saved.completed + saved.failed ~= saved.next_index - 1 then
			return false
		end
		for i = 1, total do
			local p = saved.queue[i]
			if type(p) ~= "table" then return false end
			for _, axis in ipairs({"x", "y", "z"}) do
				local value = p[axis]
				if type(value) ~= "number" or value ~= value or value % 1 ~= 0 or
						math.abs(value) > 2147483647 then
					return false
				end
			end
		end
		return true
	end
	local function save_rebuild_state(batch)
		local ok, serialized = pcall(core.serialize, {
			version=1, identity=cache_identity, player=batch.player,
			queue=batch.queue,
			next_index=batch.next_index, completed=batch.completed,
			failed=batch.failed, anchors=batch.anchors})
		if not ok or type(serialized) ~= "string" then return false end
		local saved, result = pcall(storage.set_string, storage,
			"anchor_rebuild:state", serialized)
		return saved and result ~= false
	end
	if not anchor_rebuild_restore_checked then
		anchor_rebuild_restore_checked = true
		local ok, raw = pcall(storage.get_string, storage, "anchor_rebuild:state")
		if ok and type(raw) == "string" and raw ~= "" then
			local decoded, saved = pcall(core.deserialize, raw, true)
			if decoded and valid_rebuild_state(saved) then
				anchor_rebuild_batch = {player=saved.player, queue=saved.queue,
					total=#saved.queue, next_index=saved.next_index,
					completed=saved.completed, failed=saved.failed,
					anchors=saved.anchors, next_attempt=os.time() + 1}
				core.log("action", "[freeminer_earth_mobs] resuming saved anchor " ..
					"rebuild at chunk " .. math.min(saved.next_index, #saved.queue + 1) ..
					"/" .. #saved.queue)
			else
				core.log("warning", "[freeminer_earth_mobs] discarding invalid saved " ..
					"anchor rebuild state")
				pcall(storage.set_string, storage, "anchor_rebuild:state", "")
			end
		elseif not ok then
			core.log("warning", "[freeminer_earth_mobs] cannot read saved anchor " ..
				"rebuild state; automatic resume is disabled for this session")
		end
	end
	local batch = anchor_rebuild_batch
	if not batch then return end
	local now = os.time()
	local function report(message)
		if core.chat_send_player then core.chat_send_player(batch.player, message) end
	end
	if batch.persist_dirty then
		if not save_rebuild_state(batch) then
			batch.next_attempt = now + 2
			return
		end
		batch.persist_dirty = false
	end
	if batch.finished_reported then
		local saved, result = pcall(storage.set_string, storage,
			"anchor_rebuild:state", "")
		if saved and result ~= false then anchor_rebuild_batch = nil end
		return
	end
	if batch.active then
		if now - batch.active.started > 300 then
			if type(core.cancel_earth_mob_anchor_rebuild) == "function" then
				pcall(core.cancel_earth_mob_anchor_rebuild, batch.active.id)
			end
			batch.failed = batch.failed + 1
			batch.next_index = batch.next_index + 1
			batch.active = nil
			batch.persist_dirty = true
			batch.next_attempt = now + 2
			report("Earth anchor rebuild chunk timed out; continuing district batch")
		else
			local polled, result = pcall(core.poll_earth_mob_anchor_rebuild,
				batch.active.id)
			if not polled then
				core.log("warning", "[freeminer_earth_mobs] anchor rebuild poll failed: " ..
					tostring(result))
				result = nil
			end
			if result then
				local ok, count
				local retry_storage = false
				local requested_position = batch.queue[batch.next_index]
				local chunksize = tonumber(core.get_mapgen_setting("chunksize"))
				local span = chunksize and chunksize * 16
				local expected_position = chunksize and
					containing_mapgen_chunk_min(requested_position, chunksize)
				if result.error then
					count = result.error
				elseif not valid_bounds(result.minp, result.maxp) then
					count = "invalid result bounds"
				elseif not span or not same_pos(result.minp, expected_position) or
						result.maxp.x ~= result.minp.x + span - 1 or
						result.maxp.y ~= result.minp.y + span - 1 or
						result.maxp.z ~= result.minp.z + span - 1 then
					count = "rebuild result does not match the requested mapgen chunk"
				else
					ok, count = accept_anchor_batch(result.minp, result.maxp,
						{version=1, anchors=result.anchors})
					retry_storage = not ok and count == "anchor storage write failed"
				end
				if retry_storage then
					core.log("warning", "[freeminer_earth_mobs] anchor storage write " ..
						"failed; retrying the same rebuild chunk")
					batch.active = nil
					batch.next_attempt = now + 2
				elseif ok then
					batch.completed = batch.completed + 1
					batch.anchors = batch.anchors + count
					batch.next_index = batch.next_index + 1
					batch.active = nil
					batch.persist_dirty = true
					batch.next_attempt = now + 2
				else
					batch.failed = batch.failed + 1
					batch.next_index = batch.next_index + 1
					batch.active = nil
					batch.persist_dirty = true
					batch.next_attempt = now + 2
					core.log("warning", "[freeminer_earth_mobs] anchor rebuild failed: " ..
						tostring(count))
				end
				if not retry_storage and (batch.completed + batch.failed) % 8 == 0 then
					report(string.format("Earth anchor district rebuild: %d/%d chunks, %d failed",
						batch.completed + batch.failed, batch.total, batch.failed))
				end
			end
		end
	end
	if batch.persist_dirty then
		if not save_rebuild_state(batch) then
			batch.next_attempt = now + 2
			return
		end
		batch.persist_dirty = false
	end
	if not batch.active and batch.next_index <= #batch.queue and now >= batch.next_attempt then
		local position = batch.queue[batch.next_index]
		local requested, id = pcall(core.request_earth_mob_anchor_rebuild, position)
		if requested and type(id) == "number" then
			batch.active = {
	id = id, started = now, index = batch.next_index}
		else
			if not requested then
				core.log("warning", "[freeminer_earth_mobs] anchor rebuild request failed: " ..
					tostring(id))
			end
			batch.next_attempt = now + 2
		end
	end
	if not batch.active and batch.next_index > #batch.queue then
		if not batch.finished_reported then
			report(string.format(
				"Earth anchor district rebuild finished: %d/%d chunks, %d anchors, %d failed (world nodes unchanged)",
				batch.completed, batch.total, batch.anchors, batch.failed))
			batch.finished_reported = true
		end
		local saved, result = pcall(storage.set_string, storage,
			"anchor_rebuild:state", "")
		if saved and result ~= false then anchor_rebuild_batch = nil end
	end
end

core.register_globalstep(function(dtime)
	poll_anchor_rebuilds()
	poll_background_anchor_rebuilds()
	storage_delete_elapsed = storage_delete_elapsed + math.min(dtime, 10)
	if storage_delete_elapsed >= 30 then
		storage_delete_elapsed = 0
		retry_storage_deletes(8)
	end
	citizen_death_retry_elapsed = citizen_death_retry_elapsed + math.min(dtime, 10)
	if citizen_death_retry_elapsed >= 10 then
		citizen_death_retry_elapsed = 0
		retry_citizen_death_records()
		retry_citizen_spawn_rollbacks()
	end
	local citizens_enabled = core.settings:get_bool("fm_earth_mob_citizens", true)
	local wildlife_enabled = core.settings:get_bool("fm_earth_mob_wildlife", true)
	if citizens_enabled then update_pedestrian_routes(dtime) end
	spawn_elapsed = spawn_elapsed + math.min(dtime, 10)
	if spawn_elapsed < 10 then return end
	spawn_elapsed = 0
	local players = core.get_connected_players()
	background_rebuild_elapsed = background_rebuild_elapsed + math.min(dtime, 10)
	if background_rebuild_elapsed >= BACKGROUND_REBUILD_INTERVAL then
		background_rebuild_elapsed = 0
		enqueue_background_anchor_rebuilds(players)
	end
	if (not citizens_enabled and not wildlife_enabled) or #players == 0 then return end
	player_cursor = player_cursor % #players + 1
	local player_pos = players[player_cursor]:get_pos()
	if not player_pos then return end
	if citizens_enabled then
		local anchors = nearby_street_anchors(player_pos)
		local max_pedestrians = citizen_population_target(player_pos, anchors)
		if #anchors > 0 and max_pedestrians > 0 and
				active_pedestrian_count(player_pos, anchors) < max_pedestrians then
			for _, entry in ipairs(anchors) do
				if spawn_pedestrian(entry, anchors) then return end
			end
		end
	end
	local natural_spawning_enabled = core.native_mob_natural_spawning_enabled
	if wildlife_enabled and natural_spawning_enabled and natural_spawning_enabled() then
		local max_cats = bounded_count_setting("fm_earth_mob_max_cats", 6, 32)
		if core.settings:get_bool("fm_earth_mob_cats", true) and max_cats > 0 and
			active_local_wildlife_count(player_pos, "freeminer:cat") < max_cats then
			for _, entry in ipairs(nearby_street_anchors(player_pos)) do
				if spawn_anchor_wildlife(entry, "freeminer:cat") then return end
			end
		end
		local max_rats = bounded_count_setting("fm_earth_mob_max_rats", 8, 32)
		if earth_rat_scheduler_ready and
				core.settings:get_bool("fm_earth_mob_rats", true) and max_rats > 0 and
				active_local_wildlife_count(player_pos, "freeminer:rat") < max_rats then
			for _, entry in ipairs(nearby_street_anchors(player_pos)) do
				if spawn_anchor_wildlife(entry, "freeminer:rat") then return end
			end
		end
		local max_birds = bounded_count_setting("fm_earth_mob_max_birds", 6, 32)
		if earth_bird_scheduler_ready and
				core.settings:get_bool("fm_earth_mob_birds", true) and max_birds > 0 and
				active_local_wildlife_count(player_pos, "freeminer:bird") < max_birds then
			for _, entry in ipairs(nearby_parks(player_pos)) do
				if spawn_anchor_wildlife(entry, "freeminer:bird") then return end
			end
		end
		for _, profile in ipairs({
			{species="freeminer:reed_bird", kind=8,
				enabled="fm_earth_mob_reed_birds", maximum="fm_earth_mob_max_reed_birds",
				cap=4, ready=earth_reed_bird_scheduler_ready},
			{species="freeminer:gull", kind=9,
				enabled="fm_earth_mob_gulls", maximum="fm_earth_mob_max_gulls",
				cap=3, ready=earth_gull_scheduler_ready},
			{species="freeminer:reed_fish", kind=8,
				enabled="fm_earth_mob_reed_fish", maximum="fm_earth_mob_max_reed_fish",
				cap=3, ready=earth_reed_fish_scheduler_ready},
			{species="freeminer:clownfish", kind=9,
				enabled="fm_earth_mob_clownfish", maximum="fm_earth_mob_max_clownfish",
				cap=2, ready=earth_clownfish_scheduler_ready},
		}) do
			local maximum = bounded_count_setting(profile.maximum, profile.cap, 16)
			if profile.ready and core.settings:get_bool(profile.enabled, true) and
					maximum > 0 and active_local_wildlife_count(
					player_pos, profile.species) < maximum then
				for _, entry in ipairs(nearby_shore_anchors(player_pos, profile.kind)) do
					if spawn_anchor_wildlife(entry, profile.species) then return end
				end
			end
		end
	end
	if wildlife_enabled and natural_spawning_enabled and natural_spawning_enabled() then
		if earth_rabbit_scheduler_ready then
			local max_rabbits = bounded_count_setting("fm_earth_mob_max_rabbits", 4, 32)
			if max_rabbits > 0 and active_rabbit_count(player_pos) < max_rabbits then
				local pasture_entries = nearby_pasture_anchors(player_pos)
				for _, entry in ipairs(pasture_entries) do
					if spawn_pasture_rabbit(entry) then return end
				end
				if #pasture_entries == 0 and core.settings:get_bool(
						"fm_earth_mob_unmapped_rabbits", true) then
					local fallback = unmapped_pasture_entry(player_pos)
					if fallback and spawn_pasture_rabbit(fallback) then return end
				end
			end
		end
		local regional_profiles = {
	{species = "freeminer:snow_hare", enabled = "fm_earth_mob_snow_hares",
			maximum = "fm_earth_mob_max_snow_hares", cap = 2,
			ready = earth_snow_hare_scheduler_ready},
			{species = "freeminer:dune_hare", enabled = "fm_earth_mob_dune_hares",
					maximum = "fm_earth_mob_max_dune_hares", cap = 2,
					ready = earth_dune_hare_scheduler_ready},
			{species = "freeminer:desert_fox", enabled = "fm_earth_mob_desert_foxes",
					maximum = "fm_earth_mob_max_desert_foxes", cap = 1,
					ready = earth_desert_fox_scheduler_ready},
			{species = "freeminer:cliff_goat", enabled = "fm_earth_mob_cliff_goats",
					maximum = "fm_earth_mob_max_cliff_goats", cap = 2,
					ready = earth_cliff_goat_scheduler_ready},
		}
		for _, profile in ipairs(regional_profiles) do
			local max_species = bounded_count_setting(profile.maximum, profile.cap, 16)
			if profile.ready and core.settings:get_bool(profile.enabled, true) and max_species > 0 and
					active_pasture_species_count(player_pos, profile.species) < max_species then
				for _, entry in ipairs(nearby_pasture_anchors(player_pos)) do
					if spawn_pasture_species(entry, profile.species) then return end
				end
			end
		end
	end
	if earth_sheep_scheduler_ready and wildlife_enabled and natural_spawning_enabled and
			natural_spawning_enabled() and
			core.settings:get_bool("fm_earth_mob_sheep", true) then
		local max_sheep = bounded_count_setting("fm_earth_mob_max_sheep", 3, 16)
		if max_sheep > 0 and active_pasture_species_count(
				player_pos, "freeminer:sheep") < max_sheep then
			for _, entry in ipairs(nearby_pasture_anchors(player_pos)) do
				if spawn_pasture_sheep(entry) then return end
			end
		end
	end
	if earth_cow_scheduler_ready and wildlife_enabled and natural_spawning_enabled and
			natural_spawning_enabled() and
			core.settings:get_bool("fm_earth_mob_cows", true) then
		local max_cows = bounded_count_setting("fm_earth_mob_max_cows", 3, 16)
		if max_cows > 0 and active_pasture_species_count(
				player_pos, "freeminer:cow") < max_cows then
			for _, entry in ipairs(nearby_pasture_anchors(player_pos)) do
				if spawn_pasture_species(entry, "freeminer:cow") then return end
			end
		end
	end
end)

local function wildlife_anchor_spawn_status(center, entry, species, max_setting,
		default_max, ready, enabled_setting)
	local natural_spawning_enabled = core.native_mob_natural_spawning_enabled
	local max_count = bounded_count_setting(max_setting, default_max, 32)
	if ready == false then return "wildlife_scheduler_unavailable" end
	if enabled_setting and not core.settings:get_bool(enabled_setting, true) then
		return "species_disabled"
	end
	if not core.settings:get_bool("fm_earth_mob_wildlife", true) then
		return "wildlife_disabled"
	end
	if not natural_spawning_enabled or not natural_spawning_enabled() then
		return "natural_spawning_disabled"
	end
	if max_count == 0 then return "wildlife_cap_zero" end
	if active_local_wildlife_count(center, species) >= max_count then
		return "wildlife_population_limit"
	end
	if entry.distance2 < 16 * 16 or entry.distance2 > 36 * 36 then
		return "outside_wildlife_spawn_distance_4_to_6"
	end
	local climate = spawn_climate_bounds(species)
	if not climate then return "climate_definition_unavailable" end
	local marker_key = "wildlife:" .. species:gsub(":", "_") .. ":" .. entry.key
	local marker = read_spawn_record(marker_key)
	if marker == nil then return "spawn_marker_unavailable" end
	local now = math.floor(core.get_gametime and core.get_gametime() or os.time())
	local pending_since = marker:match("^pending:(%d+)$")
	if pending_since then
		pending_since = tonumber(pending_since)
		if pending_since and pending_since <= now and
				now - pending_since >= WILDLIFE_MARKER_RETRY_SECONDS then
			marker = ""
		else
			return "wildlife_spawn_pending"
		end
	end
	if marker == "active" or marker == "1" or marker:match("^active:") then
		return "active_marker_starts_empty_site_delay"
	end
	if marker ~= "" then
		local missing_since = tonumber(marker:match("^missing:(%d+)$"))
		local respawn_delay = bounded_integer_setting(
			"fm_earth_mob_wildlife_respawn_seconds", 1800, 60, 604800)
		if not missing_since then return "invalid_marker_starts_empty_site_delay" end
		if now < missing_since then return "clock_rollback_restarts_empty_site_delay" end
		if now - missing_since < respawn_delay then return "wildlife_respawn_cooldown" end
	end
	local spawn_positions = {
	entry.anchor.pos}
	local aquatic = species == "freeminer:reed_fish" or species == "freeminer:clownfish"
	if aquatic then
		spawn_positions = {}
		for _, offset in ipairs(pasture_spawn_offsets) do
			for dy = 0, -2, -1 do
				spawn_positions[#spawn_positions + 1] = {x=entry.anchor.pos.x+offset.x,
					y=entry.anchor.pos.y+dy, z=entry.anchor.pos.z+offset.z}
			end
		end
	end
	if species == "freeminer:rat" then
		spawn_positions = {
			{x=entry.anchor.pos.x+2,y=entry.anchor.pos.y,z=entry.anchor.pos.z},
			{x=entry.anchor.pos.x-2,y=entry.anchor.pos.y,z=entry.anchor.pos.z},
			{x=entry.anchor.pos.x,y=entry.anchor.pos.y,z=entry.anchor.pos.z+2},
			{x=entry.anchor.pos.x,y=entry.anchor.pos.y,z=entry.anchor.pos.z-2},
		}
	end
	local saw_site, saw_climate, last_site_reason, last_climate_reason, last_habitat_reason =
		false, false, nil, nil, nil
	for _, candidate in ipairs(spawn_positions) do
		local site_ok, site_reason, habitat_rejection = true
		if aquatic then
			habitat_rejection = aquatic_habitat_reason(species, candidate)
		else
			site_ok, site_reason = freeminer_earth_mobs.check_site(
				{pos=candidate}, "", species, candidate)
			habitat_rejection = (species == "freeminer:reed_bird" or
				species == "freeminer:gull") and shore_habitat_reason(candidate, species) or nil
		end
		if site_ok then
			saw_site = true
			local climate_reason = not habitat_rejection and
				spawn_climate_reason(candidate, climate) or nil
			if not habitat_rejection and not climate_reason then
				saw_climate = true
				break
			end
			last_habitat_reason = habitat_rejection or last_habitat_reason
			last_climate_reason = climate_reason or last_climate_reason
		else
			last_site_reason = site_reason
		end
	end
	if not saw_site then
		return "site_invalid:" .. tostring(last_site_reason or "unknown")
	end
	if not saw_climate then
		return last_habitat_reason or last_climate_reason or "climate_unavailable"
	end
	return "eligible_subject_to_insert_checks"
end

local function pasture_spawn_status(center, entry, species, max_setting,
		default_max, ready, enabled_setting)
	local natural_spawning_enabled = core.native_mob_natural_spawning_enabled
	local max_count = bounded_count_setting(max_setting, default_max, 32)
	if ready == false then return "pasture_scheduler_unavailable" end
	if enabled_setting and not core.settings:get_bool(enabled_setting, true) then
		return "species_disabled"
	end
	if not core.settings:get_bool("fm_earth_mob_wildlife", true) then
		return "wildlife_disabled"
	end
	if not natural_spawning_enabled or not natural_spawning_enabled() then
		return "natural_spawning_disabled"
	end
	if max_count == 0 then return "wildlife_cap_zero" end
	if active_pasture_species_count(center, species) >= max_count then
		return "wildlife_population_limit"
	end
	if entry.distance2 < 20 * 20 or entry.distance2 > 32 * 32 then
		return "outside_pasture_spawn_distance_20_to_32"
	end
	local latitude_reason = wildlife_latitude_reason(entry.anchor, species)
	if latitude_reason then return latitude_reason end
	local marker = read_spawn_record("wildlife:" .. species:gsub(":", "_") ..
		":" .. entry.key)
	if marker == nil then return "spawn_marker_unavailable" end
	local pending_since = marker:match("^pending:(%d+)$")
	local now = math.floor(core.get_gametime and core.get_gametime() or os.time())
	if marker:match("^pending:") then
		pending_since = tonumber(pending_since)
		if pending_since and pending_since <= now and
				now - pending_since < WILDLIFE_MARKER_RETRY_SECONDS then
			return "wildlife_spawn_pending"
		end
		-- The pasture spawner clears malformed, future-dated, and expired
		-- pending markers before attempting insertion.
		marker = ""
	end
	if marker == "active" or marker == "1" or marker:match("^active:") then
		return "active_marker_starts_empty_site_delay"
	end
	if marker ~= "" then
		local missing_since = tonumber(marker:match("^missing:(%d+)$"))
		local delay = bounded_integer_setting(
			"fm_earth_mob_wildlife_respawn_seconds", 1800, 60, 604800)
		if not missing_since then
			return "invalid_marker_starts_empty_site_delay"
		end
		if now < missing_since then
			return "clock_rollback_restarts_empty_site_delay"
		end
		if now - missing_since < delay then return "wildlife_respawn_cooldown" end
	end
	local climate = spawn_climate_bounds(species)
	if not climate then return "climate_definition_unavailable" end
	local candidate, result = pasture_spawn_candidate(entry.anchor, species, climate)
	if candidate then return "eligible_subject_to_insert_checks" end
	if not result.saw_site then
		return "site_invalid:" .. tostring(result.site_reason or "unknown")
	end
	if not result.saw_pasture then return "unsuitable_pasture_floor" end
	if result.habitat_reason then return "habitat_" .. result.habitat_reason end
	return "climate_" .. tostring(result.climate_reason or "unavailable")
end

local function start_anchor_rebuild(name, horizontal_radius, vertical_radius)
	if not anchor_rebuild_restore_checked then poll_anchor_rebuilds() end
	if anchor_rebuild_batch then return false, "An Earth anchor rebuild batch is already running" end
	if type(core.request_earth_mob_anchor_rebuild) ~= "function" or
			type(core.poll_earth_mob_anchor_rebuild) ~= "function" then
		return false, "Read-only Earth anchor rebuild API is unavailable"
	end
	local player = core.get_player_by_name(name)
	local position = player and player:get_pos()
	if not position then return false, "Player position unavailable" end
	local chunksize = tonumber(core.get_mapgen_setting("chunksize"))
	if not chunksize or chunksize < 1 or chunksize > 64 then
		return false, "Earth mapgen chunk size is unavailable or invalid"
	end
	local span = math.floor(chunksize * 16)
	local center = containing_mapgen_chunk_min(position, chunksize)
	local queue = {}
	for dy = -vertical_radius, vertical_radius do
		for dx = -horizontal_radius, horizontal_radius do
			for dz = -horizontal_radius, horizontal_radius do
				queue[#queue+1] = {x=center.x + dx * span,
					y=center.y + dy * span, z=center.z + dz * span,
					distance=dx*dx + dy*dy + dz*dz}
			end
		end
	end
	table.sort(queue, function(a, b)
		if a.distance ~= b.distance then return a.distance < b.distance end
		if a.y ~= b.y then return a.y < b.y end
		if a.x ~= b.x then return a.x < b.x end
		return a.z < b.z
	end)
	for _, chunk in ipairs(queue) do chunk.distance = nil end
	local batch = {player=name, queue=queue, total=#queue, next_index=1,
		completed=0, failed=0, anchors=0, next_attempt=os.time()}
	local ok, serialized = pcall(core.serialize, {version=1,
		identity=cache_identity, player=batch.player,
		queue=batch.queue, next_index=batch.next_index, completed=batch.completed,
		failed=batch.failed, anchors=batch.anchors})
	if not ok or type(serialized) ~= "string" then
		return false, "Could not serialize Earth anchor rebuild state"
	end
	local saved, result = pcall(storage.set_string, storage,
		"anchor_rebuild:state", serialized)
	if not saved or result == false then
		return false, "Could not persist Earth anchor rebuild state"
	end
	anchor_rebuild_batch = batch
	return true, string.format("Queued %d Earth anchor chunks; nearest chunks run first",
#queue)
end

core.register_chatcommand("earth_mob_rebuild_anchors", {
	description = "Rebuild Earth mob anchors for the mapgen chunk at your position",
	privs = {server=true},
	func = function(name)
		return start_anchor_rebuild(name, 0, 0)
	end,
})

core.register_chatcommand("earth_mob_rebuild_district", {
	description = "Rebuild Earth mob anchors in a bounded mapgen-chunk district",
	privs = {server = true},
	params = "[horizontal_radius 0-7] [vertical_radius 0-1]",
	func = function(name, param)
		local horizontal_text, vertical_text = param:match("^(%d*)%s*(%d*)$")
		local horizontal = horizontal_text == "" and 1 or tonumber(horizontal_text)
		local vertical = vertical_text == "" and 0 or tonumber(vertical_text)
		if not horizontal or horizontal > 7 or not vertical or vertical > 1 then
			return false, "Usage: /earth_mob_rebuild_district " ..
				"[horizontal_radius 0-7] [vertical_radius 0-1]"
		end
		local count = (2 * horizontal + 1) ^ 2 * (2 * vertical + 1)
		if count > MAX_ADMIN_ANCHOR_REBUILD_CHUNKS then
			return false, "District rebuild is limited to " ..
				MAX_ADMIN_ANCHOR_REBUILD_CHUNKS .. " chunks"
		end
		return start_anchor_rebuild(name, horizontal, vertical)
	end,
})

core.register_chatcommand("earth_mob_anchor_info", {
	description = "Inspect the nearest cached Earth mob anchor",
	privs = {server=true},
	func = function(name)
		local player = core.get_player_by_name(name)
		local pos = player and player:get_pos()
		if not pos then return false, "Player position unavailable" end
		nearby_persistent_batches(pos)
		local nearest, distance2, conflict, conflict_distance2
		for _, anchors in pairs(batches) do
			for _, anchor in ipairs(anchors) do
				local p = anchor.pos
				local dx, dy, dz = p.x-pos.x, p.y-pos.y, p.z-pos.z
				local d2 = dx*dx + dy*dy + dz*dz
				if source_counts[source_key(anchor)] > 1 and d2 <= 128*128 and
						(not conflict_distance2 or d2 < conflict_distance2) then
					conflict, conflict_distance2 = anchor, d2
				end
				if source_counts[source_key(anchor)] == 1 and d2 <= 128*128 and
						(not distance2 or d2 < distance2) then
					nearest, distance2 = anchor, d2
				end
			end
		end
		if not nearest then
			if conflict then
				return true, string.format("Earth mob anchor source=%s:%s is ambiguous across cached chunks",
						conflict.source_type, conflict.source_id)
			end
			local fallback = unmapped_pasture_entry(pos)
			if fallback then
				local fallback_status
				if not core.settings:get_bool("fm_earth_mob_unmapped_rabbits", true) then
					fallback_status = "unmapped_rabbits_disabled"
				else
					fallback_status = pasture_spawn_status(pos, fallback,
						"freeminer:rabbit", "fm_earth_mob_max_rabbits", 4,
						earth_rabbit_scheduler_ready)
				end
				return true, string.format("No cached Earth mob anchor within 128 nodes; " ..
					"unmapped rabbit candidate=%d,%d,%d spawn=%s", fallback.anchor.pos.x,
					fallback.anchor.pos.y, fallback.anchor.pos.z, fallback_status)
			end
			return true, "No cached Earth mob anchor within 128 nodes"
		end
		local valid, reason = freeminer_earth_mobs.check_site(nearest, "")
		local p = nearest.pos
		local dx, dy, dz = p.x - pos.x, p.y - pos.y, p.z - pos.z
		local route = "out_of_probe_range"
		if not valid then
			route = "site_invalid"
		elseif math.abs(dx) <= 24 and math.abs(dy) <= 24 and math.abs(dz) <= 24 then
			if type(core.native_mob_has_ground_path) == "function" then
				route = core.native_mob_has_ground_path(pos, p, 1, 2) and "reachable" or
					"unreachable"
			else
				route = "path_api_unavailable"
			end
		end
		local spawn_status = "this anchor kind does not spawn a mob"
		if nearest.kind == 1 then
			if core.settings and core.settings.get_bool and
					not core.settings:get_bool("fm_earth_mob_citizens", true) then
				spawn_status = "citizens_disabled"
			elseif not valid then
				spawn_status = "site_invalid:" .. tostring(reason)
			else
				local street_anchors = nearby_street_anchors(pos)
				local max_pedestrians = citizen_population_target(pos, street_anchors)
				local record_key = "citizen:" .. source_key(nearest)
				if max_pedestrians == 0 then
					spawn_status = "pedestrian_cap_zero"
				elseif active_pedestrian_count(pos, street_anchors) >= max_pedestrians then
					spawn_status = "pedestrian_population_limit"
				else
					local saved_citizen = read_spawn_record(record_key)
					if saved_citizen == nil then
						spawn_status = "citizen_record_unavailable"
					elseif saved_citizen ~= "" then
						spawn_status = "citizen_anchor_already_registered"
					else
						local schedule, roam_radius = schedule_state(p, nearest.longitude)
						if schedule == "home" then
							spawn_status = "eligible_subject_to_insert_checks"
						else
							local path_checks, connected = 0, false
							for _, candidate in ipairs(street_anchors) do
								local target = candidate.anchor.pos
								local dx, dy, dz = target.x-p.x, target.y-p.y, target.z-p.z
								local target_distance2 = dx*dx+dy*dy+dz*dz
								local hx, hy, hz = target.x-p.x, target.y-p.y, target.z-p.z
								if candidate.key ~= source_key(nearest) and
										target_distance2 >= 3*3 and target_distance2 <= 32*32 and
									hx*hx+hy*hy+hz*hz <= roam_radius*roam_radius and
									freeminer_earth_mobs.check_site(candidate.anchor, "") then
									path_checks = path_checks + 1
									if path_checks > 8 then break end
									if type(core.native_mob_has_ground_path) == "function" and
											core.native_mob_has_ground_path(p, target, 1, 2) then
										connected = true
										break
									end
								end
							end
							spawn_status = connected and "eligible_subject_to_insert_checks" or
								"no_connected_street_destination_in_bounded_sample"
						end
					end
				end
			end
		elseif nearest.kind == 5 then
			local selected
			for _, entry in ipairs(nearby_pasture_anchors(pos)) do
				if entry.key == source_key(nearest) then selected = entry; break end
			end
			if selected then
				spawn_status = "rabbit=" .. pasture_spawn_status(pos, selected,
					"freeminer:rabbit", "fm_earth_mob_max_rabbits", 4,
					earth_rabbit_scheduler_ready) .. " snow_hare=" ..
					pasture_spawn_status(pos, selected, "freeminer:snow_hare",
					"fm_earth_mob_max_snow_hares", 2,
					earth_snow_hare_scheduler_ready, "fm_earth_mob_snow_hares") ..
					" dune_hare=" .. pasture_spawn_status(pos, selected,
					"freeminer:dune_hare", "fm_earth_mob_max_dune_hares", 2,
					earth_dune_hare_scheduler_ready, "fm_earth_mob_dune_hares") ..
				" desert_fox=" .. pasture_spawn_status(pos, selected,
				"freeminer:desert_fox", "fm_earth_mob_max_desert_foxes", 1,
				earth_desert_fox_scheduler_ready, "fm_earth_mob_desert_foxes") ..
				" cliff_goat=" .. pasture_spawn_status(pos, selected,
					"freeminer:cliff_goat", "fm_earth_mob_max_cliff_goats", 2,
					earth_cliff_goat_scheduler_ready, "fm_earth_mob_cliff_goats") ..
				" sheep=" ..
					pasture_spawn_status(pos, selected, "freeminer:sheep",
					"fm_earth_mob_max_sheep", 3, earth_sheep_scheduler_ready,
					"fm_earth_mob_sheep") .. " cow=" ..
					pasture_spawn_status(pos, selected, "freeminer:cow",
					"fm_earth_mob_max_cows", 3, earth_cow_scheduler_ready,
					"fm_earth_mob_cows")
			else
				spawn_status = "anchor_outside_scheduler_sample"
			end
		elseif nearest.kind == 8 or nearest.kind == 9 then
			local selected
			for _, entry in ipairs(nearby_shore_anchors(pos, nearest.kind)) do
				if entry.key == source_key(nearest) then selected = entry; break end
			end
			if selected then
				local profiles = nearest.kind == 8 and {
					{"reed_bird", "freeminer:reed_bird", "fm_earth_mob_max_reed_birds",
						4, earth_reed_bird_scheduler_ready, "fm_earth_mob_reed_birds"},
					{"reed_fish", "freeminer:reed_fish", "fm_earth_mob_max_reed_fish",
						3, earth_reed_fish_scheduler_ready, "fm_earth_mob_reed_fish"},
				} or {
					{"gull", "freeminer:gull", "fm_earth_mob_max_gulls",
						3, earth_gull_scheduler_ready, "fm_earth_mob_gulls"},
					{"clownfish", "freeminer:clownfish", "fm_earth_mob_max_clownfish",
						2, earth_clownfish_scheduler_ready, "fm_earth_mob_clownfish"},
				}
				spawn_status = ""
				for _, profile in ipairs(profiles) do
					spawn_status = spawn_status .. (#spawn_status > 0 and " " or "") ..
						profile[1] .. "=" .. wildlife_anchor_spawn_status(pos, selected,
							profile[2], profile[3], profile[4], profile[5], profile[6])
				end
			else
				spawn_status = "anchor_outside_scheduler_sample"
			end
		elseif nearest.kind == 1 or nearest.kind == 3 then
			local anchors = nearest.kind == 3 and nearby_parks(pos) or
				nearby_street_anchors(pos)
			local selected
			for _, entry in ipairs(anchors) do
				if entry.key == source_key(nearest) then selected = entry;
	break end end if selected then if nearest.kind ==
			3 then spawn_status = "bird="..wildlife_anchor_spawn_status(pos, selected,
			"freeminer:bird", "fm_earth_mob_max_birds", 6, earth_bird_scheduler_ready,
			"fm_earth_mob_birds") else spawn_status =
			"cat="..wildlife_anchor_spawn_status(pos, selected, "freeminer:cat",
						   "fm_earth_mob_max_cats", 6, true)
					.." rat="..wildlife_anchor_spawn_status(pos, selected,
							"freeminer:rat", "fm_earth_mob_max_rats", 8,
							earth_rat_scheduler_ready, "fm_earth_mob_rats")
							end else spawn_status =
					"anchor_outside_scheduler_sample" end end local geographic =
							nearest.latitude and
									string.format(" latitude=%.6f longitude=%.6f",
											nearest.latitude, nearest.longitude) or
							" geographic_position=unavailable" local
									workplace_names = {[1] = "office",
									[2] = "retail",
									[3] = "education",
									[4] = "healthcare",
									[5] = "food",
					[6] = "civic",
					[7] = "market",
					[8] = "transit",
					[9] = "farm"} local workplace =
									nearest.kind == 7 and
											(" workplace="..(
													workplace_names
															[nearest.workplace_kind] or
													"untyped")) or
									"" if nearest.kind == 7 then spawn_status =
											"workplace_destination_only" end return true,
				   string.format(
						   "Earth mob anchor kind=%d source=%s:%s revision=%s pos=%d,%d,%d%s%s distance=%.1f site=%s route=%s spawn=%s",
						   nearest.kind, nearest.source_type, nearest.source_id,
						   source_revision, p.x, p.y, p.z, geographic, workplace,
						   math.sqrt(distance2), valid and "clear" or reason, route,
						   spawn_status) end,
})

core.register_chatcommand("earth_mob_rebuild_status", {
	description = "Show Earth mob anchor rebuild queue status",
	privs = {server=true},
	func = function()
		if not earth_anchor_cache.state.background_rebuild_restore_checked then
			return true, "Earth anchor background rebuild state is loading"
		end
		if earth_anchor_cache.state.background_rebuild_restore_failed then
			return true, "Earth anchor background rebuild state could not be read; automatic resume is disabled"
		end
		local now = os.time()
		local retry_ready, retry_waiting, retry_next = 0, 0, nil
		for _, retry in ipairs(earth_anchor_cache.state.background_rebuild_retry_queue) do
			if retry.retry_after <= now then
				retry_ready = retry_ready + 1
			else
				retry_waiting = retry_waiting + 1
				retry_next = math.min(retry_next or retry.retry_after, retry.retry_after)
			end
		end
		local batch = earth_anchor_cache.state.background_rebuild_batch
		if not batch then
			if #earth_anchor_cache.state.background_rebuild_retry_queue == 0 then
				return true, "Earth anchor background rebuild idle; no deferred failed chunks"
			end
			local wait = retry_next and math.max(0, retry_next - now) or 0
			return true, string.format("Earth anchor background rebuild idle; %d failed chunks ready, %d waiting (next in %ds)",
				retry_ready, retry_waiting, wait)
		end
		local remaining = math.max(0, #batch.queue - batch.next_index + 1)
		local wait = retry_next and math.max(0, retry_next - now) or 0
		return true, string.format("Earth anchor background rebuild: %d/%d done, %d current-batch failures, %d chunks remaining, %s; %d failed chunks ready and %d waiting (next in %ds)",
			batch.completed + batch.failed, #batch.queue, batch.failed, remaining,
			batch.active and "worker active" or "worker idle",
			retry_ready, retry_waiting, wait)
	end,
})
