-- A small, pre-surveyed stairway pilot built through the durable build queue.
local api = freeminer_villagers
local MAX_STEPS = 8
local MAX_COORD = 300000
local STAIR = "stairs:stair_cobble"
local directions = {
	east = {x=1, z=0, rotation=0},
	south = {x=0, z=1, rotation=90},
	west = {x=-1, z=0, rotation=180},
	north = {x=0, z=-1, rotation=270},
}

local function safe_node(pos)
	if not api.is_safe_node_position(pos) then return nil end
	local node = core.get_node_or_nil(pos)
	if not node or node.name == "ignore" then return nil end
	local def = core.registered_nodes[node.name]
	if not def then return nil end
	return node, def
end

local function stable_support(pos)
	local node, def = safe_node(pos)
	return node and def.walkable and (def.damage_per_second or 0) <= 0 and
		(def.liquidtype == nil or def.liquidtype == "none") and
		core.get_item_group(node.name, "falling_node") <= 0 and
		core.get_item_group(node.name, "water") <= 0 and
		core.get_item_group(node.name, "lava") <= 0
end

local function route_pos(origin, direction, step)
	return {x=origin.x + direction.x * step,
		y=origin.y + 1 - step, z=origin.z + direction.z * step}
end

local function direction_for_rotation(rotation)
	for _, direction in pairs(directions) do
		if direction.rotation == rotation then return direction end
	end
end

local function route_area(village, area_id, actor, pos)
	return api.in_approved_area(village, pos, area_id) and
		api.inside_village(village, pos) and
		not core.is_protected(pos, actor) and not core.is_protected(pos, "")
end

local function route_path(from, to)
	if type(core.native_mob_has_ground_path) ~= "function" then return false end
	local ok, reachable = pcall(core.native_mob_has_ground_path, from, to, 1, 1)
	return ok and reachable == true
end

