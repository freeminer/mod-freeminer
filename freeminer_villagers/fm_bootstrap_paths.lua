-- A small public approach and its lights are ordinary worker-built projects.
local api = freeminer_villagers

local function overlaps_area(village, template, origin)
	local bounds = api.get_template_bounds(template, 0)
	if not bounds then return true end
	for _, area in ipairs(village.resource_areas or {}) do
		if origin.x+bounds.max_x >= area.min.x and origin.x+bounds.min_x <= area.max.x and
				origin.z+bounds.max_z >= area.min.z and origin.z+bounds.min_z <= area.max.z and
				origin.y+bounds.max_y >= area.min.y and origin.y+bounds.min_y-1 <= area.max.y then
			return true
		end
	end
	return false
end

local function project_for(village, template)
	for _, project in pairs(village.projects or {}) do
		if project.template == template then return project end
	end
end

-- Roads may be queued alongside the starter utilities. Lighting still
-- depends on the road's verified origin and registered maintenance area.

local function register_road(village, project)
	local actor, origin = village.setup_actor, project.origin
	for x=0,3 do
		local p = {x=origin.x+x,y=origin.y,z=origin.z}
		local node = api.is_safe_node_position(p) and core.get_node_or_nil(p)
		if not node or node.name ~= "default:gravel" or core.is_protected(p, actor) or
				core.is_protected(p, "") then return false end
	end
	local areas = village.resource_areas or {}
	local found = false
	for _, area in ipairs(areas) do if area.id == "bootstrap_road" then found = true; break end end
	if not found then
		if #areas >= 8 then return false end
		areas[#areas+1] = {id="bootstrap_road",kind="road",actor=actor,
			min={x=origin.x,y=origin.y+1,z=origin.z},
			max={x=origin.x+3,y=origin.y+2,z=origin.z}}
		if not api.set_resource_areas(village.id, areas) then return false end
	end
	if not village.entrance then
		return api.set_village_entrance(village.id, origin, actor)
	end
	return true
end

local function try_project(village, template, candidates)
	if not api.get_template_materials(template) then return end
	for _, origin in ipairs(candidates) do
		if not overlaps_area(village, template, origin) then
			api.add_build_project(village.id, template, origin, village.setup_actor, 0)
			local current = api._load(village.id)
			-- Admission persists before the first job is queued.
			if project_for(current, template) then return end
		end
	end
end

function api.plan_bootstrap_paths(id)
	local village = api._load(id)
	if not village or not village.stockpile_start or village.alarm or
			type(village.setup_actor) ~= "string" then return end
	local path = project_for(village, "starter_path")
	if not path then
		local p = village.meeting
		return try_project(village, "starter_path", {
			{x=p.x-4,y=p.y,z=p.z}, {x=p.x+1,y=p.y,z=p.z},
			{x=p.x-4,y=p.y,z=p.z-2}, {x=p.x+1,y=p.y,z=p.z+2},
		})
	end
	if not path.complete or not register_road(village, path) then return end
	village = api._load(id)
	if project_for(village, "starter_lighting") then return end
	local p = path.origin
	try_project(village, "starter_lighting", {
		{x=p.x,y=p.y,z=p.z+1}, {x=p.x,y=p.y,z=p.z-1},
	})
end
