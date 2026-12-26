-- Bounded field surveys, seed pickup, and shortage-driven Farming crops.
local api = freeminer_villagers
local function village_view(id, fields)
	if type(core) == "table" and
			type(core.native_village_store_fields) == "function" then
		local view = core.native_village_store_fields(id, fields)
		if view then return view end
	end
	return api._load(id)
end
local function is_farming_hoe(value)
	return api.is_farming_hoe and api.is_farming_hoe(value) == true
end
local function is_farming_replant(job)
	return job.kind == "replant" and (type(job.sapling) ~= "string" or
			job.sapling:match("^[%w_-]+:seed_") ~= nil)
end
local cursors = {}

local function area_cursor(kind, village_id, area)
	local key = kind .. ":" .. village_id .. ":" .. area.id
	local signature = table.concat({area.actor, area.min.x, area.min.y, area.min.z,
		area.max.x, area.max.y, area.max.z}, ":")
	local state = cursors[key]
	if not state or state.signature ~= signature then
		state = {signature = signature, cursor = 0}
		cursors[key] = state
	end
	return state
end

local function crop_from_seed(seed_name)
	local modname, plantname
	if type(seed_name) == "string" then
		modname, plantname = seed_name:match("^([%w_-]+):seed_([%w_-]+)$")
	end
	local farming_mod = rawget(_G, "farming")
	local plant = plantname and farming_mod and farming_mod.registered_plants and
			farming_mod.registered_plants[plantname]
	local stage_one = modname and modname .. ":" .. plantname .. "_1"
	if not plant or not stage_one or not core.registered_nodes[stage_one] or
			not core.registered_items[seed_name] then
		return nil
	end
	return {modname=modname, plantname=plantname, seed=seed_name,
		node=stage_one, harvest=modname .. ":" .. plantname, steps=plant.steps}
end

local function crop_stage_matches(crop, node)
	if not crop or not node then return false end
	if node.name == crop.seed then return true end
	local modname, plantname, stage = node.name:match("^([%w_-]+):([%w_-]+)_(%d+)$")
	return modname == crop.modname and plantname == crop.plantname and
		type(crop.steps) == "number" and tonumber(stage) and
		tonumber(stage) <= crop.steps and
		core.get_item_group(node.name, crop.plantname) > 0
end

function api.queue_registered_crop_plant(village_id, area_id, soil, standing,
		seed_name, resident_id, planned)
	local village = village_view(village_id,
		{"jobs", "residents", "resource_areas"})
	local crop = crop_from_seed(seed_name)
	local area = village and api.area_for(village, area_id)
	if not village or not crop or not area or area.kind ~= "field" or
			(resident_id and not village.residents[resident_id]) then
		return nil, "invalid registered crop planting request"
	end
	if resident_id then
		local resident = village.residents[resident_id]
		local carried = ItemStack(resident.carried or "")
		if resident.transfer or carried:get_name() ~= seed_name or carried:get_count() ~= 1 then
			return nil, "assigned resident does not carry one matching seed"
		end
		for _, job in ipairs(village.jobs) do
			if job.resident == resident_id then
				return nil, "assigned resident already has village work"
			end
		end
	end
	local site, err = api.inspect_registered_crop_plant_site(
		village_id, area_id, soil, standing, seed_name)
	if not site then return nil, err end
	for _, job in ipairs(village.jobs) do
		if job.work_pos and api.near(job.work_pos, soil, 0.01) then
			return nil, "field site already queued"
		end
	end
	local job = {kind="plant_crop", role="farmer", priority=52,
		target=api._copy(standing), work_pos=api._copy(soil), area_id=area_id,
		crop_node=crop.node, seed_name=seed_name, expected={name=site.soil_name,
		param2=site.soil_param2}, actor=site.actor, reach=1, resident=resident_id,
		planned=planned == true}
	local id, append_error = api.append_job_saved(village, job)
	if not id then return nil, append_error end
	return id
end

api.register_job_handler("fetch_crop_seed", function(job, object, village_id,
		resident_id, lease)
	local crop = crop_from_seed(job.seed_name)
	if not crop or not api.has_job_lease(village_id, resident_id, lease.job_id, lease.token) then
		return "retry"
	end
	local carry = api.get_resident_carry(village_id, resident_id)
	if not carry then return "retry" end
	if carry.transfer then return "wait" end
	if carry.stack ~= "" then
		local stack = ItemStack(carry.stack)
		return stack:get_name() == job.seed_name and stack:get_count() == 1 and "done" or "retry"
	end
	local reservation = api.get_stockpile_reservation(
		village_id, resident_id, lease.job_id, lease.token, job.actor)
	if not reservation then
		if not api.reserve_stockpile(village_id, resident_id, lease.job_id,
				lease.token, job.actor, {[job.seed_name]=1}) then
			return "retry"
		end
		reservation = api.get_stockpile_reservation(
			village_id, resident_id, lease.job_id, lease.token, job.actor)
	end
	if not reservation then return "retry" end
	for index in pairs(reservation) do
		return api.pickup_reserved_slot(village_id, resident_id, lease.job_id,
				lease.token, job.actor, index) and "wait" or "retry"
	end
	return "retry"
end)

