-- Bounded field, quarry and square approaches using the shared road and stair survey.
-- Paths use the same durable build projects and inventory reservations as
-- houses, then become ordinary registered road maintenance areas.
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
local ROAD_ITEM = "default:gravel"
local STAIR_ITEM = "stairs:stair_cobble"
local MAX_FIELD_PATHS = 2
local MAX_ALL_SERVICE_PATHS = 4
local PATH_KINDS = {field=true,stone=true,square=true}
local service_candidate_cursor = {}

local function quarry_entrances(village, area)
	if not api.find_standing then return {} end
	local center = village.stockpile or village.meeting
	local candidates = {
		{x=area.min.x-1,y=area.max.y+1,z=math.floor((area.min.z+area.max.z)/2)},
		{x=area.max.x+1,y=area.max.y+1,z=math.floor((area.min.z+area.max.z)/2)},
		{x=math.floor((area.min.x+area.max.x)/2),y=area.max.y+1,z=area.min.z-1},
		{x=math.floor((area.min.x+area.max.x)/2),y=area.max.y+1,z=area.max.z+1},
	}
	local result = {}
	local function public_space(point)
		local node = api.is_safe_node_position(point) and core.get_node_or_nil(point)
		local head = api.is_safe_node_position({x=point.x,y=point.y+1,z=point.z}) and
			core.get_node_or_nil({x=point.x,y=point.y+1,z=point.z})
		if not node or node.name ~= "air" or not head or head.name ~= "air" then return false end
		-- The destination is the rim outside the resource footprint, not a dug cell.
		if point.x >= area.min.x and point.x <= area.max.x and
				point.z >= area.min.z and point.z <= area.max.z then return false end
		return true
	end
	for index, point in ipairs(candidates) do
		if api.inside_village(village,point) and
				api.inside_village(village,{x=point.x,y=point.y-2,z=point.z}) and
				not core.is_protected(point,area.actor) and not core.is_protected(point,"") then
			-- Probe the future road cell with normal standing rules. If it is
			-- free with firm support, its endpoint is one level above that cell.
			local work = {x=point.x,y=point.y-1,z=point.z}
			local standing = api.find_standing(work,area.actor,2)
			local supported = standing and public_space(standing)
			result[#result + 1] = {point=standing and {x=standing.x,y=standing.y+1,z=standing.z},
				standing=standing,rank=(point.x-center.x)^2+(point.z-center.z)^2,
				index=index,visible=supported or false}
		end
	end
	table.sort(result,function(a,b)
		if a.visible ~= b.visible then return a.visible end
		if a.rank ~= b.rank then return a.rank < b.rank end
		return a.index < b.index
	end)
	return result
end

local function path_label(kind)
	if kind == "stone" then return "quarry approach" end
	if kind == "square" then return "square approach" end
	return "field approach"
end

local function square_entrance(village, area)
	local middle_x = math.floor((area.min.x + area.max.x) / 2)
	local middle_z = math.floor((area.min.z + area.max.z) / 2)
	local candidates = {
		{x=area.min.x-1,y=area.min.y,z=middle_z},
		{x=area.max.x+1,y=area.min.y,z=middle_z},
		{x=middle_x,y=area.min.y,z=area.min.z-1},
		{x=middle_x,y=area.min.y,z=area.max.z+1},
	}
	for _, candidate in ipairs(candidates) do
		if api.inside_village(village, candidate) and
				not core.is_protected(candidate, area.actor) and
				not core.is_protected(candidate, "") then
			local standing = api.find_standing(candidate, area.actor, 2)
			if standing and api.is_safe_node_position(standing) and
					api.inside_village(village, standing) and
					(standing.x < area.min.x or standing.x > area.max.x or
							standing.z < area.min.z or standing.z > area.max.z) and
					not core.is_protected(standing, area.actor) and
					not core.is_protected(standing, "") then
				return standing
			end
		end
	end
	return nil
end

