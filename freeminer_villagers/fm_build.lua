-- Versioned templates turn construction into bounded, individually checked jobs.
local api = freeminer_villagers
local function build_inspect_view(id)
	if type(core) == "table" and
			type(core.native_village_store_fields) == "function" then
		local view = core.native_village_store_fields(id, {
			"boundary", "jobs", "meeting", "projects", "quarry_gallery",
			"resource_areas", "road_surfaces", "sector_approach_bounds",
			"sectors", "stockpile"})
		if view then return view end
	end
	return api._load(id)
end
local copy = api._copy
local templates = {}
local repair_cursors = {}
local MAX_PROJECT_REPAIRS_PER_PASS = 4
local gallery_light_project_valid

local function safe_build_support(node, def, pos)
	if not node or node.name=="ignore" or not def or not def.walkable or
			(def.damage_per_second or 0)>0 then return false end
	if not def.liquidtype or def.liquidtype=="none" then return true end
	-- Freeminer represents natural dirt as flowing sand. Require a solid base
	-- when one appears within the probe, or a full deep dirt column.
	if node.name~="default:dirt" or core.get_item_group(node.name,"crumbly")<=0 then
		return false
	end
	for depth=1,8 do
		local below={x=pos.x,y=pos.y-depth,z=pos.z}
		if not api.is_safe_node_position(below) then return false end
		local lower=core.get_node_or_nil(below)
		local lower_def=lower and core.registered_nodes[lower.name]
		if not lower_def or lower.name=="ignore" or not lower_def.walkable or
				(lower_def.damage_per_second or 0)>0 then return false end
		if not lower_def.liquidtype or lower_def.liquidtype=="none" then return true end
		if lower.name~="default:dirt" or core.get_item_group(lower.name,"crumbly")<=0 then
			return false
		end
	end
	return true
end

api.is_stable_build_support = function(node, def, pos)
	return safe_build_support(node,def,pos)
end

local function validate_build_step(village, project, job, expected, actor, step_index)
	local standing_validator
	if project and project.managed_adapter == "gallery_stairway" then
		standing_validator = function(current_village, current_job, current_actor)
			return api.validate_gallery_stairway_standing and
				api.validate_gallery_stairway_standing(current_village, project,
					step_index or current_job.step, current_job.target, current_actor,
					current_job.work_pos) or false
		end
	end
	return api.validate_template_step(village, job, expected, actor, standing_validator)
end

local function valid_managed_adapter(value)
	return value == nil or (type(value) == "string" and #value <= 48 and
		value:match("^[%w_]+$") ~= nil)
end

local function torch_variant(param2)
	if type(param2) ~= "number" or param2 % 1 ~= 0 then return nil end
	if param2 == 0 then return "default:torch_ceiling" end
	if param2 == 1 then return "default:torch" end
	if param2 >= 2 and param2 <= 5 then return "default:torch_wall" end
	return nil
end
local function adjacent(a,b)
	local x,y,z=a.x-b.x,a.y-b.y,a.z-b.z
	return math.abs(x)+math.abs(y)+math.abs(z)==1
end

local function rotated(p, rotation)
	if rotation == 90 then return {x=-p.z, y=p.y, z=p.x} end
	if rotation == 180 then return {x=-p.x, y=p.y, z=-p.z} end
	if rotation == 270 then return {x=p.z, y=p.y, z=-p.x} end
	return copy(p)
end

local function oriented_step(step, rotation)
	if rotation == 0 or not step or not step.node then return step end
	local definition = core.registered_nodes[step.node.name]
	local param2 = step.node.param2 or 0
	if not definition or definition.paramtype2 ~= "facedir" or param2 < 0 or
			param2 > 3 or type(core.facedir_to_dir) ~= "function" then
		return step
	end
	local result = copy(step)
	local direction = rotated(core.facedir_to_dir(param2), rotation)
	if type(core.dir_to_facedir) == "function" then
		result.node.param2 = core.dir_to_facedir(direction)
	else
		for candidate = 0, 3 do
			local candidate_direction = core.facedir_to_dir(candidate)
			if candidate_direction and candidate_direction.x == direction.x and
					candidate_direction.y == direction.y and
					candidate_direction.z == direction.z then
				result.node.param2 = candidate
				break
			end
		end
	end
	return result
end