api.register_job_handler("plant_crop", function(job, object, village_id,
		resident_id, lease)
	if not api.has_job_lease(village_id, resident_id, lease.job_id, lease.token) then
		return "retry"
	end
	local resource_areas = core.native_village_store_field(
		village_id, "resource_areas") or {}
	local resident = core.native_village_store_resident(village_id, resident_id)
	local crop = crop_from_seed(job.seed_name)
	local area = api.area_for({resource_areas = resource_areas}, job.area_id)
	if not resident or resident.transfer or not crop or not area or
			area.kind ~= "field" or area.actor ~= job.actor or
			not api.in_approved_area({resource_areas = resource_areas},
				job.work_pos, job.area_id) then
		return "retry"
	end
	local current = core.native_village_store_job_fields(village_id, lease.job_id,
		{"kind", "seed_name", "crop_node", "expected", "plant_phase",
			"seed_before"})
	if not current or current.kind ~= "plant_crop" or
			current.seed_name ~= job.seed_name or
			current.crop_node ~= crop.node or type(current.expected) ~= "table" then
		return "retry"
	end
	local crop_pos = {x=job.work_pos.x, y=job.work_pos.y+1, z=job.work_pos.z}
	local soil = core.get_node_or_nil(job.work_pos)
	local crop_node = api.is_safe_node_position(crop_pos) and core.get_node_or_nil(crop_pos)
	if not soil or not crop_node or soil.name ~= job.expected.name or
			(soil.param2 or 0) ~= (job.expected.param2 or 0) or
			core.get_item_group(soil.name, "soil") < 3 or
			core.is_protected(job.work_pos, job.actor) or
			core.is_protected(crop_pos, job.actor) or
			core.is_protected(job.work_pos, "") or
			core.is_protected(crop_pos, "") or
			not api.line_to_node_clear(job.target, crop_pos) then
		return "retry"
	end
	local function commit_plant()
		resident.carried = ""
		current.plant_phase = "committed"
		return core.native_village_store_set_resident_fields(village_id,
				resident_id, {carried=""}) and
			core.native_village_store_set_job_fields(village_id, lease.job_id,
				{plant_phase="committed"})
	end
	if current.plant_phase == "committed" then
		return crop_stage_matches(crop, crop_node) and resident.carried == "" and
			"done" or "retry"
	end
	if current.plant_phase == "prepared" then
		if resident.carried ~= current.seed_before then return "retry" end
		if crop_stage_matches(crop, crop_node) then
			return commit_plant() and "wait" or "retry"
		end
		if crop_node.name ~= "air" then return "retry" end
	else
		local carried = ItemStack(resident.carried or "")
		if carried:get_name() ~= job.seed_name or carried:get_count() ~= 1 then return "retry" end
		local site = api.inspect_registered_crop_plant_site(village_id,
			job.area_id, job.work_pos, job.target, job.seed_name, job.expected)
		if not site then return "retry" end
		current.plant_phase = "prepared"
		current.seed_before = carried:to_string()
		if not core.native_village_store_set_job_fields(village_id, lease.job_id, {
					plant_phase="prepared", seed_before=current.seed_before}) then
			current.plant_phase, current.seed_before = nil, nil
			return "retry"
		end
	end
	local object_pos = object and object:get_pos()
	if not object_pos or not core.line_of_sight(object_pos, crop_pos) or
			core.is_protected(job.work_pos, job.actor) or
			core.is_protected(crop_pos, job.actor) or
			core.is_protected(job.work_pos, "") or
			core.is_protected(crop_pos, "") or
			type(api.place_registered_farming_seed) ~= "function" then
		return "retry"
	end
	local remaining = api.place_registered_farming_seed(
		ItemStack(current.seed_before), object,
		{type="node", under=job.work_pos, above=crop_pos})
	local placed = core.get_node_or_nil(crop_pos)
	if not remaining or not remaining:is_empty() or not crop_stage_matches(crop, placed) then
		return "retry"
	end
	-- Farming callbacks may invoke other mods. Reload and verify the saved
	-- intent and lease before committing the resident's independently saved carry.
	if not api.has_job_lease(village_id, resident_id,
			lease.job_id, lease.token) then
		return "retry"
	end
	resident = core.native_village_store_resident(village_id, resident_id)
	current = core.native_village_store_job_fields(village_id, lease.job_id,
		{"kind", "plant_phase", "seed_before"})
	placed = core.get_node_or_nil(crop_pos)
	if not resident or resident.transfer or not current or
			current.plant_phase ~= "prepared" or
			resident.carried ~= current.seed_before or
			not crop_stage_matches(crop, placed) then
		return "retry"
	end
	return commit_plant() and "wait" or "retry"
end)

