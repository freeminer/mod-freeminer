-- Durable pickup and recovery for gathered item entities.
return function(api, helpers)
local load = helpers.load
local save = helpers.save
local same_position = helpers.same_position

-- Bounded pickup for the standard Lua item entity. The source GUID and exact
-- stack are recorded before mutation; a missing or changed source is a conflict.
-- Dropped entities may settle partly inside their supporting node's box. Their
-- own containing surface is not a wall hiding the object: the exact GUID,
-- item, distance, area, lease and protection checks still apply.
local function pickup_is_visible(worker_pos, item_pos, item_node, allow_harvest_obstruction)
	local visible, blocked = core.line_of_sight(worker_pos, item_pos)
	if visible then return true end
	local support = {x=item_node.x,y=item_node.y-1,z=item_node.z}
	-- The native item object is centered on its stack and can overlap the
	-- collision box of the soil it rests on. LOS reports that support node as
	-- the first blocker; permit only that exact endpoint obstruction.
	if blocked and same_position(blocked, item_node) then return true end
	if blocked and same_position(blocked, support) and item_pos.y <= item_node.y-0.15 then
		local node = api.is_safe_node_position(support) and core.get_node_or_nil(support)
		local def = node and core.registered_nodes[node.name]
		if def and def.walkable then return true end
	end
	if not core.raycast then return false end
	local saw_terrain_obstruction = false
	for pointed in core.raycast(worker_pos, item_pos, false, false) do
		if pointed.type == "object" then return false end
		if pointed.type == "node" then
			if same_position(pointed.under, item_node) then return true end
			if allow_harvest_obstruction then
				-- A journaled harvest drop can settle inside the newly exposed cut
				-- or another adjacent terrain node. Permit one node obstruction;
				-- never pass through an object or through a chain of blocks.
				if saw_terrain_obstruction then return false end
				saw_terrain_obstruction = true
				allow_harvest_obstruction = false
			else
				return false
			end
			-- A small item can rest just above a soil node while rounding to
			-- the air cell above it. Only that immediately underlying support
			-- may obscure the final part of the ray.
			if same_position(pointed.under, support) and item_pos.y <= item_node.y-0.15 then
				local node = api.is_safe_node_position(support) and core.get_node_or_nil(support)
				local def = node and core.registered_nodes[node.name]
				return def and def.walkable or false
			end
		end
	end
	return saw_terrain_obstruction
end

api.gather_pickup_visible = function(worker_pos, item_pos, allow_harvest_obstruction)
	if not worker_pos or not item_pos then return false end
	local item_node = {x=math.floor(item_pos.x+0.5), y=math.floor(item_pos.y+0.5),
		z=math.floor(item_pos.z+0.5)}
	return api.is_safe_node_position(item_node) and
		pickup_is_visible(worker_pos,item_pos,item_node,allow_harvest_obstruction) or false
end

