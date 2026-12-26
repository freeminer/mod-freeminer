-- Resident carried-item transfers, stockpile delivery, and seed pickup.
return function(deps)
local api = deps.api
local clear_returned_planting = deps.clear_returned_planting
local copy = deps.copy
local expire = deps.expire
local load = deps.load
local position = deps.position
local same_position = deps.same_position
local save = deps.save
local MAX_JOBS = deps.MAX_JOBS

local function stockpile_standing(village, actor)
	if type(api.find_standing) ~= "function" then
		return copy(village.stockpile)
	end
	return api.find_stockpile_standing(village.stockpile, actor)
end

-- A transfer records its expected slot before changing the mapblock. Village
-- storage and mapblock saves are independent, so committed records remain for
-- explicit reconciliation rather than pretending the operation is crash-atomic.
function api.get_resident_carry(village_id, resident_id)
	local carry = core.native_village_store_resident_carry(village_id, resident_id)
	if not carry then return nil, "unknown resident" end
	return carry
end

function api.equip_carried_tool(village_id, resident_id, actor, job_id)
	local resident = core.native_village_store_resident(village_id, resident_id)
	if not resident then return false, "unknown resident" end
	if resident.transfer then return false, "unreconciled transfer" end
	if type(actor) ~= "string" or #actor > 64 then return false, "invalid actor" end
	local object = api.get_active_resident(village_id, resident_id)
	local pos = object and object:get_pos()
	if not pos then return false, "resident is not active" end
	if not api.is_safe_node_position(pos) then return false, "resident outside node API range" end
	if core.is_protected(pos, actor) then return false, "resident is protected" end
	local carried = ItemStack(resident.carried or "")
	local definition = core.registered_items[carried:get_name()]
	if carried:is_empty() or carried:get_count() ~= 1 or not definition or definition.type ~= "tool" then
		return false, "resident is not carrying one tool"
	end
	if not object:get_wielded_item():is_empty() then return false, "wield slot is occupied" end
	local sequence = core.native_village_store_field(village_id, "next_transfer")
	if sequence == nil then sequence = 1 end
	if type(sequence) ~= "number" or sequence ~= sequence or sequence % 1 ~= 0 or
			sequence < 1 or sequence > 2147483647 then
		return false, "transfer id limit reached"
	end
	local tool = carried:to_string()
	local transfer = {id=sequence, kind="wield", job_id=job_id,
		phase="prepared", actor=actor,
		before="", after=tool, carried_before=tool, carried_after=""}
	if not core.native_village_store_set_village_fields(village_id,
			{next_transfer = sequence + 1}) then
		return false, "could not save tool transfer"
	end
	if not core.native_village_store_set_resident_fields(village_id, resident_id,
			{transfer = transfer}) then
		core.native_village_store_set_village_fields(village_id,
			{next_transfer = sequence})
		return false, "could not save tool transfer"
	end
	if api.get_active_resident(village_id, resident_id) ~= object or not object:get_pos() or
			core.is_protected(object:get_pos(), actor) or not object:get_wielded_item():is_empty() then
		return false, "tool transfer prepared but resident changed"
	end
	if not object:set_wielded_item(carried) then return false, "tool transfer rejected" end
	transfer.phase = "committed"
	if not core.native_village_store_set_resident_fields(village_id, resident_id,
			{carried = "", transfer = transfer}) then
		return false, "tool transfer applied but commit could not be saved"
	end
	return true, sequence
end

function api.reconcile_wield_transfer(village_id, resident_id, actor, acknowledge)
	local resident = core.native_village_store_resident(village_id, resident_id)
	local transfer = resident and resident.transfer
	if not transfer or (transfer.kind ~= "wield" and transfer.kind ~= "wield_swap") then
		return nil, "no wield transfer"
	end
	if actor ~= transfer.actor then return nil, "invalid actor" end
	local object = api.get_active_resident(village_id, resident_id)
	local pos = object and object:get_pos()
	if not pos then return nil, "resident is not active" end
	if not api.is_safe_node_position(pos) then return nil, "resident outside node API range" end
	if core.is_protected(pos, actor) then return nil, "resident is protected" end
	local wield = object:get_wielded_item():to_string()
	local carried = resident.carried or ""
	if transfer.kind == "wield_swap" then
		local inventory = resident.inventory or {}
		local slot = transfer.index
		if type(slot) ~= "number" or slot % 1 ~= 0 or slot < 1 or slot > 8 then
			return nil, "invalid inventory slot in wield swap"
		end
		local inventory_value = inventory[slot] or ""
		if transfer.phase == "prepared" and wield == transfer.before and
				inventory_value == transfer.inventory_before and
				carried == transfer.carried_before then
			if not core.native_village_store_clear_resident_fields(village_id,
					resident_id, {"transfer"}) then
				return nil, "could not abort wield swap"
			end
			return "aborted"
		end
		if wield == transfer.after and carried == transfer.carried_before and
				(inventory_value == transfer.inventory_before or
				inventory_value == transfer.inventory_after) then
			inventory[slot] = transfer.inventory_after
			transfer.phase = "committed"
			if not core.native_village_store_set_resident_fields(village_id,
					resident_id, {inventory = inventory, transfer = transfer}) then
				return nil, "could not reconcile wield swap"
			end
			if acknowledge and not core.native_village_store_clear_resident_fields(
					village_id, resident_id, {"transfer"}) then
				return nil, "could not reconcile wield swap"
			end
			return "committed"
		end
		return nil, "wield swap conflict"
	end
	if transfer.phase == "prepared" and wield == transfer.before and
			carried == transfer.carried_before then
		if not core.native_village_store_clear_resident_fields(village_id,
				resident_id, {"transfer"}) then
			return nil, "could not save aborted tool transfer"
		end
		return "aborted"
	end
	if wield == transfer.after and
			((transfer.phase == "prepared" and carried == transfer.carried_before) or
			(transfer.phase == "committed" and carried == transfer.carried_after)) then
		transfer.phase = "committed"
		if not core.native_village_store_set_resident_fields(village_id,
				resident_id, {carried = transfer.carried_after,
					transfer = transfer}) then
			return nil, "could not save reconciled tool transfer"
		end
		if acknowledge and not core.native_village_store_clear_resident_fields(
				village_id, resident_id, {"transfer"}) then
			return nil, "could not save reconciled tool transfer"
		end
		return "committed"
	end
	return nil, "tool transfer conflict"
