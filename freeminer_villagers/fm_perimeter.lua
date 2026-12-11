-- Administrator-directed, bounded fence segments using the normal durable
-- build-project and stockpile paths, with resumable rectangular or detoured routes.
local api = freeminer_villagers
local MAX_COORD = 300000
local MAX_SEGMENT = 16
local MAX_LOOP_SIDE = 32
local MAX_LOOP_CELLS = 128
local FENCE = "default:fence_wood"
local GATE = "doors:gate_wood_closed"
local template_prefix = "village_perimeter_fence_"
local plan_perimeter_side = dofile(core.get_modpath("freeminer_villagers") ..
	"/fm_perimeter_route.lua")
local template_state = {templates_ready = false, gate_templates_ready = false}
local registered_templates = {}
local dynamic_templates = {}
local MAX_DYNAMIC_TEMPLATES = 256
local MAX_GATE_LOOPS = 64

local function template_name(length, gate_index)
	return template_prefix .. length .. (gate_index and "_gate_" .. gate_index or "")
end
api._perimeter_template_name = template_name

local function template_definition(length, gate_index, ground_offsets)
	local steps = {}
	for offset = 0, length - 1 do
		local item = gate_index == offset + 1 and GATE or FENCE
		local ground_offset = ground_offsets and ground_offsets[offset + 1] or 0
		steps[#steps + 1] = {
			pos = {x=offset, y=ground_offset+1, z=0},
			support = {x=offset, y=ground_offset, z=0},
			max_down = 1,
			item = item,
			node = {name=item},
			expected = {name="air"},
		}
	end
	return {version=1, title="Village perimeter fence segment", steps=steps}
end

local function ensure_templates()
	if template_state.templates_ready and template_state.gate_templates_ready then return end
	local definition = core.registered_nodes[FENCE]
	if not definition or core.get_item_group(FENCE, "fence") <= 0 then return end
	local gate_available = core.registered_nodes[GATE] and
		core.get_item_group(GATE, "fence") > 0
	local function register_template(length, gate_index)
		local name = template_name(length, gate_index)
		if registered_templates[name] then return true end
		local ok, err = api.register_build_template(name, {
			version = 1, title = "Village perimeter fence segment",
			steps = template_definition(length, gate_index).steps,
		})
		if not ok then
			core.log("error", "[fm_villagers] failed to register perimeter template " ..
				name .. ": " .. tostring(err))
			return false
		end
		registered_templates[name] = true
		return true
	end
	local fences_ok = true
	for length = 1, MAX_SEGMENT do
		if not register_template(length) then fences_ok = false end
	end
	if fences_ok then template_state.templates_ready = true end
	if gate_available then
		local gates_ok = true
		for length = 1, MAX_SEGMENT do
			for gate_index = 1, length do
				if not register_template(length, gate_index) then gates_ok = false end
			end
		end
		if gates_ok then template_state.gate_templates_ready = true end
	end
end

ensure_templates()
core.register_on_mods_loaded(ensure_templates)

local rotations = {east=0, south=90, west=180, north=270}

local function rotate_x(offset, rotation)
	if rotation == 90 then return 0, offset end
	if rotation == 180 then return -offset, 0 end
	if rotation == 270 then return 0, -offset end
	return offset, 0
end

local function inside(pos, area)
	return pos.x >= area.min.x and pos.x <= area.max.x and
		pos.y >= area.min.y and pos.y <= area.max.y and
		pos.z >= area.min.z and pos.z <= area.max.z
end

function api._perimeter_project_valid(village, project, work, support, actor)
	if type(village) ~= "table" or type(project) ~= "table" or
			type(project.perimeter_area) ~= "string" or type(work) ~= "table" or
			type(support) ~= "table" or actor ~= project.actor then
		return false
	end
	local area = api.area_for(village, project.perimeter_area)
	if not area or area.kind ~= "perimeter" or area.actor ~= project.perimeter_owner or
			actor ~= project.perimeter_owner or not inside(work, area) or
			not inside(support, area) then
		return false
	end
	for _, pos in ipairs({work, support}) do
		if not api.is_safe_node_position(pos) or
				core.is_protected(pos, actor) or core.is_protected(pos, "") then
			return false
		end
	end
	return true
end

