-- Incremental surveys do not emerge blocks or edit terrain. Callers may select
-- exact node names or a bounded `group:<name>` selector from their adapter.
local api = freeminer_villagers
api.QUARRY_DESCENT_CLEARANCE_REACH = 2.5

function api.is_food_resource(name)
	if type(name) ~= "string" then return false end
	if api._meal_values and api._meal_values[name] ~= nil then return true end
	local definition = core.registered_items[name] or core.registered_nodes[name]
	for group, value in pairs(definition and definition.groups or {}) do
		if type(group) == "string" and (group == "food" or
				group:match("^food_")) and type(value) == "number" and value > 0 then
			return true
		end
	end
	return false
end
local crop_soil_adapters = {}

local function valid_crop_soil_profile(profile)
	return type(profile) == "table" and
		type(profile.base) == "string" and core.registered_nodes[profile.base] and
		type(profile.dry) == "string" and core.registered_nodes[profile.dry] and
		type(profile.wet) == "string" and core.registered_nodes[profile.wet]
end

-- Other games may expose crop-compatible soil without Farming's node metadata.
-- Keep the adapter declarative and bounded: it may describe at most 64 soils,
-- and the mutation callback is invoked only by the journaled prepare_soil job.
function api.register_crop_soil_adapter(name, definition)
	if type(name) ~= "string" or #name < 1 or #name > 64 or
		not name:match("^[%w_%-:]+$") or type(definition) ~= "table" or
		type(definition.soils) ~= "table" or type(definition.prepare) ~= "function" or
		(definition.is_irrigated ~= nil and type(definition.is_irrigated) ~= "function") then
		return false, "invalid crop soil adapter"
	end
	if crop_soil_adapters[name] then return false, "crop soil adapter already registered" end
	local soils, count = {}, 0
	for node_name, profile in pairs(definition.soils) do
		count = count + 1
		if count > 64 or type(node_name) ~= "string" or
			not core.registered_nodes[node_name] or not valid_crop_soil_profile(profile) then
			return false, "invalid crop soil adapter profile"
		end
		for _, existing in pairs(crop_soil_adapters) do
			if existing.soils[node_name] then
				return false, "crop soil already has an adapter"
			end
		end
		soils[node_name] = {base=profile.base, dry=profile.dry, wet=profile.wet}
	end
	if count == 0 then return false, "crop soil adapter has no soils" end
	crop_soil_adapters[name] = {soils=soils, prepare=definition.prepare,
		is_irrigated=definition.is_irrigated}
	return true
end

function api.get_crop_soil_profile(node_name)
	local node_def = type(node_name) == "string" and core.registered_nodes[node_name]
	local profile = node_def and node_def.soil
	if valid_crop_soil_profile(profile) then
		return {base=profile.base, dry=profile.dry, wet=profile.wet}
	end
	for name, adapter in pairs(crop_soil_adapters) do
		profile = adapter.soils[node_name]
		if profile then
			return {base=profile.base, dry=profile.dry, wet=profile.wet,
				adapter=name}
		end
	end
	return nil
end

function api.crop_soil_irrigated(pos, node_name, adapter_name)
	local adapter = adapter_name and crop_soil_adapters[adapter_name]
	if adapter_name and not adapter then return false end
	if adapter and type(adapter.is_irrigated) == "function" then
		local ok, irrigated = pcall(adapter.is_irrigated, pos, node_name)
		return ok and irrigated == true
	end
	return api.default_wheat_irrigation_near(pos)
end

function api.prepare_crop_soil(adapter_name, tool, object, pointed, actor)
	if not adapter_name then return api.use_default_wheat_hoe(tool, object, pointed, actor) end
	local adapter = crop_soil_adapters[adapter_name]
	if not adapter then return nil end
	local ok, result = pcall(adapter.prepare, tool, object, pointed, actor)
	if not ok or not result or type(result.to_string) ~= "function" then return nil end
	return result
end

function api.crop_soil_adapter_exists(name)
	return name == nil or crop_soil_adapters[name] ~= nil
