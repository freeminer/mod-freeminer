-- Harvest cargo lives in the village record alongside its pickup journal.
-- The working stack is also used by construction and crafting transactions.
local api = freeminer_villagers
api.resident_inventory_size = 8

local function native_inventory_summary(resident, names, excluded, batch_steps,
		first_batch_step)
	if type(resident) ~= "table" or
			type(core.native_mob_resident_inventory_counts) ~= "function" then
		return nil
	end
	local ok, summary = pcall(core.native_mob_resident_inventory_counts,
		resident.inventory or {}, names or {}, api.resident_inventory_size, excluded,
		batch_steps, first_batch_step)
	if ok and type(summary) == "table" and
			type(summary.deliverable_count) == "number" and
			summary.deliverable_count >= 0 and
			summary.deliverable_count == math.floor(summary.deliverable_count) and
			type(summary.has_free_slot) == "boolean" and
			type(summary.eligible_deliverable_count) == "number" and
			summary.eligible_deliverable_count >= 0 and
			summary.eligible_deliverable_count ==
				math.floor(summary.eligible_deliverable_count) and
			type(summary.deliverable_index) == "number" and
			summary.deliverable_index == math.floor(summary.deliverable_index) and
			summary.deliverable_index >= 0 and
			summary.deliverable_index <= #(resident.inventory or {}) and
			type(summary.deliverable_item) == "string" then
		return summary
	end
	return nil
end

function api.resident_inventory_deliverable_count(resident)
	local summary = native_inventory_summary(resident)
	if summary then return summary.deliverable_count end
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

function api.resident_inventory_summary(resident)
	return native_inventory_summary(resident)
end

function api.resident_inventory_delivery_available(job, resident, resident_id, village)
	if type(job) ~= "table" or job.kind ~= "deliver" or
			not job.inventory_delivery then return nil end
	if not resident or job.resident ~= resident_id or resident.transfer then return false end
	if (resident.carried or "") ~= "" then return true end
	return api.resident_inventory_pending_delivery_count(village, resident) > 0
end

function api.resident_inventory_has_free_slot(resident)
	local summary = native_inventory_summary(resident)
	if summary then return summary.has_free_slot end
	local inventory = resident and resident.inventory or {}
	for index = 1, api.resident_inventory_size do
		if ItemStack(inventory[index] or ""):is_empty() then return true end
	end
	return false
end

function api.resident_inventory_quarry_batch_full(resident, summary)
	summary = summary or native_inventory_summary(resident)
	if summary then
		return summary.deliverable_count > 0 and not summary.has_free_slot
	end
	return api.resident_inventory_deliverable_count(resident) > 0 and
		not api.resident_inventory_has_free_slot(resident)
end

function api.resident_inventory_item_count(resident, name)
	if type(resident) == "table" and type(name) == "string" and
			type(core.native_mob_resident_inventory_counts) == "function" then
		local counts = native_inventory_summary(resident, {name})
		local count = counts and counts[name]
		if type(count) == "number" and count >= 0 and count == math.floor(count) then
			return count
		end
	end
	local count = 0
	for _, value in ipairs(resident and resident.inventory or {}) do
		local stack = ItemStack(value)
		if stack:get_name() == name then count = count + stack:get_count() end
	end
	return count
end

function api.resident_inventory_item_counts(resident, names)
	if type(resident) ~= "table" or type(names) ~= "table" or
			type(core.native_mob_resident_inventory_counts) ~= "function" then
		return nil
	end
	local ok, counts = pcall(core.native_mob_resident_inventory_counts,
		resident.inventory or {}, names)
	if not ok or type(counts) ~= "table" then return nil end
	for _, name in ipairs(names) do
		local count = counts[name]
		if type(name) ~= "string" or type(count) ~= "number" or count < 0 or
				count ~= math.floor(count) then
			return nil
		end
	end
	return counts
end

