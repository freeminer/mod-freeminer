-- Execute one villager worker's leased travel and job state machine.
return function(deps)
local api = deps.api
local cargo_available_for_job = deps.cargo_available_for_job
local copy = deps.copy
local job_handlers = deps.job_handlers
local position = deps.position
local postpone = deps.postpone
local queue_path_hole_repair = deps.queue_path_hole_repair
local record_postponed_failure = deps.record_postponed_failure
local retry_after = deps.retry_after or {}
local retry_context = deps.retry_context
local retry_get = deps.retry_get
local retry_set = deps.retry_set
local retry_key = deps.retry_key
local same_position = deps.same_position
local village_brains = deps.village_brain
local village_brain_job_models = deps.village_brain_job_models or {}

local function blocked_route_delay(failures)
	failures = math.min(8, math.max(1, tonumber(failures) or 1))
	return math.min(1800, 60 * (2 ^ (failures - 1))), failures
end

local function refresh_recovered_route(travel, object)
	local refreshers = {}
	for _, name in ipairs({"refresh_gather_standing", "refresh_build_standing",
			"refresh_soil_standing", "refresh_wheat_standing",
			"refresh_cook_standing", "refresh_water_standing",
			"refresh_bootstrap_standing", "refresh_stock_standing"}) do
		local refresh = api[name]
		if refresh then refreshers[#refreshers + 1] = {fn=refresh,blocked=name ==
			"refresh_build_standing"} end
	end
	for _, entry in ipairs(refreshers) do
		local ok, changed = pcall(entry.fn, travel, object, entry.blocked)
		if ok and changed then return true end
	end
	return false
end