local function parse_integer(text, minimum, maximum)
	if type(text) ~= "string" or not text:match("^%-?%d+$") then return nil end
	local value = tonumber(text)
	if not value or value < minimum or value > maximum then return nil end
	return value
end

local function make_loop_segments(x, y, z, width, depth, gate_side, gate_offset)
	local sides = {
		{name="south", x=x, y=y, z=z, length=width, rotation=0},
		{name="east", x=x+width-1, y=y, z=z+1, length=depth-1, rotation=90},
		{name="north", x=x+width-2, y=y, z=z+depth-1,
			length=width-1, rotation=180},
		{name="west", x=x, y=y, z=z+depth-2,
			length=depth-2, rotation=270},
	}
	local result = {}
	for _, side in ipairs(sides) do
		for first = 0, side.length - 1, MAX_SEGMENT do
			local length = math.min(MAX_SEGMENT, side.length - first)
			local dx, dz = rotate_x(first, side.rotation)
			local gate_index
			if side.name == gate_side and gate_offset and gate_offset > first and
					gate_offset <= first + length then
				gate_index = gate_offset - first
			end
			result[#result + 1] = {
				origin = {x=side.x+dx, y=side.y, z=side.z+dz},
				rotation = side.rotation,
				length = length,
				gate_index = gate_index,
				template = template_name(length, gate_index),
				side = side.name,
			}
		end
	end
	return result, sides
end

local function segment_area_valid(village, area, actor, segment)
	local template = api._project_template and api._project_template({
		template = segment.template,
		template_definition = segment.template_definition,
	})
	if not template then return false, "perimeter build template is unavailable" end
	local site_ok, reason = api.check_build_site(village, segment.template,
		segment.origin, actor, segment.rotation)
	if not site_ok then return false, reason end
	for offset = 0, segment.length - 1 do
		local dx, dz = rotate_x(offset, segment.rotation)
		local step = template.steps[offset + 1]
		local support = {x=segment.origin.x+dx,
			y=segment.origin.y+step.support.y, z=segment.origin.z+dz}
		local work = {x=segment.origin.x+dx,
			y=segment.origin.y+step.pos.y, z=segment.origin.z+dz}
		for _, pos in ipairs({support, work}) do
			if not api.is_safe_node_position(pos) or not inside(pos, area) or
					not api.inside_village(village, pos) or
					core.is_protected(pos, actor) or core.is_protected(pos, "") then
				return false, "perimeter leaves its approved area or is protected"
			end
		end
	end
	return true
end

local function supported_ground(x, y, z)
	local pos = type(x) == "table" and x or {x=x, y=y, z=z}
	if not api.is_safe_node_position(pos) then return false end
	local node = core.get_node_or_nil(pos)
	local def = node and core.registered_nodes[node.name]
	return api.is_stable_build_support and
		api.is_stable_build_support(node, def, pos) or false
end

local function collision_height(def)
	local box = def and def.collision_box
	if type(box) ~= "table" then return 1 end
	local fixed = box.fixed
	if type(fixed) ~= "table" then return 1 end
	local highest = 0.5
	local function read_box(value)
		if type(value) ~= "table" then return end
		if type(value[5]) == "number" then
			highest = math.max(highest, value[5])
		else
			for _, part in ipairs(value) do read_box(part) end
		end
	end
	read_box(fixed)
	return highest + 0.5
end

