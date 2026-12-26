-- Common server-thread harvest and replanting support for game adapters.
local api = freeminer_villagers
local copy = api._copy

function api.retarget_worker_target(object, target, village_id, resident_id)
	return api.retarget_work(object, target, village_id, resident_id)
end

local function item_sources(pos)
	local objects = core.get_objects_inside_radius(pos, 2.5)
	if #objects > 64 then return nil end
	local result = {}
	for _, object in ipairs(objects) do
		local entity = object:get_luaentity()
		if entity and entity.name == "__builtin:item" and type(entity.itemstring) == "string" then
			local guid = object:get_guid()
			if guid then result[guid] = object end
		end
	end
	return result
end
api._item_sources = item_sources

local function drop_names(list)
	local result = {}
	for _, item in ipairs(list or {}) do result[ItemStack(item):get_name()] = true end
	return result
end

function api.queue_seed_task(id, actor, pos, sapling, area_id, resident_id)
	local stockpile=core.native_village_store_field(id,"stockpile")
	local jobs=core.native_village_store_jobs(id,{"kind","work_pos","id"})
	local residents=core.native_village_store_field(id,"residents")
	if not stockpile or type(sapling) ~= "string" or not api._valid_id(area_id) then return nil end
	if resident_id and not (residents and residents[resident_id]) then return nil, "resident unavailable" end
	for _, job in ipairs(jobs or {}) do
		if job.kind == "replant" and api.near(job.work_pos, pos, 0.01) then return nil, "already queued" end
	end
	local standing_candidates = api.find_standing_candidates and
		api.find_standing_candidates(pos, actor, 2) or {}
	local clear_candidates = {}
	for _, candidate in ipairs(standing_candidates) do
		if not api.line_to_node_clear or api.line_to_node_clear(candidate, pos) then
			clear_candidates[#clear_candidates + 1] = candidate
		end
	end
	local origin = api.find_standing(stockpile, actor, 2)
	local standing = origin and api.find_reachable_candidate and
		api.find_reachable_candidate(origin, clear_candidates, 1, 2) or nil
	if not standing and not api.find_reachable_candidate then standing = clear_candidates[1] end
	if not standing and #standing_candidates == 0 then standing = api.find_standing(pos, actor) end
	if not standing or not api.is_safe_node_position(pos) or core.is_protected(pos, actor) then
		return nil, "invalid replanting site"
	end
	local node = core.get_node_or_nil(pos)
	if not node or node.name == "ignore" then return nil, "replanting site unavailable" end
	return core.native_village_store_append_job(id,
		{kind="replant", target=copy(stockpile),field_target=standing,work_pos=pos,
		expected={name=node.name,param2=node.param2 or 0},sapling=sapling,actor=actor,
		area_id=area_id,role="farmer",resident=resident_id,
		assigned_resident=resident_id,priority=70})
end

function api.reserve_before_harvest(id, actor, seed)
	if type(seed)~="string" then return false,"invalid replanting item" end
	local stacks=api.get_stockpile(id,actor)
	local locks=api.get_stockpile_slot_locks(id,actor)
	if not stacks or not locks then return false,"stockpile unavailable" end
	for index,value in ipairs(stacks) do
		local stack=ItemStack(value)
		if not locks[index] and stack:get_name()==seed and stack:get_count()>0 then return true end
	end
	return false,"no unreserved replanting stock"
end

local function planted_node_matches(seed, node)
	if not node or node.name == "ignore" then return false end
	if node.name == seed then return true end
	if type(seed) ~= "string" then return false end
	local seed_mod, plant_name = seed:match("^([%w_-]+):seed_([%w_-]+)$")
	if not seed_mod then return false end
	local stage_mod, stage_name, stage = node.name:
		match("^([%w_-]+):([%w_-]+)_(%d+)$")
	local farming = rawget(_G, "farming")
	local plant = farming and farming.registered_plants and
		farming.registered_plants[plant_name]
	return stage_mod == seed_mod and stage_name == plant_name and plant and
		type(plant.steps) == "number" and tonumber(stage) <= plant.steps
end

function api.is_replant_site_planted(village_id, job)
	local village = {resource_areas=core.native_village_store_field(
		village_id, "resource_areas")}
	if not village or type(job) ~= "table" or job.kind ~= "replant" or
			type(job.work_pos) ~= "table" or type(job.sapling) ~= "string" or
			type(job.area_id) ~= "string" or
			not api.is_safe_node_position(job.work_pos) or
			not api.in_approved_area(village,job.work_pos,job.area_id) then return false end
	local seed_mod = job.sapling:match("^([%w_-]+):seed_")
	local planted_pos = {x=job.work_pos.x,y=job.work_pos.y+(seed_mod and 1 or 0),
		z=job.work_pos.z}
	if not api.is_safe_node_position(planted_pos) or
		core.is_protected(planted_pos,job.actor or "") or
		core.is_protected(planted_pos,"") then return false end
	return planted_node_matches(job.sapling,core.get_node_or_nil(planted_pos))
end

local function sources_added(before, pos, accepted)
	local now = item_sources(pos)
	local result = {}
	if not now then return nil end
	for guid, object in pairs(now) do
		if not before[guid] then
			local entity = object:get_luaentity()
			if entity and accepted[ItemStack(entity.itemstring):get_name()] then
				result[#result+1] = {guid=guid,object=object}
			end
		end
	end
	return result
end

-- Record successful node removal before allocating pickup jobs. A crash may
-- retain a recovery job, but cannot cause the node to be dug a second time.
local function stack_totals(values)
	local totals = {}
	for _, value in ipairs(values) do
		local stack = ItemStack(value)
		if stack:is_empty() then return nil end
		local count = stack:get_count()
		local key = ItemStack(stack:to_string())
		key:set_count(1)
		totals[key:to_string()] = (totals[key:to_string()] or 0) + count
	end
	return totals
end

local function same_stack_totals(expected, actual)
	if not expected or not actual then return false end
	for key, count in pairs(expected) do if actual[key] ~= count then return false end end
	for key, count in pairs(actual) do if expected[key] ~= count then return false end end
	return true
end

function api.disperse_harvest(village_id, resident_id, lease, before, drops, successors,
		retain_pickup, direct_inventory)
	local successor_count=successors and #successors or 0
	local village = api._load(village_id)
	if not village or not api.has_job_lease(village_id, resident_id, lease.job_id, lease.token) then
		return false
	end
	local job
	for _, candidate in ipairs(village.jobs) do
		if candidate.id == lease.job_id and candidate.kind == "gather" then job=candidate;break end
	end
	if not job or job.harvest_phase ~= "prepared" then return false, "harvest intent changed" end
	-- Keep the in-memory queue consistent with durable storage if the single
	-- harvest commit fails. The world node has already been removed, so the
	-- persisted prepared intent must remain available for retry/reconciliation.
	local previous_jobs = copy(village.jobs)
	local previous_next_job = village.next_job
	local previous_grade_cuts = village.grade_plan and
		copy(village.grade_plan.completed_cuts)
	local previous_room_cuts = village.room_extension and
		copy(village.room_extension.completed_cuts)
	local resident = village.residents[resident_id]
	local previous_inventory = resident and resident.inventory
	local had_grade_cuts = village.grade_plan and
		village.grade_plan.completed_cuts ~= nil
	local had_room_cuts = village.room_extension and
		village.room_extension.completed_cuts ~= nil
	local perimeter_retirement = job and job.managed_adapter == "perimeter_dismantle" and
		village.perimeter_loops and
		village.perimeter_loops[tostring(job.perimeter_retire_loop)] and
		village.perimeter_loops[tostring(job.perimeter_retire_loop)].retirement
	local perimeter_index = job and job.perimeter_retire_index
	local previous_perimeter_removed = perimeter_retirement and
		perimeter_retirement.removed and perimeter_retirement.removed[perimeter_index]
	local node = core.get_node_or_nil(job.work_pos)
	if not node or (node.name == job.expected.name and node.param2 == job.expected.param2) then
		return false, "harvest was not applied"
	end
	local added, inventory_after
	if direct_inventory and not retain_pickup then
		if not resident then return false, "harvest resident unavailable" end
		inventory_after = copy(resident.inventory or {})
		local slot_count = api.resident_inventory_size or 8
		for _, value in ipairs(drops or {}) do
			local remainder = ItemStack(value)
			for index = 1, slot_count do
				local stack = ItemStack(inventory_after[index] or "")
				if not remainder:is_empty() and stack:get_name() == remainder:get_name() and
						stack:get_count() < stack:get_stack_max() then
					remainder = stack:add_item(remainder)
					inventory_after[index] = stack:to_string()
				end
			end
			if not remainder:is_empty() then
				local placed = false
				for index = 1, slot_count do
					if ItemStack(inventory_after[index] or ""):is_empty() then
						inventory_after[index] = remainder:to_string()
						placed = true
						break
					end
				end
				if not placed then return false, "resident inventory full" end
			end
		end
		added = {}
	else
		added = sources_added(before or {}, job.work_pos, drop_names(drops))
		if not added then return false, "new drop count requires inspection" end
	end
	table.sort(added, function(a, b) return a.guid < b.guid end)
	local actual = {}
	local guarded = {}
	if direct_inventory and not retain_pickup then
		actual = drops or {}
	else
		for _, entry in ipairs(added) do
			local entity = entry.object:get_luaentity()
			if not entity then return false, "drop contents require inspection" end
			actual[#actual + 1] = entity.itemstring
		end
	end
	if not same_stack_totals(stack_totals(drops), stack_totals(actual)) then
		return false, "drop contents require inspection"
	end
	local retain = retain_pickup and #added > 0
	if #village.jobs + #added + successor_count - (retain and 1 or 0) > 512 then
		return false, "delivery queue full after harvest"
	end
	job.harvest_phase, job.harvest_resident, job.resident = "harvested", resident_id, nil
	if direct_inventory and not retain_pickup then resident.inventory = inventory_after end
	job.dispersed = not retain or nil
	job.source_guid = ""
	if retain then
		local first = table.remove(added, 1)
		job.source_guid = first.guid
		job.drop_name = ItemStack(first.object:get_luaentity().itemstring):get_name()
		job.harvest_resident = nil
		guarded[#guarded+1] = {id=job.id, guid=first.guid}
	end
	for _, entry in ipairs(added) do
		local entity = entry.object:get_luaentity()
		if not entity then return false, "drop contents require inspection" end
		local child = copy(job)
		child.id, child.dispersed, child.resident = nil, nil, nil
		child.role = child.role or job.role
		-- Harvest output is a pickup task. Do not copy the parent node's prepared
		-- intent or managed adapter onto it, or workers will try to dig it again.
		child.harvest_phase, child.harvest_resident = "harvested", nil
		child.managed_adapter, child.sapling_name = nil, nil
		child.sapling_reservation = nil
		child.snow_road_pos, child.snow_road_expected = nil, nil
		child.source_guid, child.drop_name = entry.guid, ItemStack(entity.itemstring):get_name()
		child.planned = false
		local child_id = api.append_job(village, child)
		if not child_id then return false, "queue exhausted during harvest" end
		guarded[#guarded+1] = {id=child_id,guid=entry.guid}
	end
	for _,successor in ipairs(successors or {}) do
		if successor.kind == "replant" then
			successor.field_target = copy(successor.target)
			successor.target = api.find_standing(village.stockpile, successor.actor) or
					copy(village.stockpile)
		end
		if not api.append_job(village, successor) then return false, "successor queue exhausted" end
	end
	if job.managed_adapter=="grade" and village.grade_plan and
			village.grade_plan.id==job.grade_plan_id then
		local pos=job.work_pos
		local key=pos.x..":"..pos.y..":"..pos.z
		village.grade_plan.completed_cuts=village.grade_plan.completed_cuts or {}
		village.grade_plan.completed_cuts[key]=true
	end
	if job.managed_adapter=="room_extension" and village.room_extension and
			village.room_extension.id==job.room_extension_id then
		local pos=job.work_pos
		local key=pos.x..":"..pos.y..":"..pos.z
		village.room_extension.completed_cuts=village.room_extension.completed_cuts or {}
		village.room_extension.completed_cuts[key]=true
	end
	if perimeter_retirement and perimeter_retirement.phase == "removing" and
			perimeter_retirement.next_index == perimeter_index then
		perimeter_retirement.removed = perimeter_retirement.removed or {}
		perimeter_retirement.removed[perimeter_index] = true
	end
	local remove
	for index, queued in ipairs(village.jobs) do if queued.id == job.id then remove=index;break end end
	if not retain and not retain_pickup then table.remove(village.jobs, remove) end
	if not api._save(village) then
		village.jobs = previous_jobs
		village.next_job = previous_next_job
		if direct_inventory and not retain_pickup and resident then
			resident.inventory = previous_inventory
		end
		if village.grade_plan then
			if had_grade_cuts then
				village.grade_plan.completed_cuts = previous_grade_cuts
			else
				village.grade_plan.completed_cuts = nil
			end
		end
		if village.room_extension then
			if had_room_cuts then
				village.room_extension.completed_cuts = previous_room_cuts
			else
				village.room_extension.completed_cuts = nil
			end
		end
		if perimeter_retirement then
			if previous_perimeter_removed then
				perimeter_retirement.removed[perimeter_index] = previous_perimeter_removed
			else
				perimeter_retirement.removed[perimeter_index] = nil
			end
		end
		return false, "village storage unavailable"
	end
	if api._track_harvest_drop then
		for _, entry in ipairs(guarded) do api._track_harvest_drop(village_id, entry.id, entry.guid) end
	end
	local stock_node = village.stockpile and api.is_safe_node_position(village.stockpile) and
		core.get_node_or_nil(village.stockpile)
	if direct_inventory and not retain_pickup and api.queue_delivery and
			stock_node and stock_node.name == "freeminer_villagers:stockpile" and
			#(resident.inventory or {}) > 0 then
		api.queue_delivery(village_id, resident_id,
			job.actor or village.setup_actor or "", nil, true)
	end
	return true
end



local woodlot_retry_logged_at = {}
api.register_job_handler("replant", function(job, object, village_id, resident_id, lease)
	local function retry(reason)
		if type(job.area_id) == "string" and job.area_id:match("^auto_woodlot") then
			local now = core.get_us_time() / 1000000
			if now >= (woodlot_retry_logged_at[job.id] or 0) then
				woodlot_retry_logged_at[job.id] = now + 5
				core.log("action", "[fm_villagers] event=woodlot_plant_retry village=" ..
					village_id .. " job=" .. tostring(job.id) .. " resident=" .. resident_id ..
					" reason=" .. reason .. " work=" ..
					(job.work_pos and core.pos_to_string(job.work_pos) or "nil"))
			end
		end
		return "retry"
	end
	if not api.has_job_lease(village_id,resident_id,lease.job_id,lease.token) then
		return retry("lease unavailable")
	end
	local village=api._load(village_id)
	local resident=village and village.residents[resident_id]
	local current
	for _,candidate in ipairs(village.jobs) do if candidate.id==lease.job_id and candidate.kind=="replant" then current=candidate end end
	if not current or not resident then return retry("job or resident unavailable") end
	if type(current.work_pos) ~= "table" or type(current.sapling) ~= "string" then
		return retry("invalid planting metadata")
	end
	local seed_mod = current.sapling:match("^([%w_-]+):seed_")
	local planted_pos = {x=current.work_pos.x,
		y=current.work_pos.y+(seed_mod and 1 or 0),z=current.work_pos.z}
	local planted_node = api.is_safe_node_position(planted_pos) and
		core.get_node_or_nil(planted_pos)
	if planted_node_matches(current.sapling, planted_node) and
		api.in_approved_area(village,current.work_pos,current.area_id) and
		not core.is_protected(planted_pos,current.actor or job.actor or "") and
		not core.is_protected(planted_pos,"") then
		return "done"
	end
	if current.resident and current.resident ~= resident_id then
		return retry("planting resident changed")
	end
	if not current.resident then
		current.resident = resident_id
		if not api._save(village) then
			current.resident = nil
			return "wait"
		end
	end
	if not current.field_target then
		current.field_target = copy(current.target)
		if not api._save(village) then
			current.field_target = nil
			return "wait"
		end
	end
	if current.seed_before then
		if not api.near(object:get_pos(),current.field_target,1.5) then
			return retry("worker not at planting approach")
		end
	elseif not (api.stockpile_target_in_range and
			api.stockpile_target_in_range(village.stockpile, object:get_pos()) or
			api.near(object:get_pos(),village.stockpile,2)) then
		return retry("worker not at stockpile")
	end
	if not api.near(object:get_pos(),current.work_pos,2.5) and current.seed_before ~= nil then
		return retry("worker too far from planting site")
	end
	local plantname
	if seed_mod then
		local ignored
		ignored, plantname = current.sapling:match("^([%w_-]+):seed_([%w_-]+)$")
	end
	local farming_mod = rawget(_G, "farming")
	local plant = seed_mod and farming_mod and farming_mod.registered_plants and
		farming_mod.registered_plants[plantname]
	local farming_seed = seed_mod ~= nil
	local farming_crop = plant and farming_seed and current.sapling == seed_mod .. ":seed_" .. plantname
	local crop = {x=current.work_pos.x,y=current.work_pos.y+(farming_seed and 1 or 0),
		z=current.work_pos.z}
	local function is_planted_crop(node)
		return planted_node_matches(current.sapling,node) and
			(not farming_seed or farming_crop)
	end
	local placed=core.get_node_or_nil(crop)
	if placed and ((farming_seed and is_planted_crop(placed)) or
			(not farming_seed and placed.name==current.sapling)) and (current.plant_phase=="committed" or current.seed_before) and
			(resident.carried==current.seed_before or
				(current.plant_phase=="committed" and (resident.carried or "")=="")) and
			not resident.transfer then
			local previous_phase, previous_carried = current.plant_phase, resident.carried
			current.plant_phase,resident.carried="committed",""
			if not api._save(village) then
				current.plant_phase, resident.carried = previous_phase, previous_carried
				return "wait"
			end
			return "done"
	end
	api.resolve_transfer(village_id,resident_id,job.actor)
	village=api._load(village_id);resident=village.residents[resident_id]
	for _,candidate in ipairs(village.jobs) do if candidate.id==lease.job_id then current=candidate end end
	if resident.transfer then return "wait" end
	if not current.seed_before then
		local carried=ItemStack(resident.carried or "")
		if carried:get_name()==current.sapling and carried:get_count()==1 then
			local previous_target=current.target
			current.seed_before=carried:to_string()
			current.plant_phase=nil
			current.sapling_reservation=nil
			current.target=copy(current.field_target)
			if not api._save(village) then
				current.seed_before,current.plant_phase=nil,nil
				current.target=previous_target
				return "wait"
			end
			api.retarget_worker_target(object,current.target,village_id,resident_id)
			return "wait"
		end
		local node=core.get_node_or_nil(current.work_pos)
		if not node or node.name~=current.expected.name or (node.param2 or 0)~=current.expected.param2 or
				core.is_protected(crop,job.actor) or not api.in_approved_area(village,current.work_pos,current.area_id) or
				core.is_protected(current.work_pos,job.actor) or
				core.is_protected(crop,"") or core.is_protected(current.work_pos,"") or
				resident.carried~="" then
			return retry("site changed, protected, or cargo occupied")
		end
		local reservation=api.get_stockpile_reservation(village_id,resident_id,lease.job_id,lease.token,job.actor)
		if not reservation then
			if not api.reserve_stockpile(village_id,resident_id,lease.job_id,lease.token,
				job.actor,{[job.sapling]=1}) then return retry("sapling stock reservation failed") end
		end
		if not reservation then
			reservation=api.get_stockpile_reservation(village_id,resident_id,lease.job_id,lease.token,job.actor)
		end
		for index in pairs(reservation or {}) do
			if not api.pickup_reserved_slot(village_id,resident_id,lease.job_id,lease.token,
				job.actor,index) then return "wait" end
			village=api._load(village_id);resident=village.residents[resident_id]
			for _,candidate in ipairs(village.jobs) do if candidate.id==lease.job_id then current=candidate end end
			current.seed_before=resident.transfer and resident.transfer.carried_after or resident.carried
			current.plant_phase=nil
			current.sapling_reservation=nil
			if not api._save(village) then
				current.seed_before,current.plant_phase=nil,nil
				return "wait"
			end
			break
		end
		api.resolve_transfer(village_id,resident_id,job.actor)
		village=api._load(village_id);resident=village.residents[resident_id]
		for _,candidate in ipairs(village.jobs) do if candidate.id==lease.job_id then current=candidate end end
		if not current.seed_before then return "wait" end
		current.target=copy(current.field_target)
		if not api._save(village) then return "wait" end
		api.retarget_worker_target(object, current.target, village_id, resident_id)
		return "wait"
	end
	if resident.transfer or resident.carried~=current.seed_before then
		return retry("sapling cargo differs from prepared stack")
	end
	local node=core.get_node_or_nil(current.work_pos)
	local above=core.get_node_or_nil(crop)
	if not node or not above or node.name~=current.expected.name or
			(farming_seed and above.name~="air") or
			(not farming_seed and node.param2~=(current.expected.param2 or 0)) or
			core.is_protected(current.work_pos,job.actor) or core.is_protected(crop,job.actor) or
			core.is_protected(current.work_pos,"") or core.is_protected(crop,"") or
			(api.line_to_node_clear and not api.line_to_node_clear(object:get_pos(),crop)) or
			(not api.line_to_node_clear and not core.line_of_sight(object:get_pos(),crop)) then
		return retry("planting node, clearance, protection, or line of sight changed")
	end
	local support={x=current.work_pos.x,y=current.work_pos.y-1,z=current.work_pos.z}
	local stack=ItemStack(current.seed_before)
	local previous_phase=current.plant_phase
	current.plant_phase="prepared"
	if not api._save(village) then
		current.plant_phase=previous_phase
		return "wait"
	end
	local left
	if farming_seed then
		left=api.place_registered_farming_seed(stack,object,
			{type="node",under=current.work_pos,above=crop})
	else left=api.place_village_node(stack,object,{type="node",under=support,above=current.work_pos}) end
	placed=core.get_node_or_nil(crop)
	if not placed or (farming_seed and not is_planted_crop(placed)) or
			(not farming_seed and placed.name~=current.sapling) or
			(left and not left:is_empty()) then
		return retry("native placement did not leave expected sapling")
	end
	village=api._load(village_id);resident=village.residents[resident_id]
	for _,candidate in ipairs(village.jobs) do if candidate.id==lease.job_id then current=candidate end end
	local previous_phase = current.plant_phase
	current.plant_phase,resident.carried="committed",""
	if not api._save(village) then
		current.plant_phase, resident.carried = previous_phase, current.seed_before
		return "wait"
	end
	return "done"
end)