function api.resident_inventory_can_store(resident, name, count)
	local remaining = math.max(1, math.floor(tonumber(count) or 1))
	local inventory = resident and resident.inventory or {}
	if type(core.native_mob_resident_inventory_can_store) == "function" then
		local ok, result = pcall(core.native_mob_resident_inventory_can_store,
			inventory, name, remaining, api.resident_inventory_size)
		if ok and type(result) == "boolean" then return result end
	end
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

local function stow_resident_carry(village_id, resident_id, lease)
	if lease then
		if not api.has_job_lease(village_id, resident_id,
				lease.job_id, lease.token) then return false end
	elseif api.is_resident_busy and api.is_resident_busy(village_id, resident_id) then
		return false
	end
	local village = api._load(village_id)
	local resident = village and village.residents and village.residents[resident_id]
	if not resident or resident.transfer or (resident.carried or "") == "" then return false end
	local inventory = api._copy(resident.inventory or {})
	local native_stow = false
	if type(core.native_mob_resident_inventory_stow_plan) == "function" then
		local ok, plan = pcall(core.native_mob_resident_inventory_stow_plan,
			inventory, resident.carried, api.resident_inventory_size)
		if ok and plan == false then return false end
		if ok and type(plan) == "table" then
			local valid = true
			for _, change in ipairs(plan) do
				if type(change) ~= "table" or type(change.index) ~= "number" or
						change.index ~= math.floor(change.index) or change.index < 1 or
						change.index > api.resident_inventory_size or
						type(change.stack) ~= "string" then
					valid = false
					break
				end
			end
			if valid and #plan > 0 then
				for _, change in ipairs(plan) do
					inventory[change.index] = change.stack
				end
				native_stow = true
			end
		end
	end
	local remainder = ItemStack(resident.carried)
	if not native_stow then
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
					local stored = remainder:take_item(remainder:get_count())
					inventory[index] = stored:to_string()
					break
				end
			end
		end
		if not remainder:is_empty() then return false end
	end
	local previous_inventory, previous_carried = resident.inventory, resident.carried
	resident.inventory, resident.carried = inventory, ""
	if not api._save(village) then
		resident.inventory, resident.carried = previous_inventory, previous_carried
		return false
	end
	return true
end

function api.stow_resident_carry(village_id, resident_id, lease)
	if not lease then return false end
	return stow_resident_carry(village_id, resident_id, lease)
end

function api.stow_idle_resident_carry(village_id, resident_id)
	return stow_resident_carry(village_id, resident_id)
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
	if type(core.native_mob_resident_inventory_take_plan) == "function" then
		local ok, plan = pcall(core.native_mob_resident_inventory_take_plan,
			inventory, name, requested)
		if ok and plan == false then return false end
		if ok and type(plan) == "table" and
				type(plan.index) == "number" and plan.index == math.floor(plan.index) and
				plan.index >= 1 and plan.index <= api.resident_inventory_size and
				type(plan.remaining) == "string" and type(plan.taken) == "string" then
			inventory[plan.index] = plan.remaining
			local previous_inventory, previous_carried = resident.inventory, resident.carried
			resident.inventory, resident.carried = inventory, plan.taken
			if not api._save(village) then
				resident.inventory, resident.carried = previous_inventory, previous_carried
				return false
			end
			return true
		end
	end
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
			local native_stow = false
			if type(core.native_mob_resident_inventory_stow_plan) == "function" then
				local ok, plan = pcall(core.native_mob_resident_inventory_stow_plan,
					inventory, resident.carried, api.resident_inventory_size, true)
				if ok and plan == false then return false end
				if ok and type(plan) == "table" then
					local valid = #plan > 0
					for _, change in ipairs(plan) do
						if type(change) ~= "table" or type(change.index) ~= "number" or
								change.index ~= math.floor(change.index) or change.index < 1 or
								change.index > api.resident_inventory_size or
								type(change.stack) ~= "string" then
							valid = false
							break
						end
					end
					if valid then
						for _, change in ipairs(plan) do
							inventory[change.index] = change.stack
						end
						native_stow = true
					end
				end
			end
			local remainder = ItemStack(resident.carried)
			if not native_stow then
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
			end
			local previous_inventory, previous_carried = resident.inventory, resident.carried
			local previous_quarry_cargo, previous_collected =
				resident.quarry_cargo, job.cargo_collected
			resident.inventory, resident.carried = inventory, ""
			if job.area_id == api.quarry_descent_area_id then
				resident.quarry_cargo = true
			end
			job.cargo_collected = true
			if not api._save(village) then
				resident.inventory, resident.carried = previous_inventory, previous_carried
				resident.quarry_cargo, job.cargo_collected =
					previous_quarry_cargo, previous_collected
				return false
			end
			return true
		end
	end
	return false
