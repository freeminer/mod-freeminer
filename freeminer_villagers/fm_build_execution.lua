-- Build execution, recovery and planning for managed construction jobs.
return function(api, helpers)
	local copy = helpers.copy
	local repair_cursors = helpers.repair_cursors
	local MAX_PROJECT_REPAIRS_PER_PASS = helpers.MAX_PROJECT_REPAIRS_PER_PASS
	local validate_build_step = helpers.validate_build_step
	local rotated = helpers.rotated
	local oriented_step = helpers.oriented_step
	local project_template = helpers.project_template
	local project_job_indices = helpers.project_job_indices
	local restore_build_job_node = helpers.restore_build_job_node
	local present = helpers.present
	local normalize_partial_door = helpers.normalize_partial_door
	local BUILD_PREFETCH_MAX = 4

	local function current_build_job(village, job_id)
		local jobs = village and village.jobs or {}
		if type(core.native_mob_job_index) == "function" then
			local ok, index = pcall(core.native_mob_job_index, jobs, job_id)
			if ok and type(index) == "number" and index % 1 == 0 and index >= 1 and
					index <= #jobs then
				local job = jobs[index]
				if type(job) == "table" and job.id == job_id and job.kind == "build" then
					return job
				end
			end
		end
		for _, job in ipairs(jobs) do
			if job.id == job_id and job.kind == "build" then return job end
		end
	end

	local function prefetch_build_materials(village_id, resident_id, job, object, lease)
		local village = api._load(village_id)
		local resident = village and village.residents[resident_id]
		local project = village and village.projects and village.projects[job.project]
		local template = project and project_template(project)
		if not village or not resident or not project or not template or project.repair or
				not (api.stockpile_target_in_range and
				api.stockpile_target_in_range(village.stockpile, object:get_pos()) or
				api.near(object:get_pos(), village.stockpile, 2)) or
				not api.stow_resident_carry or not api.take_resident_inventory_item then
			return false
		end
		-- Park this step's block in inventory so the worker can collect a small
		-- batch of later project materials during the same stockpile visit.
		local current_carry = ItemStack(resident.carried or "")
		if not current_carry:is_empty() then
			if current_carry:get_name() ~= job.item or
					not api.stow_resident_carry(village_id, resident_id, lease) then
				return false
			end
		elseif (api.resident_inventory_item_count(resident, job.item) or 0) < 1 then
			return false
		end
		-- The prefetched items may otherwise be returned with unrelated dug
		-- cargo before this project can use them. Keep this hint bounded so a
		-- blocked or abandoned project cannot hold shared supplies indefinitely.
		village = api._load(village_id)
		resident = village and village.residents[resident_id]
		if resident and type(core.get_gametime) == "function" then
			local now = core.get_gametime()
			if type(now) == "number" and now >= 0 then
				local previous = resident.build_batch
				resident.build_batch = {project=tostring(job.project), until_time=now+120}
				if not api._save(village) then resident.build_batch = previous end
			end
		end
		local order, seen = {}, {}
		for index = job.step + 1, #template.steps do
			local step = template.steps[index]
			if step and type(step.item) == "string" then
				order[#order + 1] = step.item
			end
		end
		local fetched = 0
		for _, item in ipairs(order) do
			if fetched >= BUILD_PREFETCH_MAX then break end
			village = api._load(village_id)
			resident = village and village.residents[resident_id]
			seen[item] = (seen[item] or 0) + 1
			local have = api.resident_inventory_item_count(resident, item)
			if item == job.item then have = math.max(0, have - 1) end
			if have < seen[item] and api.resident_inventory_can_store(resident, item, 1) then
				api.release_stockpile(village_id, resident_id, lease.job_id, lease.token)
				local reserved = api.reserve_stockpile(village_id, resident_id,
					lease.job_id, lease.token, job.actor, {[item]=1})
				local reservation = reserved and api.get_stockpile_reservation(village_id,
					resident_id, lease.job_id, lease.token, job.actor)
				local picked = false
				for index, entry in pairs(reservation or {}) do
					if entry.name == item and api.pickup_reserved_slot(village_id,
							resident_id, lease.job_id, lease.token, job.actor, index) then
						picked = true
						break
					end
				end
				if picked then
					api.resolve_transfer(village_id, resident_id, job.actor)
					village = api._load(village_id)
					resident = village and village.residents[resident_id]
					if resident and not resident.transfer and (resident.carried or "") ~= "" and
							api.stow_resident_carry(village_id, resident_id, lease) then
						fetched = fetched + 1
					end
				end
				api.release_stockpile(village_id, resident_id, lease.job_id, lease.token)
			end
		end
		village = api._load(village_id)
		resident = village and village.residents[resident_id]
		if resident and (resident.carried or "") == "" then
			return api.take_resident_inventory_item(village_id, resident_id, lease,
				job.item, 1)
		end
		return resident ~= nil and ItemStack(resident.carried or ""):get_name() == job.item
	end

	local function prepare_build_cargo(village_id, resident_id, job, object, lease)
		local village = api._load(village_id)
		local resident = village and village.residents[resident_id]
		if not resident then return false end
		local carried = ItemStack(resident.carried or "")
		if not carried:is_empty() and carried:get_name() ~= job.item then
			if not api.stow_resident_carry(village_id, resident_id, lease) then return false end
			village = api._load(village_id)
			resident = village and village.residents[resident_id]
			carried = ItemStack(resident and resident.carried or "")
		end
		if carried:get_name() == job.item and prefetch_build_materials(
				village_id, resident_id, job, object, lease) then
			return true
		end
		village = api._load(village_id)
		resident = village and village.residents[resident_id]
		if not resident then return false end
		carried = ItemStack(resident.carried or "")
		if carried:get_name() == job.item then return true end
		if carried:is_empty() and api.take_resident_inventory_item then
			return api.take_resident_inventory_item(village_id, resident_id,
				lease, job.item, 1)
		end
		return false
	end

	local function clear_build_site_occupant(village, project)
		if not village or not project or not api.find_standing_candidates or
				not api.find_reachable_candidate or not api.append_job_saved then
			return false
		end
		local template = api._project_template and api._project_template(project)
		local step_index = project.next_step or project.repair_scan
		local step = template and template.steps[step_index]
		if not step then return false end
		local offset = rotated(step.pos, project.rotation or 0)
		local work = {x=project.origin.x+offset.x, y=project.origin.y+offset.y,
			z=project.origin.z+offset.z}
		local expected = step.expected or {name="air", param2=0}
		local node = api.is_safe_node_position(work) and core.get_node_or_nil(work)
		local node_def = node and core.registered_nodes[node.name]
		if expected.name == "air" and node and
				(node.name == "default:water_flowing" or
					node.name == "default:river_water_flowing") and
				node_def and node_def.buildable_to then
			expected = {name=node.name, param2=node.param2 or 0}
		end
		if not node or node.name ~= expected.name or
				(node.param2 or 0) ~= (expected.param2 or 0) or
				core.is_protected(work, project.actor) or core.is_protected(work, "") or
				not api.inside_village(village, work) then
			return false
		end
		local box = {min={x=work.x-0.5,y=work.y-0.5,z=work.z-0.5},
			max={x=work.x+0.5,y=work.y+2.5,z=work.z+0.5}}
		for _, worker in ipairs(api._active_workers or {}) do
			if worker.village == village.id and worker.object then
				if worker.travel then
					local job_is_queued = false
					for _, job in ipairs(village.jobs or {}) do
						if job.id == worker.travel.job.id then
							job_is_queued = true
							break
						end
					end
					if not job_is_queued then
						if api.end_travel then api.end_travel(worker.travel, false) end
						worker.travel = nil
					end
				end
				if not worker.travel then
				local resident = village.residents and village.residents[worker.resident]
				local pos = worker.object:get_pos()
				local properties = worker.object:get_properties()
				local collisionbox = properties and properties.collisionbox
				local min_x, min_y, min_z, max_x, max_y, max_z
				if type(collisionbox) == "table" and #collisionbox >= 6 then
					min_x, min_y, min_z = collisionbox[1], collisionbox[2], collisionbox[3]
					max_x, max_y, max_z = collisionbox[4], collisionbox[5], collisionbox[6]
				end
				if type(pos) == "table" then
					min_x, min_y, min_z = min_x or -0.3, min_y or -0.9, min_z or -0.3
					max_x, max_y, max_z = max_x or 0.3, max_y or 0.9, max_z or 0.3
					local intersects = pos.x+max_x > box.min.x and pos.x+min_x < box.max.x and
						pos.y+max_y > box.min.y and pos.y+min_y < box.max.y and
						pos.z+max_z > box.min.z and pos.z+min_z < box.max.z
					local carrying = resident and (resident.carried or "") ~= ""
					if intersects and resident and not resident.transfer and carrying then
						local delivery = api.queue_delivery and
							api.queue_delivery(village.id, worker.resident, project.actor)
						if delivery then return true end
						for _, job in ipairs(village.jobs or {}) do
							if job.kind == "deliver" and job.resident == worker.resident then
								return true
							end
						end
					end
					if intersects and resident and not resident.transfer and not carrying then
						for _, job in ipairs(village.jobs or {}) do
							if job.kind == "visit" and job.build_clearance and
								job.resident == worker.resident then return true end
						end
						local candidates = api.find_standing_candidates(work, project.actor,
							step.max_down, function(candidate)
								return math.abs(candidate.x-work.x) >= 2 or
								math.abs(candidate.z-work.z) >= 2
							end, 3)
						local destination = api.find_reachable_candidate(pos, candidates, 1, 1)
						if destination then
							local jid = api.append_job_saved(village, {kind="visit",
								role=resident.role or "builder", priority=100,
								actor=project.actor, resident=worker.resident,
								target=destination, build_clearance={project=project.id,
									step=step_index}})
							if jid then
								core.log("action", "[fm_villagers] event=build_site_clearance village=" ..
									tostring(village.id) .. " project=" .. tostring(project.id) ..
									" step=" .. tostring(step_index) .. " resident=" ..
									tostring(worker.resident) .. " target=" ..
									core.pos_to_string(destination))
								return true
							end
						end
					end
				end
				end
			end
		end
		return false
	end

	function api.execute_build_job(snapshot, object, village_id, resident_id, lease)
		local village=api._load(village_id)
		if not village or not api.has_job_lease(village_id,resident_id,lease.job_id,lease.token) then return "retry" end
		local job = current_build_job(village, lease.job_id)
		if not job then return "done" end
		local project = village.projects and village.projects[job.project]
		local current_step = project and (project.next_step or project.repair_scan)
		if not project or project.complete or type(current_step) ~= "number" or
				job.step ~= current_step then
			return "retry"
		end
		local resident=village.residents[resident_id]
		if not resident then return "retry" end
		if not restore_build_job_node(village, job) then
			core.log("error", "[freeminer_villagers] build job has no recoverable node village=" ..
				tostring(village_id) .. " job=" .. tostring(job.id) ..
				" project=" .. tostring(job.project))
			return "retry"
		end
		if api.attach_build_job_goal then
			local linked, link_error = api.attach_build_job_goal(village, job)
			if not linked then
				core.log("warning", "[freeminer_villagers] could not link build job to goal village=" ..
					tostring(village_id) .. " job=" .. tostring(job.id) ..
					" reason=" .. tostring(link_error))
				return "retry"
			end
		end

		-- Recover an observed successful placement after an interrupted save.
		if job.build_phase=="placed" or job.build_phase=="prepared" then
			local placed=core.get_node_or_nil(job.work_pos)
			local node_placed = present(job,placed,job.work_pos) and
				not resident.transfer and not core.is_protected(job.work_pos,job.actor)
			if node_placed and (job.build_phase=="placed" or
					job.build_phase=="prepared") then
				local previous_carried, previous_phase = resident.carried, job.build_phase
				if resident.carried==job.build_item then resident.carried="" end
				job.build_phase="placed"
				if not api._save(village) then
					resident.carried, job.build_phase = previous_carried, previous_phase
					return "wait"
				end
				if api.advance_build(village_id,resident_id,lease) then return "done" end
				return "wait"
			elseif job.build_phase=="prepared" and not node_placed and
					(resident.carried or "")~=job.build_item then
				-- A crash can happen after the prepared checkpoint but before the
				-- carried item and world placement are committed together. If the
				-- expected node is absent, discard that stale intent and fetch the
				-- material again instead of retrying a job whose cargo is gone.
				local previous_item, previous_phase, previous_before, previous_resident =
					job.build_item, job.build_phase, job.before, job.resident
				job.build_item, job.build_phase, job.before = nil, nil, nil
				job.resident=nil
				job.target = copy(job.stock_target or village.stockpile)
				if not api._save(village) then
					job.build_item, job.build_phase, job.before =
						previous_item, previous_phase, previous_before
					job.resident=previous_resident
					return "wait"
				end
				return "retry"
			end
		end
		if job.door and not normalize_partial_door(job,village) then return "wait" end

		-- First come to the stockpile. No material transfer is attempted at a
		-- distant worksite; a reserved slot always supplies exactly one node.
		if not job.build_item then
			local initial_carry = ItemStack(resident.carried or "")
			local has_inventory_material = api.resident_inventory_item_count and
				api.resident_inventory_item_count(resident, job.item) > 0
			if not (api.stockpile_target_in_range and
					api.stockpile_target_in_range(village.stockpile, object:get_pos()) or
					api.near(object:get_pos(),village.stockpile,2)) and
					initial_carry:get_name() ~= job.item and not has_inventory_material then
				return "retry"
			end
				local project = village.projects and village.projects[job.project]
				if not validate_build_step(village, project,
						{work_pos=job.work_pos,target=job.standing,
							max_down=job.max_down,ignore_object=object,step=job.step},
						job.expected,job.actor,job.step) then
				if job.managed_adapter == "bootstrap_stockpile" and
						api.retarget_bootstrap_stockpile and
						api.retarget_bootstrap_stockpile(village_id, resident_id, lease, object) then
					return "wait"
				end
				return "retry"
			end
			api.resolve_transfer(village_id,resident_id,job.actor)
			village=api._load(village_id);resident=village.residents[resident_id]
			job = current_build_job(village, lease.job_id)
			if not job or (job.resident and job.resident ~= resident_id) then return "retry" end
			if not job.resident then
				job.resident = resident_id
				if not api._save(village) then
					job.resident = nil
					return "wait"
				end
			end
			if resident.transfer then return "wait" end
			local already_carried = ItemStack(resident.carried or "")
			if not already_carried:is_empty() and already_carried:get_name() ~= job.item then
				if not api.stow_resident_carry or
						not api.stow_resident_carry(village_id, resident_id, lease) then
					return "wait"
				end
				village=api._load(village_id);resident=village.residents[resident_id]
				already_carried = ItemStack(resident.carried or "")
			end
			if already_carried:get_name() == job.item or
					(already_carried:is_empty() and api.resident_inventory_item_count and
					api.resident_inventory_item_count(resident, job.item) > 0) then
				if not prepare_build_cargo(village_id, resident_id, job, object, lease) then
					return "wait"
				end
				village=api._load(village_id);resident=village.residents[resident_id]
				job = current_build_job(village, lease.job_id)
				already_carried = ItemStack(resident.carried or "")
			end
			if not already_carried:is_empty() then
				if already_carried:get_name() ~= job.item or already_carried:get_count() ~= 1 then
					return "retry"
				end
				local previous_item, previous_target = job.build_item, job.target
				job.build_item = already_carried:to_string()
				job.target = copy(job.standing)
				if not api._save(village) then
					job.build_item, job.target = previous_item, previous_target
					return "wait"
				end
				api.retarget_build(object, job.target, village_id, resident_id)
				return "wait"
			end
			local reservation=api.get_stockpile_reservation(village_id,resident_id,lease.job_id,lease.token,job.actor)
			if not reservation then
				if not api.reserve_stockpile(village_id,resident_id,lease.job_id,lease.token,
						job.actor,{[job.item]=1}) then return "wait" end
				reservation=api.get_stockpile_reservation(village_id,resident_id,lease.job_id,lease.token,job.actor)
			end
			for index in pairs(reservation or {}) do
				if not api.pickup_reserved_slot(village_id,resident_id,lease.job_id,lease.token,job.actor,index) then
					return "wait"
				end
				break
			end
			api.resolve_transfer(village_id,resident_id,job.actor)
			village=api._load(village_id);resident=village.residents[resident_id]
			if resident.transfer then return "wait" end
			job = current_build_job(village, lease.job_id)
			if not prepare_build_cargo(village_id, resident_id, job, object, lease) then
				return "wait"
			end
			village=api._load(village_id);resident=village.residents[resident_id]
			job = current_build_job(village, lease.job_id)
			local held=ItemStack(resident.carried or "")
			if not job or held:get_name()~=job.item or held:get_count()~=1 then return "retry" end
			job.build_item=held:to_string()
			job.resident=resident_id
			job.target=copy(job.standing)
			if not api._save(village) then
				job.build_item, job.resident, job.target = nil, nil, nil
				return "wait"
			end
			api.retarget_build(object,job.target,village_id,resident_id)
			return "wait"
		end

		if api.inspect_build(village_id,resident_id,lease)==nil then
			local held=ItemStack(resident.carried or "")
			if (resident.carried or "")==job.build_item and held:get_name()==job.item then
				local project = village.projects and village.projects[job.project]
				if project and api.object_intersects_box and api.object_intersects_box({
						min={x=job.work_pos.x-0.5,y=job.work_pos.y-0.5,z=job.work_pos.z-0.5},
						max={x=job.work_pos.x+0.5,y=job.work_pos.y+2.5,z=job.work_pos.z+0.5},
					}, object) then
					clear_build_site_occupant(village, project)
				end
				api.queue_delivery(village_id,resident_id,job.actor)
				return "done"
			end
			return "retry"
		end
		if resident.transfer or resident.carried~=job.build_item then return "wait" end
		local source=ItemStack(job.build_item)
		local node=core.get_node_or_nil(job.work_pos)
		local under=core.get_node_or_nil(job.support)
		if not node or not under then
			if job.managed_adapter == "bootstrap_stockpile" and
					api.retarget_bootstrap_stockpile and
					api.retarget_bootstrap_stockpile(village_id, resident_id, lease, object) then
				return "wait"
			end
			return "retry"
		end
		job.build_phase="prepared"
		job.before=source:to_string()
		if not api._save(village) then
			job.build_phase,job.before=nil,nil
			return "wait"
		end
		local remainder=api.place_village_node(source,object,
				{type="node",under=job.support,above=job.work_pos},job.node.param2,job.actor)
		local placed=core.get_node_or_nil(job.work_pos)
		if not present(job,placed,job.work_pos) then
			if job.managed_adapter == "bootstrap_stockpile" and
					api.retarget_bootstrap_stockpile and
					api.retarget_bootstrap_stockpile(village_id, resident_id, lease, object) then
				return "wait"
			end
			return "retry"
		end
		if remainder and not remainder:is_empty() then return "retry" end
		village=api._load(village_id);resident=village.residents[resident_id]
		job = current_build_job(village, lease.job_id)
		if not job or resident.carried~=job.build_item then return "retry" end
		local previous_carried, previous_phase = resident.carried, job.build_phase
		resident.carried=""
		job.build_phase="placed"
		if not api._save(village) then
			resident.carried, job.build_phase = previous_carried, previous_phase
			return "wait"
		end
		if api.advance_build(village_id,resident_id,lease) then return "done" end
		return "wait"
	end

	api.register_job_handler("build",api.execute_build_job)

	function api.plan_build(village_id)
		local village = api._load(village_id)
		if not village then return end
		if village.alarm then return end
		village.projects = village.projects or {}
		if core.get_item_group and core.get_node_boxes then
			for _, resident in pairs(village.residents) do
				resident.bed_missing = api.inspect_bed(village, resident, resident.actor or "") == nil
			end
		end
		local ids = {}
		for id in pairs(village.projects) do ids[#ids+1]=id end
		table.sort(ids, function(a, b)
			local number_a, number_b = tonumber(a), tonumber(b)
			if number_a and number_b and number_a ~= number_b then
				return number_a < number_b
			end
			return tostring(a) < tostring(b)
		end)
		local completed_ids = {}
		for _, id in ipairs(ids) do
			local project = village.projects[id]
			local project_jobs = project_job_indices(village, id, true)
			local exact_project_jobs = project_job_indices(village, id, false)
			-- A queued build can outlive its project cursor after an older or
			-- interrupted save. Without a cursor the worker rejects the job as
			-- stale, while the planner sees the existing job and refuses to repair
			-- it. Reconstruct the cursor from that durable job before normal
			-- reconciliation; if the intended block is already present, let the
			-- ordinary committed-placement recovery advance it.
			if project and not project.complete and not project.next_step and
					not project.repair_scan and not project.repair_suspended then
				local template = project_template(project)
				for _, job_index in ipairs(project_jobs) do
					local job = village.jobs[job_index]
					if job.kind == "build" and tostring(job.project) == tostring(id) and
						type(job.step) == "number" and job.step % 1 == 0 and
						job.step >= 1 and template and template.steps[job.step] then
						local step = oriented_step(template.steps[job.step], project.rotation)
						local offset = rotated(step.pos, project.rotation)
						local work = {x=project.origin.x+offset.x,
							y=project.origin.y+offset.y,z=project.origin.z+offset.z}
						if job.work_pos and job.work_pos.x == work.x and
								job.work_pos.y == work.y and job.work_pos.z == work.z then
							local node = core.get_node_or_nil(work)
							local old_step, old_repair, old_phase = project.next_step,
								project.repair, job.build_phase
							project.next_step, project.repair = job.step, true
							if present(step, node, work) and not job.build_phase then
								job.build_phase = "placed"
							end
							if not api._save(village) then
								project.next_step, project.repair = old_step, old_repair
								job.build_phase = old_phase
								return
							end
							core.log("action", "[fm_villagers] event=build_cursor_recovered village=" ..
								tostring(village_id) .. " project=" .. tostring(id) ..
								" job=" .. tostring(job.id) .. " step=" .. tostring(job.step) ..
								" placed=" .. tostring(job.build_phase == "placed"))
							break
						end
					end
				end
			end
			if not project.complete and not project.next_step and not project.repair_scan and
					not project.road_surface_key and not project.repair_suspended then
				local found = #exact_project_jobs > 0
				if not found then
					local _, reason = api.repair_build(village_id, id)
					if reason == "nothing to repair" then
						local current = api._load(village_id)
						local recovered = current and current.projects and current.projects[id]
						if recovered and not recovered.complete and not recovered.next_step and
								not recovered.repair_scan then
							recovered.complete = true
							api._save(current)
						end
					end
					return
				end
			end
			if not project.complete and (project.next_step or project.repair_scan) then
				local found = #exact_project_jobs > 0
				if not found and project.repair and project.next_step then
					local template = project_template(project)
					local step = template and oriented_step(
						template.steps[project.next_step], project.rotation)
					local offset = step and rotated(step.pos, project.rotation)
					local p = offset and {x=project.origin.x+offset.x,y=project.origin.y+offset.y,
						z=project.origin.z+offset.z}
					local node = p and api.is_safe_node_position(p) and core.get_node_or_nil(p)
					if step and present(step, node, p) then
						local previous_step = project.next_step
						project.next_step, project.repair, project.complete = nil, nil, true
						if not api._save(village) then
							project.next_step, project.repair, project.complete = previous_step, true, nil
						end
					end
				end
				if not found and not project.complete then
					local _, queue_error = api.queue_build(village_id, id, project.actor)
					if queue_error == "construction site changed or protected" then
						clear_build_site_occupant(village, project)
					elseif queue_error == "construction site unavailable" then
						-- A vanished/cleared dynamic build cell can leave the
						-- project expecting an older occupant forever. Refresh the
						-- project from current terrain; queue_build will then retry
						-- the same step against the new durable expectation.
						local current = api._load(village_id)
						local active = current and current.projects and current.projects[id]
						local template = active and project_template(active)
						local index = active and active.next_step
						local step = template and index and template.steps[index]
						local offset = step and rotated(step.pos, active.rotation or 0)
						local work = offset and {x=active.origin.x+offset.x,
							y=active.origin.y+offset.y,z=active.origin.z+offset.z}
						local node = work and api.is_safe_node_position(work) and
							core.get_node_or_nil(work)
						if step and node and node.name ~= "ignore" and
							core.registered_nodes[node.name] then
							local previous = step.expected
							step.expected = {name=node.name,param2=node.param2 or 0}
							if api._save(current) then
								api.queue_build(village_id,id,active.actor)
							else
								step.expected = previous
							end
						end
					end
				end
			end
			if project.complete and not project.road_surface_key then
				completed_ids[#completed_ids + 1] = id
			end
		end
		local count = #completed_ids
		if count == 0 then
			repair_cursors[village_id] = nil
			return
		end
		local cursor = repair_cursors[village_id] or 1
		if cursor < 1 or cursor > count then cursor = 1 end
		local checks = math.min(MAX_PROJECT_REPAIRS_PER_PASS, count)
		for offset = 0, checks - 1 do
			local index = (cursor + offset - 1) % count + 1
			api.repair_build(village_id, completed_ids[index])
		end
		local next_cursor = (cursor + checks - 1) % count + 1
		repair_cursors[village_id] = next_cursor
	end
end
