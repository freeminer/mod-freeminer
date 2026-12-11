-- Habitat and climate checks plus population markers for Earth wildlife.
return function(deps)
local MOB_ANCHOR_POSITION_LIMIT = deps.MOB_ANCHOR_POSITION_LIMIT
local POPULATION_RADIUS = deps.POPULATION_RADIUS
local WILDLIFE_MARKER_RETRY_SECONDS = deps.WILDLIFE_MARKER_RETRY_SECONDS
local bounded_integer_setting = deps.bounded_integer_setting
local finalize_wildlife_spawn = deps.finalize_wildlife_spawn
local find_native_mob_at_home = deps.find_native_mob_at_home
local nearby_anchors = deps.nearby_anchors
local read_spawn_record = deps.read_spawn_record
local write_spawn_record = deps.write_spawn_record
local write_wildlife_active_marker = deps.write_wildlife_active_marker

local function active_pasture_species_count(center, species)
	if type(core.count_native_mob_species_near) == "function" then
		local ok, count = pcall(core.count_native_mob_species_near,
			center, species, POPULATION_RADIUS)
		if ok and type(count) == "number" and count >= 0 then return count end
	end
	local count = 0
	local objects = core.get_objects_inside_radius(center, POPULATION_RADIUS)
	if #objects > 128 then return 128 end
	for _, object in ipairs(objects) do
		if object:get_pos() and not object:is_player() then
			local info = (core.get_native_mob_identity or
				core.get_native_mob_info)(object)
			if info and info.name == species then count = count + 1 end
		end
	end
	return count
end

local function active_rabbit_count(center)
	return active_pasture_species_count(center, "freeminer:rabbit")
end

local function finite_climate_value(value)
	return type(value) == "number" and value == value and
		value ~= math.huge and value ~= -math.huge
end

local function spawn_climate_bounds(species)
	local definitions = core.registered_native_mobs
	local definition = type(definitions) == "table" and definitions[species]
	local min_temperature = definition and definition.spawn_min_temperature
	local max_temperature = definition and definition.spawn_max_temperature
	local min_humidity = definition and definition.spawn_min_humidity or 0
	local max_humidity = definition and definition.spawn_max_humidity or 100
	if not finite_climate_value(min_temperature) or not finite_climate_value(max_temperature) or
			not finite_climate_value(min_humidity) or not finite_climate_value(max_humidity) or
			min_temperature > max_temperature or min_humidity < 0 or
			max_humidity > 100 or min_humidity > max_humidity then
		return nil
	end
	return {
		min_temperature = min_temperature,
		max_temperature = max_temperature,
		min_humidity = min_humidity,
		max_humidity = max_humidity,
	}
end

local function spawn_climate_reason(pos, bounds)
	local temperature = core.get_native_mob_heat(pos)
	if not finite_climate_value(temperature) then return "temperature_unavailable" end
	if temperature < bounds.min_temperature or temperature > bounds.max_temperature then
		return "temperature_outside_species_range"
	end
	if bounds.min_humidity > 0 or bounds.max_humidity < 100 then
		local humidity = core.get_native_mob_humidity(pos)
		if not finite_climate_value(humidity) then return "humidity_unavailable" end
		if humidity < bounds.min_humidity or humidity > bounds.max_humidity then
			return "humidity_outside_species_range"
		end
	end
	return nil
end

local function wildlife_latitude_reason(anchor, species)
	if species ~= "freeminer:snow_hare" and species ~= "freeminer:dune_hare" and
			species ~= "freeminer:desert_fox" then
		return nil
	end
	if not finite_climate_value(anchor.latitude) or
			anchor.latitude < -90 or anchor.latitude > 90 then
		return "geographic_latitude_unavailable"
	end
	local absolute_latitude = math.abs(anchor.latitude)
	if species == "freeminer:snow_hare" then
		local minimum = bounded_integer_setting(
			"fm_earth_mob_snow_hare_min_abs_latitude", 45, 0, 90)
		if absolute_latitude < minimum then return "outside_cold_latitude_range" end
	elseif species == "freeminer:dune_hare" then
		local maximum = bounded_integer_setting(
			"fm_earth_mob_dune_hare_max_abs_latitude", 25, 0, 90)
		if absolute_latitude > maximum then return "outside_dune_latitude_range" end
	else
		local maximum = bounded_integer_setting(
				"fm_earth_mob_desert_fox_max_abs_latitude", 30, 0, 90)
		if absolute_latitude > maximum then return "outside_desert_fox_region" end
	end
	return nil
end