end

local function build_batch_context(village, resident)
	local batch = resident and resident.build_batch
	local now = type(core.get_gametime) == "function" and core.get_gametime()
	local project = type(batch) == "table" and village and village.projects and
		village.projects[batch.project]
	if type(now) == "number" and type(batch) == "table" and
			type(batch.until_time) == "number" and now <= batch.until_time and
			project and not project.complete and type(project.next_step) == "number" and
			api._project_template then
		local template = api._project_template(project)
		if project.next_step % 1 == 0 and type(template) == "table" and
				type(template.steps) == "table" then
			return template.steps, project.next_step
		end
	end
	return nil, nil
end

local function build_batch_items(steps, first_step)
	local keep = {}
	for index = first_step or 1, #(steps or {}) do
		local step = steps[index]
		local item = type(step) == "table" and step.item or nil
		if type(item) == "string" then keep[item] = true end
	end
	return keep
end

function api.resident_inventory_pending_delivery_count(village, resident)
	local steps, first_step = build_batch_context(village, resident)
	local summary = native_inventory_summary(resident, nil, nil, steps, first_step)
	if summary then return summary.eligible_deliverable_count end
	local keep, count = build_batch_items(steps, first_step), 0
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
	local steps, first_step = build_batch_context(village, resident)
	local summary = native_inventory_summary(resident, nil, nil, steps, first_step)
	if summary then
		local index = summary.deliverable_index
		if index == 0 then return true, false end
		local previous_carried, previous_inventory = resident.carried, resident.inventory
		inventory = api._copy(inventory)
		resident.carried = summary.deliverable_item
		inventory[index] = ""
		resident.inventory = inventory
		if not api._save(village) then
			resident.carried, resident.inventory = previous_carried, previous_inventory
			return false
		end
		return true, true
	end
	local keep = build_batch_items(steps, first_step)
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
	-- Upgrade death journals stored on resident records by older versions.
	-- Free the bed as soon as the journal is transferred, even when its drop
	-- position is currently unloaded.
	local legacy_ids = {}
	for resident_id, resident in pairs(village and village.residents or {}) do
		if type(resident) == "table" and resident.death_drops then
			legacy_ids[#legacy_ids+1] = resident_id
		end
	end
	table.sort(legacy_ids)
	for _, resident_id in ipairs(legacy_ids) do
		local resident = village.residents[resident_id]
		local legacy = resident and resident.death_drops
		if type(legacy) ~= "table" or type(legacy.items) ~= "table" or
				type(legacy.pos) ~= "table" then return end
		local previous = api._copy(village)
		if #legacy.items > 0 then
			village.death_drops = village.death_drops or {}
			if type(village.death_drops) ~= "table" then return end
			village.death_drops[#village.death_drops+1] = {
				resident=resident_id,pos=api._copy(legacy.pos),
				items=api._copy(legacy.items),
			}
		end
		for _, bed in pairs(village.beds or {}) do
			if bed.resident == resident_id or resident.bed and bed.pos and
					bed.pos.x == resident.bed.x and bed.pos.y == resident.bed.y and
					bed.pos.z == resident.bed.z then
				bed.resident = nil
			end
		end
		village.residents[resident_id] = nil
		if not api._save(village) then
			for key in pairs(village) do village[key] = nil end
			for key, value in pairs(previous) do village[key] = value end
			return
		end
	end
	local pending_drops = village and village.death_drops
	if pending_drops ~= nil and type(pending_drops) ~= "table" then return end
	if type(pending_drops) == "table" then
		while #pending_drops > 0 do
			local pending = pending_drops[1]
			if type(pending) ~= "table" or type(pending.items) ~= "table" or
					type(pending.pos) ~= "table" then return end
			local node =
				core.get_node_or_nil(vector.round(pending.pos))
			if not node or node.name == "ignore" then break end
			while #pending.items > 0 do
				local item = table.remove(pending.items)
				if not api._save(village) then
					pending.items[#pending.items+1] = item
					return
				end
				if not core.add_item(pending.pos, item) then
					pending.items[#pending.items+1] = item
					api._save(village)
					return
				end
			end
			table.remove(pending_drops,1)
			if not api._save(village) then
				table.insert(pending_drops,1,pending)
				return
			end
		end
	end
end

function api.drop_resident_inventory(self)
	local id, resident_id, object = self.village_id, self.resident_id, self.object
	if api.get_active_resident(id, resident_id) ~= object then return end
	local pos = object:get_pos()
	local village = api._load(id)
	local resident = village and village.residents[resident_id]
	if not resident then return end
	pos = pos or resident.bed or village.stockpile or village.meeting
	if type(pos) ~= "table" or type(pos.x) ~= "number" or
			type(pos.y) ~= "number" or type(pos.z) ~= "number" then return end
	if resident.transfer then
		api.resolve_transfer(id, resident_id, resident.transfer.actor or village.setup_actor or "")
		village = api._load(id)
		resident = village and village.residents[resident_id]
		if not resident then return end
	end
	local previous = api._copy(village)
	local items = api._copy(resident.inventory or {})
	resident.inventory = nil
	if type(resident.bootstrap_recovery_wood) == "string" and
			resident.bootstrap_recovery_wood ~= "" then
		items[#items+1] = resident.bootstrap_recovery_wood
		resident.bootstrap_recovery_wood = nil
	end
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
	if #items > 0 then
		village.death_drops = village.death_drops or {}
		village.death_drops[#village.death_drops+1] = {
			resident=resident_id,pos=pos,items=items,
		}
	end
	for _, bed in pairs(village.beds or {}) do
		if bed.resident == resident_id or resident.bed and bed.pos and
				bed.pos.x == resident.bed.x and bed.pos.y == resident.bed.y and
				bed.pos.z == resident.bed.z then
			bed.resident = nil
		end
	end
	village.residents[resident_id] = nil
	if not api._save(village) then
		for key in pairs(village) do village[key] = nil end
		for key, value in pairs(previous) do village[key] = value end
		-- Keep the deceased worker out of the in-memory population and retain a
		-- retryable drop journal. The normal planner will persist and flush it
		-- once storage recovers.
		if #items > 0 then
			village.death_drops = village.death_drops or {}
			village.death_drops[#village.death_drops+1] = {
				resident=resident_id,pos=pos,items=api._copy(items),
			}
		end
		local restored = village.residents[resident_id]
		for _, bed in pairs(village.beds or {}) do
			if bed.resident == resident_id or restored and restored.bed and bed.pos and
					bed.pos.x == restored.bed.x and bed.pos.y == restored.bed.y and
					bed.pos.z == restored.bed.z then
				bed.resident = nil
			end
		end
		village.residents[resident_id] = nil
		if drop_tool then object:set_wielded_item(ItemStack("")) end
		if core.log then
			core.log("warning", "[fm_villagers] event=death_cleanup_deferred village=" ..
				tostring(id) .. " resident=" .. tostring(resident_id) ..
				" reason=storage unavailable")
		end
		return
	end
	if drop_tool then
		object:set_wielded_item(ItemStack(""))
	end
	-- Native mob death callbacks can run inside the worker scheduler while it
	-- is iterating active objects. Spawning item entities here re-enters the
	-- engine's active-object insertion path; defer those drops to the regular
	-- planner tick, which already retries persisted death-drop journals.
end
