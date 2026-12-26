-- Additional natural-soil wheat strips after reliable, repeated food shortages.
-- Farming itself owns tilling, moisture, planting and growth after admission.
local api = freeminer_villagers
local function village_view(id, fields)
	if type(core) == "table" and
			type(core.native_village_store_fields) == "function" then
		local view = core.native_village_store_fields(id, fields)
		if view then return view end
	end
	return api._load(id)
end
local copy = api._copy
local MAX_EXPANSIONS = 2
local LOW_RESERVE_CHECKS = 3
local EXPANSION_COOLDOWN = 1800
local DIRECTIONS = {{1,0},{0,1},{-1,0},{0,-1}}
local FIELD_HEIGHTS = {0,1,-1,2,-2,3,-3}
local MAX_FIELD_DISTANCE = 16
local CANDIDATES_PER_PASS = 16

local function overlaps(a_min,a_max,b_min,b_max,y_max)
	return a_min.x <= b_max.x and a_max.x >= b_min.x and
		a_min.z <= b_max.z and a_max.z >= b_min.z and
		b_min.y <= y_max and b_max.y >= a_min.y
end

local function candidate_at(source, direction, distance, height)
	-- Keep expansions compact enough that an existing nearby water source can
	-- irrigate every tile. Large starter fields do not guarantee a large wet
	-- footprint beyond their edge.
	local width = math.min(2,source.max.x-source.min.x+1)
	local depth = math.min(2,source.max.z-source.min.z+1)
	local minp = {x=source.min.x,y=source.min.y+height,z=source.min.z}
	local maxp = {x=minp.x+width-1,y=minp.y,z=minp.z+depth-1}
	if direction[1] > 0 then
		minp.x = source.max.x + distance
		maxp.x = minp.x + width - 1
	elseif direction[1] < 0 then
		maxp.x = source.min.x - distance
		minp.x = maxp.x - width + 1
	elseif direction[2] > 0 then
		minp.z = source.max.z + distance
		maxp.z = minp.z + depth - 1
	elseif direction[2] < 0 then
		maxp.z = source.min.z - distance
		minp.z = maxp.z - depth + 1
	end
	return {min=minp,max=maxp}
end

