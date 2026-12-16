-- Durable queueing, validation, and execution for wheat planting jobs.
return function(api, helpers)
local load = helpers.load
local save = helpers.save
local copy = helpers.copy
local expire = helpers.expire
local position = helpers.position
local same_position = helpers.same_position
local MAX_JOBS = helpers.MAX_JOBS

-- Persist the exact soil and standing positions for the wheat adapter.
function api.queue_wheat_plant(village_id, area_id, soil, standing, planned,
		resident_id)
	local site, err = api.inspect_default_wheat_plant_site(village_id, area_id, soil, standing)
	if not site then return nil, err end
	local village, load_error = load(village_id)
	if not village then return nil, load_error end
	for _, job in ipairs(village.jobs) do
		if job.work_pos and same_position(job.work_pos, soil) then
			return nil, "field site already queued"
		end
	end
	if #village.jobs >= MAX_JOBS or village.next_job > 2147483647 then
		return nil, "job limit reached"
	end
	local job = {kind="plant_wheat", role="farmer",
		priority=planned and 95 or 50,
		target=position(standing), work_pos=position(soil), area_id=area_id,
		expected={name="farming:soil_wet", param2=site.soil_param2},
		actor=site.actor, reach=1, planned=planned == true,
		resident=resident_id}
	return api.append_job_saved(village, job)
end

function api.check_wheat_plant_job(village_id, resident_id, job_id, token)
	if not api.has_job_lease(village_id, resident_id, job_id, token) then
		return nil, "lease not held"
	end
	local village, err = load(village_id)
	if not village then return nil, err end
	local job
	for _, candidate in ipairs(village.jobs) do
		if candidate.id == job_id and candidate.kind == "plant_wheat" then job = candidate; break end
	end
	if not job then return nil, "plant job unavailable" end
	local site, site_error = api.inspect_default_wheat_plant_site(
			village_id, job.area_id, job.work_pos, job.target)
	if not site then return nil, site_error end
	if site.actor ~= job.actor or site.soil_param2 ~= job.expected.param2 then
		return nil, "field site changed"
	end
	local object = api.get_active_resident(village_id, resident_id)
	local p = object and object:get_pos()
	if not p then return nil, "resident is not active" end
	if job.gallery_plan_id and
			(type(api.gallery_plan_access_valid) ~= "function" or
				not api.gallery_plan_access_valid(village, village.quarry_gallery,
					job.target, p)) then
		return nil, "gallery return route is no longer reachable"
	end
	local dx, dy, dz = p.x-job.work_pos.x, p.y-job.work_pos.y, p.z-job.work_pos.z
	if dx*dx + dy*dy + dz*dz > 6.25 then return nil, "resident out of reach" end
	local crop = {x=job.work_pos.x, y=job.work_pos.y+1, z=job.work_pos.z}
	if not core.line_of_sight(p, crop) then return nil, "field site obstructed" end
	return copy(job)
end

-- Save the exact carried seed before any map mutation. A prepared intent is
-- deliberately retained for reconciliation after unload or interruption.
function api.prepare_wheat_plant(village_id, resident_id, job_id, token)
	local checked, err = api.check_wheat_plant_job(village_id, resident_id, job_id, token)
	if not checked then return false, err end
	local village, load_error = load(village_id)
	if not village then return false, load_error end
	local resident = village.residents[resident_id]
	if not resident or resident.transfer then return false, "resident transfer pending" end
	local seed = ItemStack(resident.carried or "")
	if seed:get_name() ~= "farming:seed_wheat" or seed:get_count() ~= 1 then
		return false, "resident needs one wheat seed"
	end
	for _, job in ipairs(village.jobs) do
		if job.id == job_id and job.kind == "plant_wheat" then
			if job.plant_phase then return false, "planting already prepared" end
			job.plant_phase = "prepared"
			job.resident = resident_id
			job.seed_before = seed:to_string()
			if not save(village) then
				job.plant_phase, job.resident, job.seed_before = nil, nil, nil
				return false, "could not save planting intent"
			end
			return true
		end
	end
	return false, "plant job unavailable"
end

-- Invoke Default Game's placement so its timer and node callbacks are kept.
-- Keep the intent after success until independently saved state is reconciled.
function api.commit_wheat_plant(village_id, resident_id, job_id, token)
	local checked, err = api.check_wheat_plant_job(village_id, resident_id, job_id, token)
	if not checked then return false, err end
	local village, load_error = load(village_id)
	if not village then return false, load_error end
	local resident = village.residents[resident_id]
	local job
	for _, candidate in ipairs(village.jobs) do
		if candidate.id == job_id and candidate.kind == "plant_wheat" then job = candidate; break end
	end
	if not job or job.plant_phase ~= "prepared" or job.resident ~= resident_id or
			not resident or resident.transfer or resident.carried ~= job.seed_before then
		return false, "planting intent changed"
	end
	local object=api.get_active_resident(village_id,resident_id)
	if not object or type(api.place_default_wheat_seed) ~= "function" then
		return false,"farming unavailable or resident is not active"
	end
	local crop = {x=job.work_pos.x, y=job.work_pos.y+1, z=job.work_pos.z}
	local remaining = api.place_default_wheat_seed(ItemStack(job.seed_before),object,
			{type="node", under=job.work_pos, above=crop})
	local node = core.get_node_or_nil(crop)
	-- Farming may advance a plant through its callbacks. Accept only the
	-- normal seed and wheat stages, just as managed-harvest replanting does.
	if not remaining or not node or
			(node.name ~= "farming:seed_wheat" and not node.name:match("^farming:wheat_[1-8]$")) or
			(not remaining:is_empty() and remaining:to_string() ~= job.seed_before) then
		return false, "placement requires inspection"
	end
	-- Placement can invoke callbacks. Reload and revalidate before writing so a
	-- callback cannot cause an older village snapshot to overwrite its changes.
	village, load_error = load(village_id)
	if not village or not api.has_job_lease(village_id, resident_id, job_id, token) then
		return false, "placement requires inspection"
	end
	resident = village.residents[resident_id]
	job = nil
	for _, candidate in ipairs(village.jobs) do
		if candidate.id == job_id and candidate.kind == "plant_wheat" then job = candidate; break end
	end
	if not job or job.plant_phase ~= "prepared" or job.resident ~= resident_id or
			not resident or resident.transfer or resident.carried ~= job.seed_before then
		return false, "placement requires inspection"
	end
	resident.carried = ""
	job.plant_phase = "committed"
	if not save(village) then return false, "plant placed but village state could not be saved" end
	return true
