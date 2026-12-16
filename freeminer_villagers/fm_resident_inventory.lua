-- Harvest cargo lives in the village record alongside its pickup journal.
-- The working stack is also used by construction and crafting transactions.
local api = freeminer_villagers
api.resident_inventory_size = 8

function api.resident_inventory_deliverable_count(resident)
	local count = 0
	for _, value in ipairs(resident and resident.inventory or {}) do
		local stack = ItemStack(value)
		local definition = core.registered_items[stack:get_name()]
		if not stack:is_empty() and (not definition or definition.type ~= "tool") then
			count = count + 1
		end
	end
	return count
end

function api.resident_inventory_has_free_slot(resident)
	local inventory = resident and resident.inventory or {}
	for index = 1, api.resident_inventory_size do
		if ItemStack(inventory[index] or ""):is_empty() then return true end
	end
	return false
end

function api.resident_inventory_quarry_batch_full(resident)
	return api.resident_inventory_deliverable_count(resident) > 0 and
		not api.resident_inventory_has_free_slot(resident)
end

function api.resident_inventory_item_count(resident, name)
	local count = 0
	for _, value in ipairs(resident and resident.inventory or {}) do
		local stack = ItemStack(value)
		if stack:get_name() == name then count = count + stack:get_count() end
	end
	return count
end

function api.resident_inventory_can_store(resident, name, count)
	local remaining = math.max(1, math.floor(tonumber(count) or 1))
	local inventory = resident and resident.inventory or {}
	local stack_max = ItemStack(name):get_stack_max()
	for index = 1, api.resident_inventory_size do
		local stack = ItemStack(inventory[index] or "")
		if stack:is_empty() then
			remaining = remaining - stack_max
		elseif stack:get_name() == name then
			remaining = remaining - math.max(0, stack_max - stack:get_count())
		end
		if remaining <= 0 then return true end
	end
	return false
end

function api.stow_resident_carry(village_id, resident_id, lease)
	if not lease or not api.has_job_lease(village_id, resident_id,
			lease.job_id, lease.token) then return false end
	local village = api._load(village_id)
	local resident = village and village.residents and village.residents[resident_id]
	if not resident or resident.transfer or (resident.carried or "") == "" then return false end
	local inventory = api._copy(resident.inventory or {})
	local remainder = ItemStack(resident.carried)
	for index = 1, api.resident_inventory_size do
		local stack = ItemStack(inventory[index] or "")
		if stack:get_name() == remainder:get_name() and not stack:is_empty() then
			remainder = stack:add_item(remainder)
			inventory[index] = stack:to_string()
		end
		if remainder:is_empty() then break end
	end
	if not remainder:is_empty() then
		for index = 1, api.resident_inventory_size do
			if ItemStack(inventory[index] or ""):is_empty() then
				local stored = remainder:take_item()
				inventory[index] = stored:to_string()
				break
			end
		end
	end
	if not remainder:is_empty() then return false end
	local previous_inventory, previous_carried = resident.inventory, resident.carried
	resident.inventory, resident.carried = inventory, ""
	if not api._save(village) then
		resident.inventory, resident.carried = previous_inventory, previous_carried
		return false
	end
	return true
end

function api.take_resident_inventory_item(village_id, resident_id, lease, name, count)
	if not lease or type(name) ~= "string" or
			not api.has_job_lease(village_id, resident_id, lease.job_id, lease.token) then
		return false
	end
	local village = api._load(village_id)
	local resident = village and village.residents and village.residents[resident_id]
	if not resident or resident.transfer or (resident.carried or "") ~= "" then return false end
	local requested = math.max(1, math.floor(tonumber(count) or 1))
	local inventory = api._copy(resident.inventory or {})
	for index = 1, api.resident_inventory_size do
		local stack = ItemStack(inventory[index] or "")
		if stack:get_name() == name and stack:get_count() >= requested then
			local taken = stack:take_item(requested)
			inventory[index] = stack:to_string()
			local previous_inventory, previous_carried = resident.inventory, resident.carried
			resident.inventory, resident.carried = inventory, taken:to_string()
			if not api._save(village) then
				resident.inventory, resident.carried = previous_inventory, previous_carried
				return false
			end
			return true
		end
	end
	return false
end