end

-- Switch the NPC's wield slot like a player changing hotbar slots. The old
-- item is durably exchanged with one resident inventory slot before the map
-- object changes, so tool selection never silently discards equipment.
function api.swap_wield_inventory_slot(village_id, resident_id, actor, job_id,
		token, index, expected_item)
	if not api.has_job_lease(village_id, resident_id, job_id, token) then
		return false, "job lease not held"
	end
	local resident = core.native_village_store_resident(village_id, resident_id)
	if not resident then return false, "resident unavailable" end
	if resident.transfer then
		api.resolve_transfer(village_id, resident_id, actor)
		return false, "resident inventory transfer is reconciling"
	end
	if type(actor) ~= "string" or #actor > 64 or type(index) ~= "number" or
			index % 1 ~= 0 or index < 1 or index > 8 then return false, "invalid swap" end
	local object = api.get_active_resident(village_id, resident_id)
	if not object then return false, "resident is not active" end
	local pos = object:get_pos()
	if not pos or core.is_protected(pos, actor) then return false, "resident is protected or inactive" end
	local inventory = copy(resident.inventory or {})
	local before_slot = inventory[index] or ""
	if before_slot ~= expected_item then return false, "inventory item changed" end
	local selected = ItemStack(before_slot)
	if not selected:is_empty() then
		local def = core.registered_items[selected:get_name()]
		if not def or def.type ~= "tool" or selected:get_count() ~= 1 then
			return false, "selected inventory item is not one tool"
		end
	end
	local before = object:get_wielded_item():to_string()
	if before == before_slot then return true end
	local sequence = core.native_village_store_field(village_id, "next_transfer")
	if sequence == nil then sequence = 1 end
	if type(sequence) ~= "number" or sequence ~= sequence or sequence % 1 ~= 0 or
			sequence < 1 or sequence > 2147483647 then
		return false, "transfer id limit reached"
	end
	local after_slot = before
	local transfer = {id=sequence, kind="wield_swap", job_id=job_id,
		phase="prepared", index=index, actor=actor, before=before,
		after=before_slot, inventory_before=before_slot, inventory_after=after_slot,
		carried_before=resident.carried or ""}
	if not core.native_village_store_set_village_fields(village_id,
			{next_transfer = sequence + 1}) then
		return false, "could not save wield swap intent"
	end
	if not core.native_village_store_set_resident_fields(village_id, resident_id,
			{transfer = transfer}) then
		core.native_village_store_set_village_fields(village_id,
			{next_transfer = sequence})
		return false, "could not save wield swap intent"
	end
	if not api.has_job_lease(village_id, resident_id, job_id, token) or
			api.get_active_resident(village_id, resident_id) ~= object or
			object:get_wielded_item():to_string() ~= before then
		return false, "wield swap state changed"
	end
	if not object:set_wielded_item(selected) then return false, "wield swap rejected" end
	inventory[index] = after_slot
	transfer.phase = "committed"
	if not core.native_village_store_set_resident_fields(village_id, resident_id,
			{inventory = inventory, transfer = transfer}) then
		return false, "wield swap applied but commit save failed"
	end
	return api.reconcile_wield_transfer(village_id, resident_id, actor, true) == "committed"
end