function api.register_build_template(name, definition)
	if not api._valid_id(name) or templates[name] or type(definition) ~= "table" or
			definition.version ~= 1 or type(definition.steps) ~= "table" or
			#definition.steps < 1 or #definition.steps > 64 or
			(definition.terrain_below_nodes ~= nil and
				(type(definition.terrain_below_nodes) ~= "table" or
					#definition.terrain_below_nodes > 32)) or
			(definition.terrain_above_nodes ~= nil and
				(type(definition.terrain_above_nodes) ~= "table" or
					#definition.terrain_above_nodes > 32)) or
			(definition.sparse_footprint ~= nil and
				type(definition.sparse_footprint) ~= "boolean") then
		return false, "invalid template"
	end
	local steps, seen, terrain_below_nodes, terrain_above_nodes = {}, {}, {}, {}
	for index, node_name in ipairs(definition.terrain_below_nodes or {}) do
		if type(node_name) ~= "string" or #node_name > 128 or
				not node_name:match("^[%w_-]+:[%w_-]+$") or
				not core.registered_nodes[node_name] or terrain_below_nodes[node_name] then
			return false, "invalid terrain support node"
		end
		terrain_below_nodes[node_name] = true
	end
	for index in pairs(definition.terrain_below_nodes or {}) do
		if type(index) ~= "number" or index % 1 ~= 0 or index < 1 or
				index > #(definition.terrain_below_nodes or {}) then
			return false, "invalid terrain support node list"
		end
	end
	for index, node_name in ipairs(definition.terrain_above_nodes or {}) do
		if type(node_name) ~= "string" or #node_name > 128 or
				not node_name:match("^[%w_-]+:[%w_-]+$") or
				not core.registered_nodes[node_name] or terrain_above_nodes[node_name] then
			return false, "invalid terrain clearance node"
		end
		terrain_above_nodes[node_name] = true
	end
	for index in pairs(definition.terrain_above_nodes or {}) do
		if type(index) ~= "number" or index % 1 ~= 0 or index < 1 or
				index > #(definition.terrain_above_nodes or {}) then
			return false, "invalid terrain clearance node list"
		end
	end
	for index, step in ipairs(definition.steps) do
		if type(step) ~= "table" then return false, "invalid template step" end
		local pos, support = api._position(step.pos), api._position(step.support)
		local foundation = step.foundation and api._position(step.foundation)
		local max_down = step.max_down == nil and 1 or step.max_down
		if type(step) ~= "table" or not pos or not support or
				not api._position(pos, true) or type(step.item) ~= "string" or
				not step.item:match("^[%w_-]+:[%w_-]+$") or type(step.node) ~= "table" or
				type(step.node.name) ~= "string" or not core.registered_nodes[step.node.name] or
				(max_down ~= 1 and max_down ~= 2 and max_down ~= 3 and max_down ~= 4) or
				(step.foundation ~= nil and (not foundation or
						not api._position(foundation, true))) or
				(seen[index] or seen[pos.x..":"..pos.y..":"..pos.z]) or
				(math.abs(pos.x) > 16 or math.abs(pos.y) > 16 or math.abs(pos.z) > 16) or
				not adjacent(pos, support) then return false, "invalid template step" end
		local def = core.registered_items[step.item]
		local door = step.door == true
		local valid_door = door and step.item == "doors:door_wood" and
			core.registered_nodes["doors:door_wood_a"] and
			(step.node.name == "doors:door_wood_a" or
				step.node.name == "doors:door_wood_b" or
				step.node.name == "doors:door_wood_c" or
				step.node.name == "doors:door_wood_d")
		local expected_torch = torch_variant(step.node.param2 or 0)
		local valid_torch = step.item == "default:torch" and expected_torch == step.node.name and
			core.registered_nodes[expected_torch] ~= nil
		if not def or (not valid_door and not valid_torch and
				(def.type ~= "node" or step.node.name ~= step.item)) or
			(door and not valid_door) then
			return false, "template item must place its expected node"
		end
		seen[pos.x..":"..pos.y..":"..pos.z] = true
		if door and seen[pos.x..":"..(pos.y+1)..":"..pos.z] then
			return false, "door upper cell overlaps another template step"
		end
		if door then seen[pos.x..":"..(pos.y+1)..":"..pos.z] = true end
		steps[index] = {pos=pos, support=support, item=step.item,
			node={name=step.node.name, param2=step.node.param2 or 0},
			expected=step.expected and {name=step.expected.name, param2=step.expected.param2 or 0} or
				{name="air", param2=0}, bed=step.bed == true, bed_id=step.bed_id,
			door=door, foundation=foundation, max_down=max_down,
			phase=step.phase or (step.pos.y == 0 and 1 or 2), bed_standing=step.bed_standing}
	end
	templates[name] = {version=1, steps=steps, anchor=copy(definition.anchor),
		title=definition.title or name, terrain_below_nodes=terrain_below_nodes,
		terrain_above_nodes=terrain_above_nodes,
		sparse_footprint=definition.sparse_footprint == true}
	return true
end

local function project_template(project)
	if type(project) ~= "table" then return nil end
	local template = templates[project.template]
	if not template and type(project.template_definition) == "table" then
		api.register_build_template(project.template, project.template_definition)
		template = templates[project.template]
	end
	return template
end

api._project_template = project_template

-- Return a copy suitable for creating a separately resolved material palette.
-- Registered helpers below may also restore a saved one-off definition.
function api.get_build_template_definition(id, definition)
	if not templates[id] and type(definition) == "table" then
		api.register_build_template(id, definition)
	end
	if not templates[id] then return nil end
	local result = copy(templates[id])
	-- Internally these are lookup sets; registration and saved project
	-- definitions require arrays. Export a definition that can be registered.
	for _, field in ipairs({"terrain_below_nodes", "terrain_above_nodes"}) do
		local names = {}
		for name in pairs(result[field] or {}) do names[#names + 1] = name end
		table.sort(names)
		result[field] = names
	end
	return result
end


function api.get_build_bill(id)
	local projects=core.native_village_store_field(id,"projects")
	local bills={}
	for _,project in pairs(projects or {}) do
		local template=project_template(project)
		if template and not project.complete and project.next_step then
			local step=template.steps[project.next_step]
			if step then local bill={actor=project.actor,project=project.id}
				bill[step.item]=1;bills[#bills+1]=bill end
		end
	end
	return bills
end

-- Do not send a worker to a construction site that cannot yet supply its
-- exact next block. This leaves workers free to gather or process that block.
function api.build_material_available(job, village_id, resident_id)
	if type(job) ~= "table" or type(job.item) ~= "string" then return false end
	local resident=core.native_village_store_resident(village_id,resident_id)
	local projects=core.native_village_store_field(village_id,"projects")
	if not resident or resident.transfer then return false end
	local project = projects and projects[job.project]
	local current_step = project and (project.next_step or project.repair_scan)
	if not project or project.complete or type(current_step) ~= "number" or
			job.step ~= current_step then
		return false
	end
	local carried = ItemStack(resident.carried or "")
	if not carried:is_empty() then
		return (not job.resident or job.resident == resident_id) and
			carried:get_name() == job.item and carried:get_count() == 1 and
			(not job.build_item or job.build_item == carried:to_string())
	end
	if job.build_item then return false end
	if api.resident_inventory_item_count and
			api.resident_inventory_item_count(resident, job.item) > 0 then
		return true
	end
	return api.find_unreserved_stockpile_slot(village_id, job.actor, job.item) ~= nil
end

local function named_template(id, definition)
	local template = templates[id]
	if not template and type(definition) == "table" then
		api.register_build_template(id, definition)
		template = templates[id]
	end
	return template
end

function api.get_template_bounds(id,rotation,definition)
	local template=named_template(id, definition)
	if not template then return nil end
	local bounds={}
	for _,step in ipairs(template.steps) do
		local p=rotated(step.pos,rotation or 0)
		for _,axis in ipairs({"x","y","z"}) do
			local mn,mx="min_"..axis,"max_"..axis
			bounds[mn]=bounds[mn] and math.min(bounds[mn],p[axis]) or p[axis]
			bounds[mx]=bounds[mx] and math.max(bounds[mx],p[axis]) or p[axis]
		end
	end
	return bounds
end

function api.get_template_cells(id,rotation,definition)
	local template=named_template(id, definition)
	if not template then return nil end
	local result={}
	for _,step in ipairs(template.steps) do
		local p=rotated(step.pos,rotation or 0)
		local placed = oriented_step(step, rotation or 0)
		result[p.x..":"..p.y..":"..p.z]={pos=p,item=step.item,
			node=copy(placed.node),bed=step.bed==true,door=step.door==true}
	end
	return result
end

function api.get_template_materials(id,definition)
	local template=named_template(id, definition)
	if not template then return nil,"unknown template" end
	local result={}
	for _,step in ipairs(template.steps) do
		result[step.item]=(result[step.item] or 0)+1
	end
	return result
end

function api.queue_build(village_id, id, actor, managed_adapter)
	local village, err = api._load(village_id)
	if not village then return nil, err end
	local project = village.projects and village.projects[id]
	local template = project and not project.complete and project_template(project)
	if type(actor) ~= "string" or not template or project.actor ~= actor or
			not valid_managed_adapter(managed_adapter) or
			(project and not valid_managed_adapter(project.managed_adapter)) then
		return nil, "invalid project or actor"
	end
	if api._road_surface_project_valid and
			not api._road_surface_project_valid(village, project) then
		return nil, "declared road repair authorization changed"
	end
	local repair = project.repair_scan or 0
	if project.next_step then repair = project.next_step end
	if repair < 1 or repair > #template.steps then return nil, "project has no pending step" end
	local step = oriented_step(template.steps[repair], project.rotation)
	local offset = rotated(step.pos, project.rotation)
	local work = {x=project.origin.x+offset.x, y=project.origin.y+offset.y, z=project.origin.z+offset.z}
	if project.managed_adapter == "gallery_support" and
			(not api.validate_gallery_support_site or
				not api.validate_gallery_support_site(village, project.gallery_area,
					work, actor, project.gallery_anchor_direction)) then
		return nil, "gallery support site changed"
	end
	if project.managed_adapter == "gallery_stairway" and
			(not api.validate_gallery_stairway_project or
				not api.validate_gallery_stairway_project(village, project, repair)) then
		return nil, "gallery stairway route changed"
	end
	local support_offset = rotated(step.support, project.rotation)
	local support = {x=project.origin.x+support_offset.x, y=project.origin.y+support_offset.y,
		z=project.origin.z+support_offset.z}
	if not gallery_light_project_valid(village, project, step, work, support) then
		return nil, "gallery light authorization changed"
	end
	if project.perimeter_area and
			(not api._perimeter_project_valid or
				not api._perimeter_project_valid(village, project, work, support, actor)) then
		return nil, "perimeter area authorization changed"
	end
	local standing
	if project.managed_adapter == "gallery_stairway" and
			type(api.find_gallery_stairway_standing) == "function" then
		standing = api.find_gallery_stairway_standing(village, project,
			repair, work, actor)
	else
		standing = api.find_standing(work, actor, step.max_down)
	end
	if not standing then return nil, "no safe construction standing position" end
	local expected = step.expected
	if project.next_step then
		local current = core.get_node_or_nil(work)
		local current_def = current and core.registered_nodes[current.name]
		if expected.name == "air" and current and current.name ~= "air" and
				(current.name == "default:water_flowing" or
					current.name == "default:river_water_flowing") and
				current_def and current_def.buildable_to then
			-- A source placed into an open cistern immediately flows through the
			-- unfinished side. Let that final wall replace the resulting flow.
			expected = {name=current.name, param2=current.param2 or 0}
		end
		if not validate_build_step(village, project, {work_pos=work,target=standing,
				max_down=step.max_down}, expected, actor, repair) then
			return nil, "construction site changed or protected"
		end
	else
		local node = core.get_node_or_nil(work)
		if not node then return nil, "construction site unavailable" end
		step = copy(step)
		expected = {name=node.name,param2=node.param2 or 0}
	end
	for _, job in ipairs(village.jobs) do
		if job.project == id then return nil, "project already has a job" end
	end
	local job_adapter = managed_adapter or project.managed_adapter
	if project.repair and (project.template == "road_light" or
			project.template == "starter_lighting") then
		job_adapter = "lighting"
	end
	local housing_project=type(project.template)=="string" and
		(project.template:match("^starter_room")~=nil or
			project.template:match("^starter_house")~=nil)
	local bootstrap_food_project = project.template == "bootstrap_cistern" or
		project.template == "bootstrap_furnace"
	local previous_repair_scan = project.repair_scan
	project.repair_scan = nil
	local goal_key, goal_error
	if api.ensure_build_project_goal then
		goal_key, goal_error = api.ensure_build_project_goal(village, project,
			template, repair)
		if not goal_key then
			project.repair_scan = previous_repair_scan
			return nil, goal_error or "could not prepare construction goal"
		end
	end
	local jid, save_error = api.append_job_saved(village, {kind="build", role="builder",
		priority=housing_project and 95 or bootstrap_food_project and 90 or 75,
		target=copy(village.stockpile), standing=standing, work_pos=work, support=support, expected=expected,
		item=step.item, node=step.node, actor=actor, project=id, step=repair, bed=step.bed, bed_id=step.bed_id,
		door=step.door, max_down=step.max_down,
		planned=true, repair=not project.next_step or nil,
		goal_key=goal_key,goal_step=tostring(repair),
		goal_revision=project.template_version or 1,
		goal_step_revision=project.template_version or 1,
		managed_adapter=job_adapter})
	if not jid then
		project.repair_scan = previous_repair_scan
		return nil, save_error
	end
	return jid
end

function api.inspect_build(village_id, resident_id, lease)
	local village = build_inspect_view(village_id)
	if not village or not resident_id or type(lease) ~= "table" or
			not api.has_job_lease(village_id, resident_id, lease.job_id, lease.token) then
		return nil, "invalid lease"
	end
	local job
	for _, candidate in ipairs(village.jobs) do
		if candidate.id == lease.job_id and candidate.kind == "build" then job=candidate; break end
	end
	local project = job and village.projects and village.projects[job.project]
	local object = api.get_active_resident(village_id, resident_id)
	local pos = object and object:get_pos()
	if not job or not project or project.complete or not pos then return nil end
	local template = project_template(project)
	local step = template and template.steps[job.step]
	step = step and oriented_step(step, project.rotation)
	if not step or not gallery_light_project_valid(village, project, step,
			job.work_pos, job.support) then return nil end
	if api._road_surface_project_valid and
			not api._road_surface_project_valid(village, project) then return nil end
	if type(project.template) == "string" and project.template:match("^grade_fill") and
			api.inspect_grade_change and
			not api.inspect_grade_change(job.work_pos, job.actor, "fill") then return nil end
	if project.managed_adapter == "gallery_support" and
			(not api.validate_gallery_support_site or
				not api.validate_gallery_support_site(village, project.gallery_area,
					job.work_pos, job.actor, project.gallery_anchor_direction)) then return nil end
	if project.managed_adapter == "gallery_stairway" and
			(not api.validate_gallery_stairway_project or
				not api.validate_gallery_stairway_project(village, project, job.step)) then
		return nil
	end
	if project.perimeter_area and
			(not api._perimeter_project_valid or
				not api._perimeter_project_valid(village, project, job.work_pos,
					job.support, job.actor)) then return nil end
	local support = core.get_node_or_nil(job.support)
	local support_def = support and core.registered_nodes[support.name]
	if not safe_build_support(support,support_def,job.support) or
			core.is_protected(job.support, job.actor) or
			core.is_protected(job.support, "") then return nil end
	return job, project, village
end

local function template_bounds(template, rotation)
	local bounds = {}
	local planned = {}
	for index, step in ipairs(template.steps) do
		local p = rotated(step.pos, rotation)
		planned[p.x .. ":" .. p.y .. ":" .. p.z] = index
		for _, axis in ipairs({"x", "y", "z"}) do
			local min_key, max_key = "min_" .. axis, "max_" .. axis
			bounds[min_key] = bounds[min_key] and math.min(bounds[min_key], p[axis]) or p[axis]
			bounds[max_key] = bounds[max_key] and math.max(bounds[max_key], p[axis]) or p[axis]
		end
	end
	return bounds, planned
end

dofile(core.get_modpath("freeminer_villagers") ..
		"/fm_build_site.lua")(api, templates, template_bounds, rotated,
		project_template, safe_build_support)

function api.add_build_project(village_id, template_id, origin, actor, rotation, on_create,
			managed_adapter, template_definition, allow_parallel_repairs)
	local village, err = api._load(village_id)
	local template = templates[template_id]
	if not template and type(template_definition) == "table" then
		api.register_build_template(template_id, template_definition)
		template = templates[template_id]
	end
	origin, rotation = api._position(origin), rotation or 0
	if not village or not template or not origin or type(rotation) ~= "number" or rotation % 90 ~= 0 or
			rotation < 0 or rotation > 270 or type(actor) ~= "string" or
			(on_create ~= nil and type(on_create) ~= "function") or
			(allow_parallel_repairs ~= nil and type(allow_parallel_repairs) ~= "boolean") or
			not valid_managed_adapter(managed_adapter) then
		return nil, "invalid project"
	end
	local count, total = 0, 0
	for _, p in pairs(village.projects or {}) do
		if not p.complete then
			total=total+1
			if not (allow_parallel_repairs == true and p.repair) then count=count+1 end
		end
	end
	local stockpile_recovery = managed_adapter == "bootstrap_stockpile" and
		village.bootstrap_stockpile_recovery == true
	if (not stockpile_recovery and (count >= 2 or total >= 4)) or
			(stockpile_recovery and total >= 5) or
			(village.next_project or 1) > 2147483647 then
		return nil, "project limit reached"
	end
	local base_template = template_id
	if api.build_template_is_flexible and api.build_template_is_flexible(template_id) then
		local stock = api.available_build_materials(village, actor)
		local ready, _, resolved, material_error = api.resolve_build_template_materials(
			template_id, stock or {})
		if not ready then return nil, material_error or "flexible material plan failed" end
		local resolved_id
		resolved_id, template_definition, material_error =
			api.freeze_resolved_build_template(template_id, resolved)
		if not resolved_id then return nil, material_error or "material template registration failed" end
		template_id = resolved_id
		template = templates[template_id]
	end
	local clear, reason = api.check_build_site(village, template_id, origin, actor, rotation)
	if not clear then return nil, reason or "unsuitable construction plot" end
	local id = (village.next_project or 1)
	local target = village.goal_house_target
	local target_matches = target and target.origin and target.origin.x == origin.x and
		target.origin.z == origin.z and (target.template == base_template or
			(api.house_layout_same_family and
				api.house_layout_same_family(target.template,base_template)))
	village.next_project = id + 1
	village.projects = village.projects or {}
	village.projects[tostring(id)] = {id=tostring(id),template=template_id,
		base_template=base_template,template_version=1,
		origin=origin,actor=actor,rotation=rotation,next_step=1,
		sector_id=target_matches and target.sector_id or nil,
		sector_slot=target_matches and target.slot or nil,
		sector_grade_retry=target_matches and target.sector_grade_retry == true or nil,
		managed_adapter=managed_adapter}
	local previous_goal_house_target
	if target_matches then
		previous_goal_house_target = village.goal_house_target
		village.goal_house_target = nil
	end
	if template_definition then
		village.projects[tostring(id)].template_definition = copy(template_definition)
	end
	if on_create and on_create(village, tostring(id)) == false then
		village.projects[tostring(id)] = nil
		village.next_project = id
		village.goal_house_target = previous_goal_house_target
		return nil, "project setup failed"
	end
	if not api._save(village) then
		village.projects[tostring(id)] = nil
		village.next_project = id
		village.goal_house_target = previous_goal_house_target
		return nil, "village storage unavailable"
	end
	return api.queue_build(village_id, tostring(id), actor, managed_adapter)
end

local function approved_opening(project, pos)
	return project.openings and project.openings[pos.x..":"..pos.y..":"..pos.z] == true
end

local function build_repair_view(id)
	return build_inspect_view(id)
end

function api.repair_build(village_id, id)
	local village = build_repair_view(village_id)
	local project = village and village.projects and village.projects[id]
	if project and project.road_surface_key then
		return false, "explicit road surface uses its expected-surface repair plan"
	end
	local template = project and project_template(project)
	if not template or project.next_step or project.repair_suspended then
		return false, "project already under construction or suspended"
	end
	for index, template_step in ipairs(template.steps) do
		local step = oriented_step(template_step, project.rotation)
		local offset = rotated(step.pos, project.rotation)
		local pos = {x=project.origin.x+offset.x,y=project.origin.y+offset.y,z=project.origin.z+offset.z}
		local node = api.is_safe_node_position(pos) and core.get_node_or_nil(pos)
		if not node or node.name == "ignore" then return false, "construction site unloaded" end
		if not approved_opening(project, pos) and not api._build_cell_matches(step,node,pos) then
			project.complete, project.next_step, project.repair_scan, project.repair = nil, index, nil, true
			if not core.native_village_store_set_project_fields(village_id, id, {
						complete=false, next_step=index, repair_scan=false,
						repair=true}) then
				project.complete, project.next_step, project.repair_scan, project.repair = true, nil, nil, nil
				return false, "village storage unavailable"
			end
			return api.queue_build(village_id, id, project.actor) ~= nil
		end
	end
	if project.managed_adapter == "gallery_stairway" and project.gallery_route_closed and
			type(project.gallery_route_steps) == "number" and
			project.gallery_route_steps % 1 == 0 and
			api.validate_gallery_stairway_project and
			api.validate_gallery_stairway_project(village, project,
				project.gallery_route_steps + 1) then
		project.gallery_route_closed = nil
		if not core.native_village_store_clear_project_fields(village_id, id,
					{"gallery_route_closed"}) then
			project.gallery_route_closed = true
			return false, "village storage unavailable"
		end
		return true, "stairway route restored"
	end
	return false, "nothing to repair"
end

local function build_job(village, lease)
	for _, job in ipairs(village.jobs) do
		if job.id == lease.job_id and job.kind == "build" then return job end
	end
end

local function restore_build_job_node(village, job)
	if type(job.node) == "table" and type(job.node.name) == "string" then return true end
	local project = village.projects and village.projects[job.project]
	local template = project_template(project)
	if not project or not template then return false end
	local rotation = project.rotation or 0
	local function matches_work(step)
		if not job.work_pos or not project.origin then return true end
		local offset = rotated(step.pos, rotation)
		return job.work_pos.x == project.origin.x + offset.x and
			job.work_pos.y == project.origin.y + offset.y and
			job.work_pos.z == project.origin.z + offset.z
	end
	local index = job.step or project.next_step or project.repair_scan
	local step = type(index) == "number" and template.steps[index] or nil
	if step and not matches_work(step) then step = nil end
	if not step and job.work_pos then
		for _, candidate in ipairs(template.steps) do
			if matches_work(candidate) then step = candidate; break end
		end
	end
	local oriented = step and oriented_step(step, rotation)
	if not oriented or type(oriented.node) ~= "table" or
			type(oriented.node.name) ~= "string" then return false end
	local previous = job.node
	job.node = copy(oriented.node)
	if not api._save(village) then
		job.node = previous
		return false
	end
	core.log("action", "[freeminer_villagers] restored legacy build node village=" ..
		tostring(village.id) .. " job=" .. tostring(job.id) ..
		" project=" .. tostring(job.project))
	return true
end

local function present(needed,node,pos,upper)
	if type(needed) ~= "table" then return false end
	if needed.door then
		if not node or node.name:match("^doors:door_wood_[abcd]$") == nil or
				(node.param2 or 0) < 0 or (node.param2 or 0) > 3 or not pos then
			return false
		end
		if upper == nil then
			upper = core.get_node_or_nil({x=pos.x,y=pos.y+1,z=pos.z})
		end
		return upper ~= nil and upper.name == "doors:hidden"
	end
	if not node or type(needed.node) ~= "table" or
			type(needed.node.name) ~= "string" then return false end
	local flowing_equivalent = {
		["default:water_source"]="default:water_flowing",
		["default:river_water_source"]="default:river_water_flowing",
	}
	if flowing_equivalent[needed.node.name] == node.name then
		-- A placed irrigation source can immediately become flowing water as it
		-- fills an open channel. That fluid state still satisfies the water step.
		return true
	end
	if needed.item == "default:torch" then
		local expected_torch = torch_variant(needed.node.param2 or 0)
		return expected_torch ~= nil and node.name == expected_torch and
			(node.param2 or 0) == (needed.node.param2 or 0)
	end
	local expected = node.name == needed.node.name or
		(needed.node.name == "default:furnace" and node.name == "default:furnace_active")
	if not expected then
		local expected_def = core.registered_nodes[needed.node.name]
		local actual_def = core.registered_nodes[node.name]
		expected = expected_def and actual_def and
			expected_def._gate == node.name and actual_def._gate == needed.node.name and
			core.get_item_group(needed.node.name, "fence") > 0 and
			core.get_item_group(node.name, "fence") > 0
	end
	if not expected then return false end
	if needed.bed then return core.get_item_group(node.name,"bed")==1 and
		(node.param2 or 0)>=0 and (node.param2 or 0)<=3 end
	return (node.param2 or 0)==(needed.node.param2 or 0)
end

local function normalize_partial_door(job,village)
	if not job.door or not job.work_pos then return true end
	local lower_pos = job.work_pos
	local upper_pos = {x=lower_pos.x,y=lower_pos.y+1,z=lower_pos.z}
	local lower = api.is_safe_node_position(lower_pos) and core.get_node_or_nil(lower_pos)
	local upper = api.is_safe_node_position(upper_pos) and core.get_node_or_nil(upper_pos)
	if not lower or not upper or lower.name == "ignore" or upper.name == "ignore" then return false end
	local lower_is_door = lower.name:match("^doors:door_wood_[abcd]$") ~= nil
	if lower_is_door and upper.name == "doors:hidden" then return true end
	if not lower_is_door and upper.name ~= "doors:hidden" then return true end
	if not village or not api.inside_village(village,lower_pos) or
			not api.inside_village(village,upper_pos) or
			core.is_protected(lower_pos,job.actor) or core.is_protected(upper_pos,job.actor) then
		return false
	end
	local upper_def = core.registered_nodes[upper.name]
	local lower_def = core.registered_nodes[lower.name]
	if (upper.name ~= "doors:hidden" and (not upper_def or not upper_def.buildable_to)) or
			(not lower_is_door and (not lower_def or not lower_def.buildable_to)) then
		return false
	end
	if lower_is_door then core.remove_node(lower_pos) end
	if upper.name == "doors:hidden" then core.remove_node(upper_pos) end
	return true
end

api._build_cell_matches=present

gallery_light_project_valid = function(village, project, step, work, support)
	if project.template ~= "gallery_ceiling_light" and
			project.template ~= "gallery_floor_light" then return true end
	local plan = village.quarry_gallery
	local area = project.gallery_area and api.area_for(village, project.gallery_area)
	if not plan or plan.id ~= project.gallery_plan_id or not area or
			area.kind ~= "stone" or area.actor ~= project.actor then return false end
	local foundation_offset = rotated(step.foundation or
		{x=step.pos.x,y=step.pos.y-1,z=step.pos.z}, project.rotation)
	local foundation = {x=project.origin.x+foundation_offset.x,
		y=project.origin.y+foundation_offset.y,
		z=project.origin.z+foundation_offset.z}
	for _, pos in ipairs({work, support, foundation}) do
		if not api.in_approved_area(village, pos, area.id) or
				not api.inside_village(village, pos) or
				core.is_protected(pos, project.actor) or core.is_protected(pos, "") then
			return false
		end
	end
	return true
end

local function missing_step(project, template, start)
	local positions, step_positions = {}, {}
	for index = start, #template.steps do
		local step = oriented_step(template.steps[index], project.rotation)
		local offset = rotated(step.pos, project.rotation)
		local pos = {x=project.origin.x+offset.x,y=project.origin.y+offset.y,z=project.origin.z+offset.z}
		step_positions[index] = #positions + 1
		positions[#positions + 1] = pos
		positions[#positions + 1] = {x=pos.x,y=pos.y+1,z=pos.z}
	end
	local snapshots
	if type(core.native_mob_node_snapshots) == "function" then
		local ok, result = pcall(core.native_mob_node_snapshots, positions)
		if ok and type(result) == "table" and #result == #positions then
			snapshots = result
		end
	end
	for index = start, #template.steps do
		local step = oriented_step(template.steps[index], project.rotation)
		local offset = rotated(step.pos, project.rotation)
		local pos = {x=project.origin.x+offset.x,y=project.origin.y+offset.y,z=project.origin.z+offset.z}
		local node, upper
		if snapshots then
			local probe = step_positions[index]
			node, upper = snapshots[probe], snapshots[probe + 1]
		else
			node = core.get_node_or_nil(pos)
		end
		if not approved_opening(project, pos) and not present(step, node, pos, upper) then
			return index
		end
	end
end

local function job_index(village,id)
	if type(core.native_mob_job_index) == "function" then
		local ok, index = pcall(core.native_mob_job_index, village.jobs, id)
		if ok and type(index) == "number" and index % 1 == 0 and index >= 1 and
				index <= #village.jobs then
			local job = village.jobs[index]
			if type(job) == "table" and job.id == id then return index end
		end
	end
	for index,job in ipairs(village.jobs) do if job.id==id then return index end end
	return #village.jobs+1
end

local function project_job_indices(village, project_id, stringify)
	local jobs = village and village.jobs or {}
	if type(core.native_mob_project_job_indices) == "function" then
		local ok, indices = pcall(core.native_mob_project_job_indices,
			jobs, project_id, stringify == true)
		if ok and type(indices) == "table" then
			local valid, previous = true, 0
			for _, index in ipairs(indices) do
				local job = type(index) == "number" and jobs[index]
				local matches = type(job) == "table" and
					(stringify and tostring(job.project) == tostring(project_id) or
						(not stringify and job.project == project_id))
				if type(index) ~= "number" or index % 1 ~= 0 or index <= previous or
						index > #jobs or not matches then
					valid = false
					break
				end
				previous = index
			end
			if valid then return indices end
		end
	end
	local result = {}
	for index, job in ipairs(jobs) do
		if stringify and tostring(job.project) == tostring(project_id) or
				(not stringify and job.project == project_id) then
			result[#result + 1] = index
		end
	end
	return result
end

function api.advance_build(village_id, resident_id, lease)
	local village = api._load(village_id)
	local job = village and build_job(village, lease)
	local project = job and village.projects[job.project]
	local template = project and project_template(project)
	local step = template and template.steps[job.step]
	if not api.has_job_lease(village_id, resident_id, lease.job_id, lease.token) or
			not step or job.build_phase ~= "placed" or
			(api._road_surface_project_valid and
				not api._road_surface_project_valid(village, project)) then
		return false, "placement not committed or road authorization changed"
	end
	local node = core.get_node_or_nil(job.work_pos)
	if not present(job,node,job.work_pos) then return false end
	if project.managed_adapter == "gallery_stairway" and
			(not api.validate_gallery_stairway_project or
				not api.validate_gallery_stairway_project(village, project, job.step + 1)) then
		local old_project, old_job = api._copy(project), api._copy(job)
		local index = job_index(village, job.id)
		if not index then return false, "stairway build job disappeared" end
		project.gallery_route_closed = true
		project.complete, project.next_step, project.repair_scan, project.repair =
			true, nil, nil, nil
		job.build_phase = nil
		local goal_change = api._apply_goal_job_result and
			api._apply_goal_job_result(village, job) or nil
		table.remove(village.jobs, index)
		if not api._save(village) then
			for key in pairs(project) do project[key] = nil end
			for key, value in pairs(old_project) do project[key] = value end
			for key in pairs(job) do job[key] = nil end
			for key, value in pairs(old_job) do job[key] = value end
			table.insert(village.jobs, index, job)
			if goal_change and api._restore_goal_job_result then
				api._restore_goal_job_result(goal_change)
			end
			return false, "could not save closed stairway route"
		end
		if api._release_stock_reservation then
			api._release_stock_reservation(village_id, resident_id, job.id, lease.token)
		end
		core.log("warning", "[fm_villagers] event=gallery_stairway_closed village=" ..
			village_id .. " project=" .. tostring(project.id) ..
			" step=" .. tostring(job.step) .. " reason=return_path_failed")
		return true
	end
	local resident = village.residents[resident_id]
	if resident.transfer or (resident.carried or "") ~= "" then return false end
	if step.bed then
		local ok = api.install_bed(village, job.work_pos, {actor=job.actor,bed_id=step.bed_id,complete=job.step==#template.steps})
		if not ok then return false end
	end
	if project.managed_adapter == "bootstrap_stockpile" then
		if type(api.complete_bootstrap_stockpile) ~= "function" then
			return false, "starter stockpile completion handler is unavailable"
		end
		local ready, setup_error = api.complete_bootstrap_stockpile(village, project, job)
		if not ready then return false, setup_error end
	end
	local old_project = api._copy(project)
	local old_job = api._copy(job)
	job.goal_receipt = {verified=true,kind="build_step",project=tostring(project.id),
		step=job.step,position=copy(job.work_pos),
		node={name=node.name,param2=node.param2 or 0}}
	if job.step >= #template.steps or project.repair then
		local remaining = missing_step(project, template, job.step+1)
		local continue_stair_repair = project.managed_adapter == "gallery_stairway" and
			project.repair and remaining ~= nil
		project.next_step, project.complete = nil, remaining == nil
		project.repair = continue_stair_repair or nil
		project.repair_scan = remaining
		if project.managed_adapter == "gallery_stairway" and not remaining then
			project.gallery_route_closed = nil
		end
		if remaining then
			local index = job_index(village, job.id)
			local goal_change = api._apply_goal_job_result and
				api._apply_goal_job_result(village, job) or nil
			table.remove(village.jobs, index)
			if not api._save(village) then
				for key in pairs(project) do project[key] = nil end
				for key,value in pairs(old_project) do project[key] = value end
				table.insert(village.jobs, index, job)
				if goal_change and api._restore_goal_job_result then
					api._restore_goal_job_result(goal_change)
				end
				return false
			end
			if api._release_stock_reservation then
				api._release_stock_reservation(village_id, resident_id, job.id, lease.token)
			end
			-- Advance the durable construction queue with the completed step. Do
			-- not leave a multi-step project waiting for the periodic planner pass.
			local current = api._load(village_id)
			local next_project = current and current.projects and
				current.projects[tostring(project.id)]
			if next_project and not next_project.complete and
				(next_project.next_step or next_project.repair_scan) then
				api.queue_build(village_id, tostring(next_project.id), next_project.actor)
			end
			return true
		end
		if not remaining then
			for index,step in ipairs(template.steps) do
				if step.bed then
					local offset=rotated(step.pos,project.rotation)
					local bed={x=project.origin.x+offset.x,y=project.origin.y+offset.y,z=project.origin.z+offset.z}
					if not api.install_bed(village,bed,{actor=project.actor,bed_id=step.bed_id,complete=true}) then return false end
				end
			end
		end
	elseif project.next_step then
		project.next_step = job.step + 1
		project.repair_scan = job.step + 1
		job.build_phase, job.item, job.expected = nil, nil, nil
		table.remove(village.jobs, job_index(village, job.id)) -- one route/lease per placement
	else
		project.next_step = job.step + 1
		project.repair_scan = nil
		table.remove(village.jobs, job_index(village, job.id))
	end
	local retained = false
	for _, queued in ipairs(village.jobs) do
		if queued.id == job.id then retained = true; break end
	end
	local goal_change = not retained and api._apply_goal_job_result and
		api._apply_goal_job_result(village, job) or nil
	if not api._save(village) then
		for key in pairs(project) do project[key] = nil end
		for key,value in pairs(old_project) do project[key] = value end
		for key in pairs(job) do job[key] = nil end
		for key,value in pairs(old_job) do job[key] = value end
		if goal_change and api._restore_goal_job_result then
			api._restore_goal_job_result(goal_change)
		end
		return false
	end
	local job_retained = false
	for _,queued in ipairs(village.jobs) do
		if queued.id == job.id then job_retained = true; break end
	end
	if not job_retained and api._release_stock_reservation then
		api._release_stock_reservation(village_id, resident_id, job.id, lease.token)
	end
	if not project.complete and (project.next_step or project.repair_scan) then
		api.queue_build(village_id, tostring(project.id), project.actor)
	end
	return true
end


function api.retarget_build(object, target, village_id, resident_id)
	return api.retarget_work(object, target, village_id, resident_id)
end

-- A saved approach can become flooded or obstructed while material is in
-- transit. Keep the same leased placement and select a fresh safe approach.
function api.refresh_build_standing(travel, object, blocked)
	if not travel or travel.job.kind ~= "build" then return end
	local village = api._load(travel.village)
	local job
	for _, candidate in ipairs(village and village.jobs or {}) do
		if candidate.id == travel.job.id then job = candidate; break end
	end
	if not job or not job.build_item or job.build_phase or
			not api.has_job_lease(travel.village, travel.resident, job.id, travel.token) then return end
	local project = village.projects and village.projects[job.project]
	if not project or project.managed_adapter == "gallery_stairway" then return end
	local standing = job.standing
	local still_safe = standing and api.find_standing(job.work_pos, job.actor, job.max_down,
		function(pos)
			return pos.x == standing.x and pos.y == standing.y and pos.z == standing.z
		end)
	if still_safe and not blocked then return end
	local origin = blocked and object:get_pos()
	local replacement
	if blocked then
		replacement = api.find_reachable_standing(origin, job.work_pos, job.actor,
			job.max_down, nil, function(candidate)
			if standing and candidate.x==standing.x and candidate.y==standing.y and
					candidate.z==standing.z then return false end
			local dx,dy,dz=candidate.x-job.work_pos.x,candidate.y-job.work_pos.y,
				candidate.z-job.work_pos.z
			return dx*dx+dy*dy+dz*dz<=2.5*2.5
		end, 1, 1, 2)
	else
		replacement = api.find_standing(job.work_pos, job.actor, job.max_down)
	end
	if not replacement or not validate_build_step(village, project,
			{work_pos=job.work_pos,target=replacement,max_down=job.max_down,
				ignore_object=object,step=job.step}, job.expected, job.actor, job.step) then return end
	local old_standing, old_target = job.standing, job.target
	job.standing, job.target = copy(replacement), copy(replacement)
	if not api._save(village) then
		job.standing, job.target = old_standing, old_target
		return
	end
	if api.retarget_build(object, replacement, travel.village, travel.resident) then
		travel.job.standing = copy(replacement)
		return true
	else
		job.standing, job.target = old_standing, old_target
		api._save(village)
	end
end


dofile(core.get_modpath("freeminer_villagers") ..
		"/fm_build_execution.lua")(api, {
		copy = copy,
		repair_cursors = repair_cursors,
		MAX_PROJECT_REPAIRS_PER_PASS = MAX_PROJECT_REPAIRS_PER_PASS,
		validate_build_step = validate_build_step,
		rotated = rotated,
		oriented_step = oriented_step,
		project_template = project_template,
		project_job_indices = project_job_indices,
		restore_build_job_node = restore_build_job_node,
		present = present,
		normalize_partial_door = normalize_partial_door,
	})
