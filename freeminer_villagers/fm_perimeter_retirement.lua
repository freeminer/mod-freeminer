-- Explicit, resumable handoff from an old perimeter to a verified replacement.
-- Fence removal uses managed gather jobs so normal drops enter resident cargo
-- and the village stockpile delivery flow.
local api = freeminer_villagers
local MAX_CELLS = 128
local FENCE = "default:fence_wood"

local function key(pos)
	return pos.x .. ":" .. pos.y .. ":" .. pos.z
end

local function offset_xz(offset, rotation)
	if rotation == 90 then return 0, offset end
	if rotation == 180 then return -offset, 0 end
	if rotation == 270 then return 0, -offset end
	return offset, 0
end

local function cell_positions(segment)
	local template = api._project_template and api._project_template({
		template = segment.template,
		template_definition = segment.template_definition,
	})
	if not template or type(template.steps) ~= "table" then return nil end
	local positions = {}
	for index, step in ipairs(template.steps) do
		local dx, dz = offset_xz(index - 1, segment.rotation)
		positions[#positions + 1] = {
			pos = {x=segment.origin.x + dx, y=segment.origin.y + step.pos.y,
				z=segment.origin.z + dz},
			expected = {name=step.item, param2=0},
		}
	end
	return positions
end

local function segments_intact(village, loop, allow_tracked_open_gate)
	local area = api.area_for(village, loop.area)
	if not area or area.kind ~= "perimeter" or area.actor ~= loop.actor then
		return false, "perimeter area missing or changed owner"
	end
	for _, segment in ipairs(loop.segments or {}) do
		if not api._perimeter_segment_cells_intact or
				not api._perimeter_segment_cells_intact(village, area, loop.actor, segment,
					allow_tracked_open_gate and loop.auto_gate or nil) then
			return false, "loop has a missing, unsafe, unloaded, or open-gate cell"
		end
	end
	return true
end

local function replacement_ready_for_switch(village, loop)
	local intact, reason = segments_intact(village, loop, true)
	if not intact then return false, reason end
	local light_target = api.get_village_night_light_target and
		api.get_village_night_light_target() or 0
	local check_lights = light_target > 0
	if check_lights then
		local timeofday = core.get_timeofday and core.get_timeofday()
		if type(timeofday) ~= "number" or
				(timeofday >= 0.2 and timeofday <= 0.8) then
			return false, "run the handoff inspection at night to verify perimeter lighting"
		end
	end
	for _, segment in ipairs(loop.segments or {}) do
		local cells = cell_positions(segment)
		if not cells then return false, "replacement template is unavailable" end
		for _, cell in ipairs(cells) do
			local definition = core.registered_nodes[cell.expected.name]
			if not definition then return false, "replacement node definition is unavailable" end
			if type(definition._gate) == "string" then
				local open = core.registered_nodes[definition._gate]
				if not open or open._gate ~= cell.expected.name then
					return false, "replacement gate has no operable closed/open pair"
				end
			end
			if check_lights then
				local light_pos = {x=cell.pos.x, y=cell.pos.y+1, z=cell.pos.z}
				if not api.is_safe_node_position(light_pos) or
						not core.get_node_or_nil(light_pos) then
					return false, "replacement light sample is unloaded or unavailable"
				end
				local light = core.get_node_light and core.get_node_light(light_pos, 0)
				if type(light) ~= "number" or light < light_target then
					return false, "replacement perimeter light is below target " ..
						tostring(light_target)
				end
			end
		end
	end
	return true
end

local function inventories(village)
	for _, resident in pairs(village.residents or {}) do
		if resident.transfer or (resident.carried or "") ~= "" then
			return false, "residents must finish carrying and transfer work first"
		end
	end
	return true
end

local function tagged_job_exists(village, loop_id, index)
	for _, job in ipairs(village.jobs or {}) do
		if tostring(job.perimeter_retire_loop) == tostring(loop_id) and
				job.perimeter_retire_index == index then return true end
	end
	return false
end

local function set_error(village, retirement, message)
	retirement.error = message
	api._save(village)
	return false, message
end

