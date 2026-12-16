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

local function native_job_states(jobs, active, resident, resident_id, now,
		ignored_job_id)
	local occupancy, dependency_state, cargo_state
	local world_now
	if type(core.get_gametime) == "function" then
		local ok, value = pcall(core.get_gametime)
		if ok and type(value) == "number" and value == value and
				value ~= math.huge and value ~= -math.huge and value >= 0 then
			world_now = value
		end
	end
	local count = #jobs
	local function valid_array(value, predicate)
		if type(value) ~= "table" or #value ~= count then return false end
		for i = 1, count do
			if not predicate(value[i]) then return false end
		end
		return true
	end
	if type(core.native_mob_job_claim_state) == "function" then
		local ok, result = pcall(core.native_mob_job_claim_state, jobs, active,
			resident_id, resident, now, world_now, api.resident_inventory_size,
			ignored_job_id)
		if ok and type(result) == "table" then
			if valid_array(result.occupied, function(value)
					return type(value) == "boolean"
				end) then
				occupancy = result.occupied
			end
			if valid_array(result.dependencies, function(value)
					return type(value) == "table" and
						type(value.retry_ready) == "boolean" and
						type(value.dependencies_ready) == "boolean"
				end) then
				dependency_state = result.dependencies
			end
			if valid_array(result.cargo, function(value)
					return type(value) == "boolean"
				end) then
				cargo_state = result.cargo
			end
		end
	end
	if not occupancy and type(core.native_mob_job_occupancy) == "function" then
		local ok, result = pcall(core.native_mob_job_occupancy, jobs, active,
			ignored_job_id)
		if ok and valid_array(result, function(value)
				return type(value) == "boolean"
			end) then
			occupancy = result
		end
	end
	if type(core.native_mob_job_dependency_state) == "function" then
		if not dependency_state then
			local ok, result = pcall(core.native_mob_job_dependency_state,
				jobs, now, world_now)
			if ok and type(result) == "table" then dependency_state = result end
		end
	end
	if type(core.native_mob_job_cargo_state) == "function" then
		if not cargo_state then
			local ok, result = pcall(core.native_mob_job_cargo_state, jobs,
				resident, resident_id, api.resident_inventory_size)
			if ok and type(result) == "table" then cargo_state = result end
		end
	end
	return occupancy, dependency_state, cargo_state
end

local function resident_has_farming_hoe(resident, object)
	if type(api.is_farming_hoe) ~= "function" then return false end
	if object and object.get_wielded_item and
			api.is_farming_hoe(object:get_wielded_item()) then return true end
	for _, value in ipairs(resident and resident.inventory or {}) do
		if api.is_farming_hoe(value) then return true end
	end
	return false