local function footprint_available(village, candidate, source, actor)
	for _, occupied in ipairs(village.resource_areas or {}) do
		if overlaps(candidate.min,candidate.max,occupied.min,occupied.max,candidate.max.y+1) then
			return false
		end
	end
	for _, project in pairs(village.projects or {}) do
		local bounds = project.origin and api.get_template_bounds(project.template,project.rotation or 0,project.template_definition)
		if bounds then
			local pmin = {x=project.origin.x+bounds.min_x,y=project.origin.y+bounds.min_y,z=project.origin.z+bounds.min_z}
			local pmax = {x=project.origin.x+bounds.max_x,y=project.origin.y+bounds.max_y,z=project.origin.z+bounds.max_z}
			if overlaps(candidate.min,candidate.max,pmin,pmax,candidate.max.y+1) then return false end
		end
	end
	local source_standing = api.find_standing(
		{x=source.min.x,y=source.min.y+1,z=source.min.z},actor)
	local can_batch_paths = type(core.native_mob_has_ground_paths) == "function"
	local can_check_path = can_batch_paths or
		type(core.native_mob_has_ground_path) == "function"
	if not source_standing or not can_check_path then return false end
	local path_targets = {}
	for x=candidate.min.x,candidate.max.x do
		for z=candidate.min.z,candidate.max.z do
			local soil = {x=x,y=candidate.min.y,z=z}
			local crop = {x=x,y=soil.y+1,z=z}
			if not api.is_safe_node_position(soil) or not api.is_safe_node_position(crop) or
					not api.inside_village(village,soil) or not api.inside_village(village,crop) then
				return false
			end
			local node = core.get_node_or_nil(soil)
			local above = core.get_node_or_nil(crop)
			local cover_def=above and core.registered_nodes[above.name]
			local plant_name, stage
			if above then
				local _
				_, plant_name, stage = above.name:match(
					"^([%w_-]+):([%w_-]+)_(%d+)$")
			end
			local farming_mod = rawget(_G, "farming")
			local occupied_crop=plant_name and tonumber(stage) and farming_mod and
				farming_mod.registered_plants and farming_mod.registered_plants[plant_name]
			local clearable=not occupied_crop and above and above.name~="air" and cover_def and
				cover_def.buildable_to and not cover_def.walkable and
				core.get_item_group(above.name,"flora")>0 and
				api.is_bootstrap_clearable and api.is_bootstrap_clearable(above)
			if not node or node.name == "ignore" or not above or
				(above.name~="air" and not clearable) or
					core.get_item_group(node.name,"soil") <= 0 or
					core.is_protected(soil,actor) or core.is_protected(soil,"") or
					core.is_protected(crop,actor) or core.is_protected(crop,"") or
					not api.default_wheat_irrigation_near(soil) or
					not api.is_default_crop_climate_suitable("farming:seed_wheat",crop) then
				return false
			end
			local standing = api.find_standing(soil,actor)
			if not standing or (not api.line_to_node_clear(standing,soil) and
				(not clearable or not api.line_to_node_clear(standing,crop))) then
				return false
			end
			path_targets[#path_targets + 1] = standing
		end
	end
	local first_pending = 1
	if can_batch_paths then
		while first_pending <= #path_targets do
			local last = math.min(#path_targets, first_pending + 15)
			local batch = {}
			for index = first_pending, last do
				batch[#batch + 1] = path_targets[index]
			end
			local ok, routes = pcall(core.native_mob_has_ground_paths,
				source_standing, batch, 1, 2)
			local routes_valid = ok and type(routes) == "table" and
				#routes == #batch
			if routes_valid then
				for index = 1, #routes do
					if type(routes[index]) ~= "boolean" then
						routes_valid = false
						break
					end
				end
			end
			if not routes_valid then break end
			for _, reachable in ipairs(routes) do
				if not reachable then return false end
			end
			first_pending = last + 1
		end
	end
	if first_pending > #path_targets then return true end
	if type(core.native_mob_has_ground_path) ~= "function" then return false end
	for index = first_pending, #path_targets do
		if not core.native_mob_has_ground_path(
				source_standing, path_targets[index], 1, 2) then
			return false
		end
	end
	return true
end


function api.designate_food_field(village_id, source_id, observed_at)
	local village = village_view(village_id, {
		"boundary", "field_expansion_cursor", "field_expansions", "meeting",
		"next_field_expansion", "projects", "resource_areas",
		"sector_approach_bounds", "sectors", "setup_actor", "stockpile"})
	local source = village and api.area_for(village,source_id)
	if not source or source.kind ~= "field" or source.actor ~= village.setup_actor or
			source.id ~= source_id or #(village.resource_areas or {}) >= (api.MAX_RESOURCE_AREAS or 32) or
			type(village.setup_actor) ~= "string" or village.setup_actor == "" or
			not api.default_wheat_irrigation_near or not api.is_default_crop_climate_suitable or
			not api.find_standing then return nil,"no authorized source field for expansion" end
	local count = 0
	for _ in pairs(village.field_expansions or {}) do count = count + 1 end
	if count >= MAX_EXPANSIONS then return nil,"additional field limit reached" end
	if #(village.resource_areas or {}) >= (api.MAX_RESOURCE_AREAS or 32) then return nil,"resource area limit reached" end
	local cursor = village.field_expansion_cursor or 0
	local candidate_count = #DIRECTIONS * #FIELD_HEIGHTS * MAX_FIELD_DISTANCE
	if type(cursor)~="number" or cursor%1~=0 or cursor<0 or cursor>=candidate_count then
		cursor=0
	end
	for _ = 1,CANDIDATES_PER_PASS do
		local distance = math.floor(cursor / (#DIRECTIONS * #FIELD_HEIGHTS)) + 1
		local height_index = math.floor(cursor / #DIRECTIONS) % #FIELD_HEIGHTS + 1
		local direction = DIRECTIONS[(cursor % #DIRECTIONS)+1]
		local candidate = candidate_at(source,direction,distance,FIELD_HEIGHTS[height_index])
		cursor = (cursor+1) % candidate_count
		if api.inside_village(village,candidate.min) and api.inside_village(village,candidate.max) and
				footprint_available(village,candidate,source,source.actor) then
			local sequence = village.next_field_expansion or 1
			if sequence > 2147483647 then return nil,"field expansion id limit reached" end
			local id = "field_ext_" .. sequence
			local area = {id=id,kind="field",actor=source.actor,
				min=copy(candidate.min),max=copy(candidate.max)}
			local areas = copy(village.resource_areas or {})
			areas[#areas + 1] = area
			local saved, save_error = api.set_resource_areas(village_id, areas, {
				id=id, parent=source_id, next_sequence=sequence+1, cursor=cursor,
				observed_at=observed_at,
			})
			if not saved then return nil,save_error or "cannot register additional field" end
			return id,area
		end
	end
	if type(core.native_village_store_set_village_fields) ~= "function" or
			not core.native_village_store_set_village_fields(village_id,
				{field_expansion_cursor=cursor}) then
		return nil,"could not save field expansion search progress"
	end
	return nil,"no reachable irrigated soil for an additional field"
end

function api.observe_food_reserve(village_id, food, observed_at)
	local village = village_view(village_id,
		{"alarm", "food", "resource_areas", "setup_actor"})
	if not village or type(observed_at) ~= "number" or village.alarm or
			observed_at ~= observed_at or observed_at < 0 or math.abs(observed_at) == math.huge then return end
	if not food or type(food.residents) ~= "number" or type(food.daily_budget) ~= "number" or
			type(food.meals) ~= "number" or food.residents < 1 or food.daily_budget < 1 then return end
	village.food = village.food or {}
	local state = village.food
	if state.field_last_check and observed_at < state.field_last_check+60 then
		return nil,"next food reserve check is not due"
	end
	local previous_checks = state.field_low_checks or 0
	if not food.reliable then
		state.field_low_checks = 0
	else
		state.field_last_check = observed_at
		state.field_low_checks = food.meals < food.daily_budget and previous_checks+1 or 0
	end
	if type(core.native_village_store_set_village_fields) ~= "function" or
			not core.native_village_store_set_village_fields(village_id,
				{food=state}) then
		return nil,"could not save food reserve observation"
	end
	if state.field_low_checks < LOW_RESERVE_CHECKS or
			(state.last_field_expansion or -2147483648) + EXPANSION_COOLDOWN > observed_at then
		return nil,"food reserve remains healthy or expansion is cooling down"
	end
	local fields = {}
	for _, area in ipairs(village.resource_areas or {}) do
		if area.kind == "field" and area.actor == village.setup_actor then fields[#fields + 1] = area.id end
	end
	table.sort(fields)
	local source_id = fields[#fields]
	if not source_id then return nil,"seed and food shortages prevent growth without viable farmland" end
	return api.designate_food_field(village_id,source_id,observed_at)
end