local function begin_rollback(village, loop_id, loop, retirement, reason)
	local previous_phase, previous_error = retirement.phase, retirement.error
	local previous_active = village.active_perimeter_loop
	local previous_blocked = village.perimeter_expansion_blocked
	local previous_complete, previous_segment, previous_child = loop.complete,
		loop.next_segment, loop.child_project
	local previous_suspension = {}
	retirement.phase = "rollback"
	retirement.error = reason
	village.active_perimeter_loop = tostring(loop_id)
	village.perimeter_expansion_blocked = true
	loop.complete, loop.next_segment, loop.child_project = false, 1, nil
	for project_id, project in pairs(village.projects or {}) do
		if project.perimeter_loop_id == tostring(loop_id) and
				retirement.retired_segments and
				retirement.retired_segments[project.perimeter_segment] then
			previous_suspension[project_id] = project.repair_suspended
			project.repair_suspended = retirement.suspended_previous and
				retirement.suspended_previous[project_id] or nil
		end
	end
	if api._save(village) then return true end
	retirement.phase, retirement.error = previous_phase, previous_error
	village.active_perimeter_loop = previous_active
	village.perimeter_expansion_blocked = previous_blocked
	loop.complete, loop.next_segment, loop.child_project = previous_complete,
		previous_segment, previous_child
	for project_id, value in pairs(previous_suspension) do
		village.projects[project_id].repair_suspended = value
	end
	return false, "could not save perimeter rollback; old retirement state retained"
end

local function reconcile_rollback(village_id, village, loop_id, loop, retirement)
	local pending_delivery = false
	for _, job in ipairs(village.jobs) do
		if tostring(job.perimeter_retire_loop) == tostring(loop_id) then
			if job.harvest_phase == "prepared" then
				local node = job.work_pos and core.get_node_or_nil(job.work_pos)
				if not node or node.name ~= job.expected.name or
						(node.param2 or 0) ~= (job.expected.param2 or 0) then
					return false, "prepared fence harvest needs manual journal recovery"
				end
			elseif job.harvest_phase then
				pending_delivery = true
			end
		end
	end
	if pending_delivery then
		return true, "waiting for in-flight fence drops to finish delivery"
	end
	local changed = false
	local previous_jobs = api._copy(village.jobs)
	for index = #village.jobs, 1, -1 do
		local job = village.jobs[index]
		if tostring(job.perimeter_retire_loop) == tostring(loop_id) then
			if not job.harvest_phase then
				table.remove(village.jobs, index)
				changed = true
			end
		end
	end
	if changed and not api._save(village) then
		village.jobs = previous_jobs
		return false, "could not save rollback job cleanup"
	end
	if not loop.complete then return true, "old perimeter build recovery is pending" end
	local intact, reason = segments_intact(village, loop)
	if not intact then return true, reason or "old perimeter repair is pending" end
	retirement.phase, retirement.error = "aborted", "old perimeter restored; replacement handoff aborted"
	village.active_perimeter_loop = tostring(loop_id)
	village.perimeter_expansion_blocked = nil
	if not api._save(village) then
		retirement.phase = "rollback"
		village.perimeter_expansion_blocked = true
		return false, "could not save restored old perimeter"
	end
	return true
end