function api.pickup_dropped_item(village_id, resident_id, job_id, token, actor, item, expected_name, count)
	local village = {next_transfer=core.native_village_store_field(village_id,
		"next_transfer"), residents=core.native_village_store_field(village_id,
		"residents"), resource_areas=core.native_village_store_field(village_id,
		"resource_areas")}
	local resident = village.residents and village.residents[resident_id]
	if not resident then return false, "unknown resident" end
	if resident.transfer then return false, "unreconciled transfer" end
	if resident.carried and resident.carried ~= "" then return false, "resident already carrying" end
	if type(actor) ~= "string" or #actor > 64 or type(expected_name) ~= "string" or
			not expected_name:match("^[%w_-]+:[%w_-]+$") then return false, "invalid pickup" end
	count = count == nil and 1 or count
	if type(count) ~= "number" or count ~= count or count % 1 ~= 0 or count < 1 or count > 65535 then
		return false, "invalid pickup count"
	end
	if not api.has_job_lease(village_id, resident_id, job_id, token) then return false, "lease not held" end
	local job = core.native_village_store_job_fields(village_id, job_id,
		{"kind", "actor", "drop_name", "expected", "harvest_phase", "source_guid",
			"area_id", "work_pos", "resident"})
	local area
	if not job or job.kind ~= "gather" or job.actor ~= actor or
			(job.drop_name or job.expected.name) ~= expected_name then
		return false, "item not authorized by gather job"
	end
	for _, candidate in ipairs(village.resource_areas or {}) do
		if candidate.id == job.area_id and candidate.actor == actor then area = candidate; break end
	end
	if not area then return false, "resource area changed" end
	local worker = api.get_active_resident(village_id, resident_id)
	local worker_pos = worker and worker:get_pos()
	local item_pos = item and item:get_pos()
	local guid = item and item:get_guid()
	local entity = item and item:get_luaentity()
	if not worker_pos or not item_pos or not guid or not entity or
			entity.name ~= "__builtin:item" or type(entity.itemstring) ~= "string" or
			type(entity.set_item) ~= "function" then return false, "item unavailable" end
	local exact_harvest_drop = job.harvest_phase == "harvested" and
		job.source_guid == guid
	local allow_harvest_obstruction = exact_harvest_drop
	local dx, dy, dz = item_pos.x-worker_pos.x, item_pos.y-worker_pos.y, item_pos.z-worker_pos.z
	if dx*dx + dy*dy + dz*dz > (exact_harvest_drop and 6.76 or 2.25) then
		return false, "item out of reach"
	end
	local item_node = {x=math.floor(item_pos.x+0.5), y=math.floor(item_pos.y+0.5), z=math.floor(item_pos.z+0.5)}
	if not api.is_safe_node_position(item_node) then return false, "item outside node API range" end
	for _, axis in ipairs({"x", "y", "z"}) do
		local value = item_node[axis]
		if axis == "y" and area.kind == "field" then value = value - 1 end
		if value < area.min[axis] or value > area.max[axis] then
			return false, "item outside resource area"
		end
	end
	local wx, wy, wz = item_pos.x-job.work_pos.x, item_pos.y-job.work_pos.y, item_pos.z-job.work_pos.z
	if wx*wx + wy*wy + wz*wz > (exact_harvest_drop and 6.76 or 6.25) then
		return false, "item too far from worksite"
	end
	if core.is_protected(item_node, actor) then return false, "item protected" end
	if not pickup_is_visible(worker_pos, item_pos, item_node, allow_harvest_obstruction) then
		return false, "item obstructed"
	end
	local source = ItemStack(entity.itemstring)
	if source:is_empty() or source:get_name() ~= expected_name then return false, "item changed" end
	local before = source:to_string()
	local taken = source:take_item(count):to_string()
	local after = source:to_string()
	local sequence = village.next_transfer or 1
	if sequence > 2147483647 then return false, "transfer id limit reached" end
	village.next_transfer = sequence + 1
	resident.transfer = {id=sequence, kind="dropped", phase="prepared", guid=guid,
		actor=actor, area_id=job.area_id, job_id=job_id,
		before=before, after=after, carried_before="", carried_after=taken}
	job.resident = resident_id
	if type(core.native_village_store_set_village_fields) ~= "function" or
			not core.native_village_store_set_village_fields(village_id, {
				next_transfer=sequence + 1, residents=village.residents}) or
			not core.native_village_store_set_job_fields(village_id, job_id,
				{resident=resident_id}) then
		resident.transfer = nil
		job.resident = nil
		village.next_transfer = sequence
		return false, "could not save dropped-item pickup intent"
	end
	-- All checks are repeated after recording the intent. An overridden set_item
	-- can still fail, in which case the intent remains for manual reconciliation.
	local now_pos = item:get_pos()
	local current = item:get_luaentity()
	local current_worker = worker:get_pos()
	if not api.has_job_lease(village_id, resident_id, job_id, token) or
			api.get_active_resident(village_id, resident_id) ~= worker or not now_pos or
			not current_worker or item:get_guid() ~= guid or current ~= entity or
			entity.itemstring ~= before or now_pos.x ~= item_pos.x or now_pos.y ~= item_pos.y or
			now_pos.z ~= item_pos.z or current_worker.x ~= worker_pos.x or
			current_worker.y ~= worker_pos.y or current_worker.z ~= worker_pos.z or
			core.is_protected(item_node, actor) or not pickup_is_visible(current_worker, now_pos,
				item_node, allow_harvest_obstruction) then
		return false, "pickup prepared but item changed"
	end
	entity:set_item(after)
	if entity.itemstring ~= after then return false, "pickup prepared but item rejected update" end
	if after ~= "" and (not item:get_pos() or item:get_guid() ~= guid or item:get_luaentity() ~= entity) then
		return false, "pickup prepared but source disappeared"
	end
	if after == "" then item:remove() end
	resident.carried = taken
	resident.transfer.phase = "committed"
	if not core.native_village_store_set_resident_fields(village_id,
			resident_id, {carried=taken, transfer=resident.transfer}) then
		return false, "pickup applied but committed transfer could not be saved"
	end
	return true, sequence