end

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
			local site = job.kind == "plant_wheat" and
					resident.carried == job.seed_before and not resident.transfer and
					api.inspect_default_wheat_plant_site and
					api.inspect_default_wheat_plant_site(id, job.area_id, job.work_pos, job.target)
			if not site or site.actor ~= job.actor or not job.expected or
					site.soil_param2 ~= job.expected.param2 then
				return nil, "planting requires reconciliation"
			end
		end
	end
	local native_occupancy, native_dependency_state, native_cargo_state =
		native_job_states(village.jobs, active, resident, resident_id, now)
	local function is_occupied(job, index)
		if native_occupancy and type(native_occupancy[index]) == "boolean" then
			return native_occupancy[index]
		end
		for _, lease in pairs(active) do
			if (lease.target and same_position(lease.target, job.target)) or
					(job.work_pos and lease.work_pos and
						same_position(lease.work_pos, job.work_pos)) then
				return true
			end
		end
		return false
	end
	for job_index, job in ipairs(village.jobs) do
		local occupied = is_occupied(job, job_index)
		local dependency_state = native_dependency_state and native_dependency_state[job_index]
		local retry_ready = type(dependency_state) == "table" and
			type(dependency_state.retry_ready) == "boolean" and
			dependency_state.retry_ready
		if type(dependency_state) ~= "table" or
				type(dependency_state.retry_ready) ~= "boolean" then
			retry_ready = not api.job_dependency_retry_ready or
				api.job_dependency_retry_ready(job, now)
		end
		local dependencies_ready = type(dependency_state) == "table" and
			type(dependency_state.dependencies_ready) == "boolean" and
			dependency_state.dependencies_ready
		if type(dependency_state) ~= "table" or
				type(dependency_state.dependencies_ready) ~= "boolean" then
			dependencies_ready = not api.job_dependencies_satisfied or
				api.job_dependencies_satisfied(job)
		end
		local cargo_ready = native_cargo_state and native_cargo_state[job_index]
		if type(cargo_ready) ~= "boolean" then
			cargo_ready = cargo_available_for_job(job, resident, resident_id, village)
		end
		local tool_ready = job.kind ~= "prepare_soil" or
			resident_has_farming_hoe(resident, object)
		local resident_ready = (not job.resident or job.resident == resident_id) and
			(not job.assigned_resident or job.assigned_resident == resident_id)
		local bootstrap_ready = not village.bootstrap_stockpile_pending or
			(job.kind == "build" and job.managed_adapter == "bootstrap_stockpile" and
				resident_id == (village.bootstrap_stockpile_resident or "resident_1"))
		local eligible_job, eligibility_reason = true, nil
		if eligible then eligible_job, eligibility_reason = eligible(job) end
		local available = retry_ready and dependencies_ready and cargo_ready and tool_ready and
			resident_ready and bootstrap_ready and eligible_job and
			not active[job.id] and not occupied
		if not available and #unavailable < 4 then
			local reason = not retry_ready and "retry delay" or
				not dependencies_ready and "prerequisite pending" or
				not cargo_ready and "cargo mismatch" or
				not tool_ready and "required farming hoe unavailable" or
				not resident_ready and "assigned to another resident" or
				not bootstrap_ready and "waiting for first resident to place stockpile" or
				not eligible_job and (eligibility_reason or "job requirements") or
				(active[job.id] or occupied) and "already claimed" or "unavailable"
			unavailable[#unavailable + 1] = tostring(job.id) .. ":" .. reason
		end
		local gather_dig_time
		if available and job.kind == "gather" and object and api.can_worker_gather then
			local can_gather
			can_gather, gather_dig_time = api.can_worker_gather(job, object, id,
				resident_id, resident)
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
		if not route_costs then
			-- Route scoring is advisory. Do not leave an idle resident waiting for
			-- an async query: changing jobs can change the candidate set each tick,
			-- cancelling the previous query and keeping this one pending forever.
			-- The actual travel path is still validated when the selected job starts.
			route_costs = {}
		end
	else
		cancel_route_queries_for_owner(route_owner_id(object))
	end
	-- Reachable work can never be starved by a known-unreachable job. Unknown
	-- routes still follow normal urgency so ranking does not become a blacklist.
	local inherited = api.inherited_job_priorities and
		api.inherited_job_priorities(village) or {}
	local cargo_has_work = false
	local has_cargo = resident.transfer or (resident.carried and resident.carried ~= "")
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
	local function route_tier(candidate)
		if candidate.route_index and route_costs then
			local cost = route_costs[candidate.route_index]
			if cost == -1 then return 2 end
		end
		return 0
	end
	-- Capture immutable claim descriptors after the ordered Lua eligibility
	-- callbacks. Native code owns distance and bounded route-probe preparation;
	-- Lua still owns durability and the lease commit below.
	if type(core.native_mob_plan_claim) == "function" then
		local ok, plan = pcall(core.native_mob_plan_claim, candidates, resident,
			inherited, origin, route_aware == true)
		if ok and type(plan) == "table" and type(plan.candidates) == "table" and
				type(plan.route_targets) == "table" and #plan.candidates == #candidates and
				#plan.route_targets <= 4 then
			candidates, route_candidates = plan.candidates, plan.route_targets
		end
	end
	local native_selected = false
	if type(core.native_mob_rank_claim) == "function" then
		local ok, index = pcall(core.native_mob_rank_claim, candidates, route_costs,
			inherited, resident, has_cargo)
		if ok and (index == nil or (type(index) == "number" and
				candidates[index] and candidates[index].available)) then
			best = index and candidates[index].job or nil
			native_selected = true
		end
	elseif type(core.native_mob_select_job) == "function" then
		local ok, index = pcall(core.native_mob_select_job, candidates, route_costs,
			inherited, resident, has_cargo)
		if ok and (index == nil or (type(index) == "number" and
				candidates[index] and candidates[index].available)) then
			best = index and candidates[index].job or nil
			native_selected = true
		end
	end
	local best_route_tier
	if not native_selected then
	if has_cargo then
		for _, candidate in ipairs(candidates) do
			if candidate.available and candidate.job.kind ~= "deliver" then
				cargo_has_work = true
				break
			end
		end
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
	local token, lease_error
	if api._native_acquire_lease then
		token,lease_error = api._native_acquire_lease(id,active,resident_id,best.id,
			duration,best.target,best.work_pos,now)
	end
	if lease_error then return nil,"native lease admission failed: "..tostring(lease_error) end
	if not token then
		next_lease = next_lease + 1
		token = next_lease
	else
		next_lease = math.max(next_lease+1,token)
	end
	active[best.id] = {resident = resident_id, target = copy(best.target),
		work_pos = copy(best.work_pos), expires = now + duration, token = token}
	return copy(best), token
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
	local native_occupancy, native_dependency_state, native_cargo_state =
		native_job_states(village.jobs, active, resident, travel.resident, now,
			travel.job.id)
	local fallback_targets, fallback_work_positions
	local function fallback_occupied(job)
		if not fallback_targets then
			fallback_targets, fallback_work_positions = {}, {}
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
			for job_id, lease in pairs(active) do
				if job_id ~= travel.job.id then
					mark_position(fallback_targets, lease.target)
					mark_position(fallback_work_positions, lease.work_pos)
				end
			end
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
		return has_position(fallback_targets, job.target) or
			has_position(fallback_work_positions, job.work_pos)
	end
	for job_index, job in ipairs(village.jobs) do
		local occupied
		if native_occupancy then
			occupied = native_occupancy[job_index]
		else
			occupied = fallback_occupied(job)
		end
		local dependency_state = native_dependency_state and native_dependency_state[job_index]
		local retry_ready = type(dependency_state) == "table" and
			type(dependency_state.retry_ready) == "boolean" and dependency_state.retry_ready
		if type(dependency_state) ~= "table" or
				type(dependency_state.retry_ready) ~= "boolean" then
			retry_ready = not api.job_dependency_retry_ready or
				api.job_dependency_retry_ready(job, now)
		end
		local dependencies_ready = type(dependency_state) == "table" and
			type(dependency_state.dependencies_ready) == "boolean" and
			dependency_state.dependencies_ready
		if type(dependency_state) ~= "table" or
				type(dependency_state.dependencies_ready) ~= "boolean" then
			dependencies_ready = not api.job_dependencies_satisfied or
				api.job_dependencies_satisfied(job)
		end
		local cargo_ready = native_cargo_state and native_cargo_state[job_index]
		if type(cargo_ready) ~= "boolean" then
			cargo_ready = cargo_available_for_job(job, resident, travel.resident, village)
		end
		local tool_ready = job.kind ~= "prepare_soil" or
			resident_has_farming_hoe(resident, travel.object)
		local available = retry_ready and dependencies_ready and
				job.id ~= travel.job.id and not active[job.id] and
				not occupied and
				cargo_ready and tool_ready and
				(not job.resident or job.resident == travel.resident) and
				(not eligible or eligible(job)) and (inherited[job.id] or job.priority) >= minimum_priority
		if available and job.target then
			candidates[#candidates + 1] = {job=job,
				priority=inherited[job.id] or job.priority,
				preferred=job.role == resident.role}
		end
	end
	local candidate_order
	if type(core.native_mob_preempt_candidates) == "function" then
		local ok, result = pcall(core.native_mob_preempt_candidates, candidates, origin)
		if ok and type(result) == "table" then
			local valid = true
			local seen = {}
			for i = 1, #result do
				local index = result[i]
				if i > 4 or type(index) ~= "number" or index % 1 ~= 0 or
						not candidates[index] or seen[index] then
					valid = false
					break
				end
				seen[index] = true
			end
			if valid then candidate_order = result end
		end
	end
	if not candidate_order then
		local in_range = {}
		for _, candidate in ipairs(candidates) do
			local target = candidate.job.target
			local dx, dy, dz = target.x - origin.x, target.y - origin.y,
				target.z - origin.z
			candidate.distance = dx * dx + dy * dy + dz * dz
			if candidate.distance <= 32 * 32 then
				in_range[#in_range + 1] = candidate
			end
		end
		candidates = in_range
		table.sort(candidates, function(left, right)
			if left.priority ~= right.priority then return left.priority > right.priority end
			if left.distance ~= right.distance then return left.distance < right.distance end
			if left.preferred ~= right.preferred then return left.preferred end
			return left.job.id < right.job.id
		end)
		candidate_order = {}
		for i = 1, math.min(4, #candidates) do candidate_order[i] = i end
	end
	local route_candidates = {}
	if type(core.native_mob_ground_path_costs) == "function" or
			type(core.native_mob_has_ground_path) == "function" then
		for index = 1, #candidate_order do
			local entry = candidates[candidate_order[index]]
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