function api.reconcile_perimeter_retirement(village_id)
	local village = api._load(village_id)
	if not village then return false end
	for loop_id, loop in pairs(village.perimeter_loops or {}) do
		local retirement = type(loop) == "table" and loop.retirement
		if retirement and retirement.phase == "rollback" then
			if village.alarm then return true, "village alarm suspends old perimeter recovery" end
			return reconcile_rollback(village_id, village, loop_id, loop, retirement)
		elseif retirement and retirement.phase == "removing" then
			if village.alarm then return true, "village alarm suspends fence retirement" end
			if type(retirement.items) ~= "table" or type(retirement.next_index) ~= "number" or
					retirement.next_index % 1 ~= 0 or retirement.next_index < 1 or
					retirement.next_index > #retirement.items + 1 then
				return set_error(village, retirement, "saved retirement record is invalid")
			end
			local index = retirement.next_index
			if index > #retirement.items then
				retirement.phase, retirement.error = "complete", nil
				village.perimeter_expansion_blocked = nil
				if not api._save(village) then
					retirement.phase = "removing"
					village.perimeter_expansion_blocked = true
					return false, "could not save completed perimeter retirement"
				end
				return true
			end
			local item = retirement.items[index]
			local node = item and item.pos and core.get_node_or_nil(item.pos)
			if not node or node.name == "ignore" then return false, "retirement cell is unloaded" end
			if tagged_job_exists(village, loop_id, index) then return true end
			if retirement.removed and retirement.removed[index] then
				if node.name ~= "air" then
					return begin_rollback(village, loop_id, loop, retirement,
						"harvested fence cell changed before handoff could verify it")
				end
				if not (retirement.received and retirement.received[index]) then
					return begin_rollback(village, loop_id, loop, retirement,
						"fence drop has no active delivery job or stockpile receipt")
				end
				local replacement = village.perimeter_loops and
					village.perimeter_loops[tostring(retirement.replacement)]
				local replacement_ok, replacement_error = replacement and
					segments_intact(village, replacement, true)
				if not replacement_ok then
					return begin_rollback(village, loop_id, loop, retirement,
						"replacement loop changed during handoff: " ..
						tostring(replacement_error))
				end
				local previous = retirement.next_index
				retirement.next_index = index + 1
				retirement.error = nil
				if not api._save(village) then
					retirement.next_index = previous
					return false, "could not save perimeter retirement progress"
				end
				return api.reconcile_perimeter_retirement(village_id)
			end
			if node.name ~= item.expected.name or
					(node.param2 or 0) ~= (item.expected.param2 or 0) then
				return begin_rollback(village, loop_id, loop, retirement,
					"fence cell changed before its gather job was queued")
			end
			local replacement = village.perimeter_loops and
				village.perimeter_loops[tostring(retirement.replacement)]
			local ok, reason = replacement and segments_intact(village, replacement, true)
			if not ok then
				return begin_rollback(village, loop_id, loop, retirement,
					"replacement loop is no longer intact: " .. tostring(reason))
			end
			local standing = api.find_standing(item.pos, loop.actor)
			if not standing then return false, "no safe standing position for fence removal" end
			local area = api.area_for(village, loop.area)
			if not area or area.kind ~= "perimeter" or area.actor ~= loop.actor or
					not api.in_approved_area(village, item.pos, loop.area) or
					core.is_protected(item.pos, loop.actor) or
					core.is_protected(item.pos, "") then
				return begin_rollback(village, loop_id, loop, retirement,
					"old perimeter area is no longer authorized")
			end
			local job = {kind="gather", role="builder", priority=100,
				target=standing, work_pos=api._copy(item.pos), expected=api._copy(item.expected),
				drop_name=FENCE, actor=loop.actor, area_id=loop.area, max_down=1,
				managed_adapter="perimeter_dismantle", perimeter_retire_loop=tostring(loop_id),
				perimeter_retire_index=index,
				perimeter_replacement_loop=tostring(retirement.replacement)}
			local job_id, append_error = api.append_job(village, job)
			if not job_id then return false, append_error end
			item.job_id = job_id
			retirement.error = nil
			if not api._save(village) then
				for job_index = #village.jobs, 1, -1 do
					if village.jobs[job_index].id == job_id then
						table.remove(village.jobs, job_index)
						break
					end
				end
				item.job_id = nil
				return false, "village storage unavailable"
			end
			return true, job_id
		end
	end
	return true
end

