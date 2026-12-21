-- Recover unleased work when its selected worker or reserved material is stale.
local api = freeminer_villagers

local function snapshot_fields(job, keys)
	local fields = {}
	for _, key in ipairs(keys) do
		fields[#fields+1] = {key=key,value=job[key]}
	end
	return fields
end

local function restartable(job)
	if job.kind == "gather" then
		-- Unstarted gathers have not changed the world. A harvested pickup can
		-- also move to another resident because its exact source entity is
		-- journaled. Prepared harvests must stay pinned for reconciliation.
		return not job.harvest_phase or
			(job.harvest_phase == "harvested" and
				type(job.source_guid) == "string" and job.source_guid ~= "")
	end
	if job.kind == "build" then return not job.build_item end
	if job.kind == "path_repair_fill" then return not job.fill_phase end
	if job.kind == "process" then
		return not job.processed and not job.processing_phase
	end
	if job.kind == "cook" then
		return not job.phase and not job.pending and not job.input_item and
			not job.fuel_item and not job.return_fuel_state
	end
	if job.kind == "clear_water" then
		return not job.bucket_before and not job.bucket_after and not job.pending
	end
	if job.kind == "fetch_tool" or job.kind == "fetch_wheat_seed" or
			job.kind == "fetch_crop_seed" then
		return true
	end
	if job.kind == "prepare_soil" then
		return not job.seed_before and not job.plant_phase
	end
	if job.kind == "plant_wheat" or job.kind == "plant_crop" or job.kind == "replant" then
		return not job.seed_before and not job.plant_phase and not job.returning_seed
	end
	return false
end

function api.recover_unleased_job_assignments(village, active)
	if type(village) ~= "table" or type(village.residents) ~= "table" or
			type(village.jobs) ~= "table" or type(active) ~= "table" then
		return nil, "invalid assignment recovery state"
	end
	local busy = {}
	for _, lease in pairs(active) do
		if type(lease) == "table" and type(lease.resident) == "string" then
			busy[lease.resident] = true
		end
	end
	local changed = {}
	local retired_empty_deliveries = {}
	for index=#village.jobs,1,-1 do
		local job=village.jobs[index]
		local required_by_another_job = false
		for _, parent in ipairs(village.jobs) do
			if parent ~= job then
				for _, dependency in ipairs(parent.depends_on or {}) do
					if dependency == job.id then
						required_by_another_job = true
						break
					end
				end
			end
			if required_by_another_job then break end
		end
		local resident=job.resident and village.residents[job.resident]
		local pending=resident and not resident.transfer and
			(resident.carried or "")=="" and
			api.resident_inventory_pending_delivery_count and
			api.resident_inventory_pending_delivery_count(village,resident)
		local empty_delivery=job.kind=="deliver" and job.inventory_delivery and
			not active[job.id] and not job.source_job_id and
			not job.perimeter_retirement_receipt and not required_by_another_job and
			(not resident or pending==0)
		if empty_delivery then
			retired_empty_deliveries[#retired_empty_deliveries+1]={index=index,
				job=table.remove(village.jobs,index)}
		end
	end
	for _, job in ipairs(village.jobs) do
		local resident_id = job.resident
		local resident = resident_id and village.residents[resident_id]
		local prepared_harvest = job.kind == "gather" and
			job.harvest_phase == "prepared" and resident_id and
			not active[job.id] and not busy[resident_id] and
			(not resident or (not resident.transfer and
				(resident.carried or "") == ""))
		local harvest_node = prepared_harvest and job.work_pos and
			api.is_safe_node_position(job.work_pos) and core.get_node_or_nil(job.work_pos)
		local unchanged_harvest = harvest_node and type(job.expected) == "table" and
			harvest_node.name == job.expected.name and
			(harvest_node.param2 or 0) == (job.expected.param2 or 0)
		local prepared_cargo_mismatch = resident and not resident.transfer and
			job.kind == "build" and job.build_item and
			job.build_phase == "prepared" and
			(resident.carried or "") ~= job.build_item
		if prepared_harvest and unchanged_harvest then
			changed[#changed + 1] = {job=job, resident=resident_id,
				harvest_phase=job.harvest_phase, harvest_resident=job.harvest_resident}
			job.harvest_phase, job.harvest_resident, job.resident = nil, nil, nil
		elseif resident_id and not active[job.id] and not busy[resident_id] then
			if prepared_cargo_mismatch then
				local target = job.stock_target and api._position(job.stock_target, true) or
					api._position(village.stockpile, true)
				changed[#changed + 1] = {job=job, resident=resident_id,
					build_item=job.build_item, build_phase=job.build_phase,
					before=job.before, target=job.target, can_resume=false}
				job.build_item, job.build_phase, job.before = nil, nil, nil
				if target then job.target = api._copy(target) end
				job.resident = nil
			else
				local orphaned_build = not resident and job.kind == "build" and
					job.build_item and job.build_phase ~= "prepared" and
					job.build_phase ~= "placed"
				local orphaned_unstarted = not resident and restartable(job)
				if orphaned_build or orphaned_unstarted then
					local target = job.stock_target and api._position(job.stock_target, true) or
						api._position(village.stockpile, true)
					if orphaned_build then
						changed[#changed + 1] = {job=job, resident=resident_id,
							build_item=job.build_item, build_phase=job.build_phase,
							before=job.before, target=job.target, can_resume=false}
						job.build_item = nil
						job.build_phase, job.before = nil, nil
						if target then job.target = api._copy(target) end
					else
						changed[#changed + 1] = {job=job, resident=resident_id}
					end
					job.resident = nil
				elseif not resident and job.kind == "gather" and
						job.harvest_phase == "prepared" and harvest_node and
						harvest_node.name ~= "ignore" and not unchanged_harvest then
					changed[#changed+1] = {job=job,death_recovery="spent_harvest_discarded",
						fields=snapshot_fields(job,
							{"resident","harvest_phase","harvest_resident","source_guid","dispersed"})}
					-- The target changed after the saved harvest intent. Do not retry a
					-- potentially completed dig or leave the job assigned to a dead worker.
					job.resident, job.harvest_phase, job.harvest_resident = nil, nil, nil
					job.source_guid, job.dispersed = nil, true
				elseif not resident and job.kind == "build" and job.build_item and
						(job.build_phase == "prepared" or job.build_phase == "placed") and
						job.work_pos and api.is_safe_node_position(job.work_pos) then
					local node = core.get_node_or_nil(job.work_pos)
					if node and node.name ~= "ignore" then
						local placed = api._build_cell_matches and type(job.expected) == "table" and
							api._build_cell_matches(job.expected,node,job.work_pos) and
							not core.is_protected(job.work_pos,job.actor)
						changed[#changed+1] = {job=job,
							death_recovery=placed and "placed_node_committed" or "material_refetched",
							fields=snapshot_fields(job,
								{"resident","build_item","build_phase","before","target"})}
						job.resident, job.build_item, job.before = nil, nil, nil
						if placed then
							job.build_phase = "placed"
						else
							job.build_phase = nil
							local target = job.stock_target and
								api._position(job.stock_target,true) or
								api._position(village.stockpile,true)
							if target then job.target = api._copy(target) end
						end
					end
				elseif resident and not resident.transfer then
					local carried = resident.carried or ""
					local planting_job = job.kind == "replant" or
						job.kind == "plant_wheat" or job.kind == "plant_crop"
					local planting_seed = job.kind == "replant" and job.sapling or
						job.kind == "plant_crop" and job.seed_name or "farming:seed_wheat"
					local stale_planting = planting_job and job.plant_phase ~= "committed" and
						job.seed_before and carried == ""
					local planted = false
					if stale_planting and job.work_pos and planting_seed then
						local seed_mod, plant_name = planting_seed:match("^([%w_-]+):seed_([%w_-]+)$")
						local crop = {x=job.work_pos.x,y=job.work_pos.y +
							(seed_mod and 1 or 0),z=job.work_pos.z}
						local node = core.get_node_or_nil(crop)
						if node and node.name == planting_seed then
							planted = true
						elseif node and seed_mod and plant_name then
							local stage_mod, stage_name, stage = node.name:
								match("^([%w_-]+):([%w_-]+)_(%d+)$")
							local farming = rawget(_G, "farming")
							local plant = farming and farming.registered_plants and
								farming.registered_plants[plant_name]
							planted = stage_mod == seed_mod and
								stage_name == plant_name and plant and
								type(plant.steps) == "number" and
								type(stage) == "string" and tonumber(stage) <= plant.steps
						end
					end
					local stale_planting_state = stale_planting and {
						resident=job.resident, seed_before=job.seed_before,
						plant_phase=job.plant_phase, sapling_reservation=job.sapling_reservation,
						target=job.target, field_target=job.field_target}
					local prepared_node = job.kind == "build" and
						job.build_phase == "prepared" and job.work_pos and
						api.is_safe_node_position(job.work_pos) and
						core.get_node_or_nil(job.work_pos)
					local prepared_placed = prepared_node and
						type(job.expected) == "table" and api._build_cell_matches and
						api._build_cell_matches(job.expected, prepared_node, job.work_pos) and
						not core.is_protected(job.work_pos, job.actor)
					local stale_prepared = job.kind == "build" and job.build_item and
						job.build_phase == "prepared" and carried ~= job.build_item and
						not prepared_placed
					local stale_build = job.kind == "build" and job.build_item and
						job.build_phase ~= "prepared" and job.build_phase ~= "placed" and
						(carried == "" or carried ~= job.build_item)
					if stale_planting and planted then
						changed[#changed + 1] = {job=job, stale_planting=stale_planting_state,
							planting_committed=true}
						job.plant_phase = "committed"
						if job.kind == "replant" then job.resident = nil end
					elseif stale_planting then
						local target = job.stock_target and api._position(job.stock_target, true) or
							api._position(village.stockpile, true)
						changed[#changed + 1] = {job=job, stale_planting=stale_planting_state}
						job.resident, job.seed_before, job.plant_phase = nil, nil, nil
						job.sapling_reservation = nil
						if target then job.target = api._copy(target) end
					elseif stale_prepared then
						local target = job.stock_target and api._position(job.stock_target, true) or
							api._position(village.stockpile, true)
						changed[#changed + 1] = {job=job, resident=resident_id,
							build_item=job.build_item, build_phase=job.build_phase,
							before=job.before, target=job.target, can_resume=false}
						job.resident, job.build_item = nil, nil
						job.build_phase, job.before = nil, nil
						if target then job.target = api._copy(target) end
					elseif stale_build then
						local held = ItemStack(carried)
						local can_resume = not held:is_empty() and held:get_name() == job.item and
							held:get_count() == 1
						local target = job.stock_target and api._position(job.stock_target, true) or
							api._position(village.stockpile, true)
						changed[#changed + 1] = {job=job, resident=resident_id,
							build_item=job.build_item, build_phase=job.build_phase,
							before=job.before, target=job.target, can_resume=can_resume}
						job.resident = can_resume and resident_id or nil
						job.build_item = can_resume and held:to_string() or nil
						job.build_phase, job.before = nil, nil
						if not can_resume and target then job.target = api._copy(target) end
					elseif carried == "" and restartable(job) and not
							(job.kind == "gather" and
								job.managed_adapter == "stuck_path_cut") then
						changed[#changed + 1] = {job=job, resident=resident_id}
						job.resident = nil
					end
				end
			end
		end
	end
	if #changed == 0 and #retired_empty_deliveries == 0 then return true, false end
	if api._save(village) then
		for _, entry in ipairs(retired_empty_deliveries) do
			core.log("action", "[fm_villagers] event=stale_inventory_delivery_retired village=" ..
				tostring(village.id) .. " job=" .. tostring(entry.job.id) ..
				" resident=" .. tostring(entry.job.resident) ..
				" reason=no_pending_inventory")
		end
		for _, entry in ipairs(changed) do
			if entry.harvest_phase then
				core.log("action", "[freeminer_villagers] recovered stale harvest intent village=" ..
					tostring(village.id) .. " job=" .. tostring(entry.job.id) ..
					" result=reset_before_dig")
			end
			if entry.stale_planting then
				core.log("action", "[freeminer_villagers] recovered stale planting village=" ..
					tostring(village.id) .. " job=" .. tostring(entry.job.id) ..
					" kind=" .. tostring(entry.job.kind) ..
					" resident=" .. tostring(entry.stale_planting.resident) ..
					" result=" .. (entry.planting_committed and "committed" or "requeued"))
			end
			if entry.can_resume ~= nil then
				core.log("action", "[freeminer_villagers] recovered stale build assignment village=" ..
					tostring(village.id) .. " job=" .. tostring(entry.job.id) ..
					" resident=" .. tostring(entry.resident))
			end
			if entry.death_recovery then
				core.log("action", "[freeminer_villagers] event=dead_worker_job_recovered village=" ..
					tostring(village.id) .. " job=" .. tostring(entry.job.id) ..
					" kind=" .. tostring(entry.job.kind) ..
					" result=" .. entry.death_recovery)
			end
		end
		return true, true
	end
	for index=#retired_empty_deliveries,1,-1 do
		local entry=retired_empty_deliveries[index]
		table.insert(village.jobs,entry.index,entry.job)
	end
	for _, entry in ipairs(changed) do
		entry.job.resident = entry.resident
		for _, field in ipairs(entry.fields or {}) do
			entry.job[field.key] = field.value
		end
		if entry.can_resume ~= nil then
			entry.job.build_item, entry.job.build_phase = entry.build_item, entry.build_phase
			entry.job.before, entry.job.target = entry.before, entry.target
		end
		if entry.stale_planting then
			for key, value in pairs(entry.stale_planting) do entry.job[key] = value end
		end
		if entry.harvest_phase then
			entry.job.harvest_phase = entry.harvest_phase
			entry.job.harvest_resident = entry.harvest_resident
			entry.job.resident = entry.resident
		end
	end
	return nil, "could not save recovered job assignments"
end