local function sorted_keys(values)
	local result = {}
	for key in pairs(values or {}) do result[#result + 1] = tostring(key) end
	table.sort(result)
	return result
end

local function field_entrance(area)
	local pos = {x=area.min.x-1,y=area.min.y+1,z=area.min.z}
	local feet = core.get_node_or_nil(pos)
	local head = core.get_node_or_nil({x=pos.x,y=pos.y+1,z=pos.z})
	local feet_def = feet and core.registered_nodes[feet.name]
	local head_def = head and core.registered_nodes[head.name]
	if not feet_def or not head_def or feet.name == "ignore" or
			head.name == "ignore" or feet_def.walkable or head_def.walkable or
			(feet_def.liquidtype or "none") ~= "none" or
			(head_def.liquidtype or "none") ~= "none" or
			(feet_def.damage_per_second or 0) > 0 or
			(head_def.damage_per_second or 0) > 0 then return nil end
	return pos
end

local function path_pending(village, field_id)
	local paths = village.service_paths or {}
	if field_id then return paths[field_id] end
	for _, id in ipairs(sorted_keys(paths)) do
		if not paths[id].ready and not paths[id].blocked then return id, paths[id] end
	end
	return nil
end

local function same_area(a, b)
	if type(a) ~= "table" or type(b) ~= "table" or a.id ~= b.id or
			a.kind ~= b.kind or a.actor ~= b.actor or type(a.min) ~= "table" or
			type(a.max) ~= "table" or type(b.min) ~= "table" or
			type(b.max) ~= "table" then
		return false
	end
	for _, axis in ipairs({"x", "y", "z"}) do
		if a.min[axis] ~= b.min[axis] or a.max[axis] ~= b.max[axis] then
			return false
		end
	end
	return true
end

local function block_service_path(village_id, field_id, path, reason)
	local village = village_view(village_id, {"service_paths"})
	local saved = village and village.service_paths and village.service_paths[field_id]
	if not saved or saved.project_id ~= path.project_id then return nil, reason end
	if saved.blocked and saved.block_reason == reason then return nil, reason end
	saved.ready = false
	saved.blocked = true
	saved.block_reason = reason
	if type(core.native_village_store_set_village_fields) ~= "function" or
			not core.native_village_store_set_village_fields(village_id,
				{service_paths=village.service_paths}) then
		return nil, reason .. "; blocked state could not be saved"
	end
	return nil, reason
end

local function verify_rim_standing(path)
	local point = path.rim_standing and api._position(path.rim_standing)
	local cells = path.cells or {}
	local endpoint = cells[#cells]
	if not point or not endpoint or type(path.entrance) ~= "table" or
			path.entrance.y ~= point.y+1 or endpoint.x ~= point.x or
			endpoint.y ~= point.y or endpoint.z ~= point.z or
			core.is_protected(point,path.actor) or core.is_protected(point,"") then return false end
	-- The ordinary build already checked the lower support and headroom. Verify
	-- that the exact selected approach floor was really committed by a worker.
	local node = api.is_safe_node_position(endpoint) and core.get_node_or_nil(endpoint)
	local def = node and core.registered_nodes[node.name]
	return node and node.name == path.road_item and
		(node.param2 or 0) == (path.road_param2 or 0) and def and def.walkable and
		(def.liquidtype or "none") == "none" and (def.damage_per_second or 0) == 0
end

local function verify_path(village_id, field_id, path)
	local village = village_view(village_id,
		{"projects", "resource_areas", "service_paths"})
	local label = path_label(path.kind or "field")
	local project = village and village.projects and village.projects[path.project_id]
	if not project then
		return block_service_path(village_id, field_id, path,
				label .. " project is missing; repair is required")
	end
	if not project.complete then return nil,label.." is under construction" end
	for _, cell in ipairs(path.cells or {}) do
		local node = api.is_safe_node_position(cell) and core.get_node_or_nil(cell)
		if not node or node.name ~= path.road_item or (node.param2 or 0) ~= path.road_param2 or
				core.is_protected(cell, path.actor) or core.is_protected(cell, "") then
			return block_service_path(village_id, field_id, path,
					label .. " changed or became protected; repair is required")
		end
	end
	if path.kind == "stone" and not verify_rim_standing(path) then
		return block_service_path(village_id, field_id, path,
				"quarry approach has no safe supported rim access")
	end
	if type(core.native_mob_has_ground_path) ~= "function" or
			not core.native_mob_has_ground_path(path.source_road, path.entrance, 1, 2) then
		return block_service_path(village_id, field_id, path,
				label .. " is not reachable; repair is required")
	end
	local areas, area_found, area_mismatch = {}, false, false
	for _, area in ipairs(village.resource_areas or {}) do
		if area.id == path.area.id then
			area_found = true
			area_mismatch = not same_area(area, path.area)
			areas[#areas + 1] = area_mismatch and copy(path.area) or area
		else
			areas[#areas + 1] = area
		end
	end
	if not area_found then
		if #areas >= (api.MAX_RESOURCE_AREAS or 32) then return nil, "resource area limit reached" end
		areas[#areas + 1] = copy(path.area)
	end
	if not area_found or area_mismatch then
		if not api.set_resource_areas(village_id, areas) then
			return nil, label .. " maintenance area could not be registered"
		end
	end
	village = village_view(village_id,
		{"projects", "resource_areas", "service_paths"})
	local current = village and village.service_paths and village.service_paths[field_id]
	local current_project = village and village.projects and village.projects[path.project_id]
	local registered_area
	for _, area in ipairs(village and village.resource_areas or {}) do
		if area.id == path.area.id then registered_area = area; break end
	end
	if not current or current.project_id ~= path.project_id or not current_project or
			not current_project.complete or not same_area(registered_area, path.area) then
		return nil, label .. " state changed before readiness commit"
	end
	if current.ready == true and not current.blocked then return true end
	current.ready = true
	current.blocked = nil
	current.block_reason = nil
	if type(core.native_village_store_set_village_fields) ~= "function" or
			not core.native_village_store_set_village_fields(village_id,
				{service_paths=village.service_paths}) then
		return nil, label .. " readiness could not be saved"
	end
	local committed = village_view(village_id,
		{"projects", "resource_areas", "service_paths"})
	local committed_path = committed and committed.service_paths and
			committed.service_paths[field_id]
	local committed_project = committed and committed.projects and
			committed.projects[path.project_id]
	local committed_area
	for _, area in ipairs(committed and committed.resource_areas or {}) do
		if area.id == path.area.id then committed_area = area; break end
	end
	if not committed_path or committed_path.project_id ~= path.project_id or
			committed_path.ready ~= true or committed_path.blocked or
			not committed_project or not committed_project.complete or
			not same_area(committed_area, path.area) then
		return nil, label .. " readiness could not be verified"
	end
	return true
end


local function start_resource_road_link(village_id, resource_id, kind)
	local village = village_view(village_id, {
		"boundary", "meeting", "projects", "resource_areas",
		"sector_approach_bounds", "sectors", "service_paths", "setup_actor",
		"stockpile"})
	if not village or type(village.setup_actor) ~= "string" or village.setup_actor == "" then
		return nil, "incomplete village policy"
	end
	if not PATH_KINDS[kind] then return nil,"unsupported service path kind" end
	local label = path_label(kind)
	local resource = api.area_for(village,resource_id)
	if not resource or resource.kind ~= kind or resource.actor ~= village.setup_actor or
			not api._position(resource.min) or not api._position(resource.max) then
		local label = kind == "stone" and "quarry" or
			(kind == "square" and "square" or "field")
		return nil,"invalid " .. label .. " area"
	end
	if path_pending(village,resource_id) then return nil,label.." already exists" end
	if path_pending(village) then return nil,"another service path is pending" end
	local count,total = 0,0
	for _,path in pairs(village.service_paths or {}) do
		total = total + 1
		if (path.kind or "field") == kind then count = count + 1 end
	end
	if (kind == "field" and count >= MAX_FIELD_PATHS) or
			(kind ~= "field" and count >= 1) or total >= MAX_ALL_SERVICE_PATHS then
		return nil,label.." limit reached"
	end
	local entrance,link,err,candidate_standing
	if kind == "field" then
		entrance = field_entrance(resource)
	elseif kind == "stone" then
		for _, candidate in ipairs(quarry_entrances(village,resource)) do
			local point = candidate.point
			local standing = candidate.standing
			local surveyed
			if point and standing then
				surveyed,err = api.find_service_road_link(village,point,village.setup_actor)
			end
			if surveyed then entrance,link,candidate_standing = point,surveyed,standing break end
		end
		if not entrance then return nil,err or "quarry has no safe public approach" end
	else
		entrance = square_entrance(village, resource)
		if not entrance then return nil, "square has no safe public approach" end
	end
	if not entrance or not api.inside_village(village, entrance) or
			not api.inside_village(village, {x=entrance.x,y=entrance.y-1,z=entrance.z}) or
			(kind == "stone" and not api._position(candidate_standing)) or
			(kind == "stone" and (core.is_protected(candidate_standing,village.setup_actor) or
				core.is_protected(candidate_standing,""))) or
			core.is_protected(entrance, village.setup_actor) then
		return nil,kind == "stone" and "quarry has no safe public approach" or
			(kind == "square" and "square has no safe public approach" or
				"field has no safe public approach")
	end
	if kind == "field" then
		link,err = api.find_service_road_link(village, entrance, village.setup_actor)
	end
	if not link then return nil, err end
	if not link.template then return nil, "road link template unavailable" end
	if #(village.resource_areas or {}) >= (api.MAX_RESOURCE_AREAS or 32) then return nil, "resource area limit reached" end
	local stacks = api.get_stockpile(village_id, village.setup_actor)
	if not stacks then return nil, "stockpile unavailable" end
	local stock = {[ROAD_ITEM]=0,[STAIR_ITEM]=0}
	for _, value in ipairs(stacks) do
		local stack = ItemStack(value)
		if stock[stack:get_name()] ~= nil then
			stock[stack:get_name()] = stock[stack:get_name()] + stack:get_count()
		end
	end
	local template, item, rotation, param2 = link.template, ROAD_ITEM, link.rotation, 0
	if link.stair_template and stock[STAIR_ITEM] >= #link.cells then
		template, item, rotation, param2 = link.stair_template, STAIR_ITEM, 0, link.stair_param2
	elseif stock[ROAD_ITEM] < #link.cells then
		return nil, "insufficient gravel or matching stairs for "..label
	end
	local project_id
	local function attach_service_path(project_village, created_id)
		project_id = created_id
		link.area.id = (kind == "stone" and "quarry_road_" or "field_road_") .. created_id
		project_village.service_paths = project_village.service_paths or {}
		project_village.service_paths[resource_id] = {
			project_id=created_id,kind=kind,resource_id=resource_id,
			field_id=kind == "field" and resource_id or nil,
			quarry_id=kind == "stone" and resource_id or nil,
			actor=project_village.setup_actor,project_template=template,
			cells=copy(link.cells),entrance=copy(link.entrance),
			source_road=copy(link.source_road),
			rim_standing=kind == "stone" and copy(candidate_standing) or nil,
			area=copy(link.area),road_item=item,road_param2=param2}
		return true
	end
	local job_id, project_error = api.add_build_project(village_id, template,
		link.origin, village.setup_actor, rotation, attach_service_path, nil,
		link.template_definition)
	village = village_view(village_id, {"projects", "service_paths"})
	if not project_id or not village or not village.projects or
			not village.projects[project_id] or
			not village.service_paths or
			not village.service_paths[resource_id] then
		return nil, project_error or label .. " project could not start"
	end
	return job_id or true, project_id
end

function api.start_field_road_link(village_id, field_id)
	return start_resource_road_link(village_id,field_id,"field")
end

function api.start_quarry_road_link(village_id, quarry_id)
	return start_resource_road_link(village_id,quarry_id,"stone")
end

function api.start_square_road_link(village_id, square_id)
	return start_resource_road_link(village_id,square_id,"square")
end

function api.advance_service_paths(village_id)
	local village = village_view(village_id,
		{"alarm", "resource_areas", "service_paths"})
	if not village or village.alarm then return nil, "village unavailable" end
	local pending_id, pending = path_pending(village)
	if pending then return verify_path(village_id, pending_id, pending) end
	for _, path_id in ipairs(sorted_keys(village.service_paths)) do
		local path = village.service_paths[path_id]
		if path.blocked or path.ready then
			local valid = verify_path(village_id, path_id, path)
			if path.blocked and valid then return valid end
			village = village_view(village_id,
				{"resource_areas", "service_paths"})
			local current = village and village.service_paths and village.service_paths[path_id]
			if not current then return nil, "service path changed during verification" end
			if path.blocked and not current.blocked then
				return nil, "service path recovery needs retry"
			end
			if not path.blocked and current.blocked then
				return nil, current.block_reason or "service path became blocked"
			end
		end
	end
	local fields,quarries,squares = {},{},{}
	for _, area in ipairs(village.resource_areas or {}) do
		if not (village.service_paths or {})[area.id] then
			local candidates = area.kind == "field" and fields or
				(area.kind == "stone" and quarries or
					(area.kind == "square" and squares or nil))
			if candidates then candidates[#candidates + 1] = area.id end
		end
	end
	table.sort(fields)
	table.sort(quarries)
	table.sort(squares)
	local candidates = {}
	for index=1,math.max(#fields,#quarries,#squares) do
		if fields[index] then candidates[#candidates + 1] = {id=fields[index],kind="field"} end
		if quarries[index] then candidates[#candidates + 1] = {id=quarries[index],kind="stone"} end
		if squares[index] then candidates[#candidates + 1] = {id=squares[index],kind="square"} end
	end
	local reason = "no connected fields, quarries or squares require a service path"
	if #candidates == 0 then return nil, reason end
	local cursor = (service_candidate_cursor[village_id] or 0) % #candidates + 1
	for offset = 0, math.min(2, #candidates)-1 do
		local index = (cursor + offset - 1) % #candidates + 1
		local candidate = candidates[index]
		service_candidate_cursor[village_id] = index % #candidates + 1
		local job,project_id
		if candidate.kind == "field" then
			job,project_id = api.start_field_road_link(village_id,candidate.id)
		elseif candidate.kind == "stone" then
			job,project_id = api.start_quarry_road_link(village_id,candidate.id)
		else
			job,project_id = api.start_square_road_link(village_id,candidate.id)
		end
		if job then return job,project_id end
		reason = project_id
	end
	return nil,reason
end
