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
local retry_after = deps.retry_after
local retry_key = deps.retry_key
local same_position = deps.same_position

local function step_worker(worker)
	local now = core.get_us_time() / 1000000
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
				resident.gallery_retreat = nil
				api._save(village)
			end
		end
	end
	local gallery_retreat = worker.gallery_retreat
	if gallery_retreat then
		local object = worker.object
		local status_ok, status = pcall(core.get_native_mob_task_status, object)
		if status_ok and status == "arrived" then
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
			retry_after[retry_key(travel)] = now + 60
			core.log("action", "[fm_villagers] event=job_recovery_release village=" ..
				tostring(travel.village) .. " resident=" .. tostring(travel.resident) ..
				" job=" .. tostring(travel.job.id) .. " kind=" ..
				tostring(travel.job.kind) .. " reason=" .. recovery_reason)
			if api.end_travel(travel, false) and record then
				record_postponed_failure(travel)
			end
			worker.travel = nil
			return
		end
		travel.recovery_attempts = (travel.recovery_attempts or 0) + 1
		if travel.recovery_attempts >= 2 then
			local record = postpone(travel, true)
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
	if (worker.pause_until or 0) > core.get_us_time()/1000000 then return end
	if api.step_guard_patrol and api.step_guard_patrol(worker) then return end
	local build_material_cache = {}
	local function eligible(job)
		local key_id = worker.village .. ":" .. job.id
		local resident_key = key_id .. ":" .. worker.resident
		local until_time = retry_after[key_id]
		local resident_until = retry_after[resident_key]
		if until_time and now >= until_time then retry_after[key_id] = nil; until_time = nil end
		if resident_until and now >= resident_until then
			retry_after[resident_key] = nil
			resident_until = nil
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
		if until_time or resident_until then return false, "retry delay" end
		if not job_handlers[job.kind] then return false, "no job handler" end
		if not build_material_available then return false, "build material unavailable" end
		if api.can_worker_gather and not api.can_worker_gather(job, worker.object,
				worker.village, worker.resident) then
			return false, "worker tool cannot dig target"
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
			local usable_job = false
			for _, job in ipairs(village.jobs or {}) do
				if job.kind ~= "deliver" and (not job.resident or job.resident == worker.resident) and
						cargo_available_for_job(job,resident,worker.resident,village) and eligible(job) and
						(not api.job_dependency_retry_ready or
							api.job_dependency_retry_ready(job, now)) and
						(not api.job_dependencies_satisfied or api.job_dependencies_satisfied(job)) then
					usable_job = true
					break
				end
			end
			if not usable_job then
				if api.queue_delivery(worker.village,worker.resident,village.setup_actor or "") then
					worker.cargo_delivery_retry_at = nil
				else
					worker.cargo_delivery_retry_at = now + 5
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
		preempt, preempt_reason = api.should_preempt(travel, eligible)
	end
	if preempt then
		api.end_travel(travel, false)
		if preempt_reason ~= "stale_target" and travel.job.target and
				travel.job.target.x and travel.job.target.y and travel.job.target.z then
			local key_id = retry_key(travel, true)
			retry_after[key_id] = now + 15
		end
		worker.travel = nil
		return
	end
	if not travel then
		local village = api.get(worker.village)
		local resident = village and village.residents[worker.resident]
		local cargo_count = resident and #(resident.inventory or {}) or 0
		local function queue_inventory()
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
			if cargo_count >= api.resident_inventory_size or now >= worker.inventory_delivery_due_at then
				queue_inventory()
			end
		end
		local failure, rejected
		travel, failure, rejected = api.start_travel(worker.village, worker.resident, worker.object, 30, 1, eligible)
		if not travel then
			queue_inventory()
			if now >= (worker.decision_log_at or 0) then
				worker.decision_log_at = now + 60
				core.log("action", "[fm_villagers] event=job_wait village=" ..
					worker.village .. " resident=" .. worker.resident ..
					" reason=" .. tostring(failure) .. " rejected=" ..
					tostring(rejected and rejected.id) .. " queued=" ..
					tostring(village and #village.jobs or 0) .. " cargo_slots=" .. cargo_count)
			end
			if rejected then
				local failed = {village=worker.village, resident=worker.resident, job=rejected}
				if postpone(failed, true) then record_postponed_failure(failed) end
			end
			return
		end
		worker.travel = travel
		worker.started = now
	end
	if api.refresh_build_standing then api.refresh_build_standing(travel, worker.object) end
	local status = api.poll_travel(travel, 30)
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
		if status == "moving" and core.get_us_time() / 1000000 - worker.started <= 60 then
			return
		end
		local record = postpone(travel, true)
		core.log("action", "[fm_villagers] event=job_travel_failed village=" ..
			worker.village .. " resident=" .. worker.resident .. " job=" ..
			tostring(travel.job.id) .. " kind=" .. tostring(travel.job.kind) ..
			" status=" .. tostring(status) .. " target=" ..
			core.pos_to_string(travel.job.target))
		if api.end_travel(travel, false) and record then record_postponed_failure(travel) end
		worker.travel = nil
		return
	end
	-- Do not keep a lease indefinitely while an adapter waits for supplies.
	if core.get_us_time() / 1000000 - worker.started > 60 then
		local record = postpone(travel, true)
		if api.end_travel(travel, false) and record then record_postponed_failure(travel) end
		worker.travel = nil
		return
	end
	if not api.is_safe_node_position(travel.job.target) or not core.get_node_or_nil(travel.job.target) then
		local record = postpone(travel, true)
		if api.end_travel(travel, false) and record then record_postponed_failure(travel) end
		worker.travel = nil
		return
	end
	local handler = job_handlers[travel.job.kind]
	if travel.job.actor then api.resolve_transfer(travel.village, travel.resident, travel.job.actor) end
	local ok, result = pcall(handler, copy(travel.job), worker.object,
			travel.village, travel.resident, {job_id = travel.job.id, token = travel.token})
	if not ok then
		core.log("error", "[freeminer_villagers] job handler failed: " .. tostring(result) ..
			(debug and debug.traceback and debug.traceback() or ""))
	end
	if ok and result == "wait" then return end
	if ok and result == "done" then
		api.end_travel(travel, true)
	else
		local record = postpone(travel)
		if api.end_travel(travel, false) and record then record_postponed_failure(travel) end
	end
	worker.travel = nil
end
return step_worker
end
