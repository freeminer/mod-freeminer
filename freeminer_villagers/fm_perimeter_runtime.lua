-- Saved perimeter-loop progress and automatic gate lifecycle.
return function(api, helpers)
	local MAX_SEGMENT = helpers.MAX_SEGMENT
	local MAX_LOOP_CELLS = helpers.MAX_LOOP_CELLS
	local MAX_GATE_LOOPS = helpers.MAX_GATE_LOOPS
	local template_definition = helpers.template_definition
	local rotate_x = helpers.rotate_x
	local inside = helpers.inside
	local ensure_dynamic_template = helpers.ensure_dynamic_template
	local segment_cells_intact = helpers.segment_cells_intact
	local split_reusable_segments = helpers.split_reusable_segments
	local function village_view(id, fields)
		if type(core) == "table" and
				type(core.native_village_store_fields) == "function" then
			local view = core.native_village_store_fields(id, fields)
			if view then return view end
		end
		return api._load(id)
	end
	local function save_loops(village)
		if type(core.native_village_store_set_village_fields) ~= "function" then
			return false
		end
		return core.native_village_store_set_village_fields(village.id,
			{perimeter_loops=village.perimeter_loops})
	end

	local function find_loop_project(village, loop_id, segment_index)
		for id, project in pairs(village.projects or {}) do
			if project.perimeter_loop_id == loop_id and
					project.perimeter_segment == segment_index then
				return tostring(id), project
			end
		end
	end

	local function valid_saved_loop(loop)
		if type(loop) ~= "table" or type(loop.area) ~= "string" or
				type(loop.actor) ~= "string" or type(loop.segments) ~= "table" or
				type(loop.next_segment) ~= "number" or loop.next_segment % 1 ~= 0 or
				loop.next_segment < 1 or loop.next_segment > #loop.segments + 1 or
				(loop.max_ground_deviation ~= nil and
					(type(loop.max_ground_deviation) ~= "number" or
						loop.max_ground_deviation % 1 ~= 0 or
						loop.max_ground_deviation < 0 or loop.max_ground_deviation > 4)) or
				(loop.detour_radius ~= nil and
					(type(loop.detour_radius) ~= "number" or loop.detour_radius % 1 ~= 0 or
						loop.detour_radius < 0 or loop.detour_radius > 4)) or
				#loop.segments < 4 or #loop.segments > MAX_LOOP_CELLS then
			return false
		end
		local gate_count, total_length = 0, 0
		for index, segment in ipairs(loop.segments) do
			if type(segment) ~= "table" or type(segment.template) ~= "string" or
					type(segment.origin) ~= "table" or not api._position(segment.origin) or
					type(segment.rotation) ~= "number" or segment.rotation % 90 ~= 0 or
					segment.rotation < 0 or segment.rotation > 270 or
					type(segment.length) ~= "number" or segment.length % 1 ~= 0 or
					segment.length < 1 or segment.length > MAX_SEGMENT or
					type(segment.side) ~= "string" or
					(segment.gate_index ~= nil and
						(type(segment.gate_index) ~= "number" or
							segment.gate_index % 1 ~= 0 or segment.gate_index < 1 or
							segment.gate_index > segment.length)) or
					(segment.template_definition ~= nil and
						type(segment.template_definition) ~= "table") or
					(segment.reused ~= nil and type(segment.reused) ~= "boolean") or
					(segment.reused and segment.gate_index ~= nil) or
					(index == loop.next_segment and loop.child_project ~= nil and
						type(loop.child_project) ~= "string" and
						type(loop.child_project) ~= "number") then
				return false
			end
			total_length = total_length + segment.length
			if total_length > MAX_LOOP_CELLS then return false end
			if segment.gate_index then gate_count = gate_count + 1 end
		end
		if (loop.gate_side ~= nil and loop.gate_side ~= "south" and
			loop.gate_side ~= "east" and loop.gate_side ~= "north" and
			loop.gate_side ~= "west") or gate_count > 1 or
			(gate_count == 1 and not loop.gate_side) or
			(loop.auto_gate ~= nil and gate_count ~= 1) then
			return false
		end
		if loop.auto_gate ~= nil then
			local marker = loop.auto_gate
			if type(marker) ~= "table" or type(marker.pos) ~= "table" or
					not api._position(marker.pos) or type(marker.closed_name) ~= "string" or
					type(marker.open_name) ~= "string" or
					type(marker.param2) ~= "number" or marker.param2 % 1 ~= 0 or
					marker.param2 < 0 or marker.param2 > 255 then
				return false
			end
		end
		return true
	end

	local function ensure_gate_loop_index(village)
		local ids = village.perimeter_gate_loop_ids
		if type(ids) == "table" then
			if #ids > MAX_GATE_LOOPS then
				return nil, "saved gate-loop index exceeds its limit"
			end
			local seen = {}
			local count = 0
			for _, id in ipairs(ids) do
				count = count + 1
				local loop = type(id) == "string" and village.perimeter_loops and
					village.perimeter_loops[id]
				if not loop or seen[id] or
						(not loop.gate_side and not loop.auto_gate) then
					return nil, "saved gate-loop index is inconsistent"
				end
				seen[id] = true
			end
			for key in pairs(ids) do
				if type(key) ~= "number" or key % 1 ~= 0 or key < 1 or key > #ids then
					return nil, "saved gate-loop index is malformed"
				end
			end
			if count ~= #ids then
				return nil, "saved gate-loop index is sparse"
			end
			return ids
		end
		ids = {}
		local open_ids = {}
		for id, loop in pairs(village.perimeter_loops or {}) do
			if type(loop) == "table" and (loop.gate_side or loop.auto_gate) then
				local loop_id = tostring(id)
				if loop.auto_gate then
					open_ids[#open_ids + 1] = loop_id
				else
					ids[#ids + 1] = loop_id
				end
			end
		end
		local function sort_ids(list)
			table.sort(list, function(a, b)
				local number_a, number_b = tonumber(a), tonumber(b)
				if number_a and number_b then return number_a < number_b end
				return a < b
			end)
		end
		sort_ids(open_ids)
		sort_ids(ids)
		local all_count = #open_ids + #ids
		local indexed = {}
		for _, id in ipairs(open_ids) do
			if #indexed >= MAX_GATE_LOOPS then break end
			indexed[#indexed + 1] = id
		end
		for _, id in ipairs(ids) do
			if #indexed >= MAX_GATE_LOOPS then break end
			indexed[#indexed + 1] = id
		end
		ids = indexed
		village.perimeter_gate_loop_ids = ids
		if type(core.native_village_store_set_village_fields) ~= "function" or
				not core.native_village_store_set_village_fields(village.id,
					{perimeter_gate_loop_ids=ids}) then
			village.perimeter_gate_loop_ids = nil
			return nil, "could not save gate-loop index"
		end
		if all_count > MAX_GATE_LOOPS then
			core.log("warning", "[fm_villagers] village=" .. tostring(village.id) ..
				" has " .. tostring(all_count) .. " gate loops; automated control is " ..
				"limited to " .. tostring(MAX_GATE_LOOPS) .. " indexed loops")
		end
		return ids
	end

	function api.reconcile_perimeter_loops(village_id)
		local village = village_view(village_id, {
			"boundary", "id", "jobs", "meeting", "perimeter_loops", "projects",
			"resource_areas", "sector_approach_bounds", "sectors", "setup_actor",
			"stockpile"})
		if not village then return false end
		for loop_id, loop in pairs(village.perimeter_loops or {}) do
			if type(loop) == "table" and not loop.complete then
				if not valid_saved_loop(loop) then
					return false, "invalid saved perimeter loop"
				end
				if loop.next_segment > #loop.segments then
					loop.complete = true
					loop.child_project = nil
					if not save_loops(village) then return false, "could not save completed perimeter" end
					return true
				end
				local child_id, child = loop.child_project and
					tostring(loop.child_project), nil
				if child_id then child = village.projects and village.projects[child_id] end
				if not child then
					child_id, child = find_loop_project(village, tostring(loop_id), loop.next_segment)
				end
				if child and child.complete then
					loop.next_segment = loop.next_segment + 1
					loop.child_project = nil
					if not save_loops(village) then return false, "could not save perimeter progress" end
					return api.reconcile_perimeter_loops(village_id)
				end
				if child then
					if loop.child_project ~= child_id then
						loop.child_project = child_id
						if not save_loops(village) then return false, "could not save perimeter segment link" end
					end
					return true, child_id
				end
				local segment = loop.segments[loop.next_segment]
				if segment.reused then
					local area = api.area_for(village, loop.area)
					if not area or area.kind ~= "perimeter" or area.actor ~= loop.actor then
						return false, "saved perimeter area is missing or changed owner"
					end
					if segment_cells_intact(village, area, loop.actor, segment) then
						loop.next_segment = loop.next_segment + 1
						if not save_loops(village) then
							return false, "could not save reused perimeter progress"
						end
						return api.reconcile_perimeter_loops(village_id)
					end
					local replacement, split_error = split_reusable_segments(village, area,
						loop.actor, {segment})
					if not replacement then return false, split_error end
					local previous_segments = api._copy(loop.segments)
					table.remove(loop.segments, loop.next_segment)
					for index = #replacement, 1, -1 do
						table.insert(loop.segments, loop.next_segment, replacement[index])
					end
					if not valid_saved_loop(loop) or not save_loops(village) then
						loop.segments = previous_segments
						return false, "could not save perimeter repair state"
					end
					return api.reconcile_perimeter_loops(village_id)
				end
				if segment.template_definition and segment.template:match("^village_perimeter_slope_") then
					local registered, register_error = ensure_dynamic_template(segment)
					if not registered then return false, register_error end
				end
				local project_id
				local _, failure = api.add_build_project(village_id, segment.template,
					segment.origin, loop.actor, segment.rotation, function(record, id)
						local project = record.projects[id]
						if not project then return false end
						project.perimeter_area = loop.area
						project.perimeter_owner = loop.actor
						project.perimeter_loop_id = tostring(loop_id)
						project.perimeter_segment = loop.next_segment
					end, "perimeter", segment.template_definition)
				local updated = village_view(village_id,
					{"id", "perimeter_loops", "projects"})
				local updated_loop = updated and updated.perimeter_loops and
					updated.perimeter_loops[loop_id]
				if updated and updated_loop then
					project_id = find_loop_project(updated, tostring(loop_id), loop.next_segment)
					if project_id and updated_loop.child_project ~= project_id then
						updated_loop.child_project = project_id
						if not save_loops(updated) then
							return false, "could not save perimeter segment link"
						end
					end
				end
				if not project_id then return false, failure or "could not queue perimeter segment" end
				return true, project_id
			end
		end
		return true, "no active perimeter loop"
	end

	local function loop_gate_position(loop)
		for _, segment in ipairs(loop.segments or {}) do
			if type(segment.gate_index) == "number" then
				local offset = segment.gate_index - 1
				local dx, dz = rotate_x(offset, segment.rotation)
				local step = segment.template_definition and
					segment.template_definition.steps and
					segment.template_definition.steps[segment.gate_index]
				local y_offset = step and step.pos and step.pos.y or 1
				return {x=segment.origin.x+dx, y=segment.origin.y+y_offset,
					z=segment.origin.z+dz}
			end
		end
	end

	local function segment_crosses_gate(from, target, gate, normal)
		if type(from) ~= "table" or type(target) ~= "table" or
			type(normal) ~= "table" or (normal.x == 0 and normal.z == 0) then
			return false
		end
		if math.abs(from.y-gate.y) > 2.5 or math.abs(target.y-gate.y) > 2.5 then
			return false
		end
		local start_side = (from.x-gate.x)*normal.x + (from.z-gate.z)*normal.z
		local end_side = (target.x-gate.x)*normal.x + (target.z-gate.z)*normal.z
		if start_side*end_side > 0 or math.abs(start_side-end_side) < 0.001 then
			return false
		end
		local fraction = start_side / (start_side-end_side)
		if fraction < 0 or fraction > 1 then return false end
		local cross_x = from.x+(target.x-from.x)*fraction
		local cross_z = from.z+(target.z-from.z)*fraction
		local tangent = (cross_x-gate.x)*(-normal.z) +
			(cross_z-gate.z)*normal.x
		return math.abs(tangent) <= 0.55
	end

	local function crossing_worker(workers, village, loop, gate, node)
		local normal = type(core.facedir_to_dir) == "function" and
			core.facedir_to_dir(node.param2 or 0)
		if not normal then return nil end
		for _, worker in ipairs(workers) do
			local travel = worker.travel
			local object = worker.object
			local from = object and object:get_pos()
			local target = travel and travel.job and travel.job.target
			if from and target and
					(api.inside_village(village, from) or api.inside_village(village, target)) and
					math.abs(from.x-gate.x) <= 8 and math.abs(from.z-gate.z) <= 8 and
					segment_crosses_gate(from, target, gate, normal) then
				return worker
			end
		end
		return nil
	end

	local function gate_clear_for_close(gate)
		if type(core.get_objects_inside_radius) ~= "function" then return false end
		local ok, objects = pcall(core.get_objects_inside_radius, gate, 2.0)
		if not ok or type(objects) ~= "table" then return false end
		return #objects == 0
	end

	local function update_loop_gate(village_id, village, loop, workers)
		if loop.retirement and loop.retirement.phase == "removing" then return end
		local gate = loop_gate_position(loop)
		if not gate then return end
		local area = api.area_for(village, loop.area)
		if not area or area.kind ~= "perimeter" or area.actor ~= loop.actor or
				not inside(gate, area) or not api.is_safe_node_position(gate) then
			return
		end
		local node = core.get_node_or_nil(gate)
		local node_def = node and core.registered_nodes[node.name]
		if not node_def or type(node_def._gate) ~= "string" then return end
		local crossing = crossing_worker(workers, village, loop, gate, node)
		local marker = loop.auto_gate
		if not marker and crossing then
			if core.get_item_group(node.name, "not_in_creative_inventory") > 0 then return end
			local area_actor = area.actor
			if core.is_protected(gate, area_actor) or core.is_protected(gate, "") then return end
			local open_def = core.registered_nodes[node_def._gate]
			if not open_def or open_def._gate ~= node.name then return end
			loop.auto_gate = {pos=gate, closed_name=node.name,
				open_name=node_def._gate, param2=node.param2 or 0}
			if not save_loops(village) then
				loop.auto_gate = nil
				return
			end
			core.swap_node(gate, {name=node_def._gate, param2=node.param2 or 0})
			core.log("action", "[fm_villagers] event=perimeter_gate_opened village=" ..
				tostring(village_id) .. " resident=" .. tostring(crossing.resident) ..
				" loop=" .. tostring(loop.id))
			return
		end
		if not marker then return end
		if marker.pos.x ~= gate.x or marker.pos.y ~= gate.y or marker.pos.z ~= gate.z or
				not inside(marker.pos, area) or marker.closed_name ~= node_def._gate or
				marker.open_name ~= node.name then
			loop.auto_gate = nil
			save_loops(village)
			return
		end
		if core.is_protected(gate, area.actor) or core.is_protected(gate, "") then return end
		if crossing or not gate_clear_for_close(gate) then return end
		core.swap_node(gate, {name=marker.closed_name, param2=marker.param2 or 0})
		loop.auto_gate = nil
		if not save_loops(village) then
			loop.auto_gate = marker
			return
		end
		core.log("action", "[fm_villagers] event=perimeter_gate_closed village=" ..
			tostring(village_id) .. " loop=" .. tostring(loop.id))
	end

	local gate_index_warnings = {}
	local function update_perimeter_gates()
		local workers_by_village = {}
		for _, worker in ipairs(api._active_workers or {}) do
			if type(worker.village) == "string" then
				local group = workers_by_village[worker.village]
				if not group then group = {}; workers_by_village[worker.village] = group end
				group[#group + 1] = worker
			end
		end
		for village_id, workers in pairs(workers_by_village) do
			local village = village_view(village_id, {
				"boundary", "id", "meeting", "perimeter_gate_loop_ids",
				"perimeter_loops", "projects", "resource_areas",
				"sector_approach_bounds", "sectors", "setup_actor", "stockpile"})
			if village then
				local gate_loop_ids, reason = ensure_gate_loop_index(village)
				if not gate_loop_ids and not gate_index_warnings[village_id] then
					gate_index_warnings[village_id] = true
					core.log("warning", "[fm_villagers] cannot update perimeter gates for village=" ..
						village_id .. " reason=" .. tostring(reason))
				end
				for _, loop_id in ipairs(gate_loop_ids or {}) do
					local loop = village.perimeter_loops and village.perimeter_loops[loop_id]
					if valid_saved_loop(loop) and loop.complete and
							(not loop.retirement or loop.retirement.phase ~= "removing") then
						update_loop_gate(village_id, village, loop, workers)
					end
				end
			end
		end
	end
	local periodic = type(core.register_native_periodic_step) == "function" and
		core.register_native_periodic_step(0.5, update_perimeter_gates, 1) == true
	if not periodic then
		local gate_update_elapsed = 0
		core.register_globalstep(function(dtime)
			gate_update_elapsed = gate_update_elapsed + dtime
			if gate_update_elapsed < 0.5 then return end
			gate_update_elapsed = 0
			update_perimeter_gates()
		end)
	end

	local function install_loop_progress_hooks()
		if api._perimeter_progress_hooks_installed then return end
		if type(api.advance_build) == "function" then
			local advance_build = api.advance_build
			api.advance_build = function(village_id, ...)
				local result, reason = advance_build(village_id, ...)
				if result then api.reconcile_perimeter_loops(village_id) end
				return result, reason
			end
		end
		if type(api.plan_build) == "function" then
			local plan_build = api.plan_build
			api.plan_build = function(village_id, ...)
				local result = plan_build(village_id, ...)
				api.reconcile_perimeter_loops(village_id)
				return result
			end
		end
		api._perimeter_progress_hooks_installed = true
	end

	install_loop_progress_hooks()

	return {
		valid_saved_loop = valid_saved_loop,
		ensure_gate_loop_index = ensure_gate_loop_index,
		crossing_worker = crossing_worker,
		gate_clear_for_close = gate_clear_for_close,
	}
end
