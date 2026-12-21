-- Transient travel state and native path-task lifecycle.
return function(deps)
local api = deps.api
local copy = deps.copy
local expire = deps.expire
local load = deps.load
local position = deps.position
local same_position = deps.same_position
local save = deps.save

local travel_by_object = {}
local function queued_job(village, job_id)
	local jobs = village and village.jobs or {}
	if type(core.native_mob_job_index) == "function" then
		local ok, index = pcall(core.native_mob_job_index, jobs, job_id)
		if ok and type(index) == "number" and index % 1 == 0 and index >= 1 and
				index <= #jobs then
			local job = jobs[index]
			if type(job) == "table" and job.id == job_id then return index, job end
		end
	end
	for index, job in ipairs(jobs) do
		if job.id == job_id then return index, job end
	end
end
local function sweep_travel_leases()
	if type(core.native_mob_travel_sweep) == "function" then
		core.native_mob_travel_sweep(travel_by_object)
	else
		for object, travel in pairs(travel_by_object) do
			local lease = expire(travel.village)[travel.job.id]
			if not lease or lease.token ~= travel.token then
				core.set_native_mob_task_target(object, nil)
				travel_by_object[object] = nil
			end
		end
	end
end
local periodic = type(core.register_native_periodic_step) == "function" and
	core.register_native_periodic_step(1, sweep_travel_leases, 1) == true
if not periodic then
	local travel_check_elapsed = 0
	core.register_globalstep(function(dtime)
		travel_check_elapsed = travel_check_elapsed + dtime
		if travel_check_elapsed < 1 then return end
		travel_check_elapsed = 0
		sweep_travel_leases()
	end)
