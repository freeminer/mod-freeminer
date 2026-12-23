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
local cancel_route_queries_for_owner = deps.cancel_route_queries_for_owner

local function native_job_states(jobs, active, resident, resident_id, now,
		ignored_job_id, village, object)
	local world_now
	if type(core.get_gametime) == "function" then
		local ok, value = pcall(core.get_gametime)
		if ok and type(value) == "number" and value == value and
				value ~= math.huge and value ~= -math.huge and value >= 0 then
			world_now = value
		end
	end
	local count = #jobs
	local hoe_api_available = type(api.is_farming_hoe) == "function"
	local wielded_hoe = false
	local function valid_array(value, predicate)
		if type(value) ~= "table" or #value ~= count then return false end
		for i = 1, count do
			if not predicate(value[i]) then return false end
		end
		return true
	end
	if type(core.native_mob_job_claim_state) ~= "function" then
		return nil, nil, nil, nil, nil, nil, false,
			"native job claim state unavailable"
	end
	local ok, result = pcall(core.native_mob_job_claim_state, jobs, active,
		resident_id, resident, now, world_now, api.resident_inventory_size,
		ignored_job_id, village, hoe_api_available)
	if not ok or type(result) ~= "table" or
			not valid_array(result.occupied, function(value)
				return type(value) == "boolean"
			end) or
			not valid_array(result.dependencies, function(value)
				return type(value) == "table" and
					type(value.retry_ready) == "boolean" and
					type(value.dependencies_ready) == "boolean"
			end) or
			not valid_array(result.cargo, function(value)
				return type(value) == "boolean"
			end) or
			not valid_array(result.resident, function(value)
				return type(value) == "boolean"
			end) or
			not valid_array(result.bootstrap, function(value)
				return type(value) == "boolean"
			end) or
			not valid_array(result.tool, function(value)
				return type(value) == "boolean"
			end) then
		return nil, nil, nil, nil, nil, nil, false,
			"native job claim state failed"
	end
	if result.needs_hoe == true and hoe_api_available and object and
			type(object.get_wielded_item) == "function" then
		wielded_hoe = api.is_farming_hoe(object:get_wielded_item()) == true
	end
	return result.occupied, result.dependencies, result.cargo, result.resident,
		result.bootstrap, result.tool, wielded_hoe, nil, result
end

