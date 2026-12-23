-- Terrestrial anchors only identify the shore. Fish admission rechecks the
-- complete underwater position and its depth before native insertion.
return function(core)
local function valid_box(box)
	if type(box) ~= "table" or #box ~= 6 then return false end
		for index = 1, 6 do
			if type(box[index]) ~= "number" or box[index] ~= box[index] or
					box[index] < -8 or box[index] > 8 then
				return false
			end
		end
	return box[1] <= box[4] and box[2] <= box[5] and box[3] <= box[6]
end
local function overlap(a, b)
	return a[1] < b[4] and a[4] > b[1] and a[2] < b[5] and a[5] > b[2] and
		a[3] < b[6] and a[6] > b[3]
end
local function finite_position(position, limit)
	if type(position) ~= "table" then return false end
	for _, axis in ipairs({"x", "y", "z"}) do
		local value = position[axis]
		if type(value) ~= "number" or value ~= value or value == math.huge or
				value == -math.huge or value < -limit or value > limit then
			return false
		end
	end
	return position.y > -limit and position.y < limit
end

local function check_site(core, species, position)
	if type(core.native_earth_mob_aquatic_site) == "function" then
		return core.native_earth_mob_aquatic_site(species, position)
	end
	local limit = core.get_native_mob_position_limit()
	local definition = core.registered_native_mobs[species]
	if type(limit) ~= "number" or limit <= 0 or not definition or
			definition.swims ~= true then
		return false, "aquatic_species_unavailable"
	end
	if not finite_position(position, limit) then return false, "outside mob range" end
	local properties = definition.initial_properties
	local box = properties and properties.collisionbox or
		{-0.25, -0.25, -0.25, 0.25, 0.25, 0.25}
	if not valid_box(box) then return false, "invalid collisionbox" end
	local min_cell = {x=math.floor(position.x + box[1] + 0.5),
		y=math.floor(position.y + box[2] + 0.5),
		z=math.floor(position.z + box[3] + 0.5)}
	local max_cell = {x=math.floor(position.x + box[4] + 0.5),
		y=math.floor(position.y + box[5] + 0.5),
		z=math.floor(position.z + box[6] + 0.5)}
	local cells = (max_cell.x-min_cell.x+1) * (max_cell.y-min_cell.y+1) *
		(max_cell.z-min_cell.z+1)
	if min_cell.x < -limit or max_cell.x > limit or min_cell.y <= -limit or
			max_cell.y >= limit or min_cell.z < -limit or max_cell.z > limit or
			max_cell.x-min_cell.x > 15 or max_cell.y-min_cell.y > 15 or
			max_cell.z-min_cell.z > 15 or cells < 1 or cells > 256 then
		return false, "outside mob range"
	end
	local candidate = {position.x+box[1], position.y+box[2], position.z+box[3],
		position.x+box[4], position.y+box[5], position.z+box[6]}
	for x = min_cell.x, max_cell.x do
		for y = min_cell.y, max_cell.y do
			for z = min_cell.z, max_cell.z do
				local local_box = {candidate[1]-x, candidate[2]-y, candidate[3]-z,
					candidate[4]-x, candidate[5]-y, candidate[6]-z}
				if overlap(local_box, {-.5,-.5,-.5,.5,.5,.5}) then
					local p = {x=x,y=y,z=z}
					local node = core.get_node_or_nil(p)
					local def = node and core.registered_nodes[node.name]
					if not def or node.name == "ignore" then return false, "unloaded" end
					if core.is_protected(p, "") then return false, "protected" end
					if (def.liquidtype or "none") == "none" or
							core.get_item_group(node.name, "water") <= 0 or
							core.get_item_group(node.name, "lava") > 0 or
							(def.damage_per_second or 0) > 0 then
						return false, "body_not_in_safe_water"
					end
				end
			end
		end
	end
	local radius = math.max(math.abs(box[1]), math.abs(box[3]),
		math.abs(box[4]), math.abs(box[6])) + 8.1
	for _, object in ipairs(core.get_objects_inside_radius(position, radius)) do
		local object_pos = object:get_pos()
		local object_properties
		if object_pos then
			object_properties = type(object.get_properties) == "function" and
				object:get_properties() or {physical=true,
					collisionbox={-.3,-.5,-.3,.3,.5,.3}}
		end
		if object_properties and object_properties.physical then
			local other_box = valid_box(object_properties.collisionbox) and
				object_properties.collisionbox or {-.3,-.5,-.3,.3,.5,.3}
			local other = {object_pos.x+other_box[1], object_pos.y+other_box[2],
				object_pos.z+other_box[3], object_pos.x+other_box[4],
				object_pos.y+other_box[5], object_pos.z+other_box[6]}
			if overlap(candidate, other) then return false, "occupied" end
		end
	end
	return true
end

local function habitat_reason(species, position)
	local clear, reason = check_site(core, species, position)
	if not clear then return reason end
	local maximum = species == "freeminer:reed_fish" and 5 or 8
	if type(core.native_mob_spawn_water_depth) ~= "function" then
		return "water_depth_probe_unavailable"
	end
	local cache = {}
	local ok, suitable = pcall(core.native_mob_spawn_water_depth,
		position, 1, maximum, cache)
	if not ok or type(suitable) ~= "boolean" then return "water_depth_probe_unavailable" end
	if not suitable then return "unsuitable_water_depth_or_floor" end
	return nil
end


return {habitat_reason = habitat_reason, check_site = check_site}
end