end

function api.reconcile_dropped_transfer(village_id, resident_id, actor, item, acknowledge)
	local resident = core.native_village_store_resident(village_id, resident_id)
	local transfer = resident and resident.transfer
	if not transfer or transfer.kind ~= "dropped" then return nil, "no dropped-item transfer" end
	if type(actor) ~= "string" or transfer.actor ~= actor then return nil, "invalid actor" end
	local entity = item and item:get_luaentity()
	local pos = item and item:get_pos()
	if not item or not pos or item:get_guid() ~= transfer.guid or not entity or
			entity.name ~= "__builtin:item" then return nil, "source unavailable or changed" end
	local item_node = {x=math.floor(pos.x+0.5), y=math.floor(pos.y+0.5), z=math.floor(pos.z+0.5)}
	if not api.is_safe_node_position(item_node) then return nil, "item outside node API range" end
	if core.is_protected(item_node, actor) then return nil, "item protected" end
	local current = entity.itemstring
	local carried = resident.carried or ""
	if transfer.phase == "prepared" and current == transfer.before and carried == transfer.carried_before then
		core.native_village_store_clear_job_fields(village_id, transfer.job_id,
			{"resident"})
		if not core.native_village_store_clear_resident_fields(village_id,
				resident_id, {"transfer"}) then
			return nil, "could not save aborted transfer"
		end
		return "aborted"
	end
	if current == transfer.after and ((transfer.phase == "prepared" and carried == transfer.carried_before) or
			(transfer.phase == "committed" and carried == transfer.carried_after)) then
		resident.carried = transfer.carried_after
		transfer.phase = "committed"
		if not core.native_village_store_set_resident_fields(village_id,
				resident_id, {carried=transfer.carried_after, transfer=transfer}) then
			return nil, "could not save reconciled dropped-item transfer"
		end
		if acknowledge and not core.native_village_store_clear_resident_fields(
				village_id, resident_id, {"transfer"}) then
			return nil, "could not acknowledge dropped-item transfer"
		end
		return "committed"
	end
	return nil, "transfer conflict"
end

-- Explicit operator acknowledgement after independent world and mod-storage
-- saves have been inspected. This cannot prove that a missing source is gone.
function api.acknowledge_missing_dropped_transfer(village_id, resident_id, actor, transfer_id)
	local resident = core.native_village_store_resident(village_id, resident_id)
	local transfer = resident and resident.transfer
	if not transfer or transfer.kind ~= "dropped" or transfer.phase ~= "committed" or
			transfer.after ~= "" or transfer.id ~= transfer_id or transfer.actor ~= actor or
			resident.carried ~= transfer.carried_after then
		return false, "transfer is not an eligible committed removal"
	end
	if not core.native_village_store_clear_resident_fields(village_id,
			resident_id, {"transfer"}) then
		return false, "could not save transfer acknowledgement"
	end
	return true
end