function api.claim(id, resident_id, duration, eligible, origin, route_aware, object,
		neural_job_brain)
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
	local route_candidates = {}
	local candidates, unavailable
	local resident = village.residents[resident_id]
	local carried = resident.carried or ""
	if not resident.transfer and carried ~= "" then
		if type(core.native_mob_delivery_handoffs) ~= "function" then
			return nil, "native delivery handoff selector unavailable"
		end
		local ok, handoffs = pcall(core.native_mob_delivery_handoffs,
			village.jobs, resident_id, carried)
		if not ok or type(handoffs) ~= "table" then
			return nil, "native delivery handoff selection failed"
		end
		for _, handoff in ipairs(handoffs) do
			if type(handoff) == "table" and
					api.queue_delivery(id, resident_id, handoff.actor,
						handoff.source_job_id) then
				village = load(id)
				resident = village and village.residents[resident_id]
				if not resident then
					return nil, "village disappeared after delivery recovery"
				end
				break
			end
		end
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
	local _, _, _, _, _, _, native_wielded_hoe, native_state_error, native_state =
		native_job_states(village.jobs, active, resident, resident_id, now, nil, village,
			object)
	if native_state_error then return nil, native_state_error end
	-- Native claim state validates structural dependencies and cargo, but not
	-- the native retry context. Eligibility must consult the retry deadline;
	-- otherwise three immediate handler/route failures retire a job that was
	-- only temporarily blocked (for example by a short-lived protection flag).
	local claim_eligible = type(eligible) == "function" and function(job)
		return eligible(job)
	end or nil
	local availability_ok, claim_candidates, unavailable_or_error = pcall(
		core.native_mob_job_claim_candidates, village.jobs, native_state,
		claim_eligible, cargo_available_for_job, api.can_worker_gather,
		resident_id, id, resident, village, object, native_wielded_hoe)
	if not availability_ok or type(claim_candidates) ~= "table" or
			#claim_candidates ~= #village.jobs or
			type(unavailable_or_error) ~= "table" or #unavailable_or_error > 4 then
		return nil, type(unavailable_or_error) == "string" and unavailable_or_error or
			"native job claim candidates failed"
	end
	candidates, unavailable = claim_candidates, unavailable_or_error
	local neural_job_category
	local neural_brain_type = type(neural_job_brain)
	if (neural_brain_type == "table" or neural_brain_type == "userdata") and
			type(core.native_village_brain_job_category) == "function" then
		local ok, selected, proposed, has_model, committed = pcall(
			core.native_village_brain_job_category, neural_job_brain, candidates,
			object, 0)
		if ok and has_model then
			neural_job_category = selected
			if proposed ~= nil then
				core.log("action", "[freeminer_villagers] event=brain_job_category village=" ..
					tostring(id) .. " resident=" .. tostring(resident_id) ..
					" selected=" .. tostring(selected) .. " proposed=" ..
					tostring(proposed) .. " committed=" .. tostring(committed == true))
			end
		end
	end
	local inherited = api.inherited_job_priorities and
		api.inherited_job_priorities(village) or {}
	-- Native code batches per-job state, callback results, route preparation,
	-- and ranking. Lua still owns route service, persistence, and lease admission.
	if type(core.native_mob_plan_claim) ~= "function" or
			type(core.native_mob_rank_claim) ~= "function" then
		return nil, "native claim planner unavailable"
	end
	local plan_ok, plan, plan_error = pcall(core.native_mob_plan_claim, candidates, resident,
		inherited, origin, route_aware == true and
			(type(core.native_mob_ground_path_costs) == "function" or
				type(core.native_mob_has_ground_path) == "function"))
	if not plan_ok or type(plan) ~= "table" or type(plan.candidates) ~= "table" or
			type(plan.route_targets) ~= "table" or #plan.candidates ~= #candidates or
			#plan.route_targets > 4 then
		return nil, "native claim planning failed: " ..
			tostring(plan_error or plan or "invalid result")
	end
	candidates, route_candidates = plan.candidates, plan.route_targets
	local route_costs
	if #route_candidates > 1 then
		route_costs = cached_ground_route_costs(origin, route_candidates, object)
		if not route_costs then
			-- Route scoring is advisory. Travel validates the selected job again.
			route_costs = {}
		end
	else
		cancel_route_queries_for_owner(object)
	end
	local has_cargo = resident.transfer or (resident.carried and resident.carried ~= "")
	local rank_ok, index = pcall(core.native_mob_rank_claim, candidates, route_costs,
		inherited, resident, has_cargo, neural_job_category)
	if not rank_ok or (index ~= nil and (type(index) ~= "number" or
			index % 1 ~= 0 or not candidates[index] or
			candidates[index].available ~= true)) then
		return nil, "native claim ranking failed"
	end
	best = index and candidates[index].job or nil
	if not best then
		return nil, "no available job [" .. table.concat(unavailable, ",") .. "]"
	end
	if best.kind == "gather" and best.managed_adapter == "stuck_path_cut" and
			not best.resident then
		best.resident = resident_id
		if not save(village) then
			best.resident = nil
			return nil, "could not assign stuck-path clearance"
		end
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
	if type(core.native_mob_job_index) ~= "function" then
		return false, "native preemption job index unavailable"
	end
	local index_ok, current_job_index = pcall(core.native_mob_job_index,
		village.jobs, travel.job.id)
	if not index_ok or (current_job_index ~= nil and
			(type(current_job_index) ~= "number" or current_job_index % 1 ~= 0 or
			current_job_index < 1 or current_job_index > #village.jobs)) then
		return false, "native preemption job index failed"
	end
	local current_job = current_job_index and village.jobs[current_job_index]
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
	local _, _, _, _, _, _, native_wielded_hoe, native_state_error, native_state =
		native_job_states(village.jobs, active, resident, travel.resident, now,
			travel.job.id, village, travel.object)
	if native_state_error then return false, native_state_error end
	if type(core.native_mob_preempt_job_candidates) ~= "function" or
			type(core.native_mob_preempt_candidates) ~= "function" then
		return false, "native preemption planner unavailable"
	end
	local candidate_ok, candidates, candidate_error = pcall(
		core.native_mob_preempt_job_candidates, village.jobs, native_state,
		eligible, cargo_available_for_job, travel.job.id, travel.resident, resident,
		inherited, minimum_priority, village, native_wielded_hoe)
	if not candidate_ok or type(candidates) ~= "table" or #candidates > 512 then
		return false, type(candidate_error) == "string" and candidate_error or
			"native preemption candidate selection failed"
	end
	local order_ok, candidate_order, order_error = pcall(
		core.native_mob_preempt_candidates, candidates, origin)
	if not order_ok or type(candidate_order) ~= "table" or #candidate_order > 4 then
		return false, type(order_error) == "string" and order_error or
			"native preemption ranking failed"
	end
	local seen = {}
	for i = 1, #candidate_order do
		local index = candidate_order[i]
		if type(index) ~= "number" or index % 1 ~= 0 or index < 1 or
				index > #candidates or seen[index] then
			return false, "malformed native preemption ranking"
		end
		seen[index] = true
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
		cancel_route_queries_for_owner(travel.object)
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