local function step_worker(worker, scheduler_now)
	local now = scheduler_now or core.get_us_time() / 1000000
	local quarry_cargo_checked, quarry_cargo_result = false, false
	local function quarry_cargo_return_needed()
		if not quarry_cargo_checked then
			quarry_cargo_checked = true
			if api.quarry_cargo_return_needed then
				quarry_cargo_result = api.quarry_cargo_return_needed(
					worker.village, worker.resident, worker.object) == true
			end
		end
		return quarry_cargo_result
	end
	if not worker.gallery_retreat and api.gallery_plan_return_position then
		local village = api.get(worker.village)
		local resident = village and village.residents and village.residents[worker.resident]
		local saved = resident and resident.gallery_retreat
		if type(saved) == "table" and type(saved.plan) == "table" and
				type(saved.plan_id) == "string" and saved.plan.id == saved.plan_id then
			local target = position(saved.target)
			local standing = position(saved.standing)
			local expected = api.gallery_plan_return_position(village, saved.plan)
			if target and standing and expected and same_position(target, expected) then
				worker.gallery_retreat = {target=target, standing=standing,
					plan=copy(saved.plan), plan_id=saved.plan_id, retry_at=0}
			else
				-- Keep an ambiguous saved transition and hold this resident. An
				-- operator/repair planner must not erase the only dark-route record.
				worker.gallery_retreat = {target=target, standing=standing,
					plan=copy(saved.plan), plan_id=saved.plan_id, blocked=true}
				if core.log then core.log("warning", "[fm_villagers] invalid gallery retreat retained resident=" ..
					tostring(worker.resident)) end
			end
		end
	end
	local gallery_retreat = worker.gallery_retreat
	if gallery_retreat then
		if gallery_retreat.blocked then return end
		local object = worker.object
		local status_ok, status = pcall(core.get_native_mob_task_status, object)
		local object_position = object and object.get_pos and object:get_pos()
		local near_target = object_position and gallery_retreat.target and
			(api.near and api.near(object_position,gallery_retreat.target,1.6) or
				(not api.near and (object_position.x-gallery_retreat.target.x)^2 +
					(object_position.y-gallery_retreat.target.y)^2 +
					(object_position.z-gallery_retreat.target.z)^2 <= 2.56))
		if status_ok and status == "arrived" and near_target then
			local village = api.get(worker.village)
			local resident = village and village.residents and
				village.residents[worker.resident]
			local saved = resident and resident.gallery_retreat
			if saved then
				resident.gallery_retreat = nil
				if not api._save(village) then
					resident.gallery_retreat = saved
					gallery_retreat.retry_at = now + 5
					return
				end
			end
			core.set_native_mob_task_target(object, nil)
			worker.travel = nil
			worker.gallery_retreat = nil
			return
		end
		if status_ok and status == "moving" then return end
		if now < (gallery_retreat.retry_at or 0) then return end
		gallery_retreat.retry_at = now + 5
		local pos = object and object.get_pos and object:get_pos()
		local village = api.get(worker.village)
		local route_valid = pos and village and gallery_retreat.plan and
			api.gallery_plan_return_path_valid and
			api.gallery_plan_return_path_valid(village, gallery_retreat.plan,
				gallery_retreat.standing, pos)
		if route_valid and api.is_safe_node_position(gallery_retreat.target) then
			pcall(core.set_native_mob_task_target, object, nil)
			local ok, moving = pcall(core.set_native_mob_task_target, object,
				gallery_retreat.target, 1)
			if ok and moving then return end
		end
		-- Keep the resident idle and retry; never send it back into the dark job.
		return
	end
	-- Reconcile durable item transfers before travel timeouts, eligibility, or
	-- job selection can strand the resident behind a committed journal.
	local saved_village = api.get(worker.village)
	local saved_resident = saved_village and saved_village.residents and
		saved_village.residents[worker.resident]
	if saved_resident and saved_resident.transfer and api.resolve_transfer then
		api.resolve_transfer(worker.village, worker.resident,
			saved_village.setup_actor or "")
	end
	local recovered = false
	if api.recover_embedded_resident and now >= (worker.recovery_check_after or 0) then
		worker.recovery_check_after = now + 5
		recovered = api.recover_embedded_resident(worker) == true
	end
	if recovered and worker.travel then
		local travel = worker.travel
		-- A real hole or collision trap proves that this route is unsafe for this
		-- job. Release it for every resident so workers do not repeatedly walk
		-- back into the same depression after each positional recovery.
		local recovery_reason = worker.last_recovery_reason
		worker.last_recovery_reason = nil
		queue_path_hole_repair(worker, recovery_reason)
		if recovery_reason then
			-- A generic stuck/embedded rescue has already placed the resident on
			-- safe ground. Recompute its work approach from there before releasing
			-- the task for every worker; a carried build block otherwise sat idle
			-- through the full job-wide recovery cooldown after each rescue.
			if (recovery_reason == "stuck_position" or
					recovery_reason == "embedded") and
				refresh_recovered_route(travel, worker.object) then
				return
			end
			if travel.job.kind == "gather" and
					travel.job.harvest_phase == "harvested" and
					api.record_unreachable_pickup and api.abandon_unreachable_pickup then
				local failures = api.record_unreachable_pickup(travel.village,
					travel.resident, {job_id=travel.job.id,token=travel.token}, travel.job)
				if failures and failures >= 3 and api.abandon_unreachable_pickup(
						travel.village, travel.resident,
						{job_id=travel.job.id,token=travel.token}) then
				api.end_travel(travel, false)
				worker.travel = nil
				return
			end
		end
			local record = postpone(travel)
			local saved = api.get(travel.village)
			local resident = saved and saved.residents and
				saved.residents[travel.resident]
			local carrying = resident and (resident.transfer or
				(resident.carried and resident.carried ~= ""))
			-- A recovered worker carrying an item can have no other eligible work
			-- until it reaches storage. Retry a blocked delivery soon enough to
			-- prevent a minute-long idle window, while keeping normal blocked jobs
			-- on the longer cooldown so they do not repeat the same unsafe route.
			local retry_delay = carrying and travel.job.kind == "deliver" and 15 or 60
			if retry_set then
				retry_set(retry_key(travel.village, travel.job), now + retry_delay)
			else
				retry_after[retry_key(travel.village, travel.job)] = now + retry_delay
			end
			local job = travel.job
			core.log("action", "[fm_villagers] event=job_recovery_release village=" ..
				tostring(travel.village) .. " resident=" .. tostring(travel.resident) ..
				" job=" .. tostring(job.id) .. " kind=" .. tostring(job.kind) ..
				" reason=" .. recovery_reason .. " retry_seconds=" ..
				tostring(retry_delay) .. " area=" .. tostring(job.area_id) ..
				" planned=" .. tostring(job.planned) .. " adapter=" ..
				tostring(job.managed_adapter) .. " owner=" .. tostring(job.resident) ..
				" harvested=" .. tostring(job.harvest_phase) .. " depends=" ..
				(type(job.depends_on) == "table" and table.concat(job.depends_on, ",") or
					tostring(job.depends_on)))
			if api.end_travel(travel, false) and record then
				record_postponed_failure(travel)
			end
			worker.travel = nil
			return
		end
		travel.recovery_attempts = (travel.recovery_attempts or 0) + 1
		if travel.recovery_attempts >= 2 then
			local record = postpone(travel,
				travel.job.managed_adapter ~= "stuck_path_cut")
			core.log("action", "[fm_villagers] event=job_recovery_release village=" ..
				tostring(travel.village) .. " resident=" .. tostring(travel.resident) ..
				" job=" .. tostring(travel.job.id) .. " kind=" ..
				tostring(travel.job.kind) .. " attempts=" ..
				tostring(travel.recovery_attempts))
			if api.end_travel(travel, false) and record then
				record_postponed_failure(travel)
			end
			worker.travel = nil
			return
		end
		local refreshed = api.refresh_gather_standing and
			api.refresh_gather_standing(travel,worker.object)
		if not refreshed and api.refresh_build_standing then
			refreshed = api.refresh_build_standing(travel,worker.object)
		end
		if not refreshed and api.refresh_soil_standing then
			refreshed = api.refresh_soil_standing(travel,worker.object)
		end
		if not refreshed and api.refresh_wheat_standing then
			refreshed = api.refresh_wheat_standing(travel,worker.object)
		end
		if not refreshed and api.refresh_cook_standing then
			refreshed = api.refresh_cook_standing(travel,worker.object)
		end
		if not refreshed and api.refresh_water_standing then
			refreshed = api.refresh_water_standing(travel,worker.object)
		end
		if not refreshed and api.refresh_bootstrap_standing then
			refreshed = api.refresh_bootstrap_standing(travel,worker.object)
		end
		if not refreshed and api.refresh_stock_standing then
			refreshed = api.refresh_stock_standing(travel,worker.object)
		end
		if not refreshed then
			local record = postpone(travel,true)
			-- Keep the retry delay scoped to this resident. Another villager may
			-- reach the worksite even when this worker was stranded.
			if api.end_travel(travel,false) and record then
				record_postponed_failure(travel)
			end
			worker.travel = nil
		end
		return
	elseif recovered then
		local recovery_reason = worker.last_recovery_reason
		worker.last_recovery_reason = nil
		queue_path_hole_repair(worker, recovery_reason)
		return
	end
	if api.step_defense and api.step_defense(worker) then return end
	if (worker.pause_until or 0) > now then return end
	if api.step_guard_patrol and api.step_guard_patrol(worker) then return end
	local build_material_cache = {}
	local gather_tool_cache = {}
	local cached_state_jobs, cached_state_resident
	local cached_dependency_state, cached_cargo_state, cached_build_items
	local cached_build_jobs, cached_cargo_jobs, cached_retry_state
	local retry_snapshot_jobs, retry_snapshot_value
	local function native_retry_snapshot(jobs)
		if retry_snapshot_jobs == jobs then return retry_snapshot_value end
		retry_snapshot_jobs, retry_snapshot_value = jobs, nil
		if not retry_context or type(core.native_village_retry_states) ~= "function" then
			return nil
		end
		local ok, result = pcall(core.native_village_retry_states, retry_context,
			worker.village, jobs, worker.resident, now)
		if ok and type(result) == "table" then
			-- The native retry API validates every job and emits a boolean keyed by
			-- that job's ID; repeating its bounded queue walk here was redundant.
			retry_snapshot_value = result
		end
		return retry_snapshot_value
	end
	local function native_worker_job_state(jobs, resident, include_cargo)
		if cached_state_jobs == jobs and cached_state_resident == resident then
			if not include_cargo or cached_cargo_state then
				return cached_dependency_state, cached_cargo_state, cached_build_items,
					cached_build_jobs, cached_cargo_jobs, cached_retry_state
			end
		end
		local retry_state
		local world_now
		if type(core.get_gametime) == "function" then
			local ok, value = pcall(core.get_gametime)
			if ok and type(value) == "number" and value == value and
					value ~= math.huge and value ~= -math.huge and value >= 0 then
				world_now = value
			end
		end
		local dependency_state, cargo_state
		local build_items, build_jobs, cargo_jobs
		if type(core.native_mob_worker_job_state) == "function" then
			local ok, result = pcall(core.native_mob_worker_job_state,
				jobs, resident, worker.resident, now, world_now, include_cargo,
				retry_context, worker.village)
			if ok and type(result) == "table" and
					type(result.dependencies) == "table" and
					#result.dependencies == #jobs and
					type(result.build_items) == "table" and
					type(result.build_jobs) == "table" and
					type(result.cargo_jobs) == "table" and
					(not include_cargo or (type(result.cargo) == "table" and
						#result.cargo == #jobs)) then
				-- The native binding builds and bounds these arrays from this exact jobs
				-- table. The selectors validate candidate indexes before use, so walking
				-- up to 512 jobs here again only duplicates the native scan.
				dependency_state, cargo_state, build_items = result.dependencies,
					result.cargo, result.build_items
				build_jobs, cargo_jobs = result.build_jobs, result.cargo_jobs
				if type(result.retry) == "table" then retry_state = result.retry end
			end
		end
		if not retry_state then retry_state = native_retry_snapshot(jobs) end
		if not dependency_state and type(core.native_mob_job_dependency_state) == "function" then
			local ok, result = pcall(core.native_mob_job_dependency_state,
				jobs, now, world_now)
			if ok and type(result) == "table" and #result == #jobs then
				dependency_state = result
			end
		end
		if include_cargo and not cargo_state and
				type(core.native_mob_job_cargo_state) == "function" then
			local ok, result = pcall(core.native_mob_job_cargo_state, jobs,
				resident, worker.resident, api.resident_inventory_size)
			if ok and type(result) == "table" and #result == #jobs then
				cargo_state = result
			end
		end
		-- The dependency and cargo APIs also build typed entries in C++; their
		-- result lengths were checked above (or at their fallback call sites).
		cached_state_jobs, cached_state_resident = jobs, resident
		cached_dependency_state, cached_cargo_state, cached_build_items =
			dependency_state, cargo_state, build_items
		cached_build_jobs, cached_cargo_jobs = build_jobs, cargo_jobs
		cached_retry_state = retry_state
		return dependency_state, cargo_state, build_items, build_jobs, cargo_jobs,
			retry_state
	end
	local function native_dependency_snapshot(jobs, resident)
		local dependency_state = native_worker_job_state(jobs, resident, false)
		return dependency_state
	end
	local function eligible(job, retry_prechecked)
		-- Approach refresh may change target after a failed route. Keep the
		-- resident's route backoff tied to the job rather than that target.
		local route_key = retry_key(worker.village, {id=job.id,kind=job.kind},
			worker.resident)
		local route_deadline = retry_get and retry_get(route_key, now) or
			(not retry_get and retry_after[route_key])
		if route_deadline and now < route_deadline then return false, "route retry delay" end
		if job.kind == "process" and api.processing_conflicts_with_build and
				api.processing_conflicts_with_build(job, worker.village) then
			return false, "active build reserves recipe inputs"
		end
		-- Once an inventory courier is below ground, prioritize getting them and
		-- their mined cargo back up the verified stair route. Assigning unrelated
		-- craft/build work mid-haul repeatedly abandons the multi-leg return trip.
		local quarry_cargo = quarry_cargo_return_needed()
		local quarry_escape = job.kind == "gather" and
			job.managed_adapter == "quarry_escape" and
			job.resident == worker.resident
		if quarry_cargo and job.kind ~= "deliver" and
				not quarry_escape and
				(not worker.travel or job.id ~= worker.travel.job.id) then
			return false, "quarry cargo return has priority"
		end
		local retry_blocked = false
		if not retry_prechecked then
			retry_blocked = cached_retry_state and cached_retry_state[job.id]
		end
		if not retry_prechecked and retry_blocked == nil then
			local key_id = retry_key(worker.village, job)
			local resident_key = retry_key(worker.village, job, worker.resident)
			local until_time, resident_until
			if retry_get then
				until_time, resident_until = retry_get(key_id, now),
					retry_get(resident_key, now)
			else
				until_time, resident_until = retry_after[key_id], retry_after[resident_key]
				if until_time and now >= until_time then
					retry_after[key_id], until_time = nil, nil
				end
				if resident_until and now >= resident_until then
					retry_after[resident_key], resident_until = nil, nil
				end
			end
			retry_blocked = until_time ~= nil or resident_until ~= nil
		end
		if job.kind == "replant" and not job.seed_before and not job.plant_phase and
				job.work_pos and job.expected then
			local node = core.get_node_or_nil(job.work_pos)
			if not node or node.name ~= job.expected.name or
					(node.param2 or 0) ~= (job.expected.param2 or 0) then
				if not api.is_replant_site_planted or
						not api.is_replant_site_planted(worker.village,job) then
					return false, "planting target changed"
				end
			end
		end
		local build_material_available = true
		if job.kind == "build" and api.build_material_available then
			build_material_available = build_material_cache[job.id]
			if build_material_available == nil then
				build_material_available = api.build_material_available(job,
					worker.village, worker.resident)
				build_material_cache[job.id] = build_material_available
			end
		end
		if retry_blocked then return false, "retry delay" end
		if not job_handlers[job.kind] then return false, "no job handler" end
		if not build_material_available then return false, "build material unavailable" end
		if api.can_worker_gather then
			local can_gather = gather_tool_cache[job.id]
			if can_gather == nil then
				can_gather = api.can_worker_gather(job, worker.object,
					worker.village, worker.resident) == true
				gather_tool_cache[job.id] = can_gather
			end
			if not can_gather then return false, "worker tool cannot dig target" end
		end
		return true
	end
	-- Never leave cargo without a path back into the village economy. Preserve
	-- it for a reachable matching task; otherwise queue its durable return to
	-- storage so a lost or stale producer job cannot strand the resident.
	if not worker.travel and now >= (worker.cargo_delivery_retry_at or 0) then
		local village = api.get(worker.village)
		local resident = village and village.residents and village.residents[worker.resident]
		if resident and not resident.transfer and resident.carried and resident.carried ~= "" then
			local usable_job
			local jobs = village.jobs or {}
			local dependency_state, native_cargo_state, _, _, native_cargo_jobs =
				native_worker_job_state(jobs, resident, true)
			if native_cargo_jobs and type(core.native_mob_worker_has_usable_cargo_job) == "function" then
				local selector_ok, result, selector_error = pcall(
					core.native_mob_worker_has_usable_cargo_job,
					jobs, dependency_state, native_cargo_state, native_cargo_jobs,
					worker.resident, eligible)
				if not selector_ok then error(result) end
				if type(result) ~= "boolean" then
					error(selector_error or "native cargo job selector failed")
				end
				usable_job = result
			end
			if usable_job == nil then
				usable_job = false
				local cargo_job_indices = native_cargo_jobs
				if not cargo_job_indices then
					cargo_job_indices = {}
					for job_index = 1, #jobs do
						cargo_job_indices[#cargo_job_indices + 1] = job_index
					end
				end
				for _, job_index in ipairs(cargo_job_indices) do
					local job = jobs[job_index]
					local cargo_ready = native_cargo_state and
						type(native_cargo_state[job_index]) == "boolean" and
						native_cargo_state[job_index]
					if type(cargo_ready) ~= "boolean" then
						cargo_ready = cargo_available_for_job(job, resident,
							worker.resident, village)
					end
					if job.kind ~= "deliver" and (not job.resident or job.resident == worker.resident) and
						(not job.assigned_resident or job.assigned_resident == worker.resident) and
						cargo_ready and eligible(job) then
						local dependency = dependency_state and dependency_state[job_index]
						local retry_ready = type(dependency) == "table" and
							dependency.retry_ready
						if type(retry_ready) ~= "boolean" then
							retry_ready = not api.job_dependency_retry_ready or
								api.job_dependency_retry_ready(job, now)
						end
						local dependencies_ready = type(dependency) == "table" and
							dependency.dependencies_ready
						if type(dependencies_ready) ~= "boolean" then
							dependencies_ready = not api.job_dependencies_satisfied or
								api.job_dependencies_satisfied(job)
						end
						if retry_ready and dependencies_ready then
							usable_job = true
							break
						end
					end
				end
			end
			local stock_node = village.stockpile and api.is_safe_node_position(village.stockpile) and
				core.get_node_or_nil(village.stockpile)
			if not usable_job and stock_node and
					stock_node.name == "freeminer_villagers:stockpile" then
				local delivery, delivery_error = api.queue_delivery(worker.village,
					worker.resident,village.setup_actor or "")
				if delivery then
					worker.cargo_delivery_retry_at = nil
				elseif delivery_error == "delivery already queued" then
					-- A queued delivery owns this carried stack. Moving it back into
					-- inventory can undo the delivery's staged item on every poll.
					-- Leave it in place so the existing delivery can claim it.
					worker.cargo_delivery_retry_at = now + 5
				else
					local carried = resident.carried
					local stowed = api.stow_idle_resident_carry and
						api.stow_idle_resident_carry(worker.village,worker.resident)
					if api.plan_stockpile_access_repair and worker.object and
						(now >= (worker.stockpile_repair_retry_at or 0)) then
						worker.stockpile_repair_retry_at = now + 30
						local ok,repair,repair_error=pcall(api.plan_stockpile_access_repair,
							worker.village,worker.resident,worker.object)
						if not ok then
							core.log("error","[fm_villagers] stockpile access repair failed village="..
								tostring(worker.village).." resident="..
								tostring(worker.resident)..": "..tostring(repair))
						elseif repair then
							core.log("action","[fm_villagers] event=stockpile_access_repair_planned village="..
								tostring(worker.village).." resident="..
								tostring(worker.resident).." job="..tostring(repair))
						elseif repair_error ~= "stockpile already accessible" then
							core.log("action","[fm_villagers] event=stockpile_access_repair_unavailable village="..
								tostring(worker.village).." resident="..
								tostring(worker.resident).." reason="..tostring(repair_error))
						end
					end
					if stowed then
						local delivery_actor = village.setup_actor or ""
						for _, queued in ipairs(village.jobs or {}) do
							if queued.kind == "deliver" and
								queued.resident == worker.resident then
								delivery_actor = queued.actor or delivery_actor
								break
							end
						end
						local upgraded, upgrade_error = api.queue_delivery(worker.village,
							worker.resident,delivery_actor,nil,true)
						if upgraded then
							worker.cargo_delivery_retry_at = nil
							core.log("action", "[fm_villagers] event=cargo_stowed_for_work village=" ..
								tostring(worker.village) .. " resident=" ..
								tostring(worker.resident) .. " carried=" ..
								tostring(carried) .. " reason=" ..
								tostring(delivery_error))
						else
							worker.cargo_delivery_retry_at = now + 5
							core.log("warning", "[fm_villagers] event=cargo_inventory_delivery_upgrade_failed village=" ..
								tostring(worker.village) .. " resident=" ..
								tostring(worker.resident) .. " reason=" ..
								tostring(upgrade_error))
						end
					else
						worker.cargo_delivery_retry_at = now + 5
						if now >= (worker.cargo_delivery_log_at or 0) then
							worker.cargo_delivery_log_at = now + 60
							core.log("action", "[fm_villagers] event=cargo_delivery_blocked village=" ..
								tostring(worker.village) .. " resident=" .. tostring(worker.resident) ..
								" carried=" .. tostring(resident.carried) .. " reason=" ..
								tostring(delivery_error))
						end
					end
				end
			end
		end
	end
	local travel = worker.travel
	local check_preemption = travel and
			core.get_native_mob_task_status(worker.object) == "moving" and
			now >= (worker.preempt_check_after or 0)
	if check_preemption then
		worker.preempt_check_after = now + 2
	end
	local preempt, preempt_reason = false, nil
	if check_preemption then
		local village = api.get(worker.village)
		native_retry_snapshot(village and village.jobs or {})
		preempt, preempt_reason = api.should_preempt(travel, eligible)
	end
	if preempt then
		api.end_travel(travel, false)
		if preempt_reason ~= "stale_target" and travel.job.target and
				travel.job.target.x and travel.job.target.y and travel.job.target.z then
			local key_id = retry_key(travel.village, travel.job, travel.resident)
			if retry_set then retry_set(key_id, now + 15)
			else retry_after[key_id] = now + 15 end
		end
		worker.travel = nil
		return
	end
	if not travel then
		local village = api.get(worker.village)
		local resident = village and village.residents[worker.resident]
		local cargo_count = api.resident_inventory_pending_delivery_count(village, resident)
		local function queue_inventory()
			local stock_node = village and village.stockpile and
				api.is_safe_node_position(village.stockpile) and core.get_node_or_nil(village.stockpile)
			if not stock_node or stock_node.name ~= "freeminer_villagers:stockpile" then return end
			if cargo_count > 0 and not resident.transfer and (resident.carried or "") == "" and
					now >= (worker.inventory_delivery_retry_at or 0) then
				worker.inventory_delivery_retry_at = now + 5
				api.queue_delivery(worker.village, worker.resident, village.setup_actor or "", nil, true)
			end
		end
		if cargo_count == 0 then
			worker.inventory_delivery_due_at = nil
		else
			worker.inventory_delivery_due_at = worker.inventory_delivery_due_at or (now + 30)
			local material_needed = false
			if api.resident_inventory_item_count then
				local jobs = village.jobs or {}
				local dependency_state, _, requested_names, requested_job_indices =
					native_worker_job_state(jobs, resident, false)
				if not requested_names or not requested_job_indices then
					local item_names
					requested_names, requested_job_indices, item_names = {}, {}, {}
					for job_index, job in ipairs(jobs) do
						if job.kind == "build" and type(job.item) == "string" and
								(not job.resident or job.resident == worker.resident) and
								(not job.assigned_resident or
									job.assigned_resident == worker.resident) then
							requested_job_indices[#requested_job_indices + 1] = job_index
							if not item_names[job.item] then
								item_names[job.item] = true
								requested_names[#requested_names + 1] = job.item
							end
						end
					end
				end
				local native_item_counts = #requested_names > 0 and
					api.resident_inventory_item_counts and
					api.resident_inventory_item_counts(resident, requested_names)
				if requested_job_indices and dependency_state and native_item_counts and
						type(core.native_mob_worker_has_needed_build_material) == "function" then
					local selector_ok, result, selector_error = pcall(
						core.native_mob_worker_has_needed_build_material,
						jobs, dependency_state, requested_job_indices, native_item_counts,
						worker.resident, eligible)
					if not selector_ok then error(result) end
					if type(result) ~= "boolean" then
						error(selector_error or "native build material selector failed")
					end
					material_needed = result
				else
					for _, job_index in ipairs(requested_job_indices) do
						local job = jobs[job_index]
						if job.kind == "build" and type(job.item) == "string" and
							(not job.resident or job.resident == worker.resident) and
							(not job.assigned_resident or
								job.assigned_resident == worker.resident) then
							local item_count = native_item_counts and
								native_item_counts[job.item]
							if type(item_count) ~= "number" then
								item_count = api.resident_inventory_item_count(resident, job.item)
							end
							if item_count > 0 and eligible(job) then
								local dependency = dependency_state and dependency_state[job_index]
								local dependencies_ready = type(dependency) == "table" and
									dependency.dependencies_ready
								if type(dependencies_ready) ~= "boolean" then
									dependencies_ready = not api.job_dependencies_satisfied or
										api.job_dependencies_satisfied(job)
								end
								if dependencies_ready then
									material_needed = true
									break
								end
							end
						end
					end
				end
				end
			if not material_needed and (cargo_count >= api.resident_inventory_size or
					now >= worker.inventory_delivery_due_at) then
				queue_inventory()
			end
		end
		if type(worker.quarry_route_blocked_at) == "number" and
				now-worker.quarry_route_blocked_at >= 20 and
				api.plan_quarry_escape_clearance then
			api.plan_quarry_escape_clearance(worker.village, worker.resident,
				worker.object)
		end
		-- The optional model can defer job acquisition briefly. Transfer, cargo,
		-- survival, defense, recovery and existing leases are handled before here.
		local village_brain = village_brains[resident and resident.role] or
			village_brains.villager
		local brain_mandatory = 0
		if village_brain and village and resident then
			local mandatory = core.native_village_brain_mandatory(
				resident.transfer ~= nil, (resident.carried or "") ~= "",
				cargo_count > 0, quarry_cargo_return_needed())
			brain_mandatory = mandatory
			local ok, activity, proposal, _, continue_job_selection =
				pcall(core.native_village_brain_decide, village_brain, #village.jobs,
					worker.object, mandatory, false, true)
			if ok and proposal then
				core.log("action", "[fm_villagers] event=brain_activity village=" ..
					tostring(worker.village) .. " resident=" .. tostring(worker.resident) ..
					" selected=" .. tostring(activity) .. " proposed=" .. tostring(proposal))
			end
			if ok and continue_job_selection == false then return end
		end
		local neural_job_brain = village_brain and village and
				village_brain_job_models[resident and resident.role or "villager"] and
				type(core.native_village_brain_job_category) == "function" and
				brain_mandatory == 0 and village_brain or nil
		native_retry_snapshot(village and village.jobs or {})
		local failure, rejected
		travel, failure, rejected = api.start_travel(worker.village, worker.resident,
			worker.object, 30, 1, eligible, neural_job_brain)
		if not travel then
			if failure == "quarry route unavailable" then
				local current = worker.object and worker.object.get_pos and
					worker.object:get_pos()
				local previous = worker.quarry_route_blocked_pos
				if not previous or not current or
						(current.x-previous.x)^2+(current.y-previous.y)^2+
						(current.z-previous.z)^2 > 4 then
					worker.quarry_route_blocked_at = now
				end
				worker.quarry_route_blocked_pos = current and
					{x=current.x,y=current.y,z=current.z} or nil
				if now >= (worker.quarry_route_blocked_log_at or 0) then
					worker.quarry_route_blocked_log_at = now + 30
					core.log("action", "[fm_villagers] event=quarry_route_blocked village=" ..
						tostring(worker.village) .. " resident=" .. tostring(worker.resident) ..
						" age=" .. tostring(now-(worker.quarry_route_blocked_at or now)) ..
						" position=" .. tostring(current and current.x) .. "," ..
						tostring(current and current.y) .. "," .. tostring(current and current.z))
				end
			end
			queue_inventory()
			if resident and failure and failure:match("^no available job") and
					(resident.carried or "") == "" and cargo_count == 0 and
					api.plan_idle_gather then
				api.plan_idle_gather(worker.village,worker.resident,worker.object)
			end
			if now >= (worker.decision_log_at or 0) then
				worker.decision_log_at = now + 60
				core.log("action", "[fm_villagers] event=job_wait village=" ..
					worker.village .. " resident=" .. worker.resident ..
					" reason=" .. tostring(failure) .. " rejected=" ..
					tostring(rejected and rejected.id) .. " queued=" ..
					tostring(village and #village.jobs or 0) .. " cargo_slots=" .. cargo_count ..
					" carried=" .. tostring(resident and resident.carried or "") ..
					" transfer_job=" .. tostring(resident and type(resident.transfer) == "table" and
						resident.transfer.job_id or nil))
			end
			if rejected then
				if now >= (worker.start_rejection_log_at or 0) then
					worker.start_rejection_log_at = now + 60
					local status = type(core.get_native_mob_task_status) == "function" and
						core.get_native_mob_task_status(worker.object) or nil
					core.log("action", "[fm_villagers] event=job_start_rejected village=" ..
						worker.village .. " resident=" .. worker.resident .. " job=" ..
						tostring(rejected.id) .. " kind=" .. tostring(rejected.kind) ..
						" reason=" .. tostring(failure) .. " movement=" .. tostring(status))
				end
				local failed = {village=worker.village, resident=worker.resident, job=rejected}
				if postpone(failed, true) then record_postponed_failure(failed) end
			end
			return
		end
		worker.travel = travel
		if travel.job.managed_adapter ~= "quarry_escape" then
			worker.quarry_route_blocked_at = nil
			worker.quarry_route_blocked_pos = nil
		end
		worker.started = now
	end
	if api.refresh_build_standing then api.refresh_build_standing(travel, worker.object) end
	local status = api.poll_travel(travel, 30)
	if status == "arrived" and not travel.arrived_at then
		travel.arrived_at = now
		worker.started = now
	end
	if status ~= "arrived" then
		if status == "blocked" and not travel.blocked_approach_retry then
			travel.blocked_approach_retry = true
			if api.refresh_gather_standing and
					api.refresh_gather_standing(travel, worker.object) then return end
			if api.refresh_build_standing and
					api.refresh_build_standing(travel, worker.object, true) then return end
			if api.refresh_soil_standing and
					api.refresh_soil_standing(travel, worker.object) then return end
			if api.refresh_wheat_standing and
					api.refresh_wheat_standing(travel, worker.object) then return end
			if api.refresh_cook_standing and
					api.refresh_cook_standing(travel, worker.object) then return end
			if api.refresh_water_standing and
					api.refresh_water_standing(travel, worker.object) then return end
			if api.refresh_bootstrap_standing and
					api.refresh_bootstrap_standing(travel, worker.object) then return end
			if api.refresh_stock_standing and
					api.refresh_stock_standing(travel, worker.object) then return end
		end
		-- A native route can be rejected immediately when a one-node rise or
		-- obstruction blocks the approach. Try a bounded, protected adjacent
		-- clearance before postponing the work; waiting for the stranded timer
		-- cannot help when the movement task has already reported "blocked".
		local movement_timed_out = status == "moving" and now-worker.started > 60
		if (status == "blocked" or movement_timed_out) and
				not travel.waypoints and
				api.plan_stuck_path_cut and worker.object and
				worker.object.get_pos and worker.object.get_properties then
			local pos = worker.object:get_pos()
			local properties = worker.object:get_properties()
			local box = properties and properties.collisionbox
			if pos and type(box) == "table" and #box >= 6 then
				local feet = {x=math.floor(pos.x + 0.5),
					y=math.floor(pos.y + box[2] + 0.5 + 0.001),
					z=math.floor(pos.z + 0.5)}
				local attempt_key=tostring(travel.job.id)..":"..feet.x..":"..
					feet.y..":"..feet.z
				if worker.stuck_clearance_attempted_key ~= attempt_key then
					worker.stuck_clearance_attempted_key = attempt_key
					local clear_job = api.plan_stuck_path_cut(worker, feet)
					local linked = clear_job and api.link_stuck_path_clearance and
						api.link_stuck_path_clearance(worker, clear_job) == true
					if clear_job and linked and api.end_travel(travel, false) then
						worker.travel = nil
						worker.stranded_since, worker.stranded_pos = nil, nil
						core.log("action", "[fm_villagers] event=stuck_path_cut_after_movement_failure village=" ..
							tostring(worker.village) .. " resident=" ..
							tostring(worker.resident) .. " failed_job=" ..
							tostring(travel.job.id) .. " clear_job=" ..
								tostring(clear_job) .. " status=" .. tostring(status) ..
								" feet=" .. core.pos_to_string(feet))
						return
					elseif clear_job and not linked then
						core.log("action", "[fm_villagers] event=stuck_path_cut_unlinked village=" ..
							tostring(worker.village) .. " resident=" ..
							tostring(worker.resident) .. " failed_job=" ..
							tostring(travel.job.id) .. " clear_job=" ..
							tostring(clear_job))
					end
				end
			end
		end
		-- Keep a blocked multi-leg quarry route alive long enough for recovery
		-- to schedule an exit cut or, if that cannot be done safely, move the
		-- worker to a safe landing. Releasing it immediately loses the movement
		-- evidence and can leave quarry cargo suppressing every other job.
		if status == "blocked" and travel.waypoints then
			local current = worker.object and worker.object.get_pos and
				worker.object:get_pos()
			local previous = worker.quarry_route_blocked_pos
			if not previous or not current or
					(current.x-previous.x)^2+(current.y-previous.y)^2+
					(current.z-previous.z)^2 > 4 then
				worker.quarry_route_blocked_at = now
			end
			worker.quarry_route_blocked_pos = current and
				{x=current.x,y=current.y,z=current.z} or nil
			return
		end
		-- Unsupported helpers return nil and retain the legacy timeout;
		-- explicit native release or lost ownership always interrupts travel.
		local native_action
		if api._native_execution_step then
			native_action = api._native_execution_step(travel.village,travel.resident,
				travel.job.id,travel.token,now,status)
		end
		if native_action then
			if native_action == "travel" then return end
		elseif status == "moving" and now-worker.started <= 60 then
			return
		end
		local record = postpone(travel,
			travel.job.managed_adapter ~= "stuck_path_cut")
		local job = travel.job
		local route_retry_key = retry_key(travel.village, {id=job.id,kind=job.kind},
			travel.resident)
		local current = worker.object and worker.object.get_pos and
			worker.object:get_pos()
		local released, release_error = api.end_travel(travel, false)
		if released and record then record_postponed_failure(travel) end
		local route_failures
		if released and job.kind == "gather" then
			local saved = api.get(travel.village)
			local saved_jobs = saved and saved.jobs or {}
			if type(core.native_mob_job_index) == "function" then
				local index_ok, index = pcall(core.native_mob_job_index,
					saved_jobs, job.id)
				if index_ok and type(index) == "number" and index % 1 == 0 and
						index >= 1 and index <= #saved_jobs then
					route_failures = tonumber(saved_jobs[index].route_failure_count)
				end
			end
		end
		if released and route_failures == nil and api.record_route_failure then
			route_failures = api.record_route_failure(travel.village, job.id)
		end
		route_failures = route_failures or
			((tonumber(job.route_failure_count) or 0) + 1)
		local route_delay
		route_delay, route_failures = blocked_route_delay(route_failures)
		if retry_set then
			retry_set(route_retry_key, now + route_delay)
		else
			retry_after[route_retry_key] = now + route_delay
		end
		core.log("action", "[fm_villagers] event=job_travel_failed village=" ..
			worker.village .. " resident=" .. worker.resident .. " job=" ..
			tostring(job.id) .. " kind=" .. tostring(job.kind) ..
			" status=" .. tostring(status) .. " target=" ..
			core.pos_to_string(job.target) .. " position=" ..
			core.pos_to_string(current or {}) .. " area=" .. tostring(job.area_id) ..
			" planned=" .. tostring(job.planned) .. " adapter=" ..
			tostring(job.managed_adapter) .. " owner=" .. tostring(job.resident) ..
			" assigned=" .. tostring(job.assigned_resident) ..
			" harvested=" .. tostring(job.harvest_phase) .. " depends=" ..
			(type(job.depends_on) == "table" and table.concat(job.depends_on, ",") or
				tostring(job.depends_on)) .. " released=" .. tostring(released) ..
			" work=" .. (job.work_pos and core.pos_to_string(job.work_pos) or "nil") ..
			" standing=" .. (job.standing and core.pos_to_string(job.standing) or "nil") ..
			" expected=" .. tostring(job.expected and job.expected.name) ..
			" stuck_from=" .. (job.stuck_from and core.pos_to_string(job.stuck_from) or "nil") ..
			" stuck_target=" .. (job.stuck_target and core.pos_to_string(job.stuck_target) or "nil") ..
			" stuck_detour=" .. tostring(job.stuck_detour) ..
			" stuck_depth=" .. tostring(job.stuck_depth) ..
			" route_failure_count=" .. tostring(job.route_failure_count) ..
			" route_failures=" .. tostring(route_failures) ..
			" retry_seconds=" .. tostring(route_delay) ..
			" release_error=" .. tostring(release_error))
		worker.travel = nil
		return
	end
	-- C++ owns the travel/work deadline and issues one receipt per handler poll.
	-- The game-specific callback still validates and performs the actual action.
	local execution_receipt
	local release_execution = false
	if api._native_execution_step then
		local action, receipt = api._native_execution_step(travel.village,travel.resident,
			travel.job.id,travel.token,now,"arrived")
		execution_receipt = action == "work" and receipt or nil
		release_execution = action ~= nil and action ~= "work"
	end
	if release_execution then
		local record = postpone(travel, true)
		if api.end_travel(travel, false) and record then record_postponed_failure(travel) end
		worker.travel = nil
		return
	end
	if travel.job.kind == "process" and api.processing_conflicts_with_build and
			api.processing_conflicts_with_build(travel.job, worker.village) then
		api.end_travel(travel, false)
		worker.travel = nil
		core.log("action", "[fm_villagers] event=job_preempted village=" ..
			tostring(worker.village) .. " resident=" .. tostring(worker.resident) ..
			" job=" .. tostring(travel.job.id) ..
			" kind=process reason=active build reserves recipe inputs")
		return
	end
	local quarry_escape_job = travel.job.kind == "gather" and
		travel.job.managed_adapter == "quarry_escape" and
		travel.job.resident == worker.resident
	if travel.job.kind ~= "deliver" and not quarry_escape_job and
			quarry_cargo_return_needed() then
		api.end_travel(travel,false)
		worker.travel=nil
		core.log("action","[fm_villagers] event=job_preempted village="..
			tostring(worker.village).." resident="..tostring(worker.resident)..
			" job="..tostring(travel.job.id).." kind="..
			tostring(travel.job.kind).." reason=quarry cargo return has priority")
		return
	end
	if not api.is_safe_node_position(travel.job.target) or not core.get_node_or_nil(travel.job.target) then
		local record = postpone(travel, true)
		if api.end_travel(travel, false) and record then record_postponed_failure(travel) end
		worker.travel = nil
		return
	end
	local handler = job_handlers[travel.job.kind]
	local ok, result = xpcall(function()
		return handler(copy(travel.job), worker.object, travel.village,
			travel.resident, {job_id = travel.job.id, token = travel.token})
	end, function(err)
		return debug and debug.traceback and debug.traceback(tostring(err), 2) or tostring(err)
	end)
	if not ok then
		core.log("error", "[freeminer_villagers] job handler failed village=" ..
			tostring(travel.village) .. " resident=" .. tostring(travel.resident) ..
			" job=" .. tostring(travel.job.id) .. " kind=" ..
			tostring(travel.job.kind) .. ": " .. tostring(result))
	end
	local execution_result
	if api._native_execution_finish and execution_receipt then
		execution_result = api._native_execution_finish(travel.village,travel.resident,
			travel.job.id,travel.token,execution_receipt,
			ok and result or "fail",now)
	end
	local execution_wait = execution_receipt and execution_result == "wait" or
		(not execution_receipt and ok and result == "wait")
	if execution_wait then
		return
	end
	local execution_done = execution_receipt and execution_result == "done" or
		(not execution_receipt and ok and result == "done")
	if execution_done then
		local completed, completion_error = api.end_travel(travel, true)
		if not completed then
			-- Arrival can be invalidated inside a handler. Reconcile the exact
			-- object registration and lease before allowing a new travel claim.
			local record = postpone(travel)
			local released, release_error = api.end_travel(travel, false)
			if released and record then record_postponed_failure(travel) end
			core.log("warning", "[fm_villagers] event=worker_completion_reconciled village=" ..
				tostring(travel.village) .. " resident=" .. tostring(travel.resident) ..
				" job=" .. tostring(travel.job.id) .. " completion_error=" ..
				tostring(completion_error) .. " release_error=" .. tostring(release_error))
		end
	else
		local record = postpone(travel)
		if api.end_travel(travel, false) and record then record_postponed_failure(travel) end
	end
	if travel.job.managed_adapter == "quarry_escape" then
		worker.quarry_route_blocked_at = nil
		worker.quarry_route_blocked_pos = nil
	end
	worker.travel = nil
end
return step_worker
end
