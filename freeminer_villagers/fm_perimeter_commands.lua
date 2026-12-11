-- Administrative commands for perimeter construction and inspection.
return function(api, helpers)
	local MAX_COORD = helpers.MAX_COORD
	local MAX_SEGMENT = helpers.MAX_SEGMENT
	local MAX_LOOP_SIDE = helpers.MAX_LOOP_SIDE
	local MAX_LOOP_CELLS = helpers.MAX_LOOP_CELLS
	local MAX_GATE_LOOPS = helpers.MAX_GATE_LOOPS
	local template_name = helpers.template_name
	local template_definition = helpers.template_definition
	local template_state = helpers.template_state
	local ensure_templates = helpers.ensure_templates
	local rotations = helpers.rotations
	local rotate_x = helpers.rotate_x
	local inside = helpers.inside
	local parse_integer = helpers.parse_integer
	local make_loop_segments = helpers.make_loop_segments
	local segment_area_valid = helpers.segment_area_valid
	local supported_ground = helpers.supported_ground
	local collision_height = helpers.collision_height
	local adjacent_jump_risks = helpers.adjacent_jump_risks
	local survey_loop_ground = helpers.survey_loop_ground
	local plan_detoured_loop = helpers.plan_detoured_loop
	local segment_cells_intact = helpers.segment_cells_intact
	local split_reusable_segments = helpers.split_reusable_segments
	local valid_saved_loop = helpers.valid_saved_loop
	local ensure_gate_loop_index = helpers.ensure_gate_loop_index
	local crossing_worker = helpers.crossing_worker
	local gate_clear_for_close = helpers.gate_clear_for_close
	local perimeter_handoff_active = helpers.perimeter_handoff_active

	core.register_chatcommand("village_fence_loop", {
		params = "<village> <perimeter_area> <southwest_x> <ground_y> <southwest_z> <width> <depth> [max_ground_deviation [gate_side gate_offset]|gate_side gate_offset] [detour=0..4]",
		description = "Build a bounded rectangular village fence loop, optionally detouring around obstacles",
		privs = {server=true},
		func = function(actor, param)
			ensure_templates()
			if not template_state.templates_ready then return false, "Default Game wooden fence is unavailable" end
			local args, detour_radius, detour_seen = {}, 0, false
			for part in param:gmatch("%S+") do
				local detour = part:match("^detour=(%d+)$")
				if detour then
					if detour_seen then return false, "Specify detour only once" end
					detour_seen = true
					detour_radius = tonumber(detour)
					if detour_radius < 0 or detour_radius > 4 then
						return false, "Detour radius must be between 0 and 4 nodes"
					end
				else
					args[#args + 1] = part
				end
			end
			if #args ~= 7 and #args ~= 8 and #args ~= 9 and #args ~= 10 then
				return false, "Usage: /village_fence_loop <village> <perimeter_area> <southwest_x> <ground_y> <southwest_z> <width> <depth> [max_ground_deviation [gate_side gate_offset]|gate_side gate_offset] [detour=0..4]"
			end
			local x = parse_integer(args[3], -MAX_COORD, MAX_COORD)
			local y = parse_integer(args[4], -MAX_COORD, MAX_COORD)
			local z = parse_integer(args[5], -MAX_COORD, MAX_COORD)
			local width = parse_integer(args[6], 3, MAX_LOOP_SIDE)
			local depth = parse_integer(args[7], 3, MAX_LOOP_SIDE)
			local gate_side, gate_offset
			local max_ground_deviation = 0
			if #args == 8 or #args == 10 then
				max_ground_deviation = parse_integer(args[8], 0, 4)
				if not max_ground_deviation then
					return false, "Maximum ground deviation must be between 0 and 4 nodes"
				end
			end
			if #args == 9 then
				gate_side = args[8]
				gate_offset = parse_integer(args[9], 1, MAX_LOOP_SIDE)
			elseif #args == 10 then
				gate_side = args[9]
				gate_offset = parse_integer(args[10], 1, MAX_LOOP_SIDE)
			end
			if gate_side then
				if not template_state.gate_templates_ready or
						(gate_side ~= "south" and gate_side ~= "east" and
							gate_side ~= "north" and gate_side ~= "west") then
					return false, "Gate templates or side are unavailable"
				end
			end
			if not x or not y or not z or not width or not depth or
					2*width + 2*depth - 4 > MAX_LOOP_CELLS then
				return false, "Loop dimensions must be 3–32 nodes per side and at most 128 fence cells"
			end
			local segments, sides = make_loop_segments(x, y, z, width, depth,
				gate_side, gate_offset)
			if gate_side then
				local side_length
				for _, side in ipairs(sides) do
					if side.name == gate_side then side_length = side.length end
				end
				if not gate_offset or gate_offset > side_length then
					return false, "Gate offset is outside that side"
				end
			end
			local village, err = api.get(args[1])
			if not village then return false, err end
			if perimeter_handoff_active(village) then
				return false, "Perimeter changes are paused until the active handoff finishes or rolls back"
			end
			local gate_loop_ids
			if gate_side then
				local index_error
				gate_loop_ids, index_error = ensure_gate_loop_index(village)
				if not gate_loop_ids then return false, index_error end
				if #gate_loop_ids >= MAX_GATE_LOOPS then
					return false, "This village already has the maximum gate loops"
				end
			end
			local area = api.area_for(village, args[2])
			if not area or area.kind ~= "perimeter" or area.actor ~= actor then
				return false, "Use a perimeter area registered by this administrator"
			end
			if detour_radius > 0 then
				local planned, route_error = plan_detoured_loop(village, area, actor,
					x, y, z, width, depth, max_ground_deviation, detour_radius,
					gate_side, gate_offset, sides)
				if not planned then return false, route_error end
				segments = planned
			end
			for _, loop in pairs(village.perimeter_loops or {}) do
				if type(loop) == "table" and not loop.complete then
					return false, "This village already has an unfinished perimeter loop"
				end
			end
			local loop_number = village.next_perimeter_loop or 1
			if type(loop_number) ~= "number" or loop_number % 1 ~= 0 or
					loop_number < 1 or loop_number > 2147483647 then
				return false, "Perimeter loop ID limit reached"
			end
			local loop_id = tostring(loop_number)
			if detour_radius == 0 then
				local surveyed, survey_error = survey_loop_ground(segments, y,
					max_ground_deviation)
				if not surveyed then return false, survey_error end
			end
			if detour_radius == 0 and max_ground_deviation > 0 then
				for _, segment in ipairs(segments) do
					local prepared, template_error = prepare_dynamic_template(segment)
					if not prepared then return false, template_error end
				end
			end
			local split, split_error = split_reusable_segments(village, area, actor,
				segments)
			if not split then return false, split_error end
			segments = split
			local reused_cells = 0
			for _, segment in ipairs(segments) do
				if segment.reused then reused_cells = reused_cells + segment.length end
				local valid, reason
				if segment.reused then
					valid = segment_cells_intact(village, area, actor, segment)
					reason = "existing fence changed during admission"
				else
					valid, reason = segment_area_valid(village, area, actor, segment)
				end
				if not valid then
					return false, "Perimeter segment " .. segment.side .. " is not safe: " ..
						tostring(reason)
				end
			end
			village.next_perimeter_loop = loop_number + 1
			village.perimeter_loops = village.perimeter_loops or {}
			village.perimeter_loops[loop_id] = {
				id = loop_id,
				area = args[2],
				actor = actor,
				segments = segments,
				next_segment = 1,
				gate_side = gate_side,
				gate_offset = gate_offset,
				max_ground_deviation = max_ground_deviation,
				detour_radius = detour_radius,
				complete = false,
			}
			if gate_side then gate_loop_ids[#gate_loop_ids + 1] = loop_id end
			if not api._save(village) then
				village.perimeter_loops[loop_id] = nil
				if gate_side then gate_loop_ids[#gate_loop_ids] = nil end
				village.next_perimeter_loop = loop_number
				return false, "Could not save perimeter loop"
			end
			local queued, project_or_error = api.reconcile_perimeter_loops(args[1])
			core.log("action", "[fm_villagers] event=perimeter_loop_queued actor=" ..
				actor .. " village=" .. args[1] .. " loop=" .. loop_id ..
				" gate=" .. tostring(gate_side or "none") ..
				" detour=" .. tostring(detour_radius) ..
				" reused_cells=" .. tostring(reused_cells))
			if queued then
				return true, "Perimeter loop " .. loop_id .. " started; " ..
					tostring(#segments) .. " bounded segments will be built in order" ..
					(reused_cells > 0 and "; reusing " .. reused_cells .. " existing fence cells" or "") ..
					(detour_radius > 0 and " with safe detours" or "")
			end
			return true, "Perimeter loop " .. loop_id .. " saved and waiting: " ..
				tostring(project_or_error)
		end,
	})

	core.register_chatcommand("village_fence_loop_status", {
		params = "<village> <loop_id>",
		description = "Inspect saved village fence progress and integrity",
		privs = {server=true},
		func = function(_, param)
			local args = {}
			for part in param:gmatch("%S+") do args[#args + 1] = part end
			if #args ~= 2 then
				return false, "Usage: /village_fence_loop_status <village> <loop_id>"
			end
			local village, err = api.get(args[1])
			local loop = village and village.perimeter_loops and
				village.perimeter_loops[args[2]]
			if not loop then return false, err or "Unknown perimeter loop" end
			if not valid_saved_loop(loop) then
				return false, "Saved perimeter loop is invalid"
			end
			local area = api.area_for(village, loop.area)
			if not area or area.kind ~= "perimeter" or area.actor ~= loop.actor then
				return false, "Saved perimeter area is missing or has changed owner"
			end
			if loop.retirement then
				local retirement = loop.retirement
				local total = type(retirement.items) == "table" and #retirement.items or 0
				local completed = type(retirement.next_index) == "number" and
					math.max(0, math.min(total, retirement.next_index - 1)) or 0
				local message = string.format("Loop %s: retirement %s; %d/%d fence cells removed; %d overlapping or gate segments retained as dividers",
					tostring(loop.id), tostring(retirement.phase), completed, total,
					type(retirement.retained_segments) == "number" and
						retirement.retained_segments or 0)
				if retirement.error then message = message .. "; paused: " .. retirement.error end
				return true, message
			end
			local issues, checked, issue_count, reused_cells = {}, 0, 0, 0
			local function report(message)
				issue_count = issue_count + 1
				if #issues < 5 then issues[#issues + 1] = message end
			end
			local light_target = api.get_village_night_light_target and
				api.get_village_night_light_target() or 0
			for _, segment in ipairs(loop.segments) do
				if segment.reused then reused_cells = reused_cells + segment.length end
				local template = api._project_template and api._project_template({
					template = segment.template,
					template_definition = segment.template_definition,
				})
				if not template or type(template.steps) ~= "table" then
					report("segment " .. tostring(segment.side) .. ": template unavailable")
				else
					for offset, step in ipairs(template.steps) do
						if checked >= MAX_LOOP_CELLS then break end
						checked = checked + 1
						local dx, dz = rotate_x(offset - 1, segment.rotation)
						local work = {x=segment.origin.x + dx,
							y=segment.origin.y + step.pos.y,
							z=segment.origin.z + dz}
						local support = {x=segment.origin.x + dx,
							y=segment.origin.y + step.support.y,
							z=segment.origin.z + dz}
						local problems = {}
						if not api.is_safe_node_position(work) or not inside(work, area) or
								core.is_protected(work, loop.actor) or
								core.is_protected(work, "") then
							problems[#problems + 1] = "unauthorized"
						end
						if not api.is_safe_node_position(support) or not inside(support, area) or
								core.is_protected(support, loop.actor) or
								core.is_protected(support, "") then
							problems[#problems + 1] = "support unauthorized"
						elseif not supported_ground(support) then
							problems[#problems + 1] = "support missing or unsafe"
						end
						local node = api.is_safe_node_position(work) and core.get_node_or_nil(work)
						if not node or node.name == "ignore" then
							problems[#problems + 1] = "unloaded"
						elseif node.name ~= step.item then
							local node_def = core.registered_nodes[node.name]
							local open_gate = node_def and node_def._gate == step.item and
									core.registered_nodes[step.item] and
									core.registered_nodes[step.item]._gate == node.name
							if not open_gate then
								problems[#problems + 1] = "fence missing or changed"
							else
								local marker = loop.auto_gate
								local tracked = marker and marker.pos.x == work.x and
									marker.pos.y == work.y and marker.pos.z == work.z and
									marker.open_name == node.name
								if not tracked then
									problems[#problems + 1] = "gate is open without an automatic marker"
								elseif gate_clear_for_close(work) and
									not crossing_worker(api._active_workers or {}, village, loop,
										work, node) and not core.is_protected(work, loop.actor) and
									not core.is_protected(work, "") then
									problems[#problems + 1] = "automatic gate appears stuck open"
								end
							end
						end
						if supported_ground(support) then
							local risk = adjacent_jump_risks(work, support,
								segment.rotation, collision_height(core.registered_nodes[step.item]))
							if risk then problems[#problems + 1] = risk end
						end
						if light_target > 0 and core.get_node_light then
							local light_pos = {x=work.x, y=work.y+1, z=work.z}
							if not api.is_safe_node_position(light_pos) then
								problems[#problems + 1] = "night light sample outside safe range"
							else
								local light_node = core.get_node_or_nil(light_pos)
								if not light_node or light_node.name == "ignore" then
									problems[#problems + 1] = "night light sample unloaded"
								else
									local light = core.get_node_light(light_pos, 0)
									if type(light) ~= "number" then
										problems[#problems + 1] = "night light sample unavailable"
									elseif light < light_target then
										problems[#problems + 1] = string.format(
											"night light %d below target %d", light, light_target)
									end
								end
							end
						end
						if #problems > 0 then
							report(string.format("%d,%d,%d: %s", work.x, work.y, work.z,
								table.concat(problems, ", ")))
						end
					end
				end
			end
			local summary = string.format("Loop %s: %d/%d segments complete; reusing %d existing cells; ground deviation %d; detour radius %d; %s; inspected %d fence cells",
				loop.id, math.max(0, loop.next_segment - 1), #loop.segments,
				reused_cells, loop.max_ground_deviation or 0, loop.detour_radius or 0,
				loop.complete and "complete" or
					("current project " .. tostring(loop.child_project or "waiting")), checked)
			if #issues == 0 then return true, summary .. "; no current gaps found" end
			local details = table.concat(issues, "; ")
			if issue_count > #issues then
				details = details .. "; and " .. tostring(issue_count - #issues) .. " more"
			end
			return true, summary .. "; issues: " .. details
		end,
	})

	core.register_chatcommand("village_fence_segment", {
		params = "<village> <perimeter_area> <x> <ground_y> <z> <east|south|west|north> <length> [gate_index]",
		description = "Build a protected, bounded village fence segment with an optional gate",
		privs = {server=true},
		func = function(actor, param)
			ensure_templates()
			if not template_state.templates_ready then return false, "Default Game wooden fence is unavailable" end
			local args = {}
			for part in param:gmatch("%S+") do args[#args + 1] = part end
			if #args ~= 7 and #args ~= 8 then
				return false, "Usage: /village_fence_segment <village> <perimeter_area> <x> <ground_y> <z> <direction> <length> [gate_index]"
			end
			local x = parse_integer(args[3], -MAX_COORD, MAX_COORD)
			local y = parse_integer(args[4], -MAX_COORD, MAX_COORD)
			local z = parse_integer(args[5], -MAX_COORD, MAX_COORD)
			local direction = args[6]
			local length = parse_integer(args[7], 1, MAX_SEGMENT)
			local gate_index = args[8] and parse_integer(args[8], 1, MAX_SEGMENT)
			local rotation = rotations[direction]
			if not x or not y or not z or not rotation or not length or
					(args[8] and (not gate_index or gate_index > length or
						not template_state.gate_templates_ready)) then
				return false, "Invalid coordinates, direction, or length (1–16)"
			end
			local village, err = api.get(args[1])
			if not village then return false, err end
			if perimeter_handoff_active(village) then
				return false, "Perimeter changes are paused until the active handoff finishes or rolls back"
			end
			local area = api.area_for(village, args[2])
			if not area or area.kind ~= "perimeter" or area.actor ~= actor then
				return false, "Use a perimeter area registered by this administrator"
			end
			local origin = {x=x, y=y, z=z}
			for offset = 0, length - 1 do
				local dx, dz = rotate_x(offset, rotation)
				local support = {x=x+dx, y=y, z=z+dz}
				local work = {x=support.x, y=y+1, z=support.z}
				for _, pos in ipairs({support, work}) do
					if not api.is_safe_node_position(pos) or not inside(pos, area) or
							not api.inside_village(village, pos) or
							core.is_protected(pos, actor) or core.is_protected(pos, "") then
						return false, "Fence segment leaves its approved area or is protected"
					end
				end
			end
			local template = template_name(length, gate_index)
			local project_id, failure = api.add_build_project(args[1], template, origin,
				actor, rotation, function(record, id)
				local project = record.projects[id]
				if not project then return false end
				project.perimeter_area = args[2]
				project.perimeter_owner = actor
			end, "perimeter")
			if not project_id then return false, failure end
			core.log("action", "[fm_villagers] event=perimeter_segment_queued actor=" ..
				actor .. " village=" .. args[1] .. " project=" .. project_id ..
				" area=" .. args[2] .. " length=" .. tostring(length))
			return true, "Fence segment queued as project " .. project_id
		end,
	})
end
