-- Route-aware candidate selection and task lease admission.
return function(deps)
local api = deps.api
local cargo_available_for_job = deps.cargo_available_for_job
local copy = deps.copy
local expire = deps.expire
local job_preempt_priority_delta = deps.job_preempt_priority_delta
local load = deps.load
local position = deps.position
local save = deps.save
local same_position = deps.same_position
local cached_ground_route_costs = deps.cached_ground_route_costs
local next_lease = 0
local route_owner_id = deps.route_owner_id
local cancel_route_queries_for_owner = deps.cancel_route_queries_for_owner

function api.claim(id, resident_id, duration, eligible, origin, route_aware, object)
	local village, err = load(id)
	if not village then return nil, err end
	origin = position(origin, true)
	if not village.residents[resident_id] then return nil, "unknown resident" end
	if api.repair_job_dependencies then
		local repaired, repair_error = api.repair_job_dependencies(village)
		if not repaired then return nil, repair_error end
	end
	if type(duration) ~= "number" or duration ~= duration or duration < 1 or duration > 300 then
		return nil, "invalid lease duration"
	end
	local active, now = expire(id)
	if api.recover_unleased_job_assignments then
		local recovered, recovery_error = api.recover_unleased_job_assignments(village, active)
		if not recovered then return nil, recovery_error end
	end
	for _, lease in pairs(active) do
		if lease.resident == resident_id then return nil, "resident already has a job" end
	end
	local best
	local best_distance
	local best_reachable
	local best_route_length
	local best_gather_dig_time
	local path_checks = 0
	local route_candidates = {}
	local candidates = {}
	local unavailable = {}
	local resident = village.residents[resident_id]
	local carried = resident.carried or ""
	if not resident.transfer and carried ~= "" then
		local handoff_recovered = false
		for _, job in ipairs(village.jobs) do
			if job.kind == "deliver" and job.resident == resident_id and
					not job.source_job_id then
				for _, producer in ipairs(village.jobs) do
					local output = producer.kind == "process" and producer.processed or
						producer.kind == "cook" and producer.phase == "to_stock" and
						producer.output
					if output == carried and producer.resident == resident_id and
							not producer.delivery_complete and producer.actor == job.actor then
						local linked = api.queue_delivery(id, resident_id,
							producer.actor, producer.id)
						if linked then
							village = load(id)
							resident = village and village.residents[resident_id]
							if not resident then
								return nil, "village disappeared after delivery recovery"
							end
							handoff_recovered = true
						end
						break
					end
				end
			end
			if handoff_recovered then break end
		end
	end
	local function priority(job)
		return job.priority
	end
	for _, job in ipairs(village.jobs) do
		if (job.kind == "plant_wheat" or job.kind == "plant_crop") and
				job.plant_phase == "prepared" and
				job.resident == resident_id then
			return nil, "planting requires reconciliation"
		end
	end
	for _, job in ipairs(village.jobs) do
		local occupied = false
		for _, lease in pairs(active) do
			if (lease.target and same_position(lease.target, job.target)) or
					(job.work_pos and lease.work_pos and same_position(lease.work_pos, job.work_pos)) then
				occupied = true; break
			end
		end
		local retry_ready = not api.job_dependency_retry_ready or
			api.job_dependency_retry_ready(job, now)
		local dependencies_ready = not api.job_dependencies_satisfied or
			api.job_dependencies_satisfied(job)
		local cargo_ready = cargo_available_for_job(job, resident, resident_id, village)
		local resident_ready = not job.resident or job.resident == resident_id
		local eligible_job, eligibility_reason = true, nil
		if eligible then eligible_job, eligibility_reason = eligible(job) end
		local available = retry_ready and dependencies_ready and cargo_ready and
			resident_ready and eligible_job and not active[job.id] and not occupied
		if not available and #unavailable < 4 then
			local reason = not retry_ready and "retry delay" or
				not dependencies_ready and "prerequisite pending" or
				not cargo_ready and "cargo mismatch" or
				not resident_ready and "assigned to another resident" or
				not eligible_job and (eligibility_reason or "job requirements") or
				(active[job.id] or occupied) and "already claimed" or "unavailable"
			unavailable[#unavailable + 1] = tostring(job.id) .. ":" .. reason
		end
		local gather_dig_time
		if available and job.kind == "gather" and object and api.can_worker_gather then
			local can_gather
			can_gather, gather_dig_time = api.can_worker_gather(job, object, id, resident_id)
			available = can_gather == true
			if type(gather_dig_time) ~= "number" or gather_dig_time < 0 or
					gather_dig_time ~= gather_dig_time then
				gather_dig_time = nil
			end
		end
		local distance
		local route_index
		if available and origin then
			local dx, dy, dz = job.target.x - origin.x, job.target.y - origin.y,
				job.target.z - origin.z
			distance = dx * dx + dy * dy + dz * dz
			if route_aware and distance <= 32 * 32 and path_checks < 4 and
					(type(core.native_mob_ground_path_costs) == "function" or
						type(core.native_mob_has_ground_path) == "function") then
				path_checks = path_checks + 1
				route_candidates[#route_candidates + 1] = job.target
				route_index = path_checks
			end
		end
		candidates[#candidates + 1] = {job=job, available=available,
			distance=distance, gather_dig_time=gather_dig_time,
			route_index=route_index}
	end
	local route_costs
	if #route_candidates > 1 then
		route_costs = cached_ground_route_costs(origin, route_candidates, object)
		if not route_costs then return nil, "route_pending" end
	else
		cancel_route_queries_for_owner(route_owner_id(object))
	end
	-- Reachable work can never be starved by a known-unreachable job. Unknown
	-- routes still follow normal urgency so ranking does not become a blacklist.
	local inherited = api.inherited_job_priorities and
		api.inherited_job_priorities(village) or {}
	local cargo_has_work = false
	if resident.transfer or (resident.carried and resident.carried ~= "") then
		for _, candidate in ipairs(candidates) do
			if candidate.available and candidate.job.kind ~= "deliver" then
				cargo_has_work = true
				break
			end
		end
	end
	local function ranked_priority(job)
		local value = inherited[job.id] or priority(job)
		-- A delivery should unblock its producer, but must not take cargo away
		-- from a reachable build, planting, cooking, or harvest continuation.
		if job.kind == "deliver" and
				(resident.transfer or (resident.carried and resident.carried ~= "")) and
				not cargo_has_work then
			value = math.max(value, job.priority + 50)
		end
		return value
	end
	local has_reachable = false
	for _, candidate in ipairs(candidates) do
		if candidate.available and candidate.route_index and route_costs then
			local cost = route_costs[candidate.route_index]
			if type(cost) == "number" and cost >= 0 and cost <= 4096 and
					cost % 1 == 0 then
				has_reachable = true
				break
			end
		end
	end
	local function route_tier(candidate)
		if candidate.route_index and route_costs then
			local cost = route_costs[candidate.route_index]
			if cost == -1 then return 2 end
		end
		return 0
	end
	local native_selected = false
	if type(core.native_mob_select_job) == "function" then
		for _, candidate in ipairs(candidates) do
			if candidate.available then
				local job = candidate.job
				local cost = candidate.route_index and route_costs and
					route_costs[candidate.route_index]
				candidate.rank_priority = ranked_priority(job)
				candidate.rank_id = job.id
				candidate.rank_tier = has_reachable and route_tier(candidate) or 0
				candidate.rank_reachable = type(cost) == "number" and cost >= 0
				candidate.rank_route = type(cost) == "number" and cost % 1 == 0 and
					cost >= 0 and cost <= 4096 and cost or nil
				candidate.rank_preferred = job.role == resident.role
			end
		end
		local ok, index = pcall(core.native_mob_select_job, candidates)
		if ok and (index == nil or (type(index) == "number" and
				candidates[index] and candidates[index].available)) then
			best = index and candidates[index].job or nil
			native_selected = true
		end
	end
	local best_route_tier
	if not native_selected then
	for _, candidate in ipairs(candidates) do
		local job, distance, gather_dig_time = candidate.job, candidate.distance,
			candidate.gather_dig_time
		local route_length = candidate.route_index and route_costs and
			route_costs[candidate.route_index]
		local reachable = type(route_length) == "number" and route_length >= 0 or nil
		if type(route_length) ~= "number" or route_length % 1 ~= 0 or
				route_length < 0 or route_length > 4096 then
			route_length = nil
		end
		local preferred = job.role == village.residents[resident_id].role
		local best_preferred = best and best.role == village.residents[resident_id].role
		local gather_tool_better = gather_dig_time and best_gather_dig_time and
			gather_dig_time < best_gather_dig_time
		local gather_tool_equal = not (gather_dig_time and best_gather_dig_time) or
			gather_dig_time == best_gather_dig_time
		local job_priority = ranked_priority(job)
		local best_priority = best and ranked_priority(best)
		local route_length_better = reachable == true and best_reachable == true and
			route_length and (not best_route_length or route_length < best_route_length)
		local route_lengths_equal = route_length == best_route_length
		local candidate_tier = has_reachable and route_tier(candidate) or 0
		local better_route_tier = not best or
			(best_route_tier ~= nil and candidate_tier < best_route_tier)
		local same_route_tier = best and candidate_tier == best_route_tier
		if candidate.available and (better_route_tier or (same_route_tier and
			(job_priority > best_priority or
			(job_priority == best_priority and reachable == true and best_reachable ~= true) or
			(job_priority == best_priority and route_length_better) or
			(job_priority == best_priority and reachable == best_reachable and
				route_lengths_equal and distance and best_distance and
				distance < best_distance) or
			(job_priority == best_priority and reachable == best_reachable and
				route_lengths_equal and distance == best_distance and
				gather_tool_better) or
			(job_priority == best_priority and reachable == best_reachable and
				route_lengths_equal and
				distance == best_distance and gather_tool_equal and
				preferred and not best_preferred) or
			(job_priority == best_priority and reachable == best_reachable and
				route_lengths_equal and
				distance == best_distance and gather_tool_equal and
				preferred == best_preferred and
				job.id < best.id)))) then
			best = job
			best_distance = distance
			best_reachable = reachable
			best_route_length = route_length
			best_gather_dig_time = gather_dig_time
			best_route_tier = candidate_tier
		end
	end
	end
	if not best then
		return nil, "no available job [" .. table.concat(unavailable, ",") .. "]"
	end
	if best.kind == "gather" and best.harvest_phase == "harvested" and
			not best.harvest_resident and not best.resident then
		best.resident = resident_id
		if not save(village) then
			best.resident = nil
			return nil, "could not assign harvested drop recovery"
		end
	end
	local carried = resident.carried or ""
	if carried ~= "" and best.kind == "deliver" then
		for _, pending in ipairs(village.jobs) do
			if (pending.kind == "replant" or pending.kind == "plant_crop" or
					pending.kind == "plant_wheat") and pending.returning_seed and
					pending.resident == resident_id and pending.return_item == carried then
				if best.actor ~= pending.actor or
						(pending.return_delivery_id and pending.return_delivery_id ~= best.id) or
						(best.returning_seed_job and best.returning_seed_job ~= pending.id) then
					return nil, "return delivery ownership conflict"
				end
				if pending.return_delivery_id ~= best.id or
						best.returning_seed_job ~= pending.id then
					local previous_delivery_id = pending.return_delivery_id
					local previous_planting_job = best.returning_seed_job
					pending.return_delivery_id = best.id
					best.returning_seed_job = pending.id
					if not save(village) then
						pending.return_delivery_id = previous_delivery_id
						best.returning_seed_job = previous_planting_job
						return nil, "could not migrate seed return delivery"
					end
				end
				break
			end
		end
	end
	next_lease = next_lease + 1
	active[best.id] = {resident = resident_id, target = copy(best.target),
		work_pos = copy(best.work_pos), expires = now + duration, token = next_lease}
	return copy(best), next_lease
end

function api.should_preempt(travel, eligible)
	if type(travel) ~= "table" or type(travel.village) ~= "string" or
			type(travel.resident) ~= "string" or type(travel.job) ~= "table" or
			type(travel.job.id) ~= "number" or type(travel.job.priority) ~= "number" then
		return false
	end
	local village = load(travel.village)
	local resident = village and village.residents[travel.resident]
	if not resident or resident.transfer or (resident.carried and resident.carried ~= "") then
		return false
	end
	local active, now = expire(travel.village)
	local lease = active[travel.job.id]
	if not lease or lease.resident ~= travel.resident or lease.token ~= travel.token then
		return false
	end
	local current_job
	for _, job in ipairs(village.jobs) do
		if job.id == travel.job.id then
			current_job = job
			break
		end
	end
	if not current_job then return true end
	if (current_job.plant_phase and current_job.plant_phase ~= "") or
			(current_job.harvest_phase and current_job.harvest_phase ~= "") then
		return false
	end
	if not current_job.target or not same_position(current_job.target, travel.job.target) or
			(current_job.work_pos and (not travel.job.work_pos or
					not same_position(current_job.work_pos, travel.job.work_pos))) or
			(not current_job.work_pos and travel.job.work_pos) then
		return true, "stale_target"
	end
	local inherited = api.inherited_job_priorities and
		api.inherited_job_priorities(village) or {}
	local minimum_priority = (inherited[current_job.id] or current_job.priority) +
		job_preempt_priority_delta
	if not travel.object or not travel.object.get_pos then return false end
	local origin = travel.object:get_pos()
	if not origin then return false end
	local candidates = {}
	local occupied_targets, occupied_work_positions = {}, {}
	local function mark_position(index, pos)
		if type(pos) ~= "table" then return end
		local x, y, z = pos.x, pos.y, pos.z
		if type(x) ~= "number" or x ~= x or x == math.huge or x == -math.huge or
				type(y) ~= "number" or y ~= y or y == math.huge or y == -math.huge or
				type(z) ~= "number" or z ~= z or z == math.huge or z == -math.huge then
			return
		end
		local by_y = index[x]
		if not by_y then by_y = {}; index[x] = by_y end
		local by_z = by_y[y]
		if not by_z then by_z = {}; by_y[y] = by_z end
		by_z[z] = true
	end
	local function has_position(index, pos)
		if type(pos) ~= "table" then return false end
		local x, y, z = pos.x, pos.y, pos.z
		if type(x) ~= "number" or x ~= x or x == math.huge or x == -math.huge or
				type(y) ~= "number" or y ~= y or y == math.huge or y == -math.huge or
				type(z) ~= "number" or z ~= z or z == math.huge or z == -math.huge then
			return false
		end
		local by_y = index[x]
		local by_z = by_y and by_y[y]
		return by_z ~= nil and by_z[z] == true
	end
	for job_id, lease in pairs(active) do
		if job_id ~= travel.job.id then
			mark_position(occupied_targets, lease.target)
			mark_position(occupied_work_positions, lease.work_pos)
		end
	end
	for _, job in ipairs(village.jobs) do
		local occupied = has_position(occupied_targets, job.target) or
			has_position(occupied_work_positions, job.work_pos)
		local available = (not api.job_dependency_retry_ready or
				api.job_dependency_retry_ready(job, now)) and
			(not api.job_dependencies_satisfied or
				api.job_dependencies_satisfied(job)) and job.id ~= travel.job.id and not active[job.id] and
				not occupied and
				cargo_available_for_job(job, resident, travel.resident, village) and
				(not job.resident or job.resident == travel.resident) and
				(not eligible or eligible(job)) and (inherited[job.id] or job.priority) >= minimum_priority
		local distance
		if available and job.target then
			local dx, dy, dz = job.target.x - origin.x, job.target.y - origin.y,
				job.target.z - origin.z
			distance = dx * dx + dy * dy + dz * dz
			if distance > 32 * 32 then distance = nil end
		end
		if available and distance then
			local entry = {job=job, distance=distance,
				priority=inherited[job.id] or job.priority,
				preferred=job.role == resident.role}
			local index = 1
			while index <= #candidates do
				local current = candidates[index]
				if entry.priority > current.priority or
						(entry.priority == current.priority and
							(entry.distance < current.distance or
							(entry.distance == current.distance and entry.preferred and
								not current.preferred) or
							(entry.distance == current.distance and
								entry.preferred == current.preferred and
								entry.job.id < current.job.id))) then
					break
				end
				index = index + 1
			end
			if index <= 4 then
				table.insert(candidates, index, entry)
				if #candidates > 4 then candidates[5] = nil end
			end
		end
	end
	local route_candidates = {}
	if type(core.native_mob_ground_path_costs) == "function" or
			type(core.native_mob_has_ground_path) == "function" then
		for index = 1, #candidates do
			local entry = candidates[index]
			entry.route_index = index
			route_candidates[index] = entry.job.target
		end
	end
	if #route_candidates == 0 then
		cancel_route_queries_for_owner(route_owner_id(travel.object))
		return false
	end
	local route_costs = cached_ground_route_costs(origin, route_candidates, travel.object)
	if not route_costs then return false, "route_pending" end
	for index = 1, #route_candidates do
		local route_length = route_costs[index]
		local reachable = type(route_length) == "number" and route_length >= 0 and
			route_length <= 4096 and route_length % 1 == 0
		if reachable then return true end
	end
	return false
end

end