local function is_pasture_floor(pos)
	local floor = core.get_node_or_nil({x=pos.x,y=pos.y-1,z=pos.z})
	if not floor or floor.name == "ignore" then return false end
	return floor.name:find("grass", 1, true) ~= nil or
			core.get_item_group(floor.name, "mob_forage") > 0 or
			core.get_item_group(floor.name, "spreading_dirt_type") > 0 or
			core.get_item_group(floor.name, "earth_pasture") > 0
end

local pasture_spawn_offsets = {
	{x=0,z=0}, {x=2,z=0}, {x=-2,z=0}, {x=0,z=2}, {x=0,z=-2},
	{x=2,z=2}, {x=-2,z=2}, {x=2,z=-2}, {x=-2,z=-2},
}

local function pasture_spawn_candidate(anchor, species, climate)
	local site_reason, saw_site, saw_pasture, climate_reason
	local candidates = {}
	local p = anchor.pos
	for _, offset in ipairs(pasture_spawn_offsets) do
		local candidate = {x=p.x + offset.x, y=p.y, z=p.z + offset.z}
		local clear, reason = freeminer_earth_mobs.check_site(
			anchor, "", species, candidate)
		if clear then
			saw_site = true
			if is_pasture_floor(candidate) then
				saw_pasture = true
				local climate_rejection = spawn_climate_reason(candidate, climate)
				if not climate_rejection then
					candidates[#candidates + 1] = candidate
				else
					climate_reason = climate_rejection
				end
			end
		else
			site_reason = reason
		end
	end
	if #candidates > 0 then return candidates end
	return nil, {
		site_reason = site_reason,
		saw_site = saw_site,
		saw_pasture = saw_pasture,
		climate_reason = climate_reason,
	}
end

local function spawn_pasture_species(entry, species)
	local anchor, key = entry.anchor, entry.key
	local p = anchor.pos
	if wildlife_latitude_reason(anchor, species) then return false end
	local climate = spawn_climate_bounds(species)
	if not climate then return false end
	-- Stay inside the nearby object-activation area so an unloaded saved animal
	-- is not mistaken for a removed one and duplicated at its home anchor.
	if entry.distance2 < 20 * 20 or entry.distance2 > 32 * 32 then return false end
	local marker_key = "wildlife:" .. species:gsub(":", "_") .. ":" .. key
	local marker = read_spawn_record(marker_key)
	if marker == nil then return false end
	local now = math.floor(core.get_gametime and core.get_gametime() or os.time())
	local expected_guid = marker:match("^active:(.+)$")
	local recovered = find_native_mob_at_home(p, species, p, anchor.terrain_fallback,
		expected_guid)
	if recovered == nil then return false end
	if recovered then
		-- Recover the spawn-before-marker crash window and resume an animal
		-- whose saved active object has just been loaded again.
		if not write_wildlife_active_marker(marker_key, recovered) then
			return false
		end
		return false
	end
	local pending_since = marker:match("^pending:(%d+)$")
	if pending_since then
		pending_since = tonumber(pending_since)
		if not pending_since or pending_since > now then
			-- A reset or malformed timestamp cannot keep a site reserved forever.
			marker = ""
			if not write_spawn_record(marker_key, marker) then return false end
		elseif now - pending_since < WILDLIFE_MARKER_RETRY_SECONDS then
			return false
		else
			-- No matching active animal was found above. The interrupted insertion
			-- can be retried with the same stable anchor identity.
			marker = ""
			if not write_spawn_record(marker_key, marker) then return false end
		end
	end
	local respawn_delay = bounded_integer_setting(
		"fm_earth_mob_wildlife_respawn_seconds", 1800, 60, 604800)
	local missing_since
	if marker == "" then
		-- A site that has never spawned is immediately eligible.
	elseif marker == "active" or marker == "1" or marker:match("^active:") then
		-- The animal disappeared (or this is a legacy permanent marker). Start
		-- the replacement cooldown only after observing the empty site.
		if not write_spawn_record(marker_key, "missing:" .. tostring(now)) then return false end
		return false
	else
		missing_since = tonumber(marker:match("^missing:(%d+)$"))
		if not missing_since then
			if not write_spawn_record(marker_key, "missing:" .. tostring(now)) then return false end
			return false
		end
		if now < missing_since then
			if not write_spawn_record(marker_key, "missing:" .. tostring(now)) then return false end
			return false
		end
		if now - missing_since < respawn_delay then return false end
	end
	-- Mapped meadow centers can land on a fence, a crop, or a climate edge.
	-- Probe a deterministic, bounded ring so a nearby valid pasture cell can
	-- serve the same stable anchor without adding random retries or map emerges.
	local spawn_positions = pasture_spawn_candidate(anchor, species, climate)
	if not spawn_positions then return false end
	local pending_marker = "pending:" .. tostring(now)
	if not write_spawn_record(marker_key, pending_marker) then return false end
	for _, spawn_pos in ipairs(spawn_positions) do
		local ok, object, reason = pcall(core.add_native_mob, spawn_pos, species,
			{wild=true, home=p})
		if not ok then
			-- The call may have inserted the mob before an activation callback threw.
			-- Preserve the pending marker so a later pass can reconcile by home.
			core.log("warning", "[freeminer_earth_mobs] uncertain pasture spawn for " ..
				species .. " at anchor " .. key .. "; retaining pending marker")
			return false
		end
		if object then
			if not finalize_wildlife_spawn(marker_key, object, species, key) then
				return false
			end
			core.log("action", "[freeminer_earth_mobs] spawned " .. species .. " at " ..
				core.pos_to_string(spawn_pos) .. " from pasture anchor " .. key)
			return true
		end
		if reason ~= "active_object_insertion_failed" then break end
	end
	if read_spawn_record(marker_key) == pending_marker and
			not write_spawn_record(marker_key, "") then
		core.log("warning", "[freeminer_earth_mobs] could not clear rejected pasture " ..
			"spawn marker for " .. species .. " at anchor " .. key)
	end
	return false
end

local function spawn_pasture_rabbit(entry)
	return spawn_pasture_species(entry, "freeminer:rabbit")
end

local function unmapped_pasture_entry(center)
	if type(center) ~= "table" or not finite_climate_value(center.x) or
			not finite_climate_value(center.y) or not finite_climate_value(center.z) then
		return nil
	end
	local cell_size = 64
	local cell_x = math.floor(center.x / cell_size)
	local cell_z = math.floor(center.z / cell_size)
	local x = cell_x * cell_size + math.floor(cell_size / 2)
	local z = cell_z * cell_size + math.floor(cell_size / 2)
	if math.abs(x) >= MOB_ANCHOR_POSITION_LIMIT - 3 or
			math.abs(z) >= MOB_ANCHOR_POSITION_LIMIT - 3 then return nil end
	local d2 = (x-center.x)^2 + (z-center.z)^2
	if d2 < 20*20 or d2 > 32*32 then return nil end
	local point
	local top_y = math.min(math.floor(center.y + 8), MOB_ANCHOR_POSITION_LIMIT - 2)
	local bottom_y = math.max(math.floor(center.y - 32), -MOB_ANCHOR_POSITION_LIMIT + 2)
	for y = top_y, bottom_y, -1 do
		local floor = {x=x,y=y,z=z}
		local above = {x=x,y=y+1,z=z}
		local node = core.get_node_or_nil(floor)
		local def = node and core.registered_nodes[node.name]
		local air = core.get_node_or_nil(above)
		if def and def.walkable and (def.liquidtype or "none") == "none" and
				air and air.name == "air" and is_pasture_floor(above) and
				not core.is_protected(floor,"") and not core.is_protected(above,"") then
			point = above
			break
		end
	end
	if not point then return nil end
	-- Keep mapped pasture ownership authoritative, including anchors in batches
	-- that have not yet been loaded into the in-memory cache.
	if #nearby_anchors(point,5,96,128) > 0 then return nil end
	return {
		anchor={kind=5,pos=point,terrain_fallback=true},
		key="terrain_" .. tostring(cell_x) .. "_" .. tostring(cell_z),
		distance2=d2,
	}
end

local function spawn_pasture_sheep(entry)
	return spawn_pasture_species(entry, "freeminer:sheep")
end

local function active_local_wildlife_count(center, species)
	if type(core.count_native_mob_species_near) == "function" then
		local ok, count = pcall(core.count_native_mob_species_near,
			center, species, POPULATION_RADIUS)
		if ok and type(count) == "number" and count >= 0 then return count end
	end
	local count = 0
	local objects = core.get_objects_inside_radius(center, POPULATION_RADIUS)
	if #objects > 128 then return 128 end
	for _, object in ipairs(objects) do
		if object:get_pos() and not object:is_player() then
			local info = (core.get_native_mob_identity or
				core.get_native_mob_info)(object)
			if info and info.name == species then count = count + 1 end
		end
	end
	return count
end

local function spawn_anchor_wildlife(entry, species)
	local anchor, key = entry.anchor, entry.key
	local climate = spawn_climate_bounds(species)
	if not climate then return false end
	-- Keep street wildlife inside the nearby object activation band so an
	-- unloaded saved animal is not mistaken for removal.
	if entry.distance2 < 16 * 16 or entry.distance2 > 36 * 36 then return false end
	local species_key = species:gsub(":", "_")
	local marker_key = "wildlife:" .. species_key .. ":" .. key
	local marker = read_spawn_record(marker_key)
	if marker == nil then return false end
	local now = math.floor(core.get_gametime and core.get_gametime() or os.time())
	local expected_guid = marker:match("^active:(.+)$")
	local recovered = find_native_mob_at_home(anchor.pos, species, anchor.pos, nil,
		expected_guid)
	if recovered == nil then return false end
	if recovered then
		if not write_wildlife_active_marker(marker_key, recovered) then
			return false
		end
		return false
	end
	local pending_since = marker:match("^pending:(%d+)$")
	if pending_since then
		pending_since = tonumber(pending_since)
		if not pending_since or pending_since > now then
			marker = ""
			if not write_spawn_record(marker_key, marker) then return false end
		elseif now - pending_since < WILDLIFE_MARKER_RETRY_SECONDS then
			return false
		else
			marker = ""
			if not write_spawn_record(marker_key, marker) then return false end
		end
	end
	local respawn_delay = bounded_integer_setting(
		"fm_earth_mob_wildlife_respawn_seconds", 1800, 60, 604800)
	local missing_since
	if marker == "" then
	elseif marker == "active" or marker == "1" or marker:match("^active:") then
		if not write_spawn_record(marker_key, "missing:" .. tostring(now)) then return false end
		return false
	else
		missing_since = tonumber(marker:match("^missing:(%d+)$"))
		if not missing_since then
			if not write_spawn_record(marker_key, "missing:" .. tostring(now)) then return false end
			return false
		end
		if now < missing_since then
			if not write_spawn_record(marker_key, "missing:" .. tostring(now)) then return false end
			return false
		end
		if now - missing_since < respawn_delay then return false end
	end
	local spawn_positions = {
	anchor.pos}
	if species == "freeminer:rat" then
		spawn_positions = {
			{x=anchor.pos.x+2,y=anchor.pos.y,z=anchor.pos.z},
			{x=anchor.pos.x-2,y=anchor.pos.y,z=anchor.pos.z},
			{x=anchor.pos.x,y=anchor.pos.y,z=anchor.pos.z+2},
			{x=anchor.pos.x,y=anchor.pos.y,z=anchor.pos.z-2},
		}
	end
	local valid_positions = {}
	for _, candidate in ipairs(spawn_positions) do
		local valid = freeminer_earth_mobs.check_site(
			{pos=candidate}, "", species, candidate)
		if valid and not spawn_climate_reason(candidate, climate) then
			valid_positions[#valid_positions + 1] = candidate
		end
	end
	if #valid_positions == 0 then return false end
	local pending_marker = "pending:" .. tostring(now)
	if not write_spawn_record(marker_key, pending_marker) then return false end
	for _, spawn_pos in ipairs(valid_positions) do
		local ok, object, reason = pcall(core.add_native_mob, spawn_pos, species,
			{wild=true, home=anchor.pos})
		if not ok then
			-- The call may have inserted the mob before an activation callback threw.
			-- Preserve the pending marker so a later pass can reconcile by home.
			core.log("warning", "[freeminer_earth_mobs] uncertain street spawn for " ..
				species .. " at anchor " .. key .. "; retaining pending marker")
			return false
		end
		if object then
			if not finalize_wildlife_spawn(marker_key, object, species, key) then
				return false
			end
			core.log("action", "[freeminer_earth_mobs] spawned " .. species .. " at " ..
				core.pos_to_string(spawn_pos) .. " from street anchor " .. key)
			return true
		end
		if reason ~= "active_object_insertion_failed" then break end
	end
	if read_spawn_record(marker_key) == pending_marker and
			not write_spawn_record(marker_key, "") then
		core.log("warning", "[freeminer_earth_mobs] could not clear rejected street " ..
			"spawn marker for " .. species .. " at anchor " .. key)
	end
	return false
end


return {
	active_pasture_species_count = active_pasture_species_count,
	active_rabbit_count = active_rabbit_count,
	finite_climate_value = finite_climate_value,
	spawn_climate_bounds = spawn_climate_bounds,
	spawn_climate_reason = spawn_climate_reason,
	wildlife_latitude_reason = wildlife_latitude_reason,
	is_pasture_floor = is_pasture_floor,
	pasture_spawn_candidate = pasture_spawn_candidate,
	spawn_pasture_species = spawn_pasture_species,
	spawn_pasture_rabbit = spawn_pasture_rabbit,
	unmapped_pasture_entry = unmapped_pasture_entry,
	spawn_pasture_sheep = spawn_pasture_sheep,
	active_local_wildlife_count = active_local_wildlife_count,
	spawn_anchor_wildlife = spawn_anchor_wildlife,
}
end