function api.pickup_reserved_slot(village_id, resident_id, job_id, token, actor, index)
	local resident = core.native_village_store_resident(village_id, resident_id)
	if not resident then return false, "unknown resident" end
	if resident.transfer then return false, "unreconciled transfer" end
	if resident.carried and resident.carried ~= "" then return false, "resident already carrying" end
	if type(index) ~= "number" or index % 1 ~= 0 or index < 1 or index > 32 then
		return false, "invalid slot"
	end
	local object = api.get_active_resident(village_id, resident_id)
	local pos = object and object:get_pos()
	if not pos then return false, "resident is not active" end
	local chest = core.native_village_store_field(village_id, "stockpile")
	if not chest then return false, "stockpile unavailable" end
	local dx, dy, dz = pos.x - chest.x, pos.y - chest.y, pos.z - chest.z
	-- Delivery may use a nearby reachable stance when terrain blocks the
	-- adjacent stockpile face. Keep the interaction within normal player reach.
	if dx * dx + dy * dy + dz * dz > 16 then return false, "stockpile out of reach" end
	local reserved, reserve_error = api.get_stockpile_reservation(
			village_id, resident_id, job_id, token, actor)
	if not reserved then return false, reserve_error end
	local selected = reserved[index]
	if not selected then return false, "slot not reserved" end
	local source = ItemStack(selected.stack)
	local carried = source:take_item(selected.count)
	local before, after, taken = selected.stack, source:to_string(), carried:to_string()
	if taken == "" then return false, "empty transfer" end
	local sequence = core.native_village_store_field(village_id, "next_transfer")
	if sequence == nil then sequence = 1 end
	if type(sequence) ~= "number" or sequence ~= sequence or sequence % 1 ~= 0 or
			sequence < 1 or sequence > 2147483647 then
		return false, "transfer id limit reached"
	end
	local transfer = {id = sequence, job_id = job_id,
		phase = "prepared", index = index,
		before = before, after = after, carried_before = "", carried_after = taken}
	if not core.native_village_store_set_village_fields(village_id,
			{next_transfer = sequence + 1}) then
		return false, "could not save stockpile pickup intent"
	end
	if not core.native_village_store_set_resident_fields(village_id, resident_id,
			{transfer = transfer}) then
		core.native_village_store_set_village_fields(village_id,
			{next_transfer = sequence})
		return false, "could not save stockpile pickup intent"
	end
	-- No yielding or callbacks occur between the final checks and slot change.
	if not api.has_job_lease(village_id, resident_id, job_id, token) or
			not api.get_stockpile_reservation(village_id, resident_id, job_id, token, actor) then
		return false, "transfer prepared but reservation changed"
	end
	local inventory = core.get_meta(chest):get_inventory()
	if inventory:get_stack("main", index):to_string() ~= before then
		return false, "transfer prepared but source changed"
	end
	inventory:set_stack("main", index, source)
	transfer.phase = "committed"
	if not core.native_village_store_set_resident_fields(village_id, resident_id,
			{carried = taken, transfer = transfer}) then
		return false, "pickup applied but committed transfer could not be saved"
	end
	return true, sequence
end

local function mark_perimeter_salvage(village, receipt)
	if not receipt then return true end
	if type(receipt) ~= "table" or type(receipt.loop) ~= "string" or
			type(receipt.index) ~= "number" or receipt.index % 1 ~= 0 then return false end
	local loop = village.perimeter_loops and village.perimeter_loops[receipt.loop]
	local retirement = loop and loop.retirement
	if not retirement or (retirement.phase ~= "removing" and
			retirement.phase ~= "rollback") or
			retirement.next_index ~= receipt.index or
			not (retirement.removed and retirement.removed[receipt.index]) then return false end
	retirement.received = retirement.received or {}
	retirement.received[receipt.index] = true
	return true
end

function api.deposit_carried(village_id, resident_id, job_id, token, actor)
	local village = core.native_village_store_fields and
		core.native_village_store_fields(village_id,
			{"jobs", "next_transfer", "perimeter_loops", "residents", "stockpile"})
	if not village then return false, "unknown village" end
	local resident = village.residents[resident_id]
	if not resident then return false, "unknown resident" end
	local retirement_receipt
	for _, job in ipairs(village.jobs) do
		if job.id == job_id and job.kind == "deliver" then
			retirement_receipt = job.perimeter_retirement_receipt
		end
		if job.kind == "plant_wheat" and job.plant_phase == "prepared" and
				job.resident == resident_id then return false, "planting requires reconciliation" end
	end
	if resident.transfer then return false, "unreconciled transfer" end
	local carried = resident.carried or ""
	if carried == "" then return false, "nothing carried" end
	if not api.has_job_lease(village_id, resident_id, job_id, token) then
		return false, "lease not held"
	end
	local object = api.get_active_resident(village_id, resident_id)
	local pos = object and object:get_pos()
	if not pos then return false, "resident is not active" end
	local chest = village.stockpile
	if not api.stockpile_target_in_range(chest, pos) then
		return false, "stockpile out of reach"
	end
	local stacks, stock_error = api.get_stockpile(village_id, actor)
	if not stacks then return false, stock_error end
	local locks, lock_error = api.get_stockpile_slot_locks(village_id, actor)
	if not locks then return false, lock_error end
	local index, after
	for i, before in ipairs(stacks) do
		local destination = ItemStack(before)
		if not locks[i] and
				destination:item_fits(ItemStack(carried)) then
			local remainder = destination:add_item(ItemStack(carried))
			if remainder:is_empty() then index, after = i, destination:to_string(); break end
		end
	end
	if not index then return false, "stockpile full" end
	local sequence = village.next_transfer or 1
	if sequence > 2147483647 then return false, "transfer id limit reached" end
	village.next_transfer = sequence + 1
	resident.transfer = {id = sequence, job_id = job_id,
		phase = "prepared", index = index,
		before = stacks[index], after = after, carried_before = carried, carried_after = "",
		perimeter_retirement_receipt = copy(retirement_receipt)}
	if type(core.native_village_store_set_village_fields) ~= "function" or
			not core.native_village_store_set_village_fields(village_id, {
				next_transfer=sequence + 1, residents=village.residents}) then
		resident.transfer = nil
		village.next_transfer = sequence
		return false, "could not save stockpile deposit intent"
	end
	local refreshed = api.get_stockpile(village_id, actor)
	local refreshed_locks = api.get_stockpile_slot_locks(village_id, actor, resident_id)
	if not api.has_job_lease(village_id, resident_id, job_id, token) or not refreshed or
			not refreshed_locks or refreshed[index] ~= stacks[index] or refreshed_locks[index] then
		return false, "transfer prepared but destination changed"
	end
	core.get_meta(chest):get_inventory():set_stack("main", index, ItemStack(after))
	resident.carried = ""
	resident.transfer.phase = "committed"
	if not core.native_village_store_clear_returned_planting(village_id,
			resident_id, carried, job_id) then
		return false, "deposit applied but returned planting could not be cleared"
	end
	if retirement_receipt and
			not core.native_village_store_mark_perimeter_salvage(village_id,
				retirement_receipt) then
		return false, "deposit applied but perimeter salvage receipt is invalid"
	end
	if not core.native_village_store_set_resident_fields(village_id,
			resident_id, {carried="", transfer=resident.transfer}) then
		return false, "deposit applied but committed transfer could not be saved"
	end
	return true, sequence