-- Administrative recovery changes only the journal. The operator must inspect
-- the world and independently saved data before resolving an ambiguous intent.
function api.recover_gather_harvest(village_id, job_id, actor, action, source_guid)
	local village, err = load(village_id)
	if not village then return false, err end
	local job = find_job(village, job_id)
	if not job or job.kind ~= "gather" or job.harvest_phase ~= "prepared" then
		return false, "no prepared harvest"
	end
	if type(actor) ~= "string" or actor ~= job.actor then return false, "invalid actor" end
	local area
	for _, candidate in ipairs(village.resource_areas or {}) do
		if candidate.id == job.area_id and candidate.actor == actor then area = candidate; break end
	end
	if not area then return false, "resource area changed" end
	local work = job.work_pos
	if not api.is_safe_node_position(work) then return false, "worksite outside node API range" end
	for _, axis in ipairs({"x", "y", "z"}) do
		if work[axis] < area.min[axis] or work[axis] > area.max[axis] then
			return false, "work outside resource area"
		end
	end
	local node = core.get_node_or_nil(work)
	if not node or node.name == "ignore" then return false, "worksite unavailable" end
	if core.is_protected(work, actor) then return false, "worksite protected" end
	local unchanged = node.name == job.expected.name and (node.param2 or 0) == job.expected.param2
	local previous_job_state = {job.harvest_phase, job.harvest_resident, job.resident,
		job.source_guid}
	local retirement
	local retirement_index
	local previous_removed
	local objects = core.get_objects_inside_radius(work, 2.5)
	if #objects > 64 then return false, "too many nearby objects" end
	if action == "retry" then
		if not unchanged then return false, "resource changed" end
		for _, object in ipairs(objects) do
			local entity = object:get_luaentity()
			if entity and entity.name == "__builtin:item" and
					ItemStack(entity.itemstring):get_name() == (job.drop_name or job.expected.name) then
				return false, "matching drop nearby; inspect it before retrying"
			end
		end
		job.harvest_phase, job.harvest_resident, job.resident = nil, nil, nil
	elseif action == "accept" then
		if unchanged then return false, "resource still present" end
		if type(source_guid) ~= "string" or #source_guid == 0 or #source_guid > 128 then
			return false, "invalid source guid"
		end
		local found
		for _, object in ipairs(objects) do
			if object:get_guid() == source_guid then found = object; break end
		end
		local entity = found and found:get_luaentity()
		local pos = found and found:get_pos()
		if not entity or entity.name ~= "__builtin:item" or not pos or
				ItemStack(entity.itemstring):get_name() ~= (job.drop_name or job.expected.name) then
			return false, "matching source unavailable"
		end
		local p = {x=math.floor(pos.x+0.5), y=math.floor(pos.y+0.5), z=math.floor(pos.z+0.5)}
		for _, axis in ipairs({"x", "y", "z"}) do
			if p[axis] < area.min[axis] or p[axis] > area.max[axis] then
				return false, "source outside resource area"
			end
		end
		if core.is_protected(p, actor) then return false, "source protected" end
		job.harvest_phase, job.source_guid = "harvested", source_guid
	else
		return false, "invalid recovery action"
	end
	if action == "accept" and job.managed_adapter == "perimeter_dismantle" then
		local loop = village.perimeter_loops and
			village.perimeter_loops[tostring(job.perimeter_retire_loop)]
		local retirement = loop and loop.retirement
		local index = job.perimeter_retire_index
		if not retirement or (retirement.phase ~= "removing" and
				retirement.phase ~= "rollback") or retirement.next_index ~= index then
			job.harvest_phase, job.harvest_resident, job.resident, job.source_guid =
				previous_job_state[1], previous_job_state[2], previous_job_state[3],
				previous_job_state[4]
			return false, "perimeter retirement journal changed"
		end
		retirement_index = index
		previous_removed = retirement.removed and retirement.removed[index]
		retirement.removed = retirement.removed or {}
		retirement.removed[index] = true
	end
	if not save(village) then
		job.harvest_phase, job.harvest_resident, job.resident, job.source_guid =
			previous_job_state[1], previous_job_state[2], previous_job_state[3],
			previous_job_state[4]
		if retirement and retirement_index then
			retirement.removed[retirement_index] = previous_removed
		end
		return false, "could not save harvest recovery"
	end
	return true
end
end