function api.stow_harvest(village_id, resident_id, lease)
	if not api.has_job_lease(village_id, resident_id, lease.job_id, lease.token) then return false end
	local village = api._load(village_id)
	local resident = village and village.residents[resident_id]
	if not resident or resident.transfer or (resident.carried or "") == "" then return false end
	for _, job in ipairs(village.jobs) do
		if job.id == lease.job_id and job.kind == "gather" and job.harvest_phase == "harvested" and
				job.resident == resident_id then
			local inventory = api._copy(resident.inventory or {})
			local remainder = ItemStack(resident.carried)
			for index, value in ipairs(inventory) do
				local stack = ItemStack(value)
				if stack:get_name() == remainder:get_name() then
					remainder = stack:add_item(remainder)
					inventory[index] = stack:to_string()
				end
				if remainder:is_empty() then break end
			end
			if not remainder:is_empty() then
				if #inventory >= api.resident_inventory_size then return false end
				inventory[#inventory+1] = remainder:to_string()
			end
			resident.inventory, resident.carried = inventory, ""
			if job.area_id == api.quarry_descent_area_id then
				resident.quarry_cargo = true
			end
			job.cargo_collected = true
			return api._save(village)
		end
	end
	return false
end

local function build_batch_items(village, resident)
	local keep = {}
	local batch = resident and resident.build_batch
	local now = type(core.get_gametime) == "function" and core.get_gametime()
	local project = type(batch) == "table" and village and village.projects and
		village.projects[batch.project]
	if type(now) == "number" and type(batch) == "table" and
			type(batch.until_time) == "number" and now <= batch.until_time and
			project and not project.complete and type(project.next_step) == "number" and
			api._project_template then
		local template = api._project_template(project)
		for index = project.next_step, #(template and template.steps or {}) do
			local item = template.steps[index].item
			if type(item) == "string" then keep[item] = true end
		end
	end
	return keep
end

function api.resident_inventory_pending_delivery_count(village, resident)
	local keep, count = build_batch_items(village, resident), 0
	for _, value in ipairs(resident and resident.inventory or {}) do
		local stack = ItemStack(value)
		local definition = core.registered_items[stack:get_name()]
		if not stack:is_empty() and not keep[stack:get_name()] and
				(not definition or definition.type ~= "tool") then count = count + 1 end
	end
	return count
end

function api.stage_inventory_delivery(village_id, resident_id, lease)
	if not api.has_job_lease(village_id, resident_id, lease.job_id, lease.token) then return false end
	local village = api._load(village_id)
	local resident = village and village.residents[resident_id]
	if not resident or resident.transfer or (resident.carried or "") ~= "" then return false end
	local inventory = resident.inventory or {}
	local keep = build_batch_items(village, resident)
	for index, value in ipairs(inventory) do
		local stack = ItemStack(value)
		local definition = core.registered_items[stack:get_name()]
		if not stack:is_empty() and not keep[stack:get_name()] and
				(not definition or definition.type ~= "tool") then
			local previous_carried, previous_inventory = resident.carried, resident.inventory
			inventory = api._copy(inventory)
			resident.carried = stack:to_string()
			inventory[index] = ""
			resident.inventory = inventory
			if not api._save(village) then
				resident.carried, resident.inventory = previous_carried, previous_inventory
				return false
			end
			return true, true
		end
	end
	return true, false
end

function api.flush_resident_death_drops(village_id)
	local village = api._load(village_id)
	for _, resident in pairs(village and village.residents or {}) do
		local pending = resident.death_drops
		local node = pending and core.get_node_or_nil(vector.round(pending.pos))
		if node and node.name ~= "ignore" then
			while #pending.items > 0 do
				local item = table.remove(pending.items)
				if not api._save(village) then return end
				if not core.add_item(pending.pos, item) then
					pending.items[#pending.items+1] = item
					api._save(village)
					break
				end
			end
			if #pending.items == 0 then
				resident.death_drops = nil
				if not api._save(village) then return end
			end
		end
	end
end

function api.drop_resident_inventory(self)
	local id, resident_id, object = self.village_id, self.resident_id, self.object
	if api.get_active_resident(id, resident_id) ~= object then return end
	local pos = object:get_pos()
	local village = pos and api._load(id)
	local resident = village and village.residents[resident_id]
	if not resident then return end
	if resident.transfer then
		api.resolve_transfer(id, resident_id, resident.transfer.actor or village.setup_actor or "")
		village = api._load(id)
		resident = village and village.residents[resident_id]
		if not resident then return end
	end
	local items = resident.inventory or {}
	resident.inventory = nil
	if not resident.transfer and (resident.carried or "") ~= "" then
		items[#items+1] = resident.carried
		resident.carried = ""
		for _, job in ipairs(village.jobs) do
			if job.kind == "gather" and job.harvest_phase == "harvested" and job.resident == resident_id then
				job.resident = nil
				job.cargo_collected = true
			end
		end
	end
	local wielded = object:get_wielded_item()
	local drop_tool = not wielded:is_empty() and
		(not resident.transfer or resident.transfer.kind ~= "wield")
	if drop_tool then
		items[#items+1] = wielded:to_string()
	end
	if #items == 0 then return end
	resident.death_drops = {pos=pos, items=items}
	if not api._save(village) then return end
	if drop_tool then
		object:set_wielded_item(ItemStack(""))
	end
	-- Native mob death callbacks can run inside the worker scheduler while it
	-- is iterating active objects. Spawning item entities here re-enters the
	-- engine's active-object insertion path; defer those drops to the regular
	-- planner tick, which already retries persisted death-drop journals.
end