end

-- Never overwrite a changed slot. A committed result is acknowledged only
-- explicitly after the caller has arranged whatever persistence it requires.
function api.reconcile_carry_transfer(village_id, resident_id, actor, acknowledge)
	local resident = core.native_village_store_resident(village_id, resident_id)
	if not resident or not resident.transfer then return nil, "no transfer" end
	if resident.transfer.kind == "dropped" then return nil, "dropped-item transfer needs its source" end
	if resident.transfer.kind == "wield" then return nil, "wield transfer needs its resident" end
	local stacks, stock_error = api.get_stockpile(village_id, actor)
	if not stacks then return nil, stock_error end
	local transfer = resident.transfer
	local source = stacks[transfer.index]
	local carried = resident.carried or ""
	if transfer.phase == "prepared" and source == transfer.before and
			carried == transfer.carried_before then
		if not core.native_village_store_clear_resident_fields(village_id,
				resident_id, {"transfer"}) then
			return nil, "could not save aborted transfer"
		end
		return "aborted"
	end
	if source == transfer.after and
			((transfer.phase == "prepared" and carried == transfer.carried_before) or
					(transfer.phase == "committed" and carried == transfer.carried_after)) then
		transfer.phase = "committed"
		if transfer.perimeter_retirement_receipt and
				not core.native_village_store_mark_perimeter_salvage(village_id,
					transfer.perimeter_retirement_receipt) then
			return nil, "perimeter salvage receipt conflict"
		end
		if transfer.carried_after == "" and
				not core.native_village_store_clear_returned_planting(village_id,
					resident_id, transfer.carried_before, transfer.job_id) then
			return nil, "could not clear returned planting"
		end
		if not core.native_village_store_set_resident_fields(village_id,
				resident_id, {carried=transfer.carried_after, transfer=transfer}) then
			return nil, "could not save reconciled transfer"
		end
		if acknowledge and not core.native_village_store_clear_resident_fields(
				village_id, resident_id, {"transfer"}) then
			return nil, "could not acknowledge transfer"
		end
		return "committed"
	end
	return nil, "transfer conflict"
end