local function adjacent_jump_risks(work, support, rotation, fence_height)
	local across = (rotation == 0 or rotation == 180) and
		{{x=0, z=-1}, {x=0, z=1}} or {{x=-1, z=0}, {x=1, z=0}}
	local highest_bank = nil
	for _, direction in ipairs(across) do
		local x, z = work.x + direction.x, work.z + direction.z
		for y = support.y + 4, support.y - 2, -1 do
			if supported_ground(x, y, z) then
				local head = core.get_node_or_nil({x=x, y=y+1, z=z})
				local head_def = head and core.registered_nodes[head.name]
				if head and head.name ~= "ignore" and head_def and
						not head_def.walkable then
					highest_bank = math.max(highest_bank or y, y)
					break
				end
			end
		end
	end
	if not highest_bank then return nil end
	local required_jump = fence_height - (highest_bank - support.y)
	if required_jump <= 0 then return "adjacent ground reaches fence top" end
	local names = {}
	for name, definition in pairs(core.registered_native_mobs or {}) do
		if type(definition) == "table" and (definition.walk_speed or 0) > 0 and
				(definition.flight_distance or 0) <= 0 and
				type(definition.jump_height) == "number" and
				definition.jump_height >= required_jump then
			names[#names + 1] = name
		end
	end
	table.sort(names)
	if #names == 0 then return nil end
	local shown = {}
	for index = 1, math.min(3, #names) do shown[#shown + 1] = names[index] end
	local suffix = #names > #shown and ", +" .. (#names - #shown) or ""
	return "possible native jump bypass by " .. table.concat(shown, ", ") .. suffix
end

local function survey_loop_ground(segments, base_y, tolerance)
	local previous_y = base_y
	local first_route_y
	for _, segment in ipairs(segments) do
		local heights, offsets = {}, {}
		local first_y
		for offset = 0, segment.length - 1 do
			local dx, dz = rotate_x(offset, segment.rotation)
			local x, z = segment.origin.x + dx, segment.origin.z + dz
			local candidates = {}
			for y = math.max(-MAX_COORD, base_y - tolerance),
					math.min(MAX_COORD, base_y + tolerance) do
				if math.abs(y - previous_y) <= 1 and supported_ground(x, y, z) then
					candidates[#candidates + 1] = y
				end
			end
			table.sort(candidates, function(a, b)
				local da, db = math.abs(a - previous_y), math.abs(b - previous_y)
				if da ~= db then return da < db end
				local ba, bb = math.abs(a - base_y), math.abs(b - base_y)
				if ba ~= bb then return ba < bb end
				return a < b
			end)
			if #candidates == 0 then
				return false, "no stable ground within the requested height band near " ..
					x .. "," .. z .. " or the route rises or drops too quickly"
			end
			local ground_y = candidates[1]
			heights[#heights + 1] = ground_y
			if not first_route_y then first_route_y = ground_y end
			previous_y = ground_y
			if not first_y then first_y = ground_y end
		end
		segment.origin.y = first_y
		for _, ground_y in ipairs(heights) do
			local relative = ground_y - first_y
			offsets[#offsets + 1] = relative
		end
		segment.ground_offsets = offsets
	end
	if first_route_y and math.abs(previous_y - first_route_y) > 1 then
		return false, "the final fence cell cannot meet the first cell within one node"
	end
	return true
end

local ensure_dynamic_template, prepare_dynamic_template

local function plan_detoured_loop(village, area, actor, x, y, z, width, depth,
		max_ground_deviation, detour_radius, gate_side, gate_offset, sides)
	local cell_cache, occupied = {}, {}
	local function cell_key(cx, cz) return cx .. "," .. cz end
	local function can_place(cx, cy, cz)
		local cache_key = cx .. "," .. cy .. "," .. cz
		if cell_cache[cache_key] ~= nil then return cell_cache[cache_key] end
		local work = {x=cx, y=cy + 1, z=cz}
		local support = {x=cx, y=cy, z=cz}
		local valid = api.is_safe_node_position(work) and
			api.is_safe_node_position(support) and inside(work, area) and
			inside(support, area) and api.inside_village(village, work) and
			api.inside_village(village, support) and
			not core.is_protected(work, actor) and not core.is_protected(work, "") and
			not core.is_protected(support, actor) and
			not core.is_protected(support, "") and supported_ground(support)
		if valid then
			local node = core.get_node_or_nil(work)
			valid = node ~= nil and node.name == "air"
		end
		if valid then
			local site_ok = api.check_build_site(village, template_name(1), support,
				actor, 0)
			valid = site_ok == true
		end
		cell_cache[cache_key] = valid
		return valid
	end
	local first
	for ground_y = math.max(-32767, y - max_ground_deviation),
			math.min(32766, y + max_ground_deviation) do
		if can_place(x, ground_y, z) then
			if not first or math.abs(ground_y - y) < math.abs(first.y - y) or
					(math.abs(ground_y - y) == math.abs(first.y - y) and ground_y < first.y) then
				first = {x=x, y=ground_y, z=z}
			end
		end
	end
	if not first then
		return nil, "the southwest corner has no safe, supported fence cell"
	end
	local side_specs = {
		{name="south", axis="x", center=z, low=x, high=x+width-1,
			start={x=x,z=z}, goal={x=x+width-1,z=z}},
		{name="east", axis="z", center=x+width-1, low=z, high=z+depth-1,
			start={x=x+width-1,z=z}, goal={x=x+width-1,z=z+depth-1}},
		{name="north", axis="x", center=z+depth-1, low=x, high=x+width-1,
			start={x=x+width-1,z=z+depth-1}, goal={x=x,z=z+depth-1}},
		{name="west", axis="z", center=x, low=z, high=z+depth-1,
			start={x=x,z=z+depth-1}, goal={x=x,z=z}},
	}
	local side_paths = {}
	local current = first
	for index, side in ipairs(side_specs) do
		if current.x ~= side.start.x or current.z ~= side.start.z then
			return nil, "perimeter side endpoints are inconsistent"
		end
		local allowed = {}
		if index == 4 then allowed[cell_key(x, z)] = true end
		local path, reason = plan_perimeter_side({
			axis = side.axis,
			start = current,
			goal = {x=side.goal.x, z=side.goal.z},
			base_y = y,
			tolerance = max_ground_deviation,
			low_axis = side.low,
			high_axis = side.high,
			center = side.center,
			radius = detour_radius,
			can_visit = can_place,
			occupied = occupied,
			allowed_occupied = allowed,
			endpoint_y_ok = index == 4 and
				function(ground_y) return math.abs(ground_y - first.y) <= 1 end or nil,
			expansion_limit = 4096,
		})
		if not path then return nil, side.name .. ": " .. tostring(reason) end
		side_paths[index] = path
		for _, point in ipairs(path) do
			occupied[cell_key(point.x, point.z)] = true
		end
		current = path[#path]
	end
	local original_side_lengths = {}
	for _, side in ipairs(sides) do original_side_lengths[side.name] = side.length end
	if gate_side and (not gate_offset or gate_offset > original_side_lengths[gate_side]) then
		return nil, "Gate offset is outside that side"
	end
	local gate_path_index
	if gate_side then
		local side_index = ({south=1,east=2,north=3,west=4})[gate_side]
		local path = side_paths[side_index]
		local nominal_length = original_side_lengths[gate_side]
		local ratio
		if gate_side == "south" then
			ratio = (gate_offset - 1) / math.max(1, nominal_length - 1)
		elseif gate_side == "west" then
			ratio = gate_offset / (nominal_length + 1)
		else
			ratio = gate_offset / math.max(1, nominal_length)
		end
		gate_path_index = math.max(1, math.min(#path,
			math.floor(ratio * (#path - 1) + 0.5) + 1))
		side_paths[side_index][gate_path_index].gate = true
	end
	local points = {}
	for side_index, path in ipairs(side_paths) do
		local first_index = side_index == 1 and 1 or 2
		local last_index = #path
		if side_index == 4 then last_index = last_index - 1 end
		for index = first_index, last_index do
			local point = path[index]
			point.side = side_specs[side_index].name
			points[#points + 1] = point
		end
	end
	if #points < 4 or #points > MAX_LOOP_CELLS then
		return nil, "detoured loop must contain 4–128 fence cells"
	end
	local rotations_by_delta = { ["1,0"] = 0, ["0,1"] = 90,
		["-1,0"] = 180, ["0,-1"] = 270 }
	local directions = {}
	for index, point in ipairs(points) do
		local next_point = points[index % #points + 1]
		local delta_key = (next_point.x - point.x) .. "," ..
			(next_point.z - point.z)
		local rotation = rotations_by_delta[delta_key]
		if rotation == nil then return nil, "detour route is not cardinal and contiguous" end
		directions[index] = rotation
	end
	local segments, cursor = {}, 1
	while cursor <= #points do
		local rotation = directions[cursor]
		local finish = cursor
		while finish < #points and finish - cursor + 1 < MAX_SEGMENT and
				directions[finish + 1] == rotation do
			finish = finish + 1
		end
		local length, gate_index = finish - cursor + 1, nil
		local ground_offsets = {}
		for index = cursor, finish do
			ground_offsets[#ground_offsets + 1] = points[index].y - points[cursor].y
			if points[index].gate then gate_index = index - cursor + 1 end
		end
		local segment = {
			origin = {x=points[cursor].x,y=points[cursor].y,z=points[cursor].z},
			rotation = rotation,
			length = length,
			gate_index = gate_index,
			template = template_name(length, gate_index),
			side = points[cursor].side,
		}
		local has_height_offset = false
		for _, offset in ipairs(ground_offsets) do
			if offset ~= 0 then has_height_offset = true; break end
		end
		if has_height_offset then
			segment.ground_offsets = ground_offsets
			local prepared, template_error = prepare_dynamic_template(segment)
			if not prepared then return nil, template_error end
		elseif gate_index and not template_state.gate_templates_ready then
			return nil, "wooden gate templates are unavailable"
		end
		segments[#segments + 1] = segment
		if #segments > MAX_LOOP_CELLS then
			return nil, "detour route has too many straight segments"
		end
		cursor = finish + 1
	end
	return segments
end

ensure_dynamic_template = function(segment)
	if dynamic_templates[segment.template] then return true end
	if (dynamic_templates.count or 0) >= MAX_DYNAMIC_TEMPLATES then
		return false, "too many distinct saved perimeter height profiles"
	end
	local template = api._project_template and api._project_template({
		template = segment.template,
		template_definition = segment.template_definition,
	})
	if not template then return false, "could not register saved perimeter height profile" end
	dynamic_templates[segment.template] = true
	dynamic_templates.count = (dynamic_templates.count or 0) + 1
	return true
end

prepare_dynamic_template = function(segment)
	local compact = {}
	for _, offset in ipairs(segment.ground_offsets) do
		compact[#compact + 1] = string.char(string.byte("A") + offset + 8)
	end
	local name = "village_perimeter_slope_" .. segment.length .. "_" ..
		(segment.gate_index or 0) .. "_" .. table.concat(compact)
	segment.template = name
	segment.template_definition = template_definition(segment.length,
		segment.gate_index, segment.ground_offsets)
	return ensure_dynamic_template(segment)
end

local function segment_template(segment)
	return api._project_template and api._project_template({
		template = segment.template,
		template_definition = segment.template_definition,
	})
end

local function segment_cells_intact(village, area, actor, segment, gate_marker)
	local template = segment_template(segment)
	if not template or type(template.steps) ~= "table" then return false end
	for offset, step in ipairs(template.steps) do
		local dx, dz = rotate_x(offset - 1, segment.rotation)
		local support = {x=segment.origin.x+dx,
			y=segment.origin.y+step.support.y, z=segment.origin.z+dz}
		local work = {x=segment.origin.x+dx,
			y=segment.origin.y+step.pos.y, z=segment.origin.z+dz}
		if not api.is_safe_node_position(work) or not inside(work, area) or
				not api.inside_village(village, work) or
				core.is_protected(work, actor) or core.is_protected(work, "") or
				not api.is_safe_node_position(support) or not inside(support, area) or
				not api.inside_village(village, support) or
				core.is_protected(support, actor) or core.is_protected(support, "") or
				not supported_ground(support) then
			return false
		end
		local node = core.get_node_or_nil(work)
		local tracked_open_gate = false
		if gate_marker and segment.gate_index == offset and node and
				node.name == gate_marker.open_name and gate_marker.pos and
				gate_marker.pos.x == work.x and gate_marker.pos.y == work.y and
				gate_marker.pos.z == work.z and gate_marker.closed_name == step.item and
				(node.param2 or 0) == (gate_marker.param2 or 0) then
			local closed = core.registered_nodes[step.item]
			local open = core.registered_nodes[node.name]
			tracked_open_gate = closed and open and closed._gate == node.name and
				open._gate == step.item
		end
		if not node or node.name == "ignore" or
				(node.name ~= step.item and not tracked_open_gate) then
			return false
		end
	end
	return true
end

api._perimeter_segment_cells_intact = segment_cells_intact

local function split_reusable_segments(village, area, actor, segments)
	local result = {}
	for _, segment in ipairs(segments) do
		local template = segment_template(segment)
		if not template or type(template.steps) ~= "table" then
			return nil, "perimeter build template is unavailable"
		end
		local run
		local function flush()
			if not run then return true end
			local nonzero = false
			for _, offset in ipairs(run.ground_offsets) do
				if offset ~= 0 then nonzero = true; break end
			end
			if nonzero then
				local prepared, reason = prepare_dynamic_template(run)
				if not prepared then return false, reason end
			else
				run.template = template_name(run.length, run.gate_index)
				run.template_definition = nil
				if run.gate_index and not template_state.gate_templates_ready then
					return false, "wooden gate templates are unavailable"
				end
			end
			result[#result + 1] = run
			run = nil
			return true
		end
		for offset, step in ipairs(template.steps) do
			local dx, dz = rotate_x(offset - 1, segment.rotation)
			local support = {x=segment.origin.x+dx,
				y=segment.origin.y+step.support.y, z=segment.origin.z+dz}
			local work = {x=segment.origin.x+dx,
				y=segment.origin.y+step.pos.y, z=segment.origin.z+dz}
			if not api.is_safe_node_position(work) or not inside(work, area) or
					not api.inside_village(village, work) or
					core.is_protected(work, actor) or core.is_protected(work, "") or
					not api.is_safe_node_position(support) or not inside(support, area) or
					not api.inside_village(village, support) or
					core.is_protected(support, actor) or core.is_protected(support, "") or
					not supported_ground(support) then
				return nil, "perimeter cell is outside the approved, supported area"
			end
			local node = core.get_node_or_nil(work)
			if not node or node.name == "ignore" then
				return nil, "perimeter cell is unloaded"
			end
			local reusable = step.item ~= GATE and node.name == step.item
			if not reusable and node.name ~= "air" then
				return nil, "occupied perimeter cell cannot be reused or built at " ..
					work.x .. "," .. work.y .. "," .. work.z
			end
			if run and (run.reused ~= reusable or run.length >= MAX_SEGMENT) then
				local ok, reason = flush()
				if not ok then return nil, reason end
			end
			if not run then
				run = {
					origin = {x=support.x, y=support.y, z=support.z},
					rotation = segment.rotation,
					length = 0,
					gate_index = nil,
					ground_offsets = {},
					side = segment.side,
					reused = reusable,
				}
			end
			run.length = run.length + 1
			run.ground_offsets[#run.ground_offsets + 1] =
				support.y - run.origin.y
			if step.item == GATE then run.gate_index = run.length end
		end
		local ok, reason = flush()
		if not ok then return nil, reason end
	end
	return result
end

local perimeter_runtime = dofile(core.get_modpath("freeminer_villagers") ..
		"/fm_perimeter_runtime.lua")(api, {
		MAX_SEGMENT = MAX_SEGMENT,
		MAX_LOOP_CELLS = MAX_LOOP_CELLS,
		MAX_GATE_LOOPS = MAX_GATE_LOOPS,
		template_definition = template_definition,
		rotate_x = rotate_x,
		inside = inside,
		ensure_dynamic_template = ensure_dynamic_template,
		segment_cells_intact = segment_cells_intact,
		split_reusable_segments = split_reusable_segments,
	})

local function perimeter_handoff_active(village)
	for _, loop in pairs(village.perimeter_loops or {}) do
		local phase = type(loop) == "table" and loop.retirement and
			loop.retirement.phase
		if phase == "removing" or phase == "rollback" then return true end
	end
	return false
end

dofile(core.get_modpath("freeminer_villagers") ..
		"/fm_perimeter_commands.lua")(api, {
		MAX_COORD = MAX_COORD,
		MAX_SEGMENT = MAX_SEGMENT,
		MAX_LOOP_SIDE = MAX_LOOP_SIDE,
		MAX_LOOP_CELLS = MAX_LOOP_CELLS,
		MAX_GATE_LOOPS = MAX_GATE_LOOPS,
		template_name = template_name,
		template_definition = template_definition,
		template_state = template_state,
		ensure_templates = ensure_templates,
		rotations = rotations,
		rotate_x = rotate_x,
		inside = inside,
		parse_integer = parse_integer,
		make_loop_segments = make_loop_segments,
		segment_area_valid = segment_area_valid,
		supported_ground = supported_ground,
		collision_height = collision_height,
		adjacent_jump_risks = adjacent_jump_risks,
		survey_loop_ground = survey_loop_ground,
		plan_detoured_loop = plan_detoured_loop,
		segment_cells_intact = segment_cells_intact,
		split_reusable_segments = split_reusable_segments,
		perimeter_handoff_active = perimeter_handoff_active,
	})