local function validate_route(village, area, origin, direction, steps, collect_terrain)
	local entry = {x=origin.x, y=origin.y + 1, z=origin.z}
	local entry_head = {x=entry.x, y=entry.y + 1, z=entry.z}
	local entry_support = {x=origin.x, y=origin.y, z=origin.z}
	local exit_support = {x=origin.x + direction.x * (steps + 1),
		y=origin.y - steps, z=origin.z + direction.z * (steps + 1)}
	local exit = {x=exit_support.x, y=exit_support.y + 1, z=exit_support.z}
	local exit_head = {x=exit.x, y=exit.y + 1, z=exit.z}
	for _, pos in ipairs({entry, entry_head, entry_support, exit, exit_head, exit_support}) do
		if not route_area(village, area.id, area.actor, pos) then
			return false, "stairway entrance or exit leaves the approved stone area"
		end
	end
	local entry_node = safe_node(entry)
	local entry_head_node = safe_node(entry_head)
	local exit_node = safe_node(exit)
	local exit_head_node = safe_node(exit_head)
	if not entry_node or entry_node.name ~= "air" or not entry_head_node or
			entry_head_node.name ~= "air" or not exit_node or exit_node.name ~= "air" or
			not exit_head_node or exit_head_node.name ~= "air" or
			not stable_support(entry_support) or not stable_support(exit_support) then
		return false, "stairway landings need clear headroom and stable floors"
	end

	local terrain_nodes, terrain_seen = {}, {}
	local clearance_nodes, clearance_seen = {}, {}
	local min_y = origin.y + 1 - steps
	for index = 1, steps do
		local target = route_pos(origin, direction, index)
		local support = {x=target.x, y=target.y - 1, z=target.z}
		local head = {x=target.x, y=target.y + 1, z=target.z}
		local head_top = {x=target.x, y=target.y + 2, z=target.z}
		for _, pos in ipairs({target, support, head, head_top}) do
			if not route_area(village, area.id, area.actor, pos) then
				return false, "stairway leaves the approved stone area or enters a protected cell"
			end
		end
		local node = safe_node(target)
		local support_node = safe_node(support)
		local head_node = safe_node(head)
		local head_top_node = safe_node(head_top)
		if not node or node.name ~= "air" or not support_node or
				not stable_support(support) or not head_node or head_node.name ~= "air" or
				not head_top_node or head_top_node.name ~= "air" then
			return false, "each stair needs a loaded air cell, clear headroom, and stable support"
		end
		if collect_terrain then
			for y = min_y, target.y - 1 do
				local below = {x=target.x, y=y, z=target.z}
				if not route_area(village, area.id, area.actor, below) then
					return false, "stairway foundation volume leaves the approved area"
				end
				local below_node, below_def = safe_node(below)
				if not below_node then return false, "stairway foundation is not fully loaded" end
				if not below_def.buildable_to then
					if not stable_support(below) then
						return false, "stairway foundation contains unsafe terrain"
					end
					if not terrain_seen[below_node.name] then
						terrain_seen[below_node.name] = true
						terrain_nodes[#terrain_nodes + 1] = below_node.name
					end
				end
			end
			for y = target.y + 3, origin.y do
				local above = {x=target.x, y=y, z=target.z}
				if not route_area(village, area.id, area.actor, above) then
					return false, "stairway clearance volume leaves the approved area"
				end
				local above_node, above_def = safe_node(above)
				if not above_node then return false, "stairway clearance is not fully loaded" end
				if not above_def.buildable_to then
					if not stable_support(above) then
						return false, "stairway clearance contains unsafe terrain"
					end
					if not clearance_seen[above_node.name] then
						clearance_seen[above_node.name] = true
						clearance_nodes[#clearance_nodes + 1] = above_node.name
					end
				end
			end
		end
	end
	if #terrain_nodes > 32 or #clearance_nodes > 32 then
		return false, "stairway uses too many terrain node types"
	end
	if not route_path(entry, exit) or not route_path(exit, entry) then
		return false, "native pathfinder cannot walk the route in both directions"
	end
	return true, nil, terrain_nodes, clearance_nodes, entry, exit
end

function api.validate_gallery_stairway_project(village, project, current_step)
	if type(village) ~= "table" or type(project) ~= "table" or
			type(project.gallery_area) ~= "string" or
			type(project.gallery_route_steps) ~= "number" or
			project.gallery_route_steps % 1 ~= 0 or project.gallery_route_steps < 1 or
			project.gallery_route_steps > MAX_STEPS then
		return false
	end
	local area = api.area_for(village, project.gallery_area)
	if not area or area.kind ~= "stone" or area.actor ~= project.actor then return false end
	local rotation = project.rotation or 0
	local direction
	for _, candidate in pairs(directions) do
		if candidate.rotation == rotation then direction = candidate; break end
	end
	if not direction then return false end
	current_step = type(current_step) == "number" and current_step or
		(project.next_step or (project.gallery_route_steps + 1))
	if current_step % 1 ~= 0 or current_step < 1 or
			current_step > project.gallery_route_steps + 1 then return false end
	local origin = project.origin
	if type(origin) ~= "table" then return false end
	for index = 1, project.gallery_route_steps do
		if project.repair and index > current_step then break end
		local target = route_pos(origin, direction, index)
		local support = {x=target.x, y=target.y - 1, z=target.z}
		local head = {x=target.x, y=target.y + 1, z=target.z}
		local head_top = {x=target.x, y=target.y + 2, z=target.z}
		if not route_area(village, area.id, project.actor, target) or
				not route_area(village, area.id, project.actor, support) or
				not route_area(village, area.id, project.actor, head) or
				not stable_support(support) then return false end
		local node = safe_node(target)
		if not node then return false end
		if project.repair then
			if index < current_step then
				if node.name ~= STAIR or
						(node.param2 or 0) ~= project.gallery_stair_param2 then return false end
			elseif node.name ~= "air" and
					(node.name ~= STAIR or
						(node.param2 or 0) ~= project.gallery_stair_param2) then
				return false
			end
		else
			local expected_name = index < current_step and STAIR or "air"
			local expected_param2 = index < current_step and project.gallery_stair_param2 or 0
			if node.name ~= expected_name or
					(node.param2 or 0) ~= expected_param2 then return false end
		end
		local head_node, head_top_node = safe_node(head), safe_node(head_top)
		if not head_node or head_node.name ~= "air" or not head_top_node or
				head_top_node.name ~= "air" then return false end
	end
	local entry = {x=origin.x, y=origin.y + 1, z=origin.z}
	local entry_head = {x=entry.x, y=entry.y + 1, z=entry.z}
	local entry_support = {x=origin.x, y=origin.y, z=origin.z}
	for _, pos in ipairs({entry, entry_head, entry_support}) do
		if not route_area(village, area.id, project.actor, pos) then return false end
	end
	local entry_node, entry_top = safe_node(entry), safe_node(entry_head)
	if not entry_node or entry_node.name ~= "air" or not entry_top or
			entry_top.name ~= "air" or not stable_support(entry_support) then return false end
	if project.repair and current_step <= project.gallery_route_steps then
		local landing = current_step == 1 and entry or
			route_pos(origin, direction, current_step - 1)
		return route_path(entry, landing) and route_path(landing, entry)
	end
	local exit_support = {x=origin.x + direction.x * (project.gallery_route_steps + 1),
		y=origin.y - project.gallery_route_steps,
		z=origin.z + direction.z * (project.gallery_route_steps + 1)}
	local exit = {x=exit_support.x, y=exit_support.y + 1, z=exit_support.z}
	local exit_head = {x=exit.x, y=exit.y + 1, z=exit.z}
	for _, pos in ipairs({exit, exit_head, exit_support}) do
		if not route_area(village, area.id, project.actor, pos) then return false end
	end
	local exit_node, exit_top = safe_node(exit), safe_node(exit_head)
	return exit_node and exit_node.name == "air" and exit_top and exit_top.name == "air" and
		stable_support(exit_support) and route_path(entry, exit) and route_path(exit, entry)
end

function api.gallery_stairway_exit_matches(village, project_id, area_id, actor, floor)
	if type(village) ~= "table" or type(project_id) ~= "string" or
			not project_id:match("^%d+$") or type(floor) ~= "table" then return false end
	local project = village.projects and village.projects[project_id]
	if not project or project.managed_adapter ~= "gallery_stairway" or
			project.gallery_route_closed or not project.complete or
			project.gallery_area ~= area_id or project.actor ~= actor or
			type(project.gallery_route_steps) ~= "number" or
			not api.validate_gallery_stairway_project(village, project,
				project.gallery_route_steps + 1) then return false end
	local direction = direction_for_rotation(project.rotation or 0)
	if not direction then return false end
	local exit = {x=project.origin.x + direction.x * (project.gallery_route_steps + 1),
		y=project.origin.y - project.gallery_route_steps,
		z=project.origin.z + direction.z * (project.gallery_route_steps + 1)}
	return exit.x == floor.x and exit.y == floor.y and exit.z == floor.z
end

function api.gallery_stairway_return_position(village, project_id, area_id, actor, floor)
	if not api.gallery_stairway_exit_matches(village, project_id, area_id, actor, floor) then
		return nil
	end
	local project = village.projects[project_id]
	return {x=project.origin.x, y=project.origin.y + 1, z=project.origin.z}
end

function api.gallery_stairway_light_valid(village, project_id, area_id, actor,
		floor, minimum, spawn_minimum)
	local entry = api.gallery_stairway_return_position(village, project_id,
		area_id, actor, floor)
	if not entry or type(core.get_node_light) ~= "function" or
		type(minimum) ~= "number" or minimum < 0 or minimum > 14 or
		(spawn_minimum ~= nil and (type(spawn_minimum) ~= "number" or
			spawn_minimum < 0 or spawn_minimum > 15)) then return false end
	spawn_minimum = spawn_minimum or minimum
	local project = village.projects[project_id]
	local direction = direction_for_rotation(project.rotation or 0)
	if not direction then return false end
	local samples = {
		{pos={x=entry.x,y=entry.y,z=entry.z},minimum=spawn_minimum},
		{pos={x=entry.x,y=entry.y+1,z=entry.z},minimum=minimum},
	}
	for index = 1, project.gallery_route_steps do
		local stair = route_pos(project.origin, direction, index)
		samples[#samples + 1] = {pos={x=stair.x,y=stair.y+1,z=stair.z},
			minimum=spawn_minimum}
		samples[#samples + 1] = {pos={x=stair.x,y=stair.y+2,z=stair.z},
			minimum=minimum}
	end
	local exit = {x=project.origin.x + direction.x * (project.gallery_route_steps + 1),
		y=project.origin.y - project.gallery_route_steps + 1,
		z=project.origin.z + direction.z * (project.gallery_route_steps + 1)}
	samples[#samples + 1] = {pos={x=exit.x,y=exit.y,z=exit.z},
		minimum=spawn_minimum}
	samples[#samples + 1] = {pos={x=exit.x,y=exit.y+1,z=exit.z},
		minimum=minimum}
	for _, check in ipairs(samples) do
		local sample = check.pos
		local node = safe_node(sample)
		if not node then return false, sample end
		local ok, light = pcall(core.get_node_light, sample, 0)
		if not ok or type(light) ~= "number" or light < check.minimum then
			return false, sample
		end
	end
	return true
end

function api.validate_gallery_stairway_standing(village, project, step_index,
		standing, actor, work)
	if type(project) ~= "table" or type(step_index) ~= "number" or
			type(project.gallery_route_steps) ~= "number" or
			project.gallery_route_steps % 1 ~= 0 or
			project.gallery_route_steps < 1 or project.gallery_route_steps > MAX_STEPS or
			type(project.origin) ~= "table" or
			step_index % 1 ~= 0 or step_index < 1 or
			step_index > project.gallery_route_steps then return false end
	local area = api.area_for(village, project.gallery_area)
	if not area or area.kind ~= "stone" or area.actor ~= actor then return false end
	local direction = direction_for_rotation(project.rotation or 0)
	if not direction then return false end
	local expected = step_index == 1 and
		{x=project.origin.x, y=project.origin.y + 1, z=project.origin.z} or
		route_pos(project.origin, direction, step_index - 1)
	if not standing or not work or standing.x ~= expected.x or
			standing.y ~= expected.y or standing.z ~= expected.z or
			not api.near(standing, work, 2.5) or
			not route_area(village, area.id, actor, standing) or
			not route_area(village, area.id, actor, work) then return false end
	local feet = safe_node(standing)
	local below = {x=standing.x, y=standing.y - 1, z=standing.z}
	local head = {x=standing.x, y=standing.y + 1, z=standing.z}
	local head_top = {x=standing.x, y=standing.y + 2, z=standing.z}
	local head_node = safe_node(head)
	local head_top_node = safe_node(head_top)
	if not feet or not stable_support(below) then return false end
	if step_index == 1 then
		return feet.name == "air" and head_node and head_node.name == "air" and
			head_top_node and head_top_node.name == "air"
	end
	return feet.name == STAIR and (feet.param2 or 0) == project.gallery_stair_param2 and
		head_node and head_node.name == "air" and head_top_node and
		head_top_node.name == "air"
end

function api.find_gallery_stairway_standing(village, project, step_index, work, actor)
	if not api.validate_gallery_stairway_project(village, project, step_index) then return nil end
	local position
	if step_index == 1 then
		position = {x=project.origin.x, y=project.origin.y + 1, z=project.origin.z}
	else
		local direction = direction_for_rotation(project.rotation or 0)
		if not direction then return nil end
		position = route_pos(project.origin, direction, step_index - 1)
		local previous = safe_node(position)
		if not previous or previous.name ~= STAIR or
				(previous.param2 or 0) ~= project.gallery_stair_param2 then return nil end
	end
	if not route_area(village, project.gallery_area, actor, position) then return nil end
	return position
end

local function parse_position(args)
	local position = {}
	for index, axis in ipairs({"x", "y", "z"}) do
		local token = args[index]
		if not token or not token:match("^%-?%d+$") then return nil end
		local value = tonumber(token)
		if not value or value < -MAX_COORD or value > MAX_COORD then return nil end
		position[axis] = value
	end
	return position
end

local function available_stairs(village_id, actor)
	local stacks, err = api.get_stockpile(village_id, actor)
	if not stacks then return nil, err end
	local locked, lock_error = api.get_stockpile_slot_locks(village_id, actor)
	if not locked then return nil, lock_error end
	local count = 0
	for index, value in ipairs(stacks) do
		if not locked[index] then
			local stack = ItemStack(value)
			if stack:get_name() == STAIR then count = count + stack:get_count() end
		end
	end
	return count
end

core.register_chatcommand("village_gallery_stairs", {
	params = "<village> <stone_area> <floor_x> <floor_y> <floor_z> <direction> <steps>",
	description = "Build a short, surveyed stairway in an approved stone area",
	privs = {server=true},
	func = function(actor, param)
		local args = {}
		for part in param:gmatch("%S+") do args[#args + 1] = part end
		local floor = parse_position({args[3], args[4], args[5]})
		local direction = directions[args[6]]
		local steps = args[7] and args[7]:match("^%d+$") and tonumber(args[7])
		if #args ~= 7 or not floor or not direction or not steps or
				steps < 1 or steps > MAX_STEPS then
			return false, "Usage: /village_gallery_stairs <village> <stone_area> " ..
				"<floor_x> <floor_y> <floor_z> <east|south|west|north> <steps 1-8>"
		end
		if not core.registered_items[STAIR] or not core.registered_nodes[STAIR] or
				core.registered_nodes[STAIR].paramtype2 ~= "facedir" or
				type(core.dir_to_facedir) ~= "function" then
			return false, "Cobble stairs with facedir support are required"
		end
		local village, load_error = api.get(args[1])
		if not village then return false, load_error or "Unknown village" end
		local area = api.area_for(village, args[2])
		if not area or area.kind ~= "stone" then
			return false, "Select an approved stone resource area"
		end
		for _, project in pairs(village.projects or {}) do
			if project.managed_adapter == "gallery_stairway" and not project.complete then
				return false, "This village already has an unfinished gallery stairway project"
			end
		end
		local param2 = core.dir_to_facedir({x=-1, y=0, z=0})
		local placed_param2 = core.dir_to_facedir({x=-direction.x, y=0, z=-direction.z})
		if type(param2) ~= "number" or param2 < 0 or param2 > 3 or
				type(placed_param2) ~= "number" or placed_param2 < 0 or placed_param2 > 3 then
			return false, "Could not determine cobble stair orientation"
		end
		local ok, reason, terrain_nodes, clearance_nodes = validate_route(village, area, floor,
			direction, steps, true)
		if not ok then return false, reason end
		local available, stock_error = available_stairs(args[1], area.actor)
		if not available then return false, stock_error or "Stockpile unavailable" end
		if available < steps then
			return false, "Stairway needs " .. steps .. " unlocked stairs; stockpile has " .. available
		end
		local template_id = "gallery_stairs_" .. steps
		local definition = {version=1, title="Surveyed gallery stairway",
			terrain_below_nodes=terrain_nodes, terrain_above_nodes=clearance_nodes, steps={}}
		for index = 1, steps do
			definition.steps[index] = {
				pos={x=index, y=1-index, z=0},
				support={x=index, y=-index, z=0},
				max_down=1, item=STAIR, node={name=STAIR, param2=param2},
				expected={name="air"},
			}
		end
		if not api.get_template_bounds(template_id, 0, definition) then
			local registered, register_error = api.register_build_template(template_id, definition)
			if not registered then return false, register_error or "Could not register stairway template" end
		end
		local clear, site_error = api.check_build_site(village, template_id,
			floor, area.actor, direction.rotation)
		if not clear then return false, site_error or "Stairway construction footprint is unsuitable" end
		local project_id
		local project_job, project_error = api.add_build_project(args[1], template_id,
			floor, area.actor, direction.rotation, function(current_village, created_id)
			project_id = created_id
			local project = current_village.projects[created_id]
			project.gallery_area = area.id
			project.gallery_route_steps = steps
			project.gallery_stair_param2 = placed_param2
			return true
		end, "gallery_stairway", definition)
		if not project_job then return false, project_error or "Could not queue stairway project" end
		core.log("action", "[fm_villagers] event=gallery_stairway_start actor=" .. actor ..
			" village=" .. args[1] .. " area=" .. area.id .. " steps=" .. steps ..
			" floor=" .. core.pos_to_string(floor))
		return true, "Gallery stairway project queued: " .. steps ..
			" steps; project=" .. tostring(project_id) ..
			" first build job=" .. tostring(project_job)
	end,
})

core.register_chatcommand("village_gallery_stairs_status", {
	params = "<village>",
	description = "Inspect the latest gallery stairway project and its return route",
	privs = {server=true},
	func = function(_, param)
		local village_id = param:match("^%s*(%S+)%s*$")
		if not village_id then return false, "Usage: /village_gallery_stairs_status <village>" end
		local village, err = api.get(village_id)
		if not village then return false, err or "Unknown village" end
		local latest_id, latest
		for id, project in pairs(village.projects or {}) do
			if project.managed_adapter == "gallery_stairway" and
					(not latest_id or tonumber(id) and tonumber(id) > tonumber(latest_id)) then
				latest_id, latest = id, project
			end
		end
		if not latest then return true, "No gallery stairway project" end
		if type(latest.gallery_route_steps) ~= "number" or
				latest.gallery_route_steps % 1 ~= 0 or latest.gallery_route_steps < 1 or
				latest.gallery_route_steps > MAX_STEPS then
			return false, "Gallery stairway project is malformed"
		end
		local step = latest.next_step or latest.repair_scan or
			(latest.gallery_route_steps + 1)
		local safe = api.validate_gallery_stairway_project(village, latest, step)
		local state = latest.repair and "repairing" or
			(latest.gallery_route_closed and "closed" or
				(latest.complete and "complete" or "building"))
		local route_status = safe and
			(latest.repair and "repair prefix reachable" or "walkable both ways") or
			"closed; survey failed"
		return true, string.format("project=%s state=%s next_step=%d/%d route=%s",
			tostring(latest_id), state,
			math.min(step, latest.gallery_route_steps), latest.gallery_route_steps,
			route_status)
	end,
})