-- Queue an explicitly assigned delivery. The stockpile actor is supplied by
-- trusted setup code and is checked again when the resident arrives.
function api.queue_delivery(village_id, resident_id, actor, source_job_id, inventory_delivery,
		perimeter_retirement_receipt)
	if source_job_id == nil and not inventory_delivery and
			not perimeter_retirement_receipt then
		local resident = core.native_village_store_resident(village_id, resident_id)
		if not resident then return nil, "unknown resident" end
		if type(actor) ~= "string" or #actor > 64 then return nil, "invalid actor" end
		if not resident.carried or resident.carried == "" then
			return nil, "nothing carried"
		end
		if core.native_village_store_has_job_field(village_id, "deliver",
				"resident", resident_id) then
			return nil, "delivery already queued"
		end
		local stockpile = core.native_village_store_field(village_id, "stockpile")
		local standing = stockpile and
			stockpile_standing({stockpile = stockpile}, actor)
		if not standing then return nil, "stockpile inaccessible" end
		local job = {kind = "deliver", target = copy(standing),
			priority = 60, role = resident.role,
			resident = resident_id, actor = actor, reach = 1}
		local id, err = core.native_village_store_append_job(village_id, job)
		if not id then return nil, err or "job limit reached" end
		return id
	end
	if source_job_id ~= nil and not perimeter_retirement_receipt and
			not core.native_village_store_has_job_field(village_id, "deliver",
				"resident", resident_id) then
		local resident = core.native_village_store_resident(village_id, resident_id)
		if not resident then return nil, "unknown resident" end
		if type(actor) ~= "string" or #actor > 64 then return nil, "invalid actor" end
		local source = core.native_village_store_job_fields(village_id,
			source_job_id, {"kind", "processed", "phase", "output"})
		local output = source and (source.kind == "process" and source.processed or
			source.kind == "cook" and source.phase == "to_stock" and source.output)
		if not source or not output then
			return nil, "production source unavailable"
		end
		if resident.carried and resident.carried ~= "" and
				resident.carried ~= output then
			return nil, "resident carries a different item"
		end
		if (not resident.carried or resident.carried == "") and
				not resident.transfer then
			return nil, "production output is no longer carried"
		end
		local stockpile = core.native_village_store_field(village_id, "stockpile")
		local standing = stockpile and
			stockpile_standing({stockpile = stockpile}, actor)
		if not standing then return nil, "stockpile inaccessible" end
		local job = {kind = "deliver", target = copy(standing),
			priority = inventory_delivery and 90 or 60, role = resident.role,
			resident = resident_id, actor = actor, reach = 1,
			source_job_id = source_job_id,
			inventory_delivery = inventory_delivery or nil}
		local id, err = core.native_village_store_append_job_to_source(
			village_id, job, source_job_id, resident_id, actor)
		if not id then return nil, err or "job limit reached" end
		return id
	end
	local resident = core.native_village_store_resident(village_id, resident_id)
	if not resident then return nil, "unknown resident" end
	if type(actor) ~= "string" or #actor > 64 then return nil, "invalid actor" end
	local perimeter_loops = core.native_village_store_field(
		village_id, "perimeter_loops")
	local stockpile = core.native_village_store_field(village_id, "stockpile")
	local jobs = core.native_village_store_jobs(village_id, {
		"id", "kind", "resident", "actor", "source_job_id", "inventory_delivery",
		"priority", "perimeter_retirement_receipt", "perimeter_retire_loop",
		"perimeter_retire_index", "processed", "phase", "output",
		"delivery_job_id", "depends_on"})
	if perimeter_retirement_receipt then
		local receipt = perimeter_retirement_receipt
		local stack = ItemStack(resident.carried or "")
		local loop = type(receipt) == "table" and perimeter_loops and
			perimeter_loops[receipt.loop]
		local retirement = loop and loop.retirement
		if type(receipt.loop) ~= "string" or type(receipt.index) ~= "number" or
				receipt.index % 1 ~= 0 or stack:get_name() ~= "default:fence_wood" or
				not retirement or (retirement.phase ~= "removing" and
					retirement.phase ~= "rollback") or
				retirement.next_index ~= receipt.index or
				not (retirement.removed and retirement.removed[receipt.index]) then
			return nil, "invalid perimeter salvage delivery"
		end
	end
	local source_job
	if source_job_id ~= nil then
		if type(source_job_id) ~= "number" or source_job_id % 1 ~= 0 then
			return nil, "invalid delivery source"
		end
		for _, candidate in ipairs(jobs or {}) do
			local output = candidate.kind == "process" and candidate.processed or
				candidate.kind == "cook" and candidate.phase == "to_stock" and
				candidate.output
			if candidate.id == source_job_id and output and
					(candidate.kind == "process" or candidate.kind == "cook") and
					candidate.resident == resident_id and candidate.actor == actor then
				source_job = candidate
				break
			end
		end
		if not source_job then return nil, "production source unavailable" end
	end
	if (not resident.carried or resident.carried == "") and not resident.transfer and
			not source_job and not (inventory_delivery and
				api.resident_inventory_deliverable_count(resident) > 0) then
		return nil, "nothing carried"
	end
	local source_output = source_job and (source_job.kind == "process" and
		source_job.processed or source_job.output)
	if source_job and resident.carried and resident.carried ~= "" and
			resident.carried ~= source_output then
		return nil, "resident carries a different item"
	end
	for _, job in ipairs(jobs or {}) do
		if job.kind == "deliver" and job.resident == resident_id then
			if not source_job then
				if inventory_delivery and not job.source_job_id and
						not job.perimeter_retirement_receipt and job.actor == actor then
					if not core.native_village_store_set_job_fields(village_id,
								job.id, {inventory_delivery=true,
									priority=math.max(job.priority or 0, 90)}) then
						return nil, "could not upgrade inventory delivery"
					end
					return job.id
				end
				if perimeter_retirement_receipt and not job.source_job_id and
						job.actor == actor and
						not job.perimeter_retirement_receipt then
					if not core.native_village_store_set_job_fields(village_id,
								job.id, {
									perimeter_retirement_receipt=copy(perimeter_retirement_receipt),
									perimeter_retire_loop=perimeter_retirement_receipt.loop,
									perimeter_retire_index=perimeter_retirement_receipt.index}) then
						return nil, "could not tag salvage delivery"
					end
					return job.id
				end
				return nil, "delivery already queued"
			end
			if job.source_job_id and job.source_job_id ~= source_job_id then
				return nil, "delivery belongs to another job"
			end
			local dependencies = copy(source_job.depends_on or {})
			local has_dependency = false
			for _, dependency_id in ipairs(dependencies) do
				if dependency_id == job.id then has_dependency = true end
			end
			if not has_dependency and #dependencies >= 16 then
				return nil, "production prerequisite limit reached"
			end
			if not has_dependency then
				dependencies[#dependencies + 1] = job.id
			end
			if not core.native_village_store_set_job_fields(village_id, job.id,
						{source_job_id=source_job_id}) or
					not core.native_village_store_set_job_fields(village_id,
						source_job_id, {delivery_job_id=job.id,
							depends_on=dependencies}) then
				return nil, "could not link production delivery"
			end
			return job.id
		end
	end
	if source_job and (not resident.carried or resident.carried == "") and
			not resident.transfer then
		return nil, "production output is no longer carried"
	end
	local standing = stockpile and
		stockpile_standing({stockpile = stockpile}, actor)
	if not standing then return nil, "stockpile inaccessible" end
	local job = {kind = "deliver", target = copy(standing),
		priority = inventory_delivery and 90 or 60, role = resident.role,
		resident = resident_id, actor = actor, reach = 1, inventory_delivery = inventory_delivery or nil}
	if perimeter_retirement_receipt then
		job.perimeter_retirement_receipt = copy(perimeter_retirement_receipt)
		job.perimeter_retire_loop = perimeter_retirement_receipt.loop
		job.perimeter_retire_index = perimeter_retirement_receipt.index
	end
	if source_job then
		job.source_job_id = source_job_id
		local id = core.native_village_store_append_job(village_id, job)
		if not id then return nil, "job limit reached" end
		local dependencies = copy(source_job.depends_on or {})
		if #dependencies >= 16 then
			return nil, "production prerequisite limit reached"
		end
		dependencies[#dependencies + 1] = id
		if not core.native_village_store_set_job_fields(village_id,
					source_job_id, {delivery_job_id=id, depends_on=dependencies}) then
			return nil, "could not save production delivery"
		end
		return id
	end
	return core.native_village_store_append_job(village_id, job)
end

-- Safely return an unplanted seed after its route or work attempt fails. The
-- job remains resident-owned until the stockpile deposit is durable.
function api.return_unplanted_seed(village_id, resident_id, job_id, actor, token)
	local resident = core.native_village_store_resident(village_id, resident_id)
	if not resident or resident.transfer or type(resident.carried) ~= "string" or
			resident.carried == "" or type(actor) ~= "string" or
			not api.has_job_lease(village_id, resident_id, job_id, token) then
		return false
	end
	local job = core.native_village_store_job_fields(village_id, job_id, {
		"kind", "actor", "resident", "plant_phase", "returning_seed",
		"seed_before", "sapling", "seed_name", "expected", "work_pos",
		"return_delivery_id"})
	if not job or (job.kind ~= "replant" and job.kind ~= "plant_crop" and
			job.kind ~= "plant_wheat") or job.actor ~= actor or
			(job.resident and job.resident ~= resident_id) or
			job.plant_phase or job.returning_seed then
		return false
	end
	local seed = ItemStack(resident.carried)
	local expected_seed
	if job.kind == "replant" then
		if job.seed_before ~= resident.carried then return false end
		expected_seed = job.sapling
	elseif job.kind == "plant_crop" then
		expected_seed = job.seed_name
	elseif job.kind == "plant_wheat" then
		expected_seed = "farming:seed_wheat"
	end
	if seed:get_name() ~= expected_seed or seed:get_count() ~= 1 then return false end
	local expected = job.expected
	local work = api.is_safe_node_position(job.work_pos) and core.get_node_or_nil(job.work_pos)
	if not expected or not work or work.name ~= expected.name or
			(work.param2 or 0) ~= (expected.param2 or 0) then return false end
	local y_offset = 1
	if job.kind == "replant" and type(job.sapling) == "string" and
			not job.sapling:match("^[%w_-]+:seed_[%w_-]+$") then
		y_offset = 0
	end
	local crop = {x=job.work_pos.x, y=job.work_pos.y + y_offset, z=job.work_pos.z}
	local crop_node = api.is_safe_node_position(crop) and core.get_node_or_nil(crop)
	if not crop_node or crop_node.name ~= "air" then return false end
	local jobs = core.native_village_store_jobs(village_id,
		{"kind", "resident", "actor", "returning_seed_job", "target", "id"})
	local delivery
	for _, candidate in ipairs(jobs or {}) do
		if candidate.kind == "deliver" and candidate.resident == resident_id and
				candidate.actor == actor and (not candidate.returning_seed_job or
					candidate.returning_seed_job == job_id) then
			delivery = candidate
			break
		end
	end
	if not delivery then
		local stockpile = core.native_village_store_field(village_id, "stockpile")
		local standing = stockpile and stockpile_standing({stockpile=stockpile}, actor)
		if not standing then return false end
		local delivery_job = {kind="deliver", target=copy(standing), priority=60,
			role=resident.role, resident=resident_id, actor=actor, reach=1}
		local delivery_id = core.native_village_store_append_job(village_id,
			delivery_job)
		if not delivery_id then return false end
		delivery = {id=delivery_id, target=delivery_job.target}
	end
	if not core.native_village_store_set_job_fields(village_id, job_id, {
				resident=resident_id, returning_seed=true,
				return_item=resident.carried, return_delivery_id=delivery.id,
				return_target=copy(delivery.target)}) then
		return false
	end
	core.native_village_store_set_job_fields(village_id, delivery.id,
		{returning_seed_job=job_id})
	return true
end

api.return_replant_cargo = api.return_unplanted_seed

api.register_job_handler("deliver", function(job, object, village_id, resident_id, lease)
	local carried = api.get_resident_carry(village_id, resident_id)
	if not carried then return "retry" end
	-- Keep the journal until a trusted caller reconciles the independently saved
	-- stockpile and village record. Never deposit the same stack twice.
	-- Complete a normal matching transfer on the next server step; ambiguous
	-- journals still remain for inspection and cannot duplicate a delivery.
	if carried.transfer then api.resolve_transfer(village_id, resident_id, job.actor) end
	carried = api.get_resident_carry(village_id, resident_id)
	if not carried then return "retry" end
	if carried.transfer then return "wait" end
	if carried.stack == "" then
		if not job.inventory_delivery or job.source_job_id then return "done" end
		local saved, staged = api.stage_inventory_delivery(village_id, resident_id, lease)
		if not saved then return "retry" end
		return staged and "wait" or "done"
	end
	local success = api.deposit_carried(village_id, resident_id, lease.job_id, lease.token, job.actor)
	return success and "wait" or "retry"
end)

function api.queue_tool_pickup(village_id, resident_id, actor, name, priority)
	local resident
	if resident_id then
		resident = core.native_village_store_resident(village_id, resident_id)
		if not resident then return nil, "unknown resident" end
	end
	if type(actor) ~= "string" or #actor > 64 or type(name) ~= "string" or
			#name > 128 or not name:match("^[%w_-]+:[%w_-]+$") or
			not core.registered_items[name] or core.registered_items[name].type ~= "tool" then
		return nil, "invalid tool or actor"
	end
	if resident and (resident.transfer or (resident.carried and resident.carried ~= "")) then
		return nil, "resident carrying or reconciling another item"
	end
	local object = resident_id and api.get_active_resident(village_id, resident_id)
	local has_requested_tool = false
	for _, value in ipairs(resident and resident.inventory or {}) do
		if ItemStack(value):get_name() == name then has_requested_tool = true; break end
	end
	if object and not object:get_wielded_item():is_empty() then
		local inventory = resident.inventory or {}
		local has_empty_slot = false
		for index = 1, api.resident_inventory_size or 8 do
			if ItemStack(inventory[index] or ""):is_empty() then
				has_empty_slot = true
				break
			end
		end
		if not has_empty_slot and not has_requested_tool then
			return nil, "no inventory slot to stow the held item"
		end
	end
	if core.native_village_store_has_job_field(village_id, "fetch_tool", "tool",
			name) or
			(resident_id and core.native_village_store_has_job_field(village_id,
				"fetch_tool", "resident", resident_id)) then
		return nil, "tool pickup already queued"
	end
	if type(priority) ~= "number" or priority ~= priority or priority % 1 ~= 0 or
			priority < 0 or priority > 100 or math.abs(priority) == math.huge then
		priority = 70
	end
	local stockpile = core.native_village_store_field(village_id, "stockpile")
	if not stockpile then return nil, "stockpile inaccessible" end
	local standing = stockpile_standing({stockpile = stockpile}, actor)
	if not standing then return nil, "stockpile inaccessible" end
	local job = {kind="fetch_tool", target=copy(standing),
		stock_target=copy(standing),
		priority=priority, role=resident and resident.role or "farmer",
		resident=resident_id, actor=actor,
		tool=name, reach=1.9}
	local id, err = core.native_village_store_append_job(village_id, job)
	if not id then return nil, err or "job limit reached" end
	return id
end

api.register_job_handler("fetch_tool", function(job, object, village_id, resident_id, lease)
	local carry = api.get_resident_carry(village_id, resident_id)
	if not carry then return "retry" end
	if carry.transfer then return "wait" end
	local wield = object:get_wielded_item()
	if job.bootstrap then
		local resident = core.native_village_store_resident(village_id, resident_id)
		if job.tool ~= "default:axe_wood" or not resident or
				not core.native_village_store_field(village_id, "stockpile_start") or
				not core.native_village_store_field(village_id, "lumber_tool_bootstrap") or
				job.actor ~= core.native_village_store_field(village_id, "setup_actor") then
			return "retry"
		end
		if carry.stack == "" then
			if not wield:is_empty() then return "retry" end
			return core.native_village_store_set_resident_fields(village_id,
				resident_id, {carried=job.tool}) and "wait" or "retry"
		end
	end
	if not wield:is_empty() then
		if wield:get_name() == job.tool and carry.stack == "" then return "done" end
		local resident = core.native_village_store_resident(village_id, resident_id)
		if not resident then return "retry" end
		local inventory = resident.inventory or {}
		for index, value in ipairs(inventory) do
			if ItemStack(value):get_name() == job.tool then
				local swapped = api.swap_wield_inventory_slot(village_id,
					resident_id, job.actor, lease.job_id, lease.token, index, value)
				return swapped and "wait" or "retry"
			end
		end
		for index = 1, api.resident_inventory_size or 8 do
			if ItemStack(inventory[index] or ""):is_empty() then
				local swapped = api.swap_wield_inventory_slot(village_id,
					resident_id, job.actor, lease.job_id, lease.token, index, "")
				return swapped and "wait" or "retry"
			end
		end
		return "retry"
	end
	if carry.stack ~= "" then
		if ItemStack(carry.stack):get_name() ~= job.tool then return "retry" end
		return api.equip_carried_tool(village_id, resident_id, job.actor, lease.job_id) and
				"wait" or "retry"
	end
	local resident = core.native_village_store_resident(village_id, resident_id)
	for index, value in ipairs(resident and resident.inventory or {}) do
		if ItemStack(value):get_name() == job.tool then
			local swapped = api.swap_wield_inventory_slot(village_id,resident_id,
				job.actor,lease.job_id,lease.token,index,value)
			return swapped and "wait" or "retry"
		end
	end
	local reservation = api.get_stockpile_reservation(village_id, resident_id, lease.job_id, lease.token, job.actor)
	if not reservation then
		local ok = api.reserve_stockpile(village_id, resident_id, lease.job_id, lease.token,
				job.actor, {[job.tool]=1})
		if not ok then return "retry" end
		reservation = api.get_stockpile_reservation(village_id, resident_id, lease.job_id, lease.token, job.actor)
	end
	if not reservation then return "retry" end
	for index in pairs(reservation) do
		return api.pickup_reserved_slot(village_id, resident_id, lease.job_id, lease.token,
				job.actor, index) and "wait" or "retry"
	end
	return "retry"
end)

-- Fetch a seed into durable resident carry; reconciliation is required before
-- a field action can use it, just as for other stockpile transfers.
function api.queue_wheat_seed_pickup(village_id, resident_id, actor, parent_id)
	local resident = core.native_village_store_resident(village_id, resident_id)
	if not resident then return nil, "unknown resident" end
	if type(actor) ~= "string" or #actor > 64 then return nil, "invalid actor" end
	if resident.transfer or (resident.carried and resident.carried ~= "") then
		return nil, "resident carrying or reconciling another item"
	end
	if core.native_village_store_has_job_field(village_id, "fetch_wheat_seed",
			"resident", resident_id) then
		return nil, "seed pickup already queued"
	end
	local stockpile = core.native_village_store_field(village_id, "stockpile")
	if not stockpile then return nil, "stockpile inaccessible" end
	local standing = stockpile_standing({stockpile = stockpile}, actor)
	if not standing then return nil, "stockpile inaccessible" end
	local job = {kind="fetch_wheat_seed", target=copy(standing),
		stock_target=copy(standing),
		priority=100, role=resident.role, resident=resident_id, actor=actor, reach=1.9}
	if parent_id ~= nil then
		local id, err = core.native_village_store_append_job_dependent(village_id,
			job, parent_id, resident_id)
		if not id then return nil, err or "job limit reached" end
		return id
	end
	local id, err = core.native_village_store_append_job(village_id, job)
	if not id then return nil, err or "job limit reached" end
	return id
end

api.register_job_handler("fetch_wheat_seed", function(job, object, village_id, resident_id, lease)
	local carry = api.get_resident_carry(village_id, resident_id)
	if not carry then return "retry" end
	if carry.transfer then return "wait" end
	if carry.stack ~= "" then
		local stack = ItemStack(carry.stack)
		return stack:get_name() == "farming:seed_wheat" and stack:get_count() == 1 and "done" or "retry"
	end
	local reservation = api.get_stockpile_reservation(village_id, resident_id, lease.job_id, lease.token, job.actor)
	if not reservation then
		if not api.reserve_stockpile(village_id, resident_id, lease.job_id, lease.token,
				job.actor, {["farming:seed_wheat"]=1}) then return "retry" end
		reservation = api.get_stockpile_reservation(village_id, resident_id, lease.job_id, lease.token, job.actor)
	end
	if not reservation then return "retry" end
	for index in pairs(reservation) do
		return api.pickup_reserved_slot(village_id, resident_id, lease.job_id, lease.token,
				job.actor, index) and "wait" or "retry"
	end
	return "retry"
end)

dofile(core.get_modpath("freeminer_villagers") .. "/fm_commands.lua")

dofile(core.get_modpath("freeminer_villagers") ..
	"/fm_wheat_planting.lua")(api, {
	load = load,
	save = save,
	copy = copy,
	expire = expire,
	position = position,
	same_position = same_position,
	MAX_JOBS = MAX_JOBS,
})

-- A game adapter queues an exact resource and supplies the eventual dig action.
end