end

function api.survey_resource_area(village_id, area_id, node_names, cursor, limit,
		include_probes)
	include_probes = include_probes == true
	local village, err = api.get(village_id)
	if not village then return nil, err end
	local area
	for _, candidate in ipairs(village.resource_areas or {}) do
		if candidate.id == area_id then area = candidate; break end
	end
	if not area then return nil, "unknown area" end
	if type(node_names) ~= "table" or #node_names < 1 or #node_names > 32 then
		return nil, "invalid node names"
	end
	local accepted, groups = {}, {}
	for index, name in ipairs(node_names) do
		if type(name) ~= "string" or #name > 128 or
				(not name:match("^[%w_-]+:[%w_-]+$") and
						not name:match("^group:[%w_-]+$")) then
			return nil, "invalid node names"
		end
		local group = name:match("^group:(.+)$")
		if group then groups[#groups + 1] = group else accepted[name] = true end
	end
	for index in pairs(node_names) do
		if type(index) ~= "number" or index % 1 ~= 0 or index < 1 or index > #node_names then
			return nil, "invalid node names"
		end
	end
	local sx = area.max.x - area.min.x + 1
	local sy = area.max.y - area.min.y + 1
	local sz = area.max.z - area.min.z + 1
	local volume = sx * sy * sz
	cursor = cursor == nil and 0 or cursor
	limit = limit == nil and 64 or limit
	if type(cursor) ~= "number" or cursor ~= cursor or cursor % 1 ~= 0 or
			cursor < 0 or cursor >= volume or type(limit) ~= "number" or limit ~= limit or
			limit % 1 ~= 0 or limit < 1 or limit > 64 then
		return nil, "invalid survey range"
	end
	local matches, unavailable, protected = {}, 0, 0
	local stop = math.min(cursor + limit, volume)
	local native_scan
	if type(core.native_village_scan_resource_area) == "function" then
		local ok, result = pcall(core.native_village_scan_resource_area,
			area.min, area.max, node_names, cursor, limit, include_probes == true)
		if ok and type(result) == "table" and type(result.matches) == "table" and
				type(result.unavailable) == "number" and type(result.examined) == "number" and
				(result.next_cursor == nil or type(result.next_cursor) == "number") then
			native_scan = result
		end
	end
	if native_scan then
		unavailable = native_scan.unavailable
		local valid = unavailable >= 0 and unavailable % 1 == 0 and
			native_scan.examined == stop - cursor and
			unavailable <= native_scan.examined and
			((stop < volume and native_scan.next_cursor == stop) or
				(stop == volume and native_scan.next_cursor == nil))
		for _, match in ipairs(native_scan.matches) do
			if type(match) ~= "table" or type(match.pos) ~= "table" or
					type(match.pos.x) ~= "number" or type(match.pos.y) ~= "number" or
					type(match.pos.z) ~= "number" or type(match.name) ~= "string" or
					type(match.param2) ~= "number" or match.param2 < 0 or
					match.param2 > 255 or match.param2 % 1 ~= 0 then
				valid = false
				break
			end
			if include_probes then
				local function valid_probe(node)
					return node == nil or (type(node) == "table" and
						type(node.name) == "string" and
						type(node.stable_support) == "boolean")
				end
				local probes = match.probes
				if type(match.stable_support) ~= "boolean" or type(probes) ~= "table" or
						not valid_probe(probes.above) or not valid_probe(probes.below) or
						not valid_probe(probes.vertical_floor) or
						not valid_probe(probes.surface_head) or
						type(probes.sides) ~= "table" or #probes.sides ~= 4 then
					valid = false
					break
				end
				for _, side in ipairs(probes.sides) do
					if type(side) ~= "table" or not valid_probe(side.standing) or
							not valid_probe(side.head) or not valid_probe(side.floor) then
						valid = false
						break
					end
				end
				if not valid then break end
			end
		end
		if valid then
			for _, match in ipairs(native_scan.matches) do
				if core.is_protected(match.pos, area.actor) then
					protected = protected + 1
				else
					matches[#matches + 1] = match
				end
			end
			return {matches=matches, unavailable=unavailable, protected=protected,
				examined=native_scan.examined, next_cursor=native_scan.next_cursor}
		end
		unavailable = 0
	end
	for index = cursor, stop - 1 do
		local pos = {x = area.min.x + index % sx,
			y = area.min.y + math.floor(index / sx) % sy,
			z = area.min.z + math.floor(index / (sx * sy))}
		local node = api.is_safe_node_position(pos) and core.get_node_or_nil(pos)
		if not node or node.name == "ignore" then
			unavailable = unavailable + 1
		else
			local matched = accepted[node.name] == true
			if not matched then
				for _, group in ipairs(groups) do
					if core.get_item_group(node.name, group) > 0 then
						matched = true
						break
					end
				end
			end
			if matched and core.is_protected(pos, area.actor) then
				protected = protected + 1
			elseif matched then
				matches[#matches + 1] = {pos = pos, name = node.name, param2 = node.param2 or 0}
			end
		end
	end
	return {matches = matches, unavailable = unavailable, protected = protected, examined = stop - cursor,
		next_cursor = stop < volume and stop or nil}
end

-- Field areas contain soil positions. Growth remains controlled by farming.
local function registered_farming_crop_stage(node_name)
	local farming_mod = rawget(_G, "farming")
	if type(node_name) ~= "string" or not farming_mod or
			type(farming_mod.registered_plants) ~= "table" then
		return nil
	end
	local modname, plantname, stage = node_name:match(
		"^([%w_-]+):([%w_-]+)_(%d+)$")
	if not modname then
		modname, plantname = node_name:match("^([%w_-]+):seed_([%w_-]+)$")
	end
	local plant = plantname and farming_mod.registered_plants[plantname]
	if not plant or type(plant.steps) ~= "number" or plant.steps < 1 then
		return nil
	end
	if stage then
		stage = tonumber(stage)
		if stage and stage >= 1 and stage <= plant.steps and
				core.get_item_group(node_name, plantname) == stage then
			return stage, plant.steps
		end
	elseif node_name == modname .. ":seed_" .. plantname then
		return 0, plant.steps
	end
	return nil
end

function api.survey_default_wheat_field(village_id, area_id, cursor, limit, registered_crops)
	local village, err = api.get(village_id)
	if not village then return nil, err end
	local area
	for _, candidate in ipairs(village.resource_areas or {}) do
		if candidate.id == area_id and candidate.kind == "field" then area = candidate; break end
	end
	if not area then return nil, "unknown field" end
	-- Include soils registered by other Farming mods so their mature crops can
	-- be surveyed and harvested through the generic crop adapter.
	local survey, survey_error = api.survey_resource_area(village_id, area_id,
			{"group:soil"}, cursor, limit)
	if not survey then return nil, survey_error end
	local result = {examined=survey.examined, unavailable=survey.unavailable,
			protected=survey.protected, dry=0, low_light=0,
			unknown_light=0,
			next_cursor=survey.next_cursor, empty={}, plantable={}, growing={}, mature={}}
	local wheat = core.registered_nodes["farming:wheat_1"]
	local min_light = wheat and wheat.minlight or 10
	for _, match in ipairs(survey.matches) do
		if match.name == "farming:soil" then result.dry = result.dry + 1 end
		local soil = match.pos
		local crop_pos = {x=soil.x, y=soil.y+1, z=soil.z}
		local node = api.is_safe_node_position(crop_pos) and core.get_node_or_nil(crop_pos)
		if not node or node.name == "ignore" then
			result.unavailable = result.unavailable + 1
		elseif core.is_protected(crop_pos, area.actor) then
			result.protected = result.protected + 1
		else
			local entry = {pos=crop_pos, soil=soil, name=node.name, param2=node.param2 or 0}
			-- Match Farming's daytime light check so a site remains plantable
			-- when the village planner happens to run during night.
			local light = core.get_node_light(crop_pos, 0.5)
			entry.light = light
			if light == nil then
				result.unknown_light = result.unknown_light + 1
			elseif light < min_light then
				result.low_light = result.low_light + 1
			end
			if node.name == "air" then
				result.empty[#result.empty + 1] = entry
				if match.name == "farming:soil_wet" then
					result.plantable[#result.plantable + 1] = entry
				end
			else
				local stage, steps = registered_farming_crop_stage(node.name)
				if stage ~= nil and stage == steps and
						(not registered_crops or registered_crops[node.name]) then
					result.mature[#result.mature + 1] = entry
				elseif stage ~= nil and stage < steps then
					result.growing[#result.growing + 1] = entry
				elseif node.name == "farming:wheat_8" and
						(not registered_crops or registered_crops[node.name]) then
					result.mature[#result.mature + 1] = entry
				elseif node.name == "farming:seed_wheat" or
						node.name:match("^farming:wheat_[1-7]$") then
					result.growing[#result.growing + 1] = entry
				end
			end
		end
	end
	return result
end

function api.is_default_crop_climate_suitable(seed_name, crop_pos)
	if type(seed_name) ~= "string" or #seed_name > 128 or
			not api.is_safe_node_position(crop_pos) then
		return false, "invalid crop position or seed"
	end
	local modname, plantname = seed_name:match("^([%w_-]+):seed_([%w_-]+)$")
	local farming_mod = rawget(_G, "farming")
	local plant = modname and farming_mod and
			farming_mod.registered_plants and farming_mod.registered_plants[plantname]
	if not plant then return false, "crop definition unavailable" end
	local crop_def = core.registered_nodes[modname .. ":" .. plantname .. "_1"]
	if not crop_def then return false, "crop definition unavailable" end
	-- Farming's ABM checks light at daytime. With the default time-of-day
	-- argument, get_node_light uses the current day/night ratio and can reject
	-- otherwise valid fields whenever a villager plans during night.
	local light = core.get_node_light(crop_pos, 0.5)
	-- Farming's growth ABM only rejects light below minlight; it does not
	-- enforce maxlight. In MTG, full sunlight is LIGHT_SUN (15) while maxlight
	-- is LIGHT_MAX (14), so an upper-bound check would reject open-air fields.
	if type(light) ~= "number" or light ~= light or
			light < (crop_def.minlight or 1) then
		return false, "crop outside light range"
	end
	if type(default) ~= "table" or not default.weather then return true end
	-- Farming's registered plants do not define climate bounds by default.
	-- Weather-enabled worlds should enforce only limits a crop actually sets;
	-- requiring all four fields made ordinary wheat impossible to plant.
	local check_heat = plant.heat_min ~= nil or plant.heat_max ~= nil
	local check_humidity = plant.humidity_min ~= nil or plant.humidity_max ~= nil
	if not check_heat and not check_humidity then return true end
	local function valid_range(minimum, maximum)
		return type(minimum) == "number" and type(maximum) == "number" and
			minimum == minimum and maximum == maximum and
			math.abs(minimum) < math.huge and math.abs(maximum) < math.huge and
			minimum <= maximum
	end
	if (check_heat and not valid_range(plant.heat_min, plant.heat_max)) or
			(check_humidity and not valid_range(plant.humidity_min, plant.humidity_max)) then
		return false, "invalid crop climate range"
	end
	local heat, humidity
	if check_heat then
		if type(core.get_heat) ~= "function" then return false, "heat data unavailable" end
		heat = core.get_heat(crop_pos)
		if type(heat) ~= "number" or heat ~= heat or math.abs(heat) == math.huge then
			return false, "heat data unavailable"
		end
		if heat < plant.heat_min or heat > plant.heat_max then
			return false, "crop outside heat range"
		end
	end
	if check_humidity then
		if type(core.get_humidity) ~= "function" then
			return false, "humidity data unavailable"
		end
		humidity = core.get_humidity(crop_pos)
		if type(humidity) ~= "number" or humidity ~= humidity or
				math.abs(humidity) == math.huge then
			return false, "humidity data unavailable"
		end
		if humidity < plant.humidity_min or humidity > plant.humidity_max then
			return false, "crop outside humidity range"
		end
	end
	return true
end

function api.is_registered_crop_soil_suitable(seed_name, soil_name)
	if type(seed_name) ~= "string" or type(soil_name) ~= "string" then
		return false, "invalid crop soil request"
	end
	local modname, plantname = seed_name:match("^([%w_-]+):seed_([%w_-]+)$")
	local farming_mod = rawget(_G, "farming")
	local plant = modname and farming_mod and farming_mod.registered_plants and
			farming_mod.registered_plants[plantname]
	if not plant or type(plant.fertility) ~= "table" then
		return false, "crop fertility definition unavailable"
	end
	for _, group in pairs(plant.fertility) do
		if type(group) == "string" and #group > 0 and
				core.get_item_group(soil_name, group) > 0 then
			return true
		end
	end
	return false, "soil does not match crop fertility"
end

function api.default_wheat_irrigation_near(pos)
	if type(pos) ~= "table" then return false end
	for dx = -3, 3 do
		for dy = -3, 3 do
			for dz = -3, 3 do
				if math.abs(dx) + math.abs(dy) + math.abs(dz) <= 3 then
					local check = {x=pos.x+dx, y=pos.y+dy, z=pos.z+dz}
					if api.is_safe_node_position(check) then
						local node = core.get_node_or_nil(check)
						if node and node.name ~= "ignore" and
							core.get_item_group(node.name, "water") > 0 then
							return true
						end
					end
				end
			end
		end
	end
	return false
end

function api.survey_default_tillable_field(village_id, area_id, cursor, limit, seed_name)
	local village, err = api.get(village_id)
	if not village then return nil, err end
	local area
	for _, candidate in ipairs(village.resource_areas or {}) do
		if candidate.id == area_id and candidate.kind == "field" then
			area = candidate
			break
		end
	end
	if not area then return nil, "unknown field" end
	cursor = cursor == nil and 0 or cursor
	limit = limit == nil and 32 or limit
	if type(cursor) ~= "number" or cursor ~= cursor or cursor % 1 ~= 0 or cursor < 0 or
			type(limit) ~= "number" or limit ~= limit or limit % 1 ~= 0 or
			limit < 1 or limit > 64 then
		return nil, "invalid survey range"
	end
	local sx = area.max.x - area.min.x + 1
	local sy = area.max.y - area.min.y + 1
	local sz = area.max.z - area.min.z + 1
	local volume = sx * sy * sz
	if sx < 1 or sy < 1 or sz < 1 or volume > 1048576 or cursor >= volume then
		return nil, "invalid field bounds or cursor"
	end
	local stop = math.min(cursor + limit, volume)
	local result = {tillable={}, unavailable=0, protected=0, examined=stop-cursor,
		next_cursor=stop < volume and stop or nil}
	local modname, plantname
	if type(seed_name) == "string" then
		modname, plantname = seed_name:match("^([%w_-]+):seed_([%w_-]+)$")
	end
	local first_stage = modname and core.registered_nodes[modname .. ":" .. plantname .. "_1"]
	local wheat = core.registered_nodes["farming:wheat_1"]
	local min_light = first_stage and first_stage.minlight or
		(seed_name and 1 or (wheat and wheat.minlight or 10))
	for index = cursor, stop - 1 do
		local soil = {x=area.min.x + index % sx,
			y=area.min.y + math.floor(index / sx) % sy,
			z=area.min.z + math.floor(index / (sx * sy))}
		if not api.is_safe_node_position(soil) then
			result.unavailable = result.unavailable + 1
		else
			local node = core.get_node_or_nil(soil)
			if not node or node.name == "ignore" then
				result.unavailable = result.unavailable + 1
			elseif core.get_item_group(node.name, "soil") == 1 then
				local crop = {x=soil.x, y=soil.y+1, z=soil.z}
				local above = api.is_safe_node_position(crop) and core.get_node_or_nil(crop)
				local soil_def = api.get_crop_soil_profile(node.name)
				if not above or above.name == "ignore" then
					result.unavailable = result.unavailable + 1
				elseif core.is_protected(soil, area.actor) or core.is_protected(crop, area.actor) then
					result.protected = result.protected + 1
				elseif above.name == "air" and soil_def and
						type(soil_def.base) == "string" and
						type(soil_def.dry) == "string" and
						type(soil_def.wet) == "string" and
						core.registered_nodes[soil_def.base] and
						core.registered_nodes[soil_def.dry] and
						core.registered_nodes[soil_def.wet] and
						(core.get_node_light(crop, 0.5) or 0) >= min_light and
						(not seed_name or api.is_default_crop_climate_suitable(seed_name, crop)) and
						-- Fertility belongs to the soil produced by hoeing, not the
						-- untouched base node. Default dirt itself lacks farming's
						-- grassland group even though its wet soil is wheat-compatible.
						(not seed_name or api.is_registered_crop_soil_suitable(
							seed_name, soil_def.wet)) and
						api.crop_soil_irrigated(soil, node.name,
							soil_def and soil_def.adapter) then
					result.tillable[#result.tillable + 1] = {soil=soil, name=node.name,
						param2=node.param2 or 0}
				end
			end
		end
	end
	return result
end

local function valid_pos(pos)
	if type(pos) ~= "table" then return false end
	for _, axis in ipairs({"x", "y", "z"}) do
		local n = pos[axis]
		if type(n) ~= "number" or n ~= n or n % 1 ~= 0 or n < -300000 or n > 300000 then
			return false
		end
	end
	return true
end

-- A wood resource area may intentionally contain only the trunk column. The
-- worker needs a reachable stance beside the trunk; keep the work node inside
-- the declared area and bound the stance to the normal wood interaction reach.
local function wood_reach_distance_sq(work, standing)
	local dx, dy, dz = work.x - standing.x, work.y - standing.y, work.z - standing.z
	-- A worker can reach upward from its body, rather than from its feet.
	if dy > 0 then dy = math.max(0, dy - 1) end
	return dx * dx + dy * dy + dz * dz
end

function api.resource_standing_allowed(village, area_id, work, standing)
	if not valid_pos(work) or not valid_pos(standing) or
			not api.in_approved_area(village, work, area_id) then return false end
	if api.in_approved_area(village, standing, area_id) then return true end
	local area = api.area_for(village, area_id)
	if not area or area.kind ~= "wood" then
		return false
	end
	local dx, dz = standing.x - work.x, standing.z - work.z
	local horizontal_distance_sq = dx * dx + dz * dz
	local distance_sq = wood_reach_distance_sq(work, standing)
	return horizontal_distance_sq > 0 and distance_sq <= 5
end

-- This validates a candidate, not a route or the eventual node mutation.
function api.inspect_resource_site(village_id, area_id, work, standing, expected,
		interaction_radius)
	local village, err = api.get(village_id)
	if not village then return nil, err end
	local area
	for _, candidate in ipairs(village.resource_areas or {}) do
		if candidate.id == area_id then area = candidate; break end
	end
	if not area or not valid_pos(work) or not valid_pos(standing) then
		return nil, "invalid area or position"
	end
	if area.kind == "wood" then
		if not api.resource_standing_allowed(village, area_id, work, standing) then
			return nil, "standing position outside resource area"
		end
	elseif area.kind ~= "stone" and area.kind ~= "field" then
		for _, axis in ipairs({"x", "y", "z"}) do
			if standing[axis] < area.min[axis] or standing[axis] > area.max[axis] then
				return nil, "standing position outside resource area"
			end
		end
	end
	local bounds_work=work
	local observed=api.is_safe_node_position(work) and core.get_node_or_nil(work)
	if area.kind=="field" and ((expected and type(expected.name)=="string" and
		expected.name:match("^farming:wheat_%d$")) or
		(expected and type(expected.name)=="string" and
			core.get_item_group(expected.name,"flora")>0) or
		(not expected and observed and (observed.name:match("^farming:wheat_%d$") or
			core.get_item_group(observed.name,"flora")>0))) then
		bounds_work={x=work.x,y=work.y-1,z=work.z}
	end
	local dx, dy, dz = work.x - standing.x, work.y - standing.y, work.z - standing.z
	local wood_dx, wood_dz = standing.x - work.x, standing.z - work.z
	local wood_horizontal_distance_sq = wood_dx * wood_dx + wood_dz * wood_dz
	local wood_distance_sq = wood_reach_distance_sq(work, standing)
	local wood_standing = area.kind == "wood" and
		wood_horizontal_distance_sq > 0 and wood_distance_sq <= 5
	local vertical_mining = area.kind == "stone" and dx == 0 and dz == 0 and
		(dy == 1 or dy == -1)
	local surface_mining = vertical_mining and dy == -1 and
		work.y == area.max.y and standing.y == area.max.y + 1
	for _, axis in ipairs({"x", "y", "z"}) do
		if bounds_work[axis] < area.min[axis] or bounds_work[axis] > area.max[axis] then
			return nil, "work outside resource area"
		end
		if area.kind == "stone" and
				(standing[axis] < area.min[axis] or standing[axis] > area.max[axis]) and
				(not surface_mining or axis ~= "y") then
			return nil, "standing position outside resource area"
		end
	end
	if area.kind == "wood" and not wood_standing then
		for _, axis in ipairs({"x", "y", "z"}) do
			if standing[axis] < area.min[axis] or standing[axis] > area.max[axis] then
				return nil, "standing position outside resource area"
			end
		end
	end
	local max_distance_sq = area.kind == "wood" and 5 or 4
	if interaction_radius ~= nil then
		if (area.kind ~= "stone" and area.kind ~= "path_repair") or
				type(interaction_radius) ~= "number" or
				interaction_radius ~= interaction_radius or interaction_radius < 1 or
				interaction_radius > api.QUARRY_DESCENT_CLEARANCE_REACH then
			return nil, "invalid interaction radius"
		end
		max_distance_sq = math.max(max_distance_sq, interaction_radius * interaction_radius)
	end
	local distance_sq = area.kind == "wood" and wood_distance_sq or
		dx * dx + dy * dy + dz * dz
	if distance_sq > max_distance_sq or
			(dx * dx + dz * dz == 0 and not vertical_mining) then
		return nil, "worksite out of reach"
	end
	local below = {x=standing.x, y=standing.y-1, z=standing.z}
	local above = {x=standing.x, y=standing.y+1, z=standing.z}
	if not api.is_safe_node_position(work) or not api.is_safe_node_position(standing) then
		return nil, "worksite outside node API range"
	end
	local node = core.get_node_or_nil(work)
	local feet = core.get_node_or_nil(standing)
	local head = core.get_node_or_nil(above)
	local floor = core.get_node_or_nil(below)
	local definitions = core.registered_nodes
	local node_def = node and definitions[node.name]
	local feet_def = feet and definitions[feet.name]
	local head_def = head and definitions[head.name]
	local floor_def = floor and definitions[floor.name]
	if not node_def or not feet_def or not head_def or not floor_def then
		return nil, "worksite unavailable"
	end
	if node.name == "ignore" or feet.name == "ignore" or head.name == "ignore" or floor.name == "ignore" then
		return nil, "worksite unavailable"
	end
	if not floor_def.walkable or feet_def.walkable or
			(head_def.walkable and not vertical_mining) or
			(floor_def.damage_per_second or 0) > 0 or (feet_def.damage_per_second or 0) > 0 or
			(head_def.damage_per_second or 0) > 0 or
			(feet_def.liquidtype and feet_def.liquidtype ~= "none" and
				not (api.is_shallow_standing_water and
					api.is_shallow_standing_water(feet, floor, head, standing))) or
			(head_def.liquidtype and head_def.liquidtype ~= "none") or
			(vertical_mining and (not node_def.walkable or
				(node_def.damage_per_second or 0) > 0 or
				(node_def.liquidtype and node_def.liquidtype ~= "none") or
				core.get_item_group(node.name, "falling_node") > 0)) then
		return nil, "unsafe standing position"
	end
	if core.is_protected(work, area.actor) or core.is_protected(standing, area.actor) or
			core.is_protected(below, area.actor) or core.is_protected(work, "") or
			core.is_protected(standing, "") or core.is_protected(below, "") then
		return nil, "worksite protected"
	end
	if expected and (node.name ~= expected.name or (node.param2 or 0) ~= expected.param2) then
		return nil, "resource changed"
	end
	return {name=node.name, param2=node.param2 or 0, actor=area.actor, kind=area.kind}
end

-- Field areas contain soil nodes; standing is the worker's adjacent feet node.
function api.inspect_default_wheat_plant_site(village_id, area_id, soil, standing)
	local site, err = api.inspect_resource_site(village_id, area_id, soil, standing)
	if not site then return nil, err end
	local approach = core.get_node_or_nil(standing)
	if not approach or approach.name ~= "air" then return nil, "field approach is occupied" end
	if site.kind ~= "field" or site.name ~= "farming:soil_wet" then
		return nil, "field soil is not wet"
	end
	local crop = {x=soil.x, y=soil.y+1, z=soil.z}
	if not api.is_safe_node_position(crop) then return nil, "crop outside node API range" end
	local node = core.get_node_or_nil(crop)
	if not node or node.name == "ignore" then return nil, "crop position unavailable" end
	if node.name ~= "air" then return nil, "crop position occupied" end
	local suitable, suitability_error =
			api.is_default_crop_climate_suitable("farming:seed_wheat", crop)
	if not suitable then return nil, suitability_error end
	if core.is_protected(crop, site.actor) or core.is_protected(soil, "") or
			core.is_protected(crop, "") then return nil, "field protected" end
	return {soil=soil, crop=crop, actor=site.actor, soil_param2=site.param2}
end

function api.inspect_registered_crop_plant_site(village_id, area_id, soil, standing,
		seed_name, expected_soil)
	local seed_mod, plantname
	if type(seed_name) == "string" then
		seed_mod, plantname = seed_name:match("^([%w_-]+):seed_([%w_-]+)$")
	end
	local farming_mod = rawget(_G, "farming")
	local plant = seed_mod and farming_mod and farming_mod.registered_plants and
			farming_mod.registered_plants[plantname]
	local seed_def = seed_name and core.registered_items[seed_name]
	if not plant or not seed_def or not core.registered_nodes[seed_mod .. ":" .. plantname .. "_1"] then
		return nil, "registered crop unavailable"
	end
	local site, err = api.inspect_resource_site(village_id, area_id, soil, standing,
		expected_soil)
	if not site then return nil, err end
	if site.kind ~= "field" or core.get_item_group(site.name, "soil") < 3 then
		return nil, "crop soil is not ready for growth"
	end
	local fertile, fertility_error = api.is_registered_crop_soil_suitable(seed_name, site.name)
	if not fertile then return nil, fertility_error end
	local crop = {x=soil.x, y=soil.y+1, z=soil.z}
	local node = api.is_safe_node_position(crop) and core.get_node_or_nil(crop)
	if not node or node.name == "ignore" or node.name ~= "air" then
		return nil, "crop position is occupied or unavailable"
	end
	if core.is_protected(crop, site.actor) or core.is_protected(crop, "") or
			not api.is_default_crop_climate_suitable(seed_name, crop) then
		return nil, "crop site is protected or unsuitable"
	end
	return {soil=soil, crop=crop, actor=site.actor, soil_name=site.name,
		soil_param2=site.param2, seed_name=seed_name}
end
