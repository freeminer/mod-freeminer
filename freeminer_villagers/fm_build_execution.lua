-- Build execution, recovery and planning for managed construction jobs.
return function(api, helpers)
	local copy = helpers.copy
	local repair_cursors = helpers.repair_cursors
	local MAX_PROJECT_REPAIRS_PER_PASS = helpers.MAX_PROJECT_REPAIRS_PER_PASS
	local validate_build_step = helpers.validate_build_step
	local rotated = helpers.rotated
	local oriented_step = helpers.oriented_step
	local project_template = helpers.project_template
	local restore_build_job_node = helpers.restore_build_job_node
	local present = helpers.present
	local normalize_partial_door = helpers.normalize_partial_door

	function api.execute_build_job(snapshot, object, village_id, resident_id, lease)
		local village=api._load(village_id)
		if not village or not api.has_job_lease(village_id,resident_id,lease.job_id,lease.token) then return "retry" end
		local job
		for _,candidate in ipairs(village.jobs) do if candidate.id==lease.job_id and candidate.kind=="build" then
			job=candidate;break
		end end
		if not job then return "done" end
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
			if not api.near(object:get_pos(),village.stockpile,2) then return "retry" end
				local project = village.projects and village.projects[job.project]
				if not validate_build_step(village, project,
						{work_pos=job.work_pos,target=job.standing,
							max_down=job.max_down,ignore_object=object,step=job.step},
						job.expected,job.actor,job.step) then
				return "retry"
			end
			api.resolve_transfer(village_id,resident_id,job.actor)
			village=api._load(village_id);resident=village.residents[resident_id]
			for _,candidate in ipairs(village.jobs) do if candidate.id==lease.job_id and candidate.kind=="build" then
			job=candidate;break
		end end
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
			for _,candidate in ipairs(village.jobs) do if candidate.id==lease.job_id and candidate.kind=="build" then
			job=candidate;break
		end end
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
				api.queue_delivery(village_id,resident_id,job.actor)
				return "done"
			end
			return "retry"
		end
		if resident.transfer or resident.carried~=job.build_item then return "wait" end
		local source=ItemStack(job.build_item)
		local node=core.get_node_or_nil(job.work_pos)
		local under=core.get_node_or_nil(job.support)
		if not node or not under then return "retry" end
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
			return "retry"
		end
		if remainder and not remainder:is_empty() then return "retry" end
		village=api._load(village_id);resident=village.residents[resident_id]
		for _,candidate in ipairs(village.jobs) do if candidate.id==lease.job_id and candidate.kind=="build" then
			job=candidate;break
		end end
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
			if not project.complete and not project.next_step and not project.repair_scan and
					not project.road_surface_key and not project.repair_suspended then
				local found = false
				for _, job in ipairs(village.jobs) do if job.project == id then found = true; break end end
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
				local found = false
				for _, job in ipairs(village.jobs) do if job.project == id then found=true end end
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
				if not found and not project.complete then api.queue_build(village_id, id, project.actor) end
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
