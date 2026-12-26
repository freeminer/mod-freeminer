-- Repairs only road cells whose expected surface was explicitly recorded.
local api = freeminer_villagers
local function village_view(id, fields)
	if type(core) == "table" and
			type(core.native_village_store_fields) == "function" then
		local view = core.native_village_store_fields(id, fields)
		if view then return view end
	end
	return api._load(id)
end
local MAX_SURFACES = 256
local cursors = {}
local template_sequence = 0

local function key_for(area_id, pos)
	return area_id .. ":" .. pos.x .. ":" .. pos.y .. ":" .. pos.z
end

local function road_surface_records(value)
	local records = {}
	if type(value) ~= "table" then return records end
	for index = 1, MAX_SURFACES do
		if type(value[index]) == "table" then
			records[#records + 1] = value[index]
		end
	end
	return records
end

local function road_area(village, area_id, actor)
	local areas = type(village) == "table" and village.resource_areas
	if type(areas) ~= "table" then return nil end
	for _, area in ipairs(areas) do
		if type(area) == "table" and area.id == area_id and
				area.kind == "road" and area.actor == actor then
			return area
		end
	end
end

local function has_active_repair(village, surface_key, scan_projects)
	if type(village) ~= "table" then return false end
	local index = village.road_repair_projects
	if index ~= nil and type(index) ~= "table" and not scan_projects then return true end
	local saved_projects = type(village.projects) == "table" and village.projects
	local project_id = type(index) == "table" and index[surface_key]
	local project = project_id and saved_projects and saved_projects[project_id]
	if project then return not project.complete end
	if not scan_projects then return false end
	for _, candidate in pairs(saved_projects or {}) do
		if type(candidate) == "table" and candidate.road_surface_key == surface_key and
				not candidate.complete then
			return true
		end
	end
	return false
end

local function contains_surface(area, pos)
	if type(area) ~= "table" or type(area.min) ~= "table" or
			type(area.max) ~= "table" or type(pos) ~= "table" then return false end
	return pos.x >= area.min.x and pos.x <= area.max.x and
		pos.z >= area.min.z and pos.z <= area.max.z and
		pos.y >= area.min.y - 1 and pos.y <= area.max.y
end

function api._validate_road_repair_areas(village, areas)
	local projects = type(village) == "table" and village.projects
	if type(projects) ~= "table" then return true end
	local index = village.road_repair_projects
	if type(index) ~= "table" then
		index = {}
		for project_id, project in pairs(projects) do
			if type(project) == "table" and type(project.road_surface_key) == "string" then
				index[project.road_surface_key] = project_id
			end
		end
	end
	for project_id, project in pairs(projects) do
		if type(project) == "table" and not project.complete and
				type(project.road_surface_key) == "string" then
			index[project.road_surface_key] = project_id
		end
	end
	local surfaces = road_surface_records(village.road_surfaces)
	for surface_key, project_id in pairs(index) do
		local project = projects[project_id]
		if project and not project.complete then
			local area_id = project.road_surface_area_id
			if not area_id then
				for _, surface in ipairs(surfaces) do
					if type(surface) == "table" and surface.key == surface_key then
						area_id = surface.area_id
						break
					end
				end
			end
			local area
			for _, candidate in ipairs(areas) do
				if candidate.id == area_id and
						candidate.kind == "road" and candidate.actor == project.actor then
					area = candidate
					break
				end
			end
			if not area or not api._position(project.origin) or
					not contains_surface(area, project.origin) then
				return false, "road area cannot change while a declared surface repair is active"
			end
		end
	end
	return true
end

function api.set_road_surface(village_id, area_id, pos, actor, remove)
	local village = village_view(village_id, {
		"projects", "resource_areas", "road_repair_projects", "road_surfaces"})
	if not village then return false, err end
	if type(area_id) ~= "string" or type(actor) ~= "string" or
			not api._position(pos) or (remove ~= nil and type(remove) ~= "boolean") then
		return false, "invalid road surface"
	end
	local area = road_area(village, area_id, actor)
	if not area or not contains_surface(area, pos) then
		return false, "road area or surface position is not approved for this actor"
	end
	local surfaces = road_surface_records(village.road_surfaces)
	local surface_key = key_for(area_id, pos)
	local found
	for index, surface in ipairs(surfaces) do
		if type(surface) == "table" and surface.key == surface_key then
			found = index
			break
		end
	end
	if has_active_repair(village, surface_key, true) then
		return false, "road surface has an active repair project"
	end
	local repair_index = type(village.road_repair_projects) == "table" and
		village.road_repair_projects or nil
	local previous_project = repair_index and repair_index[surface_key]
	if remove then
		local removed
		if found then
			removed = table.remove(surfaces, found)
			village.road_surfaces = surfaces
		elseif not previous_project then
			return true
		end
		if repair_index then repair_index[surface_key] = nil end
		if type(core.native_village_store_set_village_fields) ~= "function" or not core.native_village_store_set_village_fields(village_id, {road_surfaces=surfaces, road_repair_projects=repair_index or {}}) then
			if found then table.insert(surfaces, found, removed) end
			if repair_index then repair_index[surface_key] = previous_project end
			return false, "village storage unavailable"
		end
		return true
	end
	local node = api.is_safe_node_position(pos) and core.get_node_or_nil(pos)
	local definition = node and core.registered_nodes[node.name]
	if not node or node.name == "ignore" or not api.is_safe_road_surface(node) or
			not definition or not core.registered_items[node.name] then
		return false, "surface must be a loaded, safe, registered road node"
	end
	local record = {key = surface_key, area_id = area_id, actor = actor,
		pos = api._copy(pos),
		node = node.name, param2 = node.param2 or 0}
	if record.param2 < 0 or record.param2 > 255 or record.param2 % 1 ~= 0 then
		return false, "road surface orientation is invalid"
	end
	if found then
		local previous_surface = surfaces[found]
		surfaces[found] = record
		village.road_surfaces = surfaces
		if repair_index then repair_index[surface_key] = nil end
		if type(core.native_village_store_set_village_fields) ~= "function" or not core.native_village_store_set_village_fields(village_id, {road_surfaces=surfaces, road_repair_projects=repair_index or {}}) then
			surfaces[found] = previous_surface
			if repair_index then repair_index[surface_key] = previous_project end
			return false, "village storage unavailable"
		end
		return true
	elseif #surfaces >= MAX_SURFACES then
		if repair_index then repair_index[surface_key] = previous_project end
		return false, "road surface limit reached"
	else
		surfaces[#surfaces + 1] = record
	end
	village.road_surfaces = surfaces
	if repair_index then repair_index[surface_key] = nil end
	if type(core.native_village_store_set_village_fields) ~= "function" or not core.native_village_store_set_village_fields(village_id, {road_surfaces=surfaces, road_repair_projects=repair_index or {}}) then
		if found then
			surfaces[found] = nil
		else
			surfaces[#surfaces] = nil
		end
		if repair_index then repair_index[surface_key] = previous_project end
		return false, "village storage unavailable"
	end
	return true
end

function api._road_surface_project_valid(village, project)
	if type(project) ~= "table" or project.road_surface_key == nil then return true end
	local surface
	if type(village) ~= "table" then return false end
	for _, candidate in ipairs(road_surface_records(village.road_surfaces)) do
		if type(candidate) == "table" and candidate.key == project.road_surface_key then
			surface = candidate
			break
		end
	end
	if not surface or surface.actor ~= project.actor or
			type(surface.area_id) ~= "string" or not api._position(surface.pos) or
			not api._position(project.origin) then
		return false
	end
	if surface.key ~= key_for(surface.area_id, surface.pos) or
			surface.pos.x ~= project.origin.x or surface.pos.y ~= project.origin.y or
			surface.pos.z ~= project.origin.z then
		return false
	end
	local area = road_area(village, surface.area_id, surface.actor)
	local template = api._project_template and api._project_template(project)
	local step = template and template.steps[1]
	return area ~= nil and contains_surface(area, surface.pos) and step ~= nil and
		step.item == surface.node and step.node.name == surface.node and
		(step.node.param2 or 0) == (surface.param2 or 0)
end

local function surface_changed(village, surface, area)
	if type(surface) ~= "table" or type(surface.key) ~= "string" or
		type(surface.node) ~= "string" or not area or surface.actor ~= area.actor or
			not api._position(surface.pos) or not contains_surface(area, surface.pos) then
		return nil
	end
	if type(surface.area_id) ~= "string" or
			surface.key ~= key_for(surface.area_id, surface.pos) or
			type(surface.param2) ~= "number" or surface.param2 % 1 ~= 0 or
			surface.param2 < 0 or surface.param2 > 255 then return nil end
	local expected = core.registered_nodes[surface.node]
	if not expected or not api.is_safe_road_surface({name = surface.node}) or
			not core.registered_items[surface.node] then
		return nil
	end
	local pos = surface.pos
	if not api.is_safe_node_position(pos) or not api.inside_village(village, pos) or
			core.is_protected(pos, area.actor) or core.is_protected(pos, "") then
		return nil
	end
	local node = core.get_node_or_nil(pos)
	if not node or node.name == "ignore" then return nil end
	if node.name == surface.node and (node.param2 or 0) == (surface.param2 or 0) then
		return nil
	end
	local current = core.registered_nodes[node.name]
	if not current or not current.buildable_to or
			(current.damage_per_second or 0) > 0 or
			(current.liquidtype or "none") ~= "none" or
			core.get_item_group(node.name, "water") > 0 or
			core.get_item_group(node.name, "lava") > 0 then
		return nil
	end
	for height = 1, 2 do
		local above = {x = pos.x, y = pos.y + height, z = pos.z}
		if not api.is_safe_node_position(above) or not api.inside_village(village, above) or
				core.is_protected(above, area.actor) or core.is_protected(above, "") then
			return nil
		end
		local above_node = core.get_node_or_nil(above)
		local above_def = above_node and core.registered_nodes[above_node.name]
		if not above_node or above_node.name == "ignore" or not above_def or
				above_def.walkable or (above_def.damage_per_second or 0) > 0 or
				(above_def.liquidtype or "none") ~= "none" or
				core.get_item_group(above_node.name, "water") > 0 or
				core.get_item_group(above_node.name, "lava") > 0 then
			return nil
		end
	end
	return node
end

local function start_surface_repair(village_id, village, surface, current)
	local area = road_area(village, surface.area_id, surface.actor)
	if not area then return nil end
	local project_id = tostring(village.next_project or 1)
	template_sequence = template_sequence + 1
	local template_id = "road_fix_" .. project_id .. "_" .. template_sequence
	local definition = {version = 1, title = "Approved road surface repair",
		steps = {{pos = {x = 0, y = 0, z = 0}, support = {x = 0, y = -1, z = 0},
			item = surface.node, node = {name = surface.node, param2 = surface.param2 or 0},
			expected = {name = current.name, param2 = current.param2 or 0}}}}
	local surface_key = surface.key
	local result = api.add_build_project(village_id, template_id, surface.pos,
		area.actor, 0, function(record, created_id)
		if created_id ~= project_id then return false end
		local project = record.projects[created_id]
		project.road_surface_key = surface_key
		project.road_surface_area_id = surface.area_id
		record.road_repair_projects = record.road_repair_projects or {}
		record.road_repair_projects[surface_key] = created_id
		return true
	end, "road_repair", definition)
	local projects = core.native_village_store_field(village_id, "projects")
	local saved = projects and projects[project_id]
	if saved and saved.road_surface_key == surface_key then return project_id end
	return result
end

function api.plan_road_surface_repairs(village_id, scan_budget)
	scan_budget = scan_budget == nil and 16 or scan_budget
	if type(scan_budget) ~= "number" or scan_budget % 1 ~= 0 or scan_budget < 1 then
		return nil, "invalid road repair scan budget", 0
	end
	scan_budget = math.min(scan_budget, 32)
	local village = village_view(village_id, {
		"alarm", "jobs", "projects", "resource_areas", "road_repair_projects",
		"road_surfaces"})
	local surfaces = village and road_surface_records(village.road_surfaces)
	if not village or village.alarm or #surfaces == 0 then
		return nil, "no registered road surfaces", 0
	end
	for _, job in ipairs(village.jobs or {}) do
		if job.managed_adapter == "road_repair" then
			return nil, "road surface repair already queued", 0
		end
	end
	local count = math.min(#surfaces, MAX_SURFACES)
	local cursor = cursors[village_id] or 1
	if cursor < 1 or cursor > count then cursor = 1 end
	local examined = 0
	for offset = 0, math.min(scan_budget, count) - 1 do
		local index = (cursor + offset - 1) % count + 1
		local surface = surfaces[index]
		examined = examined + 1
		local area = type(surface) == "table" and
			road_area(village, surface.area_id, surface.actor) or nil
		if area and not has_active_repair(village, surface.key) then
			local current = surface_changed(village, surface, area)
			if current then
				local project = start_surface_repair(village_id, village, surface, current)
				cursors[village_id] = (index % count) + 1
				if project then return project, nil, examined end
				return nil, "road repair project could not start", examined
			end
		end
	end
	cursors[village_id] = ((cursor + examined - 1) % count) + 1
	return nil, "no repairable declared road surface found", examined
end
