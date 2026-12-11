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
local travel_check_elapsed = 0
core.register_globalstep(function(dtime)
	travel_check_elapsed = travel_check_elapsed + dtime
	if travel_check_elapsed < 1 then return end
	travel_check_elapsed = 0
	for object, travel in pairs(travel_by_object) do
		local active = expire(travel.village)
		local lease = active[travel.job.id]
		if not lease or lease.token ~= travel.token then
			core.set_native_mob_task_target(object, nil)
			travel_by_object[object] = nil
		end
	end
end)
function api.start_travel(id, resident_id, object, duration, reach, eligible)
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
				local standing = api.find_standing(village.stockpile, queued.actor)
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
			object.get_pos and object:get_pos() or nil, true, object)
	if not job then return nil, token end
	local stock_kind = job.kind == "deliver" or job.kind == "process" or
		job.kind == "cook" or job.kind == "return_fuel" or job.kind == "build" or
		job.kind == "fetch_tool" or job.kind == "fetch_wheat_seed" or
		job.kind == "fetch_crop_seed"
	local saved_build_stock_target = job.kind == "build" and not job.build_item and
			job.stock_target and same_position(job.target, job.stock_target)
	if village and api.find_standing and stock_kind and
			(same_position(job.target, village.stockpile) or saved_build_stock_target) then
		local standing = api.find_standing(village.stockpile, job.actor or village.setup_actor or "")
		if not standing then
			api.release(id, resident_id, job.id, token)
			return nil, "stockpile inaccessible", job
		end
		job.target, job.reach, job.stock_target = position(standing), 1, copy(standing)
		for _, queued in ipairs(village.jobs) do
			if queued.id == job.id then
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
				break
			end
		end
		local lease = expire(id)[job.id]
		if lease then lease.target = copy(job.target) end
	end
	if not core.set_native_mob_task_target(object, job.target, job.reach or reach or 1) then
		api.release(id, resident_id, job.id, token)
		return nil, "movement rejected", job
	end
	local travel = {village = id, resident = resident_id, job = job, token = token, object = object}
	travel_by_object[object] = travel
	return travel
end

function api.poll_travel(travel, duration)
	if travel_by_object[travel.object] ~= travel then return "lease_lost" end
	local status = core.get_native_mob_task_status(travel.object)
	if status ~= "moving" and status ~= "arrived" then
		-- The caller must run failure recovery before releasing the lease.
		return status or "unloaded"
	end
	if not api.renew(travel.village, travel.resident, travel.job.id, travel.token, duration) then
		core.set_native_mob_task_target(travel.object, nil)
		travel_by_object[travel.object] = nil
		return "lease_lost"
	end
	return status
end

function api.end_travel(travel, completed)
	if travel_by_object[travel.object] ~= travel then return false, "lease lost" end
	if completed and core.get_native_mob_task_status(travel.object) ~= "arrived" then
		return false, "resident has not arrived"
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
