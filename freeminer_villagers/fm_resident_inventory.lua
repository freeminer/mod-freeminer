-- Harvest cargo lives in the village record alongside its pickup journal.
-- The working stack is also used by construction and crafting transactions.
local api = freeminer_villagers
api.resident_inventory_size = 8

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
			job.cargo_collected = true
			return api._save(village)
		end
	end
	return false
end

function api.stage_inventory_delivery(village_id, resident_id, lease)
	if not api.has_job_lease(village_id, resident_id, lease.job_id, lease.token) then return false end
	local village = api._load(village_id)
	local resident = village and village.residents[resident_id]
	if not resident or resident.transfer or (resident.carried or "") ~= "" then return false end
	if not resident.inventory or #resident.inventory == 0 then return true, false end
	resident.carried = table.remove(resident.inventory, 1)
	return api._save(village), true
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
	api.flush_resident_death_drops(id)
end
