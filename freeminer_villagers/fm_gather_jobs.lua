-- Queueing, leasing checks, and durable harvest phases for gather jobs.
return function(deps)
local api = deps.api
local copy = deps.copy
local expire = deps.expire
local load = deps.load
local position = deps.position
local same_position = deps.same_position
local save = deps.save
local valid_id = deps.valid_id
local MAX_JOBS = deps.MAX_JOBS

local function find_job(village, job_id)
	assert(type(core.native_mob_job_index) == "function",
		"native villager job index API is unavailable")
	local index = core.native_mob_job_index(village.jobs, job_id)
	local job = index and village.jobs[index]
	if job and job.id == job_id then return job end
	return nil
end

function api.queue_gather(village_id, area_id, work, standing, expected_name, planned,
		drop_name, managed, gallery_plan_id, assigned_resident)
	if assigned_resident ~= nil and (not gallery_plan_id or not valid_id(assigned_resident)) then
		return nil, "invalid gallery worker assignment"
	end
	if planned ~= nil and type(planned) ~= "boolean" then return nil, "invalid planned flag" end
	if gallery_plan_id ~= nil and (not valid_id(gallery_plan_id) or managed ~= nil) then
		return nil, "invalid gallery plan metadata"
	end
	if drop_name ~= nil and (type(drop_name) ~= "string" or #drop_name > 128 or
			not drop_name:match("^[%w_-]+:[%w_-]+$")) then return nil, "invalid drop name" end
	if type(expected_name) ~= "string" or not expected_name:match("^[%w_-]+:[%w_-]+$") then
		return nil, "invalid resource name"
	end
	local managed_fields
	if managed ~= nil then
		if type(managed) ~= "table" or
				(managed.adapter ~= "lumber" and managed.adapter ~= "wheat" and
						managed.adapter ~= "crop" and managed.adapter ~= "field_flora" and
						managed.adapter ~= "grade" and
						managed.adapter ~= "room_extension" and managed.adapter ~= "snow" and
						managed.adapter ~= "quarry_overburden" and managed.adapter ~= "quarry_descent" and
						managed.adapter ~= "quarry_descent_clearance" and
						managed.adapter ~= "quarry_escape" and
						managed.adapter ~= "stuck_path_cut" and
						managed.adapter ~= "path_repair_cut") or
				not valid_id(managed.role) or
				(managed.adapter ~= "grade" and managed.adapter ~= "field_flora" and
					managed.adapter ~= "room_extension" and
					managed.adapter ~= "snow" and managed.adapter ~= "quarry_overburden" and
						managed.adapter ~= "quarry_descent" and
						managed.adapter ~= "quarry_descent_clearance" and
						managed.adapter ~= "quarry_escape" and
						managed.adapter ~= "stuck_path_cut" and
						managed.adapter ~= "path_repair_cut" and
					(type(managed.seed) ~= "string" or
					#managed.seed > 128 or not managed.seed:match("^[%w_-]+:[%w_-]+$"))) then
			return nil, "invalid managed gather metadata"
		end
		if managed.priority ~= nil and
				(type(managed.priority) ~= "number" or managed.priority % 1 ~= 0 or
					managed.priority < 0 or managed.priority > 100) then
			return nil, "invalid managed gather priority"
		end
		managed_fields = {managed_adapter = managed.adapter, role = managed.role}
		managed_fields.priority = managed.priority
		if managed.adapter == "grade" or managed.adapter == "room_extension" then
			if not valid_id(managed.plan_id) then return nil, "invalid managed work plan metadata" end
			if managed.adapter == "grade" then
				managed_fields.grade_plan_id = managed.plan_id
			else
				managed_fields.room_extension_id = managed.plan_id
			end
		else
			managed_fields.sapling_name = managed.seed
		end
		if managed.adapter == "lumber" then
			local fields = managed.fields
			if type(fields) ~= "table" or type(fields.tree_key) ~= "string" or
					#fields.tree_key == 0 or #fields.tree_key > 256 or
					not position(fields.tree_base) or type(fields.tree_cells) ~= "table" or
					#fields.tree_cells < 1 or #fields.tree_cells > 4 or
					type(fields.sapling_reservation) ~= "table" then
				return nil, "invalid lumber gather metadata"
			end
			local cells = {}
			for index, cell in ipairs(fields.tree_cells) do
				cells[index] = position(cell)
				if not cells[index] then return nil, "invalid lumber tree cell" end
			end
			local reservation = fields.sapling_reservation
			if type(reservation.index) ~= "number" or reservation.index % 1 ~= 0 or
					reservation.index < 1 or reservation.index > 32 or
					reservation.name ~= managed.seed or reservation.count ~= 1 then
				return nil, "invalid sapling reservation"
			end
			managed_fields.tree_key = fields.tree_key
			managed_fields.tree_base = position(fields.tree_base)
			managed_fields.tree_cells = cells
			managed_fields.sapling_reservation = {index = reservation.index,
				name = reservation.name, count = reservation.count}
		elseif managed.adapter == "wheat" then
			local reservation = type(managed.fields) == "table" and
				managed.fields.sapling_reservation
			if type(reservation) ~= "table" or
					type(reservation.index) ~= "number" or reservation.index % 1 ~= 0 or
					reservation.index < 1 or reservation.index > 32 or
					reservation.name ~= managed.seed or reservation.count ~= 1 then
				return nil, "invalid wheat seed reservation"
			end
			managed_fields.sapling_reservation = {index=reservation.index,
				name=reservation.name,count=reservation.count}
		elseif managed.adapter == "crop" then
			local fields = managed.fields
			local crop_mod, crop_name, crop_stage
			if type(fields) == "table" and type(fields.crop_node) == "string" then
				crop_mod, crop_name, crop_stage =
						fields.crop_node:match("^([%w_-]+):([%w_-]+)_(%d+)$")
			end
			if type(fields) ~= "table" or type(fields.crop_node) ~= "string" or
					#fields.crop_node > 128 or
					not fields.crop_node:match("^[%w_-]+:[%w_-]+$") or
					type(fields.soil_node) ~= "string" or #fields.soil_node > 128 or
					not fields.soil_node:match("^[%w_-]+:[%w_-]+$") or
					not crop_mod or managed.seed ~= crop_mod .. ":seed_" .. crop_name or
					type(crop_stage) ~= "string" then
				return nil, "invalid managed crop metadata"
			end
			managed_fields.crop_node = fields.crop_node
			managed_fields.soil_node = fields.soil_node
			local reservation = fields.sapling_reservation
			if type(reservation) ~= "table" or
					type(reservation.index) ~= "number" or reservation.index % 1 ~= 0 or
					reservation.index < 1 or reservation.index > 32 or
					reservation.name ~= managed.seed or reservation.count ~= 1 then
				return nil, "invalid crop seed reservation"
			end
			managed_fields.sapling_reservation = {index=reservation.index,
				name=reservation.name,count=reservation.count}
		elseif managed.adapter == "field_flora" then
			local soil = type(managed.fields) == "table" and
				position(managed.fields.soil)
			if not soil then return nil, "invalid field clearance metadata" end
			managed_fields.field_soil = soil
		elseif managed.adapter == "snow" then
			local fields = managed.fields
			local road_pos = type(fields) == "table" and position(fields.road_pos)
			if not road_pos or type(fields.road_expected) ~= "number" or
					fields.road_expected % 1 ~= 0 or fields.road_expected < 0 or
					fields.road_expected > 255 then
				return nil, "invalid snow road metadata"
			end
			managed_fields.snow_road_pos = road_pos
			managed_fields.snow_road_expected = fields.road_expected
		elseif managed.adapter == "path_repair_cut" then
			local hole = type(managed.fields) == "table" and position(managed.fields.hole)
			local stockpile = type(managed.fields) == "table" and position(managed.fields.stockpile)
			if not hole or not stockpile then return nil, "invalid path repair metadata" end
			managed_fields.path_repair_hole = hole
			managed_fields.path_repair_stock_target = stockpile
		elseif managed.adapter == "quarry_escape" then
			local hole = type(managed.fields) == "table" and position(managed.fields.hole)
			if not hole then return nil, "invalid quarry escape metadata" end
			managed_fields.quarry_escape_hole = hole
		elseif managed.adapter == "stuck_path_cut" then
			local stuck_from = type(managed.fields) == "table" and
				position(managed.fields.stuck_from)
			local stuck_target = type(managed.fields) == "table" and
				position(managed.fields.stuck_target)
			local stuck_detour = type(managed.fields) == "table" and
				managed.fields.stuck_detour
			local stuck_depth = type(managed.fields) == "table" and
				managed.fields.stuck_depth
			if not stuck_from or not stuck_target then
				return nil, "invalid stuck-path metadata"
			end
			if stuck_detour ~= nil and type(stuck_detour) ~= "boolean" then
				return nil, "invalid stuck-path detour metadata"
			end
			if stuck_depth ~= nil and (type(stuck_depth) ~= "number" or
					stuck_depth % 1 ~= 0 or stuck_depth < 1 or stuck_depth > 4) then
				return nil, "invalid stuck-path depth metadata"
			end
			managed_fields.stuck_from = stuck_from
			managed_fields.stuck_target = stuck_target
			managed_fields.stuck_detour = stuck_detour
			managed_fields.stuck_depth = stuck_depth
		elseif managed.fields ~= nil then
			return nil, "unexpected wheat gather metadata"
		end
	end
	local interaction_radius = managed_fields and
		(managed_fields.managed_adapter == "quarry_descent_clearance" or
			managed_fields.managed_adapter == "quarry_escape" or
			managed_fields.managed_adapter == "stuck_path_cut") and
		api.QUARRY_DESCENT_CLEARANCE_REACH or nil
	local site, err = api.inspect_resource_site(village_id, area_id, work, standing,
		nil, interaction_radius)
	if not site then return nil, err end
	if site.name ~= expected_name then return nil, "resource changed" end
	if managed_fields and managed_fields.managed_adapter == "snow" then
		local road_pos = managed_fields.snow_road_pos
		local road = road_pos and api.is_safe_node_position(road_pos) and
			core.get_node_or_nil(road_pos)
		if not road or not api.is_safe_road_surface(road) or
				work.x ~= road_pos.x or work.y ~= road_pos.y + 1 or work.z ~= road_pos.z or
				(road.param2 or 0) ~= managed_fields.snow_road_expected or
				core.is_protected(road_pos, site.actor) or
				core.is_protected(road_pos, "") then
			return nil, "snow road changed"
		end
	end
	local village, load_error = load(village_id)
	if not village then return nil, load_error end
	if gallery_plan_id and (not api.gallery_plan_target_matches or
			not api.gallery_plan_target_matches(village.quarry_gallery, gallery_plan_id, work)) then
		return nil, "gallery mining plan changed"
	end
	if managed_fields and (managed_fields.grade_plan_id or managed_fields.room_extension_id) then
		local plan = managed_fields.grade_plan_id and village.grade_plan or village.room_extension
		local expected_plan_id = managed_fields.grade_plan_id or managed_fields.room_extension_id
		if not plan or plan.id ~= expected_plan_id or plan.actor ~= site.actor or
				not plan.area or plan.area.id ~= area_id then
			return nil, "managed work plan changed"
		end
		local authorized_cut = false
		for _, cut in ipairs(plan.cuts or {}) do
			if same_position(cut.pos, work) and cut.expected.name == site.name and
					(cut.expected.param2 or 0) == site.param2 then
				authorized_cut = true
				break
			end
		end
		if not authorized_cut then return nil, "resource is not in the grading plan" end
	end
	for _, job in ipairs(village.jobs) do
		if job.work_pos and same_position(job.work_pos, work) then return nil, "resource already queued" end
	end
	if #village.jobs >= MAX_JOBS or village.next_job > 2147483647 then
		return nil, "job limit reached"
	end
	-- Quarry side-clearance cuts are performed from the adjacent verified
	-- staircase tread. The tread can be a full node from the clearance stance;
	-- allowing that interaction radius avoids making the resident climb onto the
	-- lip it is trying to clear.
	local reach = managed_fields and
		(managed_fields.managed_adapter == "quarry_descent_clearance" or
			managed_fields.managed_adapter == "quarry_escape") and 2 or 1
	local job = {id=village.next_job, kind="gather", role="gatherer", priority=50,
		target=position(standing), work_pos=position(work), area_id=area_id,
		expected={name=site.name, param2=site.param2}, actor=site.actor, reach=reach,
		planned=planned == true, drop_name=drop_name or expected_name}
	if managed_fields then
		job.managed_adapter = managed_fields.managed_adapter
		job.role = managed_fields.role
		job.priority = managed_fields.priority or job.priority
		job.sapling_name = managed_fields.sapling_name
		job.grade_plan_id = managed_fields.grade_plan_id
		job.room_extension_id = managed_fields.room_extension_id
		job.tree_key = managed_fields.tree_key
		job.tree_base = managed_fields.tree_base
		job.tree_cells = managed_fields.tree_cells
		job.sapling_reservation = managed_fields.sapling_reservation
		job.crop_node = managed_fields.crop_node
		job.soil_node = managed_fields.soil_node
		job.field_soil = managed_fields.field_soil
		job.snow_road_pos = managed_fields.snow_road_pos
		job.snow_road_expected = managed_fields.snow_road_expected
		job.path_repair_hole = managed_fields.path_repair_hole
		job.path_repair_stock_target = managed_fields.path_repair_stock_target
		job.quarry_escape_hole = managed_fields.quarry_escape_hole
		job.stuck_from = managed_fields.stuck_from
		job.stuck_target = managed_fields.stuck_target
		job.stuck_detour = managed_fields.stuck_detour
		job.stuck_depth = managed_fields.stuck_depth
	end
	job.gallery_plan_id = gallery_plan_id
	job.resident = assigned_resident
	village.next_job = village.next_job + 1
	village.jobs[#village.jobs + 1] = job
	if not save(village) then
		village.jobs[#village.jobs] = nil
		village.next_job = job.id
		return nil, "village storage unavailable"
	end
	return job.id
end

-- Refresh queued gather urgency from current unmet stock needs. Harvested loads
-- stay at the top so a worker returns committed materials before switching.
function api.update_gather_priorities(village_id, area_id, priorities)
	if type(area_id) ~= "string" or not valid_id(area_id) or type(priorities) ~= "table" then
		return false, "invalid gather priority update"
	end
	local village, err = load(village_id)
	if not village then return false, err end
	local active = expire(village_id)
	local changed = false
	for _, job in ipairs(village.jobs) do
		if job.kind == "gather" and job.area_id == area_id and job.expected then
			local priority = priorities[job.drop_name or job.expected.name]
			if job.harvest_phase == "harvested" then
				priority = 100
			end
			if type(priority) == "number" and priority == priority and
					priority % 1 == 0 and priority >= 0 and priority <= 100 and
					job.priority ~= priority then
				job.priority = priority
				changed = true
			end
		end
	end
	if changed and not save(village) then
		return false, "failed to save gather priorities"
	end
	return true
end

-- Re-rank queued, unleased work against the village's current reserve deficits.
-- Leased work keeps its urgency until the resident reaches a safe handoff.
function api.refresh_need_priorities(village_id, actor)
	local village, err = load(village_id)
	if not village then return false, err end
	if type(actor) ~= "string" then return false, "invalid stock actor" end
	local shortages, stock_error = api.get_stock_shortages(village_id, actor)
	if type(shortages) ~= "table" then
		return false, stock_error or "invalid stock shortage summary"
	end
	local meals = api.get_food_reserve(village_id, actor, api._meal_values,
			3)
	local active = expire(village_id)
	local urgency = {}
	local function nonnegative_number(value)
		if type(value) ~= "number" or value ~= value or value == math.huge or
				value == -math.huge then
			return 0
		end
		return math.max(0, value)
	end
	for _, shortage in ipairs(shortages) do
		if type(shortage) == "table" and type(shortage.name) == "string" then
			local unmet = api.unmet_stock_count(shortage)
			local desired = nonnegative_number(shortage.desired)
			if desired < 1 then desired = math.max(1, unmet) end
			local priority = unmet > 0 and math.min(100,
				30 + math.ceil(70 * math.min(1, unmet / desired))) or 15
			if api.is_food_resource and not api.is_food_resource(shortage.name) then
				priority = math.min(80, priority)
			end
			urgency[shortage.name] = priority
		end
	end
	if type(meals) == "table" and meals.reliable == true and
			type(meals.daily_budget) == "number" and meals.daily_budget >= 0 and
			meals.daily_budget == meals.daily_budget and
			meals.daily_budget ~= math.huge and
			type(meals.meals) == "number" and meals.meals >= 0 and
			meals.meals == meals.meals and meals.meals ~= math.huge then
		local daily = math.max(1, meals.daily_budget)
		local growth_reserve = (math.max(0,
			nonnegative_number(meals.residents)) + 1) * 3
		local needed = math.max(daily, growth_reserve)
		local deficit = math.max(0, needed - meals.meals)
		-- Keep food supply ahead of optional construction whenever the village
		-- falls below the reserve needed for current residents and one recruit.
		urgency["__food"] = deficit > 0 and math.min(100,
			96 + math.ceil(4 * math.min(1, deficit / needed))) or 20
	end
	local changed = false
	for _, job in ipairs(village.jobs) do
		local food_farm_job = job.kind == "plant_wheat" or
			job.kind == "fetch_wheat_seed" or
			job.kind == "prepare_soil" and
				(job.crop_seed == "farming:seed_wheat" or not job.crop_seed) or
			job.kind == "fetch_tool" and api.is_farming_hoe and
				api.is_farming_hoe(job.tool) or
			job.kind == "gather" and job.managed_adapter == "wheat"
		if (not active[job.id] or job.kind == "gather") and
				(not job.resident or food_farm_job or job.kind == "gather") then
			local priority
			if job.kind == "gather" and job.expected then
				priority = urgency[job.drop_name or job.expected.name]
				if job.managed_adapter == "wheat" and urgency["__food"] then
					priority = math.max(priority or 0, urgency["__food"])
				end
				if job.harvest_phase == "harvested" then priority = 100 end
			elseif food_farm_job then
				priority = urgency["__food"]
			elseif job.kind == "cook" then
				priority = urgency["__food"]
			elseif job.kind == "process" then
				priority = urgency[job.output]
				local food_chain = api._meal_values and
					api._meal_values[job.output] ~= nil
				if not food_chain and type(job.input) == "string" then
					food_chain = job.input == "farming:wheat" or
						job.input == "farming:flour" or
						(api._meal_values and api._meal_values[job.input] ~= nil)
				end
				if not food_chain then
					local inputs = type(job.inputs) == "table" and job.inputs or {}
					for name in pairs(inputs) do
						if name == "farming:wheat" or name == "farming:flour" or
								api._meal_values and api._meal_values[name] ~= nil then
							food_chain = true
							break
						end
					end
				end
				if food_chain and urgency["__food"] then
					priority = math.max(priority or 0, urgency["__food"])
				end
			end
			if priority and priority ~= job.priority then
				job.priority = priority
				changed = true
			end
		end
	end
	if changed and not save(village) then
		return false, "failed to save village need priorities"
	end
	return true
end

-- Adapters must call this immediately before their own interaction checks and
-- commit. It refuses changed areas, nodes, protection, leases, and workers.
function api.check_gather_job(village_id, resident_id, job_id, token)
	if not api.has_job_lease(village_id, resident_id, job_id, token) then
		return nil, "lease not held"
	end
	local village, err = load(village_id)
	if not village then return nil, err end
	local job
	for _, candidate in ipairs(village.jobs) do
		if candidate.id == job_id and candidate.kind == "gather" then job = candidate; break end
	end
	if not job then return nil, "gather job unavailable" end
	local site, site_error = api.inspect_resource_site(
			village_id, job.area_id, job.work_pos, job.target, job.expected,
			(job.managed_adapter == "quarry_descent_clearance" or
				job.managed_adapter == "quarry_escape") and
				api.QUARRY_DESCENT_CLEARANCE_REACH or nil)
	if not site then return nil, site_error end
	if site.actor ~= job.actor then return nil, "area policy changed" end
	if job.gallery_plan_id and (not api.gallery_plan_target_matches or
			not api.gallery_plan_target_matches(village.quarry_gallery,
				job.gallery_plan_id, job.work_pos)) then
		return nil, "gallery mining plan changed"
	end
	local object = api.get_active_resident(village_id, resident_id)
	local p = object and object:get_pos()
	if not p then return nil, "resident is not active" end
	local dx, dy, dz = p.x-job.work_pos.x, p.y-job.work_pos.y, p.z-job.work_pos.z
	if job.managed_adapter == "lumber" and dy < 0 then dy = math.min(0, dy + 1) end
	if dx*dx + dy*dy + dz*dz > 6.25 then return nil, "resident out of reach" end
	return copy(job)
end

function api.cancel_gallery_gather_job(village_id, plan_id)
	if type(plan_id) ~= "string" then return false, "invalid gallery plan id" end
	local village, err = load(village_id)
	if not village then return false, err end
	for index, job in ipairs(village.jobs or {}) do
		if job.kind == "gather" and job.gallery_plan_id == plan_id then
			if job.harvest_phase then
				return false, "harvest already started and needs reconciliation"
			end
			table.remove(village.jobs, index)
			if not save(village) then
				table.insert(village.jobs, index, job)
				return false, "could not save gallery job cancellation"
			end
			local active = expire(village_id)
			local lease = active[job.id]
			if lease then
				local released, release_error = api.release(village_id,
					lease.resident, job.id, lease.token)
				if not released then
					-- The durable job is already gone. Keep the stale/unknown
					-- lease visible for normal expiry rather than silently
					-- bypassing reservation or native ownership cleanup.
					core.log("warning", "[fm_villagers] event=gallery_cancel_release_failed " ..
						"village=" .. village_id .. " job=" .. tostring(job.id) ..
						" reason=" .. tostring(release_error))
				end
			end
			return true
		end
	end
	return true
end

function api.get_claimed_gather_job(village_id, resident_id, job_id, token)
	if not api.has_job_lease(village_id, resident_id, job_id, token) then
		return nil, "lease not held"
	end
	local village, err = load(village_id)
	if not village then return nil, err end
	local job = core.native_village_copy_job(village.jobs, job_id, "gather")
	if job then return job end
	return nil, "gather job unavailable"
end

function api.prepare_gather_harvest(village_id, resident_id, job_id, token)
	local checked, err = api.check_gather_job(village_id, resident_id, job_id, token)
	if not checked then return false, err end
	local village = load(village_id)
	local resident = village.residents[resident_id]
	if not resident or resident.transfer or (resident.carried and resident.carried ~= "") then
		return false, "resident carrying or reconciling another item"
	end
	if checked.gallery_plan_id then
		local object = api.get_active_resident(village_id, resident_id)
		local worker_position = object and object:get_pos()
		if not worker_position or not api.gallery_plan_access_valid or
				not api.gallery_plan_access_valid(village, village.quarry_gallery,
					checked.target, worker_position) then
			return false, "gallery return route is no longer reachable"
		end
	end
	local job = find_job(village, job_id)
	if not job then return false, "job unavailable" end
	if job.harvest_phase then return false, "harvest already started" end
	job.harvest_phase = "prepared"
	job.harvest_resident = resident_id
	job.resident = resident_id
	if not save(village) then
		job.harvest_phase, job.harvest_resident, job.resident = nil, nil, nil
		return false, "could not save harvest intent"
	end
	return true

end

function api.finish_gather_harvest(village_id, resident_id, job_id, token, source_guid)
	if not api.has_job_lease(village_id, resident_id, job_id, token) then
		return false, "lease not held"
	end
	if type(source_guid) ~= "string" or #source_guid > 128 then return false, "invalid source" end
	local village, err = load(village_id)
	if not village then return false, err end
	local job = find_job(village, job_id)
	if not job or job.kind ~= "gather" or job.harvest_phase ~= "prepared" or
			job.harvest_resident ~= resident_id then
		return false, "harvest intent unavailable"
	end
	if not api.is_safe_node_position(job.work_pos) then return false, "worksite outside node API range" end
	local node = core.get_node_or_nil(job.work_pos)
	if not node or node.name == "ignore" or
			(node.name == job.expected.name and (node.param2 or 0) == job.expected.param2) then
		return false, "harvest not confirmed"
	end
	job.harvest_phase = "harvested"
	job.source_guid = source_guid
	if not save(village) then return false, "harvest found but village state could not be saved" end
	if api._track_harvest_drop then api._track_harvest_drop(village_id, job.id, source_guid) end
	return true

end

-- A dropped item can expire while its harvested job is still saved. Reset a
-- missing-drop journal only when the original node is still present, so the
-- work can be safely attempted again by any resident.
function api.reset_missing_gather_drop(village_id, resident_id, job_id, token,
		source_guid)
	if not api.has_job_lease(village_id, resident_id, job_id, token) then
		return false, "lease not held"
	end
	local village, err = load(village_id)
	if not village then return false, err end
	local job = find_job(village, job_id)
	if not job or job.kind ~= "gather" or job.harvest_phase ~= "harvested" or
			job.source_guid ~= source_guid then
		return false, "harvested gather job unavailable"
	end
	if not api.is_safe_node_position(job.work_pos) then
		return false, "worksite outside node API range"
	end
	local node = core.get_node_or_nil(job.work_pos)
	if not node or node.name == "ignore" then return false, "worksite unavailable" end
	if node.name ~= job.expected.name or
			(node.param2 or 0) ~= (job.expected.param2 or 0) then
		return false, "resource already changed"
	end
	local previous = {job.harvest_phase, job.harvest_resident,
		job.source_guid, job.resident}
	job.harvest_phase, job.harvest_resident = nil, nil
	job.source_guid, job.resident = nil, nil
	if not save(village) then
		job.harvest_phase, job.harvest_resident = previous[1], previous[2]
		job.source_guid, job.resident = previous[3], previous[4]
		return false, "could not save missing-drop recovery"
	end
	return true

end

end