end
function api.start_travel(id, resident_id, object, duration, reach, eligible,
		neural_job_brain)
	if object == nil then return nil, "invalid object" end
	local previous = travel_by_object[object]
	if previous then
		if api.renew(previous.village, previous.resident, previous.job.id,
				previous.token, duration) then
			return nil, "object already assigned"
		end
		core.set_native_mob_task_target(object, nil)
		travel_by_object[object] = nil
	end
	-- Refresh unleased seed-pickup approaches as terrain around the stockpile
	-- changes, preserving the separate planting destination.
	local village = load(id)
	if village and api.find_standing then
		local active = expire(id)
		for _, queued in ipairs(village.jobs) do
			if queued.kind == "replant" and not queued.seed_before and queued.field_target and
					not active[queued.id] then
				local resident = queued.resident and village.residents[queued.resident]
				local node = queued.work_pos and core.get_node_or_nil(queued.work_pos)
				if resident and not resident.transfer and (resident.carried or "") == "" and
						not queued.plant_phase and node and node.name ~= "ignore" and queued.expected and
						(node.name ~= queued.expected.name or
								(node.param2 or 0) ~= (queued.expected.param2 or 0)) then
					local previous_resident = queued.resident
					queued.resident = nil
					if not save(village) then
						queued.resident = previous_resident
						return nil, "village storage unavailable", queued
					end
				end
				local standing = api.find_stockpile_standing(village.stockpile, queued.actor,
				object.get_pos and object:get_pos() or nil)
				if standing and not same_position(standing, queued.target) then
					local previous_target = queued.target
					queued.target = position(standing)
					if not save(village) then
						queued.target = previous_target
						return nil, "village storage unavailable", queued
					end
				end
				break
			end
		end
	end
	local job, token = api.claim(id, resident_id, duration, eligible,
			object.get_pos and object:get_pos() or nil, true, object, neural_job_brain)
	if not job then return nil, token end
	local stock_kind = job.kind == "deliver" or job.kind == "process" or
		job.kind == "cook" or job.kind == "return_fuel" or job.kind == "build" or
		job.kind == "fetch_tool" or job.kind == "fetch_wheat_seed" or
		job.kind == "fetch_crop_seed"
	local saved_build_stock_target = job.kind == "build" and not job.build_item and
			job.stock_target and same_position(job.target, job.stock_target)
	if village and api.find_standing and stock_kind and
			(same_position(job.target, village.stockpile) or saved_build_stock_target) then
		local standing = api.find_stockpile_standing(village.stockpile,
			job.actor or village.setup_actor or "", object.get_pos and object:get_pos() or nil)
		if not standing then
			api.release(id, resident_id, job.id, token)
			return nil, "stockpile inaccessible", job
		end
		job.target, job.reach, job.stock_target = position(standing), 1, copy(standing)
		local _, queued = queued_job(village, job.id)
		if queued then
			local previous_target, previous_reach, previous_stock_target =
				queued.target, queued.reach, queued.stock_target
			queued.target, queued.reach = copy(job.target), 1
			queued.stock_target = copy(standing)
			if not save(village) then
				queued.target, queued.reach, queued.stock_target =
					previous_target, previous_reach, previous_stock_target
				api.release(id, resident_id, job.id, token)
				return nil, "village storage unavailable", job
			end
		end
		local lease = expire(id)[job.id]
		if lease then lease.target = copy(job.target) end
	end
	if village and job.kind == "build" and not job.build_item and job.standing and
			api.resident_inventory_item_count then
		village = load(id)
		local resident = village and village.residents and village.residents[resident_id]
		if api.resident_inventory_item_count(resident, job.item) > 0 and
				not same_position(job.target, job.standing) then
			job.target, job.reach = position(job.standing), 1
			local updated = false
			local _, queued = queued_job(village, job.id)
			if queued then
				local previous_target, previous_reach = queued.target, queued.reach
				queued.target, queued.reach = copy(job.target), 1
				if not save(village) then
					queued.target, queued.reach = previous_target, previous_reach
					api.release(id, resident_id, job.id, token)
					return nil, "village storage unavailable", job
				end
				updated = true
			end
			if not updated then
				api.release(id, resident_id, job.id, token)
				return nil, "build job disappeared", job
			end
			local lease = expire(id)[job.id]
			if lease then lease.target = copy(job.target) end
		end
	end
	local final_target = copy(job.target)
	local final_reach = job.reach or reach or 1
	-- Clearance jobs are deliberately worked from the adjacent verified stair
	-- tread. Older saved jobs still carry reach=1, so enforce the larger safe
	-- interaction radius when claiming them as well as when creating new jobs.
	if job.managed_adapter == "quarry_descent_clearance" then
		final_reach = math.max(final_reach, 2)
	end
	local waypoints, quarry_route_reason
	if api.quarry_descent_travel_waypoints then
		waypoints, quarry_route_reason = api.quarry_descent_travel_waypoints(id,
			object.get_pos and object:get_pos() or nil, final_target)
	end
	local origin = object.get_pos and object:get_pos() or nil
	local origin_node = type(origin) == "table" and {
		x = math.floor(origin.x + 0.5), y = math.floor(origin.y + 0.5),
		z = math.floor(origin.z + 0.5)} or nil
	local returning_from_quarry = village and api.quarry_descent_area_id and
		origin_node and api.in_approved_area and
		api.in_approved_area(village, origin_node, api.quarry_descent_area_id)
	local destination_node = {x=math.floor(final_target.x + 0.5),
		y=math.floor(final_target.y + 0.5), z=math.floor(final_target.z + 0.5)}
	local destination_inside_quarry = village and api.quarry_descent_area_id and
		api.in_approved_area and
		api.in_approved_area(village, destination_node, api.quarry_descent_area_id)
	local quarry_route_required = returning_from_quarry or destination_inside_quarry
	local already_at_target = api.near and origin and
		api.near(origin, final_target, final_reach)
	if api.quarry_descent_travel_waypoints and
		(quarry_route_required or waypoints) then
		core.log("action", "[fm_villagers] event=quarry_travel_route village=" ..
			tostring(id) .. " resident=" .. tostring(resident_id) .. " job=" ..
			tostring(job.id) .. " kind=" .. tostring(job.kind) .. " result=" ..
			(waypoints and "planned" or "unavailable") ..
		" legs=" .. tostring(waypoints and #waypoints or 0) .. " origin=" ..
		core.pos_to_string(object.get_pos and object:get_pos() or {}) .. " target=" ..
		core.pos_to_string(final_target) .. " reason=" ..
		tostring(quarry_route_reason))
	end
	if quarry_route_required and not waypoints and not already_at_target then
		-- Never send a worker directly into a mine when its verified stair route
		-- cannot be constructed. The native path query can accept a one-node drop
		-- that a resident cannot climb, causing the same cut to fail repeatedly.
		api.release(id, resident_id, job.id, token)
		return nil, "quarry route unavailable", job
	end
	local movement_target = waypoints and waypoints[1] or final_target
	-- Give the native ground follower room for collision correction at each
	-- tread, while keeping the radius below the spacing to the next stair so a
	-- resident cannot skip an uphill step from the lower landing.
	local movement_reach = waypoints and 1.0 or final_reach
	local accepted = core.set_native_mob_task_target(object, movement_target, movement_reach)
	if not accepted and type(core.get_native_mob_task_status) == "function" and
			core.get_native_mob_task_status(object) == "moving" then
		-- No travel is registered for this object at this point. A native task
		-- left behind by an earlier lease otherwise rejects every new job and
		-- leaves a courier cycling through retry delays with its cargo.
		if core.set_native_mob_task_target(object, nil) then
			accepted = core.set_native_mob_task_target(object, movement_target, movement_reach)
		end
	end
	if not accepted then
		api.release(id, resident_id, job.id, token)
		return nil, "movement rejected", job
	end
	local travel = {village = id, resident = resident_id, job = job, token = token,
		object = object, waypoints = waypoints,
		waypoint_index = waypoints and 1 or nil, final_reach = final_reach}
	travel_by_object[object] = travel
	return travel
end

function api.poll_travel(travel, duration)
	if travel_by_object[travel.object] ~= travel then return "lease_lost" end
	local status = core.get_native_mob_task_status(travel.object)
	local function within_delivery_range()
		if travel.job.kind ~= "deliver" or
				(travel.waypoints and travel.waypoint_index < #travel.waypoints) then
			return false
		end
		local village = load(travel.village)
		local pos = travel.object.get_pos and travel.object:get_pos()
		local stockpile = village and village.stockpile
		if not pos or not stockpile then return false end
		if api.stockpile_target_in_range then
			return api.stockpile_target_in_range(stockpile, pos)
		end
		local dx, dy, dz = pos.x-stockpile.x, pos.y-stockpile.y, pos.z-stockpile.z
		return dx*dx + dy*dy + dz*dz <= 4
	end
	-- Delivery interacts with the stockpile from up to two nodes away. A blocked
	-- final movement leg must not strand cargo when the resident is already in
	-- that validated interaction radius.
	if status == "blocked" and within_delivery_range() then
		status = "arrived"
	end
	if status ~= "moving" and status ~= "arrived" then
		-- The caller must run failure recovery before releasing the lease.
		return status or "unloaded"
	end
	if not api.renew(travel.village, travel.resident, travel.job.id, travel.token, duration) then
		core.set_native_mob_task_target(travel.object, nil)
		travel_by_object[travel.object] = nil
		return "lease_lost"
	end
	if status == "arrived" and travel.waypoints and
			travel.waypoint_index < #travel.waypoints then
		local next_index = travel.waypoint_index + 1
		local final_waypoint = next_index == #travel.waypoints
		local next_target = travel.waypoints[next_index]
		local next_reach = final_waypoint and travel.final_reach or 1.0
		if not core.set_native_mob_task_target(travel.object, nil) or
				not core.set_native_mob_task_target(travel.object, next_target, next_reach) then
			return "blocked"
		end
		travel.waypoint_index = next_index
		core.log("action", "[fm_villagers] event=quarry_travel_waypoint village=" ..
			tostring(travel.village) .. " resident=" .. tostring(travel.resident) ..
		" job=" .. tostring(travel.job.id) .. " index=" .. tostring(next_index) ..
		" total=" .. tostring(#travel.waypoints) .. " target=" ..
		core.pos_to_string(next_target))
		return "moving"
	end
	-- Arrival is measured from the movement target, while a deposit is
	-- measured from the stockpile. A worker can stop on the far side of a
	-- valid standing node and still be outside interaction range. Approach the
	-- same node more closely before calling the delivery handler.
	local delivery_village = status == "arrived" and travel.job.kind == "deliver" and
		load(travel.village)
	if delivery_village and delivery_village.stockpile and not within_delivery_range() then
		if travel.stockpile_close_approach then return "blocked" end
		local target = travel.waypoints and travel.waypoints[travel.waypoint_index] or
			travel.job.target
		if not core.set_native_mob_task_target(travel.object, nil) or
				not core.set_native_mob_task_target(travel.object, target, 0.25) then
			return "blocked"
		end
		travel.stockpile_close_approach = true
		return "moving"
	end
	if status == "blocked" and travel.waypoints then
		core.log("action", "[fm_villagers] event=quarry_travel_blocked village=" ..
			tostring(travel.village) .. " resident=" .. tostring(travel.resident) ..
		" job=" .. tostring(travel.job.id) .. " index=" ..
		tostring(travel.waypoint_index) .. " target=" ..
		core.pos_to_string(travel.waypoints[travel.waypoint_index]))
	end
	return status
end

function api.end_travel(travel, completed)
	if travel_by_object[travel.object] ~= travel then return false, "lease lost" end
	if completed and core.get_native_mob_task_status(travel.object) ~= "arrived" then
		local village = load(travel.village)
		local pos = travel.object.get_pos and travel.object:get_pos()
		local stockpile = village and village.stockpile
		if travel.job.kind ~= "deliver" or not pos or not stockpile then
			return false, "resident has not arrived"
		end
		if api.stockpile_target_in_range and not
				api.stockpile_target_in_range(stockpile, pos) then
			return false, "resident has not arrived"
		elseif not api.stockpile_target_in_range then
			local dx, dy, dz = pos.x-stockpile.x, pos.y-stockpile.y, pos.z-stockpile.z
			if dx*dx + dy*dy + dz*dz > 4 then return false, "resident has not arrived" end
		end
	end
	core.set_native_mob_task_target(travel.object, nil)
	travel_by_object[travel.object] = nil
	if completed then
		return api.complete(travel.village, travel.resident, travel.job.id, travel.token)
	end
	return api.release(travel.village, travel.resident, travel.job.id, travel.token)
end

return {travel_by_object = travel_by_object}
end