core.register_chatcommand("village_fence_loop_retire", {
	params = "<village> <old_loop_id> <replacement_loop_id>",
	description = "Retire redundant fence sections after a replacement loop is verified",
	privs = {server=true},
	func = function(actor, param)
		local args = {}
		for part in param:gmatch("%S+") do args[#args + 1] = part end
		if #args ~= 3 then
			return false, "Usage: /village_fence_loop_retire <village> <old_loop_id> <replacement_loop_id>"
		end
		local village, err = api.get(args[1])
		if not village then return false, err end
		local old = village.perimeter_loops and village.perimeter_loops[args[2]]
		local replacement = village.perimeter_loops and village.perimeter_loops[args[3]]
		if not old or not replacement or old == replacement then
			return false, "Both distinct perimeter loops must exist"
		end
		if actor ~= old.actor or actor ~= replacement.actor then
			return false, "Both loops must belong to the issuing administrator"
		end
		if not old.complete or not replacement.complete then
			return false, "Both loops must be complete before handoff"
		end
		if old.retirement and old.retirement.phase ~= "aborted" then
			return false, "Old loop already has a retirement record"
		end
		for _, loop in pairs(village.perimeter_loops or {}) do
			local phase = type(loop) == "table" and loop.retirement and
				loop.retirement.phase
			if phase == "removing" or phase == "rollback" then
				return false, "Another perimeter handoff is already active"
			end
		end
		local intact, reason = replacement_ready_for_switch(village, replacement)
		if not intact then return false, "Replacement loop must be intact: " .. tostring(reason) end
		intact, reason = segments_intact(village, old)
		if not intact then return false, "Old loop must be intact and its gates closed: " .. tostring(reason) end
		local old_area, new_area = api.area_for(village, old.area), api.area_for(village, replacement.area)
		if not old_area or not new_area or old_area.kind ~= "perimeter" or
				new_area.kind ~= "perimeter" or old_area.actor ~= actor or new_area.actor ~= actor then
			return false, "Both loops need currently authorized perimeter areas"
		end
		for _, job in ipairs(village.jobs or {}) do
			if job.perimeter_retire_loop then return false, "Another perimeter retirement is active" end
		end
		for resident_id in pairs(village.residents or {}) do
			if api.is_resident_busy(args[1], resident_id) then
				return false, "Residents must finish active jobs before perimeter handoff"
			end
		end
		local residents_ready, inventory_error = inventories(village)
		if not residents_ready then return false, inventory_error end
		local stock, stock_error = api.get_stockpile(args[1], actor)
		if not stock then return false, "Fence salvage cannot be returned: " .. tostring(stock_error) end
		if core.is_protected(village.stockpile, "") then
			return false, "Fence salvage cannot be returned to a publicly protected stockpile"
		end
		if not api.find_standing(village.stockpile, actor) then
			return false, "Stockpile has no safe delivery approach"
		end
		local replacement_cells = {}
		for _, segment in ipairs(replacement.segments) do
			local cells = cell_positions(segment)
			if not cells then return false, "Replacement template is unavailable" end
			for _, cell in ipairs(cells) do replacement_cells[key(cell.pos)] = true end
		end
		local retired_segments, items, retained_segments = {}, {}, 0
		for segment_index, segment in ipairs(old.segments) do
			local cells = cell_positions(segment)
			if not cells then return false, "Old loop template is unavailable" end
			local overlaps = false
			for _, cell in ipairs(cells) do
				if replacement_cells[key(cell.pos)] then overlaps = true; break end
			end
			if overlaps or segment.gate_index then
				retained_segments = retained_segments + 1
			else
				retired_segments[segment_index] = true
				for _, cell in ipairs(cells) do
					if cell.expected.name ~= FENCE then
						return false, "Unexpected non-fence node in a redundant perimeter segment"
					end
					local node = core.get_node_or_nil(cell.pos)
					if not node or node.name ~= cell.expected.name then
						return false, "Old fence changed during handoff admission"
					end
					cell.expected.param2 = node.param2 or 0
					items[#items + 1] = cell
				end
			end
		end
		if #items == 0 then return false, "All old sections overlap or there is nothing safe to retire" end
		if #items > MAX_CELLS then return false, "Retirement exceeds the 128 fence-cell limit" end
		local suspended = {}
		for project_id, project in pairs(village.projects or {}) do
			if project.perimeter_loop_id == tostring(args[2]) and
					retired_segments[project.perimeter_segment] then
				if not project.complete then return false, "Old loop still has unfinished build work" end
				suspended[project_id] = project.repair_suspended == true
			end
		end
		for project_id in pairs(suspended) do
			village.projects[project_id].repair_suspended = true
		end
		local previous_active_loop = village.active_perimeter_loop
		local previous_expansion_blocked = village.perimeter_expansion_blocked
		local previous_retirement = old.retirement
		old.retirement = {replacement=tostring(args[3]), phase="removing", items=items,
			next_index=1, removed={}, retired_segments=retired_segments,
			received={}, retained_segments=retained_segments,
			suspended_previous=suspended}
		village.active_perimeter_loop = tostring(args[3])
		village.perimeter_expansion_blocked = true
		if not api._save(village) then
			old.retirement = previous_retirement
			village.active_perimeter_loop = previous_active_loop
			village.perimeter_expansion_blocked = previous_expansion_blocked
			for project_id, previous in pairs(suspended) do
				village.projects[project_id].repair_suspended = previous
			end
			return false, "Could not save perimeter handoff"
		end
		local ok, progress = api.reconcile_perimeter_retirement(args[1])
		return true, "Perimeter handoff saved: " .. #items .. " redundant fence cells; " ..
			retained_segments .. " overlapping or gate segments retained as dividers; " ..
			(ok and "removal queued or waiting" or tostring(progress))
	end,
})

local plan_build = api.plan_build
if type(plan_build) == "function" then
	api.plan_build = function(village_id, ...)
		api.reconcile_perimeter_retirement(village_id)
		return plan_build(village_id, ...)
	end
end