end

api.register_job_handler("plant_wheat", function(job, object, village_id, resident_id, lease)
	if job.plant_phase ~= "prepared" and
			not api.prepare_wheat_plant(village_id, resident_id, lease.job_id, lease.token) then
		return "retry"
	end
	-- Keep the journal until the independent map and resident state can be checked.
	api.commit_wheat_plant(village_id, resident_id, lease.job_id, lease.token)
	return "retry"
end)

-- Explicit recovery only resets an unchanged, unleased intent. A changed crop
-- can reflect a placement or a player edit and remains available for inspection.
function api.retry_wheat_plant(village_id, job_id, actor)
	local village, err = load(village_id)
	if not village then return false, err end
	if expire(village_id)[job_id] then return false, "job is leased" end
	for _, job in ipairs(village.jobs) do
		if job.id == job_id and job.kind == "plant_wheat" and job.plant_phase == "prepared" then
			if actor ~= job.actor then return false, "invalid actor" end
			local resident = village.residents[job.resident]
			if not resident or resident.transfer or resident.carried ~= job.seed_before then
				return false, "carried seed changed"
			end
			local site, site_error = api.inspect_default_wheat_plant_site(
					village_id, job.area_id, job.work_pos, job.target)
			if not site then return false, site_error end
			if site.actor ~= actor or site.soil_param2 ~= job.expected.param2 then
				return false, "field site changed"
			end
			job.plant_phase, job.seed_before, job.resident = nil, nil, nil
			if not save(village) then return false, "could not save planting retry" end
			return true
		end
	end
	return false, "no prepared planting"
end

function api.acknowledge_wheat_plant(village_id, job_id, actor)
	local village, err = load(village_id)
	if not village then return false, err end
	if expire(village_id)[job_id] then return false, "job is leased" end
	for index, job in ipairs(village.jobs) do
		if job.id == job_id and job.kind == "plant_wheat" and job.plant_phase == "committed" then
			if actor ~= job.actor then return false, "invalid actor" end
			local resident = village.residents[job.resident]
			if not resident or resident.transfer or (resident.carried or "") ~= "" then
				return false, "resident carry changed"
			end
			local crop = {x=job.work_pos.x, y=job.work_pos.y+1, z=job.work_pos.z}
			if not api.is_safe_node_position(job.work_pos) or not api.is_safe_node_position(crop) or
					core.is_protected(job.work_pos, actor) or core.is_protected(crop, actor) then
				return false, "field unavailable or protected"
			end
			local node = core.get_node_or_nil(crop)
			if not node or (node.name ~= "farming:seed_wheat" and
					not node.name:match("^farming:wheat_[1-8]$")) then
				return false, "expected wheat unavailable"
			end
			table.remove(village.jobs, index)
			if not save(village) then return false, "could not save planting acknowledgement" end
			return true
		end
	end
	return false, "no committed planting"
end

-- Explicitly accept a possibly completed placement after inspecting the
-- independently persisted field. The original carried seed is consumed once.
function api.accept_wheat_plant(village_id, job_id, actor)
	local village, err = load(village_id)
	if not village then return false, err end
	if expire(village_id)[job_id] then return false, "job is leased" end
	for _, job in ipairs(village.jobs) do
		if job.id == job_id and job.kind == "plant_wheat" and job.plant_phase == "prepared" then
			if actor ~= job.actor then return false, "invalid actor" end
			local resident = village.residents[job.resident]
			if not resident or resident.transfer or resident.carried ~= job.seed_before then
				return false, "carried seed changed"
			end
			local crop = {x=job.work_pos.x, y=job.work_pos.y+1, z=job.work_pos.z}
			if not api.is_safe_node_position(job.work_pos) or not api.is_safe_node_position(crop) or
					core.is_protected(job.work_pos, actor) or core.is_protected(crop, actor) then
				return false, "field unavailable or protected"
			end
			local node = core.get_node_or_nil(crop)
			if not node or (node.name ~= "farming:seed_wheat" and
					not node.name:match("^farming:wheat_[1-8]$")) then
				return false, "expected wheat unavailable"
			end
			resident.carried = ""
			job.plant_phase = "committed"
			if not save(village) then return false, "could not save accepted planting" end
			return true
		end
	end
	return false, "no prepared planting"
end

end