function api.reconcile_registered_crop_plant(village_id, job_id, actor, action)
	if type(job_id) ~= "number" or job_id % 1 ~= 0 then
		return false, "invalid plant job"
	end
	local job = core.native_village_store_job_fields(village_id, job_id, {
		"kind", "actor", "resident", "area_id", "seed_name", "work_pos",
		"target", "expected", "plant_phase", "seed_before"})
	if not job or job.kind ~= "plant_crop" or job.actor ~= actor then
		return false, "plant job unavailable"
	end
	local active_job = job.resident and api.get_resident_job(village_id, job.resident)
	if active_job and active_job.id == job_id then return false, "plant job is leased" end
	local crop = crop_from_seed(job.seed_name)
	local resident = job.resident and
		core.native_village_store_resident(village_id, job.resident)
	local resource_areas = core.native_village_store_field(
		village_id, "resource_areas") or {}
	local area = api.area_for({resource_areas = resource_areas}, job.area_id)
	local soil = job.work_pos and core.get_node_or_nil(job.work_pos)
	local crop_pos = job.work_pos and
		{x=job.work_pos.x,y=job.work_pos.y+1,z=job.work_pos.z}
	local node = crop_pos and api.is_safe_node_position(crop_pos) and
		core.get_node_or_nil(crop_pos)
	if not crop or not resident or resident.transfer or not node or not area or
			type(job.expected) ~= "table" or type(job.work_pos) ~= "table" or
			area.kind ~= "field" or area.actor ~= job.actor or
			not api.in_approved_area({resource_areas = resource_areas},
				job.work_pos, job.area_id) or
			not soil or soil.name ~= job.expected.name or
			(soil.param2 or 0) ~= (job.expected.param2 or 0) or
			core.is_protected(job.work_pos, actor) or core.is_protected(crop_pos, actor) or
			core.is_protected(job.work_pos, "") or core.is_protected(crop_pos, "") then
		return false, "crop or resident unavailable"
	end
	if action == "retry" then
		local site, site_error = api.inspect_registered_crop_plant_site(
			village_id, job.area_id, job.work_pos, job.target,
			job.seed_name, job.expected)
		if job.plant_phase ~= "prepared" or resident.carried ~= job.seed_before or not site then
			return false, site_error or "prepared planting cannot be retried"
		end
	elseif action == "accept" then
		if job.plant_phase ~= "prepared" or resident.carried ~= job.seed_before or
				not crop_stage_matches(crop, node) then
			return false, "prepared crop or carried seed does not match"
		end
	elseif action == "ack" then
		if job.plant_phase ~= "committed" or resident.carried ~= "" or
				not crop_stage_matches(crop, node) then
			return false, "committed crop is not verified"
		end
	else
		return false, "invalid recovery action"
	end
	local ok, stored, err = pcall(
		core.native_village_store_reconcile_crop_plant,
		village_id, job_id, action)
	if not ok or not stored then
		return false, err or "village storage unavailable"
	end
	return true
end

local function queue_crop_seed_pickup(village_id, resident_id, actor, seed_name)
	local resident = core.native_village_store_resident(village_id, resident_id)
	local job_count = core.native_village_store_job_count(village_id)
	local stockpile = core.native_village_store_field(village_id, "stockpile")
	if not resident or not job_count or job_count >= 512 or not stockpile then
		return nil
	end
	local standing = api.find_standing and api.find_standing(stockpile, actor) or
		api._copy(stockpile)
	if not standing then return nil end
	local job = {kind="fetch_crop_seed", target=api._copy(standing),
		stock_target=api._copy(standing),
		priority=72, role=resident.role, resident=resident_id, actor=actor,
		seed_name=seed_name, reach=1.9, planned=true}
	return core.native_village_store_append_job(village_id, job)
end

