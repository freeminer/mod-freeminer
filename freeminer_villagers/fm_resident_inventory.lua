-- Harvest cargo lives in the village record alongside its pickup journal.
-- The working stack is also used by construction and crafting transactions.
local api = freeminer_villagers
api.resident_inventory_size = 8
assert(type(core.native_mob_resident_inventory_counts) == "function",
	"native resident inventory counts API is unavailable")
assert(type(core.native_mob_resident_inventory_can_store) == "function",
	"native resident inventory storage API is unavailable")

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
	return summary and summary.deliverable_count or 0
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
	return summary and summary.has_free_slot or false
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
	if type(resident) ~= "table" or type(name) ~= "string" then return 0 end
	local counts = native_inventory_summary(resident, {name})
	local count = counts and counts[name]
	if type(count) == "number" and count >= 0 and count == math.floor(count) then
		return count
	end
	return 0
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
	local ok, result = pcall(core.native_mob_resident_inventory_can_store,
		inventory, name, remaining, api.resident_inventory_size)
	return ok and result == true
end

local function stow_resident_carry(village_id, resident_id, lease)
	if lease then
		if not api.has_job_lease(village_id, resident_id,
				lease.job_id, lease.token) then return false end
	elseif api.is_resident_busy and api.is_resident_busy(village_id, resident_id) then
		return false
	end
	local resident = core.native_village_store_resident(village_id, resident_id)
	if not resident or resident.transfer or (resident.carried or "") == "" then return false end
	local inventory = core.native_village_apply_stow_plan(
		resident.inventory or {}, resident.carried,
		api.resident_inventory_size, false)
	if not inventory then return false end
	if not core.native_village_store_set_resident_fields(village_id,
			resident_id, {inventory=inventory, carried=""}) then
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
	local resident = core.native_village_store_resident(village_id, resident_id)
	if not resident or resident.transfer or (resident.carried or "") ~= "" then return false end
	local requested = math.max(1, math.floor(tonumber(count) or 1))
	local plan = core.native_village_apply_take_plan(resident.inventory or {},
		name, requested)
	if not plan then return false end
	if not core.native_village_store_set_resident_fields(village_id,
			resident_id, {inventory=plan.inventory, carried=plan.taken}) then
		return false
	end
	return true
end

function api.stow_harvest(village_id, resident_id, lease)
	if not api.has_job_lease(village_id, resident_id, lease.job_id, lease.token) then return false end
	local resident = core.native_village_store_resident(village_id, resident_id)
	if not resident or resident.transfer or (resident.carried or "") == "" then return false end
	local job = core.native_village_store_job_fields(village_id, lease.job_id,
		{"kind", "harvest_phase", "resident", "cargo_collected", "area_id"})
	if not job or job.kind ~= "gather" or job.harvest_phase ~= "harvested" or
			job.resident ~= resident_id then return false end
	local inventory = core.native_village_apply_stow_plan(
		resident.inventory or {}, resident.carried,
		api.resident_inventory_size, true)
	if not inventory then return false end
	local updates = {inventory=inventory, carried=""}
	if job.area_id == api.quarry_descent_area_id then
		updates.quarry_cargo = true
	end
	if not core.native_village_store_set_resident_fields(village_id,
			resident_id, updates) then
		return false
	end
	if not core.native_village_store_set_job_fields(village_id, lease.job_id,
			{cargo_collected=true}) then
		return false
	end
	return true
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
	return core.native_village_build_batch_items(steps, first_step)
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
	local resident = core.native_village_store_resident(village_id, resident_id)
	if not resident or resident.transfer or (resident.carried or "") ~= "" then return false end
	local projects = core.native_village_store_field(village_id, "projects")
	local inventory = resident.inventory or {}
	local steps, first_step = build_batch_context({projects=projects}, resident)
	local summary = native_inventory_summary(resident, nil, nil, steps, first_step)
	if summary then
		local index = summary.deliverable_index
		if index == 0 then return true, false end
		inventory = api._copy(inventory)
		inventory[index] = ""
		if not core.native_village_store_set_resident_fields(village_id,
				resident_id, {carried=summary.deliverable_item,
					inventory=inventory}) then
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
			inventory = api._copy(inventory)
			inventory[index] = ""
			if not core.native_village_store_set_resident_fields(village_id,
					resident_id, {carried=stack:to_string(),
						inventory=inventory}) then
				return false
			end
			return true, true
		end
	end
	return true, false
end

function api.flush_resident_death_drops(village_id)
	local village = core.native_village_store_fields(village_id,
		{"beds", "death_drops", "residents"})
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
		if type(core.native_village_store_set_village_fields) ~= "function" or
				not core.native_village_store_set_village_fields(village_id, {
					beds=village.beds, death_drops=village.death_drops or {},
					residents=village.residents}) then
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
				if type(core.native_village_store_set_village_fields) ~= "function" or not core.native_village_store_set_village_fields(village_id, {death_drops=pending_drops}) then
					pending.items[#pending.items+1] = item
					return
				end
				if not core.add_item(pending.pos, item) then
					pending.items[#pending.items+1] = item
					core.native_village_store_set_village_fields(village_id,
						{death_drops=pending_drops})
					return
				end
			end
			table.remove(pending_drops,1)
			if type(core.native_village_store_set_village_fields) ~= "function" or
					not core.native_village_store_set_village_fields(village_id, {death_drops=pending_drops}) then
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
	local village = core.native_village_store_fields(id,
		{"beds", "death_drops", "jobs", "meeting", "residents", "setup_actor",
			"stockpile"})
	local resident = core.native_village_store_resident(id, resident_id)
	if not resident then return end
	pos = pos or resident.bed or village.stockpile or village.meeting
	if type(pos) ~= "table" or type(pos.x) ~= "number" or
			type(pos.y) ~= "number" or type(pos.z) ~= "number" then return end
	if resident.transfer then
		api.resolve_transfer(id, resident_id, resident.transfer.actor or village.setup_actor or "")
		resident = core.native_village_store_resident(id, resident_id)
		if not resident then return end
	end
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
		local jobs = core.native_village_store_jobs(id,
			{"kind", "harvest_phase", "resident"})
		for _, job in ipairs(jobs or {}) do
			if job.kind == "gather" and job.harvest_phase == "harvested" and
					job.resident == resident_id then
				core.native_village_store_set_job_fields(id, job.id, {
					resident=false, cargo_collected=true})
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
	if type(core.native_village_store_set_village_fields) ~= "function" or
			not core.native_village_store_set_village_fields(id, {
				beds=village.beds, death_drops=village.death_drops or {},
				residents=village.residents}) then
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