function api.plan_registered_crop_plant(village_id)
	local village = village_view(village_id,
		{"jobs", "residents", "resource_areas", "setup_actor"})
	local farming_mod = rawget(_G, "farming")
	if not village or not (farming_mod and farming_mod.registered_plants) then return end
	local planting_count = 0
	for _, job in ipairs(village.jobs) do
		if job.kind == "plant_crop" or job.kind == "fetch_crop_seed" then
			planting_count = planting_count + 1
		elseif job.kind == "plant_wheat" or job.kind == "fetch_wheat_seed" or
				is_farming_replant(job) or job.kind == "prepare_soil" or
				(job.kind == "fetch_tool" and is_farming_hoe(job.tool)) or
				job.managed_adapter == "wheat" or
				job.managed_adapter == "crop" then
			return
		end
	end
	local resident_count = 0
	for _ in pairs(village.residents or {}) do resident_count = resident_count + 1 end
	local planting_limit = math.min(4, math.max(1, resident_count))
	if planting_count >= planting_limit then return end
	local shortages = api.get_stock_shortages(village_id, village.setup_actor or "") or {}
	local demand = {}
	for _, shortage in ipairs(shortages) do
		if type(shortage) == "table" and type(shortage.name) == "string" and
				(shortage.pending_transfers or 0) == 0 then
			local unmet = api.unmet_stock_count(shortage)
			if unmet > 0 then
				local desired = type(shortage.desired) == "number" and
						shortage.desired == shortage.desired and shortage.desired > 0 and
						shortage.desired ~= math.huge and shortage.desired or math.max(1, unmet)
				demand[shortage.name] = unmet / desired
			end
		end
	end
	local crops = {}
	for node_name in pairs(core.registered_nodes or {}) do
		local modname, plantname, stage = node_name:match("^([%w_-]+):([%w_-]+)_(%d+)$")
		local crop = modname and crop_from_seed(modname .. ":seed_" .. plantname)
		if crop and tonumber(stage) == 1 and core.registered_items[crop.harvest] and
				demand[crop.harvest] and crop.harvest ~= "farming:wheat" then
			crop.priority = demand[crop.harvest]
			crops[crop.harvest] = crop
		end
	end
	local ordered = {}
	for _, crop in pairs(crops) do ordered[#ordered + 1] = crop end
	table.sort(ordered, function(a, b)
		if a.priority ~= b.priority then return a.priority > b.priority end
		return a.harvest < b.harvest
	end)
	if #ordered == 0 then return end
	local free_residents, empty_hands, seed_holders, hoe_workers, assigned = {}, {}, {}, {}, {}
	for _, job in ipairs(village.jobs) do
		if job.resident then assigned[job.resident] = true end
	end
	for resident_id, resident in pairs(village.residents) do
		if not assigned[resident_id] and not resident.transfer and
				not api.is_resident_busy(village_id, resident_id) and
				api.get_active_resident(village_id, resident_id) then
			local object = api.get_active_resident(village_id, resident_id)
			local carried = ItemStack(resident.carried or "")
			local wield = object:get_wielded_item()
			local has_hoe = is_farming_hoe(wield)
			if not has_hoe then
				for _, value in ipairs(resident.inventory or {}) do
					if is_farming_hoe(value) then has_hoe = true; break end
				end
			end
			if has_hoe then
				hoe_workers[#hoe_workers + 1] = resident_id
			end
			if carried:get_count() == 1 then
				local seed = carried:get_name()
				seed_holders[seed] = seed_holders[seed] or {}
				seed_holders[seed][#seed_holders[seed] + 1] = resident_id
			elseif carried:is_empty() then
				free_residents[#free_residents + 1] = resident_id
				if wield:is_empty() then
					empty_hands[#empty_hands + 1] = resident_id
				end
			end
		end
	end
	table.sort(free_residents)
	table.sort(empty_hands)
	table.sort(hoe_workers)
	for _, holders in pairs(seed_holders) do table.sort(holders) end
	local function remove_resident(list, resident_id)
		for index = #list, 1, -1 do
			if list[index] == resident_id then table.remove(list, index) end
		end
	end
	for _, area in ipairs(village.resource_areas or {}) do
		if area.kind == "field" then
			local state = area_cursor("crop_plant", village_id, area)
			if state.cursor == 0 and state.balance_ready then
				state.occupied, state.balance_ready = {}, nil
			end
			local survey = api.survey_default_wheat_field(
				village_id, area.id, state.cursor, 32)
			if survey then
				state.cursor = survey.next_cursor or 0
				state.occupied = state.occupied or {}
				-- Accumulate crop counts across bounded survey slices. Stock shortage
				-- remains the target, while field occupancy balances choices across
				-- a complete scan instead of repeatedly favoring the first crop.
				for _, entry in ipairs(survey.growing or {}) do
					for _, crop in ipairs(ordered) do
						if crop_stage_matches(crop, entry) then
							state.occupied[crop.harvest] =
								(state.occupied[crop.harvest] or 0) + 1
							break
						end
					end
				end
				for _, entry in ipairs(survey.mature or {}) do
					for _, crop in ipairs(ordered) do
						if crop_stage_matches(crop, entry) then
							state.occupied[crop.harvest] =
								(state.occupied[crop.harvest] or 0) + 1
							break
						end
					end
				end
				for _, job in ipairs(village.jobs) do
					if job.kind == "plant_crop" or job.kind == "fetch_crop_seed" then
						for _, crop in ipairs(ordered) do
							if job.seed_name == crop.seed then
								state.occupied[crop.harvest] =
									(state.occupied[crop.harvest] or 0) + 1
								break
							end
						end
					end
				end
				if not survey.next_cursor then state.balance_ready = true end
				for _, entry in ipairs(survey.empty) do
					if planting_count >= planting_limit then break end
					if core.get_item_group(entry.soil and
							(core.get_node_or_nil(entry.soil) or {}).name or "", "soil") >= 3 then
						local slice_order = {}
						for _, crop in ipairs(ordered) do
							local candidate = api._copy(crop)
							candidate.slice_priority = crop.priority /
								(1 + (state.occupied[crop.harvest] or 0))
							slice_order[#slice_order + 1] = candidate
						end
						table.sort(slice_order, function(a, b)
							if a.slice_priority ~= b.slice_priority then
								return a.slice_priority > b.slice_priority
							end
							return a.harvest < b.harvest
						end)
						for _, crop in ipairs(slice_order) do
							local suitable = api.is_default_crop_climate_suitable(
								crop.seed, entry.pos)
							if suitable then
								local standing
								for _, offset in ipairs({{1,0},{-1,0},{0,1},{0,-1}}) do
									standing = {x=entry.soil.x+offset[1],
										y=entry.soil.y+1,z=entry.soil.z+offset[2]}
									if api.inspect_registered_crop_plant_site(village_id,
											area.id, entry.soil, standing, crop.seed) then break end
									standing = nil
								end
								if standing then
									local holders = seed_holders[crop.seed]
									local holder = planting_count < planting_limit and holders and
										table.remove(holders, 1)
									if holder then
										local id = api.queue_registered_crop_plant(
											village_id, area.id, entry.soil, standing,
											crop.seed, holder, true)
										if id then
											assigned[holder] = true
											remove_resident(hoe_workers, holder)
											planting_count = planting_count + 1
											state.occupied[crop.harvest] =
												(state.occupied[crop.harvest] or 0) + 1
										end
									elseif free_residents[1] and planting_count < planting_limit and
										api.find_unreserved_stockpile_slot(
											village_id, area.actor, crop.seed) then
										local resident_id = table.remove(free_residents, 1)
										local id = queue_crop_seed_pickup(
											village_id, resident_id, area.actor, crop.seed)
										if id then
											assigned[resident_id] = true
											remove_resident(empty_hands, resident_id)
											remove_resident(hoe_workers, resident_id)
											planting_count = planting_count + 1
											state.occupied[crop.harvest] =
												(state.occupied[crop.harvest] or 0) + 1
										end
									end
								end
							end
						end
					end
				end
			end
			if planting_count >= planting_limit then return end
			local till_state = area_cursor("crop_till", village_id, area)
			for _, crop in ipairs(ordered) do
				local has_seed = seed_holders[crop.seed] ~= nil or
					api.find_unreserved_stockpile_slot(village_id, area.actor, crop.seed) ~= nil
				if has_seed then
					local till = api.survey_default_tillable_field(
						village_id, area.id, till_state.cursor, 32, crop.seed)
					if till then
						till_state.cursor = till.next_cursor or 0
						for _, entry in ipairs(till.tillable) do
							local soil = entry.soil
						if not api.is_till_site_avoided(village_id, soil) then
							for _, worker_id in ipairs(hoe_workers) do
								local id = api.queue_registered_crop_till(
									village_id, area.id, soil, crop.seed, true, worker_id)
								if id then return id end
							end
							local stock_hoe = api.best_stockpile_hoe and
								api.best_stockpile_hoe(village_id, area.actor)
							if #hoe_workers == 0 and free_residents[1] and stock_hoe then
								return api.queue_tool_pickup(village_id, free_residents[1],
									area.actor, stock_hoe)
							end
						end
					end
				end
			end
		end
	end
end
end

function api.refresh_wheat_standing(travel, object)
	if not travel or travel.job.kind ~= "plant_wheat" then return false end
	local job = core.native_village_store_job_fields(travel.village,
		travel.job.id, {"kind", "plant_phase", "returning_seed", "work_pos",
			"resident", "target", "area_id"})
	if not job or job.kind ~= "plant_wheat" or job.plant_phase or
			job.returning_seed or not job.work_pos or
			(job.resident and job.resident~=travel.resident) or
			not api.has_job_lease(travel.village,travel.resident,job.id,travel.token) then return false end
	local origin=object:get_pos()
	if not origin then return false end
	local old=job.target
	local candidates={}
	for _,d in ipairs({{1,0},{-1,0},{0,1},{0,-1}}) do
		local p={x=job.work_pos.x+d[1],y=job.work_pos.y+1,z=job.work_pos.z+d[2]}
		if (not old or p.x~=old.x or p.y~=old.y or p.z~=old.z) and
				api.inspect_default_wheat_plant_site(travel.village,job.area_id,job.work_pos,p) then
			candidates[#candidates+1]=p
		end
	end
	local target=api.find_reachable_candidate(origin,candidates,1,1)
	if not target then return false end
	if not core.native_village_store_set_job_fields(travel.village,
			job.id, {target=api._copy(target)}) then return false end
	if api.retarget_work(object,target,travel.village,travel.resident) then return true end
	if old then
		core.native_village_store_set_job_fields(travel.village,
			job.id, {target=old})
	else
		core.native_village_store_clear_job_fields(travel.village,
			job.id, {"target"})
	end
	return false
end

function api.plan_default_wheat(village_id)
	local village, err = api.get(village_id)
	if not village then return nil, err end
	local transfer_pending = false
	for resident_id, resident in pairs(village.residents or {}) do
		if resident.transfer and api.resolve_transfer then
			api.resolve_transfer(village_id, resident_id,
				resident.transfer.actor or village.setup_actor or "")
			transfer_pending = true
		end
	end
	if transfer_pending then
		village, err = api.get(village_id)
		if not village then return nil, err end
	end
	if api.acknowledge_wheat_plant then
		-- A verified committed planting no longer needs a manual command.
		-- This applies to every village, not only stockpile-start villages.
		-- Prepared or conflicting records stay intact for inspection.
		for _, job in ipairs(village.jobs) do
			if job.kind == "plant_wheat" and job.plant_phase == "committed" then
				api.acknowledge_wheat_plant(village_id, job.id, job.actor)
				village = api.get(village_id)
				if not village then return nil, "village unavailable" end
				break
			end
		end
	end
	local assigned = {}
	local hoe_pickup_pending = false
	local hoe_pickup_job_id, hoe_pickup_resident
	local planting_job_pending = false
	for _, job in ipairs(village.jobs) do
		if job.kind == "fetch_tool" and is_farming_hoe(job.tool) then
			hoe_pickup_pending = true
			if not hoe_pickup_job_id then
				hoe_pickup_job_id, hoe_pickup_resident = job.id, job.resident
			end
		end
		local committed_plant = job.kind == "plant_wheat" and job.plant_phase == "committed"
		if not committed_plant and not job.returning_seed and (job.kind == "plant_wheat" or job.kind == "fetch_wheat_seed" or
				is_farming_replant(job) or
				job.kind == "plant_crop" or job.kind == "fetch_crop_seed" or
				job.managed_adapter == "wheat" or job.managed_adapter == "crop") then
			planting_job_pending = true
		end
		if job.resident and not committed_plant then assigned[job.resident] = true end
	end
	if planting_job_pending then return nil, "wheat planting work already queued" end
	local seed_available = false
	local seed_worker_id
	local unreserved_seed_count = 0
	local stockpile_seeds, seed_locks = api.get_stockpile(village_id,
		village.setup_actor or ""), api.get_stockpile_slot_locks(village_id,
		village.setup_actor or "")
	if stockpile_seeds and seed_locks then
		for index, value in ipairs(stockpile_seeds) do
			local stack = ItemStack(value)
			if not seed_locks[index] and stack:get_name() == "farming:seed_wheat" then
				unreserved_seed_count = unreserved_seed_count + stack:get_count()
			end
		end
	end
	for id, resident in pairs(village.residents) do
		if not assigned[id] and not api.is_resident_busy(village_id, id) and
				api.get_active_resident(village_id, id) and not resident.transfer and
				resident.carried and resident.carried ~= "" then
			local stack = ItemStack(resident.carried or "")
			if stack:get_name() == "farming:seed_wheat" and stack:get_count() == 1 then
				seed_available = true
				seed_worker_id = id
				break
			end
		end
	end
	if hoe_pickup_job_id and not hoe_pickup_resident then
		for _, worker in ipairs(api._active_workers or {}) do
			if worker.village == village_id and worker.travel and
					worker.travel.job and worker.travel.job.id == hoe_pickup_job_id then
				hoe_pickup_resident = worker.resident
				break
			end
		end
	end
	local fields = {}
	for _, area in ipairs(village.resource_areas or {}) do
		if area.kind == "field" then fields[#fields + 1] = area end
	end
	if #fields == 0 then return nil, "no field" end
	local state = cursors[village_id] or {index=1, cursor=0}
	if state.index > #fields then state = {index=1, cursor=0} end
	cursors[village_id] = state
	local area = fields[state.index]
	local area_index, survey_cursor = state.index, state.cursor
	local signature = table.concat({area.id, area.actor, area.min.x, area.min.y, area.min.z,
			area.max.x, area.max.y, area.max.z}, ":")
	if state.signature ~= signature then
		state.cursor, state.till_cursor, state.signature = 0, 0, signature
	end
	local survey, survey_error = api.survey_default_wheat_field(village_id, area.id, state.cursor, 32)
	if not survey then
		state.cursor = 0; state.index = state.index % #fields + 1
		return nil, survey_error
	end
	state.cursor = survey.next_cursor or 0
	if not survey.next_cursor then state.index = state.index % #fields + 1 end
	local site_diagnostic = {
		"area=" .. tostring(area.id),
		"examined=" .. tostring(survey.examined),
		"empty=" .. tostring(#(survey.empty or {})),
		"plantable=" .. tostring(#(survey.plantable or {})),
		"next=" .. tostring(survey.next_cursor),
	}
	local first_rejection
	for _, entry in ipairs(survey.plantable) do
		local soil = entry.soil
		local crop = {x=soil.x,y=soil.y+1,z=soil.z}
		local candidates = api.find_standing_candidates and
			api.find_standing_candidates(crop, area.actor, 2, function(standing)
				return api.inspect_default_wheat_plant_site(
					village_id, area.id, soil, standing) ~= nil
			end, 2) or {}
		if #candidates == 0 then
			local adjacent = {{1,0}, {-1,0}, {0,1}, {0,-1}}
			for _, offset in ipairs(adjacent) do
				local standing = {x=soil.x+offset[1], y=soil.y+1, z=soil.z+offset[2]}
				local site, site_error = api.inspect_default_wheat_plant_site(
					village_id, area.id, soil, standing)
				if site then candidates[#candidates+1] = standing
				else first_rejection = first_rejection or
					core.pos_to_string(soil) .. ":" .. tostring(site_error) end
			end
		end
		local standing = candidates[1]
		if seed_available and seed_worker_id and api.find_reachable_candidate then
			local object = api.get_active_resident(village_id, seed_worker_id)
			standing = object and api.find_reachable_candidate(
				object:get_pos(), candidates, 1, 1) or nil
		end
		if not api.is_plant_site_avoided(village_id, soil) and standing then
				if seed_available then
					local id = api.queue_wheat_plant(village_id, area.id, soil, standing, true)
					if id then return id end
				else
					local stacks, stock_error = api.get_stockpile(village_id, area.actor)
					if not stacks then return nil, stock_error end
					local locks, lock_error = api.get_stockpile_slot_locks(village_id, area.actor)
					if not locks then return nil, lock_error end
					local has_seed = false
					for index, value in ipairs(stacks) do
						if not locks[index] and ItemStack(value):get_name() == "farming:seed_wheat" then
							has_seed = true; break
						end
					end
					if not has_seed then return nil, "no seed in stockpile" end
					local ids = {}
					for id, resident in pairs(village.residents) do
						-- A queued resident-bound continuation waits behind the
						-- resident's current lease. Requiring an idle resident here
						-- can starve planting forever when the only farmer is busy
						-- doing the soil preparation that makes this tile plantable.
						if not resident.transfer and
								(not resident.carried or resident.carried == "") and
								api.get_active_resident(village_id, id) then ids[#ids+1] = id end
					end
					table.sort(ids, function(a, b)
						local a_farmer = village.residents[a].role == "farmer"
						local b_farmer = village.residents[b].role == "farmer"
						if a_farmer ~= b_farmer then return a_farmer end
						return a < b
					end)
					-- A mature wheat plant is the reliable way to replenish seed.
					-- Keep one unreserved seed back so harvesting can reserve it and
					-- avoid the deadlock where every seed is planted and ripe wheat
					-- cannot be harvested because no replant seed remains.
					if ids[1] and unreserved_seed_count > 1 then
				-- Queue the field action before the pickup. The worker must already
				-- have a seed-using continuation when the fetch completes, or the
				-- idle-cargo handler can send the seed straight back to storage.
				local plant_id = api.queue_wheat_plant(village_id, area.id,
					soil, standing, true, ids[1])
				if plant_id then
					local pickup_id = api.queue_wheat_seed_pickup(village_id,
						ids[1], area.actor, plant_id)
					if not pickup_id then
						if api.retire_job_prerequisite then
							api.retire_job_prerequisite(village_id, plant_id, "plant_wheat")
						end
						return nil, "could not queue seed for planned wheat planting"
					end
							-- Keep the selected field and survey page current while its
							-- seed-fetch prerequisite runs. Otherwise the worker returns
							-- with a seed after the cursor has moved on, then delivers it
							-- unused and repeats the fetch forever.
							state.index, state.cursor = area_index, survey_cursor
					return plant_id
						end
					end
					return nil, "no available worker"
				end
		end
	end
	local seed_in_stock = seed_available
	if not seed_in_stock then
		local stacks, stock_error = api.get_stockpile(village_id, area.actor)
		if not stacks then return nil, stock_error end
		local locks, lock_error = api.get_stockpile_slot_locks(village_id, area.actor)
		if not locks then return nil, lock_error end
		for index, value in ipairs(stacks) do
			if not locks[index] and ItemStack(value):get_name() == "farming:seed_wheat" then
				seed_in_stock = true
				break
			end
		end
	end
	local hoe_in_stock = false
	if seed_in_stock and api.best_stockpile_hoe then
		local stacks = api.get_stockpile(village_id, area.actor)
		local locks = api.get_stockpile_slot_locks(village_id, area.actor)
		if stacks and locks then
			for index, value in ipairs(stacks) do
				if not locks[index] and is_farming_hoe(value) then
					hoe_in_stock = true; break
				end
			end
		end
		for id, resident in pairs(village.residents or {}) do
			for _, value in ipairs(resident.inventory or {}) do
				if is_farming_hoe(value) then
					hoe_in_stock = true
					break
				end
			end
			local object = id and api.get_active_resident(village_id, id)
			if object and is_farming_hoe(object:get_wielded_item()) then
				hoe_in_stock = true
			end
			if hoe_in_stock then break end
		end
		local till, till_error = api.survey_default_tillable_field(
				village_id, area.id, state.till_cursor or 0, 32)
		if not till then
			state.till_cursor = 0
			return nil, till_error
		end
		state.till_cursor = till.next_cursor or 0
		site_diagnostic[#site_diagnostic + 1] = "tillable=" ..
			tostring(#(till.tillable or {}))
		local workers = {}
		for id, resident in pairs(village.residents) do
			local object = api.get_active_resident(village_id, id)
			-- Queue the next farming step against a resident even while they
			-- finish another leased job. Resident-bound jobs wait for that lease
			-- to end, preventing gather work from starving the food chain.
			if object and not resident.transfer then
				workers[#workers + 1] = {id=id, resident=resident, object=object}
			end
		end
		table.sort(workers, function(a, b)
			local function has_hoe(entry)
				if is_farming_hoe(entry.object:get_wielded_item()) then
					return true
				end
				for _, value in ipairs(entry.resident.inventory or {}) do
					if is_farming_hoe(value) then return true end
				end
				return false
			end
			local ah, bh = has_hoe(a), has_hoe(b)
			if ah ~= bh then return ah end
			local ab = api.is_resident_busy(village_id, a.id)
			local bb = api.is_resident_busy(village_id, b.id)
			if ab ~= bb then return not ab end
			local ac = a.resident.carried and a.resident.carried ~= ""
			local bc = b.resident.carried and b.resident.carried ~= ""
			if ac ~= bc then return not ac end
			local af, bf = a.resident.role == "farmer", b.resident.role == "farmer"
			if af ~= bf then return af end
			return a.id < b.id
		end)
		for _, entry in ipairs(till.tillable) do
			local soil = entry.soil
			local crop_pos = {x=soil.x, y=soil.y+1, z=soil.z}
			local climate_ok, climate_error =
				api.is_default_crop_climate_suitable("farming:seed_wheat", crop_pos)
			if not climate_ok then first_rejection = first_rejection or
				core.pos_to_string(soil) .. ":" .. tostring(climate_error) end
			if climate_ok and not api.is_till_site_avoided(village_id, soil) then
				local standing_candidates = api.find_standing_candidates and
				api.find_standing_candidates(crop_pos, area.actor, 2, function(_, feet)
					return feet.name == "air"
				end, 2) or {}
			local crop_target = {x=soil.x, y=soil.y+1, z=soil.z}
				local clear_candidates = {}
				for _, candidate in ipairs(standing_candidates) do
					if api.line_to_node_clear(candidate, crop_target) then
						clear_candidates[#clear_candidates + 1] = candidate
					end
				end
			if #clear_candidates > 0 then
					for _, worker in ipairs(workers) do
						local standing = api.find_reachable_candidate and
							api.find_reachable_candidate(worker.object:get_pos(),
								clear_candidates, 1, 1)
						if standing then
						local wield = worker.object:get_wielded_item()
						local carried = ItemStack(worker.resident.carried or "")
						local has_inventory_hoe = false
						for _, value in ipairs(worker.resident.inventory or {}) do
							if is_farming_hoe(value) then
								has_inventory_hoe = true
								break
							end
						end
						if is_farming_hoe(wield) then
							local id = api.queue_wheat_till(
									village_id, area.id, soil, true, worker.id, standing)
							if id then return id end
						elseif has_inventory_hoe then
							local id = api.queue_wheat_till(
								village_id, area.id, soil, true, worker.id, standing)
							if id then return id end
						elseif carried:is_empty() and hoe_pickup_pending and
								worker.id == hoe_pickup_resident and hoe_pickup_job_id and
								type(api.link_existing_job_prerequisite) == "function" and
								type(api.retire_job_prerequisite) == "function" then
							-- Queue tilling behind the active hoe-fetch job. The same
							-- resident equips the hoe, then continues directly to the field.
							local id = api.queue_wheat_till(
								village_id, area.id, soil, true, worker.id, standing)
							if id then
								local linked, link_error = api.link_existing_job_prerequisite(
									village_id, id, hoe_pickup_job_id)
								if linked then return id end
								api.retire_job_prerequisite(village_id, id, "prepare_soil")
								first_rejection = first_rejection or
									core.pos_to_string(soil) .. ":" .. tostring(link_error)
							end
						else
							if wield:is_empty() and is_farming_hoe(carried) and
									carried:get_count() == 1 then
								api.equip_carried_tool(village_id, worker.id, area.actor)
								return nil, "equipping farmer's hoe"
							elseif carried:is_empty() and not hoe_pickup_pending and hoe_in_stock then
								local id = api.queue_tool_pickup(
										village_id, nil, area.actor,
										api.best_stockpile_hoe(village_id, area.actor), 100)
								if id then return id end
							end
						end
						end
					end
				else
					first_rejection = first_rejection or core.pos_to_string(soil) ..
						":no clear standing position"
				end
			end
		end
	end
	local seed_in_stock = false
	local stock = api.get_stockpile(village_id, area.actor) or {}
	for _, value in ipairs(stock) do
		if ItemStack(value):get_name() == "farming:seed_wheat" then
			seed_in_stock = true
			break
		end
	end
	local workers = 0
	for id, resident in pairs(village.residents or {}) do
		if api.get_active_resident(village_id, id) and not resident.transfer and
				not api.is_resident_busy(village_id, id) then workers = workers + 1 end
	end
	site_diagnostic[#site_diagnostic + 1] = "seed=" .. tostring(seed_in_stock)
	site_diagnostic[#site_diagnostic + 1] = "hoe=" .. tostring(hoe_in_stock)
	site_diagnostic[#site_diagnostic + 1] = "workers=" .. tostring(workers)
	site_diagnostic[#site_diagnostic + 1] = "reject=" .. tostring(first_rejection)
	return nil, "no suitable planting site (" .. table.concat(site_diagnostic, " ") .. ")"
end
