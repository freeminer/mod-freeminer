-- A cooking worker physically shuttles flour and fuel between stock and the
-- configured Default Game furnace. The furnace consumes both and owns cooking.
local api = freeminer_villagers
local copy = api._copy

local function cooking_job(village, id)
	for _, job in ipairs(village.jobs) do
		if job.id == id and job.kind == "cook" then return job end
	end
end

local function same_position(a, b)
	return a and b and a.x == b.x and a.y == b.y and a.z == b.z
end

local function at_furnace(object, site)
	local pos = object:get_pos()
	return api.near(pos, site.pos, 2.75) and api.line_to_node_clear(pos, site.pos)
end

function api.refresh_cook_standing(travel, object)
	if not travel or travel.job.kind ~= "cook" then return false end
	local job = core.native_village_store_job_fields(travel.village, travel.job.id,
		{"kind", "pending", "work_pos", "resident", "phase", "target",
			"stock_target", "actor"})
	local stockpile = core.native_village_store_field(travel.village, "stockpile")
	if not job or job.pending or not job.work_pos or job.resident ~= travel.resident or
			not api.has_job_lease(travel.village, travel.resident, job.id, travel.token) then return false end
	local site, origin = api.get_default_furnace(travel.village), object:get_pos()
	if not site or not same_position(site.pos, job.work_pos) or not origin then return false end
	local stock_phase = job.phase == "fuel_pickup" or job.phase == "to_stock"
	if not stock_phase and job.phase ~= "to_input" and job.phase ~= "to_fuel" and
			job.phase ~= "cooking" then return false end
	local work = stock_phase and stockpile or site.pos
	if not work then return false end
	local old, old_stock = job.target, job.stock_target
	local target = api.find_reachable_standing(origin, work, job.actor, nil, nil, function(p)
		return not same_position(p, old) and not core.is_protected(p, "") and
				api.line_to_node_clear(p, work)
	end, 1, 1)
	if not target then return false end
	local updates = {target=copy(target)}
	if stock_phase then updates.stock_target = copy(target) end
	if not core.native_village_store_set_job_fields(travel.village, job.id,
				updates) then return false end
	if api.retarget_work(object, target, travel.village, travel.resident) then return true end
	local restore = {target=old}
	if stock_phase then restore.stock_target = old_stock end
	core.native_village_store_set_job_fields(travel.village, job.id, restore)
	return false
end

local function furnace_state(inventory)
	local result = {}
	for _, list in ipairs({"src", "fuel", "dst"}) do
		local stacks = {}
		local count = list == "dst" and 4 or 1
		for index = 1, count do stacks[index] = inventory:get_stack(list, index):to_string() end
		result[list] = stacks
	end
	return result
end

local function state_matches(inventory, expected)
	if type(expected) ~= "table" then return false end
	for _, list in ipairs({"src", "fuel", "dst"}) do
		local stacks = expected[list]
		local count = list == "dst" and 4 or 1
		if type(stacks) ~= "table" then return false end
		for index = 1, count do
			if type(stacks[index]) ~= "string" or
					inventory:get_stack(list, index):to_string() ~= stacks[index] then return false end
		end
	end
	return true
end

local function new_pending(inventory, list, before, after, carry_before, carry_after)
	return {list=list, before=before, after=after, carry_before=carry_before,
		carry_after=carry_after, expected=furnace_state(inventory)}
end

local function move_job(village, job, object, phase, target)
	if phase=="to_stock" and job.stock_target then target=job.stock_target end
	job.phase, job.pending, job.target = phase, nil, copy(target)
	core.native_village_store_set_job_fields(village.id, job.id, {
		phase=phase, pending=false, target=copy(target),
		return_fuel=job.return_fuel or false,
		return_fuel_state=job.return_fuel_state or false,
		input_item=job.input_item or false,
		fuel_item=job.fuel_item or false,
		fuel_name=job.fuel_name or false})
	return api.retarget_work(object, target, village.id, job.resident)
end

-- A prepared furnace mutation may have reached the mapblock but not mod storage.
-- Match both sides exactly, never reset a player's intervening inventory edit.
local function recover(village, job, resident, inventory)
	local pending = job.pending
	if not pending or (pending.list ~= "src" and pending.list ~= "fuel" and pending.list ~= "dst") or
			type(pending.before) ~= "string" or type(pending.after) ~= "string" or
			type(pending.carry_before) ~= "string" or type(pending.carry_after) ~= "string" then
		return "conflict"
	end
	local carried = resident.carried or ""
	if pending.list and state_matches(inventory, pending.expected) and
			carried == pending.carry_before then
		job.pending = nil
		core.native_village_store_set_job_fields(village.id, job.id,
			{pending=false})
		return "aborted"
	end
	local after = copy(pending.expected or {})
	if type(after[pending.list]) ~= "table" then return "conflict" end
	after[pending.list][1] = pending.after
	if state_matches(inventory, after) and carried == pending.carry_before then
		resident.carried = pending.carry_after
		job.pending = nil
		core.native_village_store_set_resident_fields(village.id,
			job.resident or "", {carried=pending.carry_after})
		core.native_village_store_set_job_fields(village.id, job.id,
			{pending=false})
		return "committed"
	end
	return "conflict"
end

local function prepared_load(village, job, resident, inventory, list)
	local carried = resident.carried or ""
	job.pending = new_pending(inventory, list, "", carried, carried, "")
	if not core.native_village_store_set_job_fields(village.id, job.id,
				{pending=job.pending}) then
		job.pending = nil
		return false
	end
	return true
end

local function finish_load(village, job, resident, inventory, list)
	local inventory_before = inventory:get_stack(list, 1):to_string()
	if inventory_before ~= job.pending.before or not state_matches(inventory, job.pending.expected) or
			(resident.carried or "") ~= job.pending.carry_before then
		return false
	end
	inventory:set_stack(list, 1, ItemStack(job.pending.after))
	if inventory:get_stack(list, 1):to_string() ~= job.pending.after then return false end
	resident.carried = ""
	return true
end

function api.queue_default_cooking_recipe(village_id, input_name, output_name)
	local plan, reason = api.find_default_cooking_inputs(village_id, input_name, output_name)
	if not plan then return nil, reason end
	if ItemStack(plan.output):get_count() ~= 1 then return nil, "unsupported cooking quantity" end
	local stockpile=core.native_village_store_field(village_id,"stockpile")
	local jobs=core.native_village_store_jobs(village_id,
		{"kind", "phase", "pending", "return_fuel", "id"})
	for _, job in ipairs(jobs or {}) do
		if job.kind == "return_fuel" or job.kind == "cook" and
				(not job.phase or job.phase ~= "to_stock" or job.pending or job.return_fuel) then
			return nil, "cooking already queued"
		end
	end
	local stock_target=api.find_standing(stockpile,plan.site.actor)
	if not stock_target then return nil,"stockpile inaccessible" end
	return core.native_village_store_append_job(village_id,
		{kind="cook", target=copy(stock_target),stock_target=copy(stock_target),
		work_pos=copy(plan.site.pos), actor=plan.site.actor, role="farmer", priority=85, reach=1,
		output=plan.output, cook_time=plan.cook_time, input=plan.input_name})
end

function api.queue_default_cooking(village_id)
	return api.queue_default_cooking_recipe(village_id, "farming:flour", "farming:bread")
end

local cook_fields = {"actor", "cook_time", "delivery_complete", "delivery_job_id",
	"fuel_item", "fuel_name", "input", "input_item", "output", "pending", "phase",
	"resident", "return_fuel", "return_fuel_state", "stock_target", "target",
	"work_pos"}

local function pick_stock_item(village, job, resident_id, lease, name, field)
	local reservations = api.get_stockpile_reservation(village.id, resident_id, lease.job_id,
		lease.token, job.actor)
	if not reservations then
		if not api.reserve_stockpile(village.id, resident_id, lease.job_id, lease.token,
				job.actor, {[name]=1}) then return "retry" end
		reservations = api.get_stockpile_reservation(village.id, resident_id, lease.job_id,
			lease.token, job.actor)
	end
	for index, entry in pairs(reservations or {}) do
		local stack = ItemStack(entry.stack)
		if entry.name == name and entry.count == 1 then
			stack:set_count(1)
			job[field] = stack:to_string()
			if not core.native_village_store_set_job_fields(village.id, job.id,
						{[field]=job[field]}) then return "retry" end
			if not api.pickup_reserved_slot(village.id, resident_id, lease.job_id, lease.token,
					job.actor, index) then return "retry" end
			job = core.native_village_store_job_fields(village.id, lease.job_id,
				cook_fields)
			if not job or job[field] ~= stack:to_string() then return "retry" end
			api.release_stockpile(village.id, resident_id, lease.job_id, lease.token)
			return "picked", village, job
		end
	end
	return "retry"
end

local function empty_outputs(inventory)
	for index = 1, 4 do
		if not inventory:get_stack("dst", index):is_empty() then return false end
	end
	return true
end

local function single_output(inventory, expected)
	if inventory:get_stack("dst", 1):to_string() ~= expected then return false end
	for index = 2, 4 do
		if not inventory:get_stack("dst", index):is_empty() then return false end
	end
	return true
end

local function validates_recipe(job, input)
	local result, after = core.get_craft_result({method="cooking", width=1,
		items={ItemStack(input or job.input)}})
	return result and result.item and ItemStack(job.output):equals(result.item) and
		result.item:get_count() == 1 and result.time == job.cook_time and
		not next(result.replacements or {}) and after and after.items and
		(not after.items[1] or after.items[1]:is_empty())
end

api.register_job_handler("cook", function(snapshot, object, village_id, resident_id, lease)
	local village = {id = village_id,
		stockpile = core.native_village_store_field(village_id, "stockpile")}
	local job = core.native_village_store_job_fields(village_id, lease.job_id,
		cook_fields)
	local resident = core.native_village_store_resident(village_id, resident_id)
	if not job or not resident or (job.resident and job.resident ~= resident_id) or
			not api.has_job_lease(village_id, resident_id, lease.job_id, lease.token) then return "retry" end
	api.resolve_transfer(village_id, resident_id, job.actor)
	job = core.native_village_store_job_fields(village_id, lease.job_id, cook_fields)
	resident = core.native_village_store_resident(village_id, resident_id)
	if not job or not resident then return "retry" end
	if resident.transfer then return "wait" end

	-- Once collected, bread must survive the old furnace being removed.
	if job.phase == "to_stock" then
		if job.delivery_complete and (resident.carried or "") == "" and
				not resident.transfer then return "done" end
		if api.queue_delivery(village_id, resident_id, job.actor, job.id) then return "retry" end
		if job.delivery_job_id then
			for _, queued in ipairs(village.jobs) do
				if queued.id == job.delivery_job_id and queued.kind == "deliver" and
						queued.source_job_id == job.id then return "retry" end
			end
		end
		return "retry"
	end

	local site = api.get_default_furnace(village_id)
	if not site or site.actor ~= job.actor or not same_position(site.pos, job.work_pos) then
		return "wait"
	end
	local inventory = core.get_meta(site.pos):get_inventory()

	if job.pending then
		if not at_furnace(object, site) then return "wait" end
		local pending_list = job.pending.list
		local result = recover(village, job, resident, inventory)
		if result == "conflict" then return "wait" end
		if pending_list == "dst" then
			if result == "committed" then
				local fuel=pending.expected.fuel[1]
				job.return_fuel=fuel~="" and fuel or nil
				job.return_fuel_state=copy(pending.expected)
				job.return_fuel_state.dst[1]=""
				move_job(village, job, object, "to_stock", village.stockpile)
			end
			return "wait"
		end
		if pending_list == "fuel" and result == "committed" then
			core.get_node_timer(site.pos):start(1)
			move_job(village, job, object, "cooking", site.standing)
		elseif pending_list == "fuel" then
			move_job(village, job, object, "to_fuel", site.standing)
		else
			move_job(village, job, object, result == "committed" and "fuel_pickup" or "to_input",
				result == "committed" and (job.stock_target or village.stockpile) or site.standing)
		end
		return "wait"
	end

	if not job.phase then
		if not job.resident then
			job.resident = resident_id
			core.native_village_store_set_job_fields(village_id, job.id,
				{resident=resident_id})
		end
		if job.input_item and (resident.carried or "") == job.input_item then
			move_job(village, job, object, "to_input", site.standing)
			return "wait"
		end
		if (resident.carried or "") ~= "" then return "retry" end
		local result, new_village, new_job = pick_stock_item(village, job, resident_id, lease,
			job.input, "input_item")
		if result == "picked" then
			move_job(new_village, new_job, object, "to_input", site.standing)
		end
		return result == "picked" and "wait" or result
	end

	if job.phase == "to_input" then
		local carried = job.input_item or ""
		if (resident.carried or "") ~= carried then
			if (resident.carried or "") ~= "" then
				return api.queue_delivery(village_id, resident_id, job.actor) and
					"retry" or "wait"
			end
			-- A saved travel phase can outlive the cargo after a crash or a
			-- reconciled transfer. If the furnace is untouched, abandon that
			-- stale cargo reference and fetch the ingredient again. Keeping the
			-- resident assigned here would leave this job, and its dependents,
			-- waiting forever for an item that is no longer carried.
			if inventory:get_stack("src", 1):is_empty() and
					inventory:get_stack("fuel", 1):is_empty() and empty_outputs(inventory) then
				local old_phase, old_item, old_target = job.phase, job.input_item, job.target
				job.phase, job.input_item = nil, nil
				job.target = copy(job.stock_target or village.stockpile)
				if core.native_village_store_set_job_fields(village.id, job.id, {
							phase=false, input_item=false, target=job.target}) then
					return "retry"
				end
				job.phase, job.input_item, job.target = old_phase, old_item, old_target
			end
			return "wait"
		end
		if not at_furnace(object, site) then return "wait" end
		if not validates_recipe(job, carried) or inventory:get_stack("src", 1):to_string() ~= "" or
				inventory:get_stack("fuel", 1):to_string() ~= "" or not empty_outputs(inventory) then
			return "wait"
		end
		if not prepared_load(village, job, resident, inventory, "src") then return "wait" end
		if inventory:get_stack("src", 1):to_string() ~= "" then return "wait" end
		if not finish_load(village, job, resident, inventory, "src") then return "wait" end
		core.native_village_store_set_resident_fields(village_id,
			resident_id, {carried=""})
		move_job(village, job, object, "fuel_pickup", job.stock_target or village.stockpile)
		return "wait"
	end

	if job.phase == "fuel_pickup" then
		if job.fuel_item and (resident.carried or "") == job.fuel_item then
			move_job(village, job, object, "to_fuel", site.standing)
			return "wait"
		end
		if (resident.carried or "") ~= "" then return "retry" end
		local stacks = api.get_stockpile(village_id, job.actor)
		local locks = api.get_stockpile_slot_locks(village_id, job.actor)
		if not stacks or not locks then return "retry" end
		local _, fuel_name = api._choose_default_fuel(stacks, locks, nil, job.cook_time)
		if not fuel_name then return "retry" end
		job.fuel_name, job.fuel_item = fuel_name, nil
		local result, new_village, new_job = pick_stock_item(village, job, resident_id, lease,
			fuel_name, "fuel_item")
		if result == "picked" then
			move_job(new_village, new_job, object, "to_fuel", site.standing)
		end
		return result == "picked" and "wait" or result
	end

	if job.phase == "to_fuel" then
		local carried = job.fuel_item or ""
		if (resident.carried or "") ~= carried then
			if (resident.carried or "") ~= "" then
				return api.queue_delivery(village_id, resident_id, job.actor) and
					"retry" or "wait"
			end
			if inventory:get_stack("src", 1):to_string() == (job.input_item or "") and
					inventory:get_stack("fuel", 1):is_empty() and empty_outputs(inventory) then
				local old_phase, old_fuel, old_name, old_target = job.phase,
					job.fuel_item, job.fuel_name, job.target
				job.phase, job.fuel_item, job.fuel_name = "fuel_pickup", nil, nil
				job.target = copy(job.stock_target or village.stockpile)
				if core.native_village_store_set_job_fields(village.id, job.id, {
							phase="fuel_pickup", fuel_item=false, fuel_name=false,
							target=job.target}) then
					return "retry"
				end
				job.phase, job.fuel_item, job.fuel_name, job.target = old_phase,
					old_fuel, old_name, old_target
			end
			return "wait"
		end
		if not at_furnace(object, site) then return "wait" end
		if not validates_recipe(job, job.input_item) or
				not api._choose_default_fuel({carried}, {}, nil, job.cook_time) or
				inventory:get_stack("src", 1):to_string() ~= (job.input_item or "") or
				inventory:get_stack("fuel", 1):to_string() ~= "" or not empty_outputs(inventory) then
			return "wait"
		end
		if not prepared_load(village, job, resident, inventory, "fuel") then return "wait" end
		if inventory:get_stack("src", 1):to_string() ~= (job.input_item or "") or
				inventory:get_stack("fuel", 1):to_string() ~= "" then return "wait" end
		if not finish_load(village, job, resident, inventory, "fuel") then return "wait" end
		core.native_village_store_set_resident_fields(village_id,
			resident_id, {carried=""})
		core.get_node_timer(site.pos):start(1)
		move_job(village, job, object, "cooking", site.standing)
		return "wait"
	end

	if job.phase == "cooking" then
		local remaining_fuel=inventory:get_stack("fuel",1):to_string()
		if not at_furnace(object, site) or inventory:get_stack("src", 1):to_string() ~= "" or
				(remaining_fuel ~= "" and remaining_fuel ~= job.fuel_item) or
				not single_output(inventory, job.output) then return "wait" end
		job.pending = new_pending(inventory, "dst", job.output, "", "", job.output)
		if not core.native_village_store_set_job_fields(village_id, job.id,
					{pending=job.pending}) then
			job.pending = nil
			return "wait"
		end
		if (resident.carried or "") ~= "" or inventory:get_stack("src", 1):to_string() ~= "" or
				not state_matches(inventory, job.pending.expected) or
				not single_output(inventory, job.output) then return "wait" end
		job.return_fuel=remaining_fuel~="" and remaining_fuel or nil
		job.return_fuel_state=copy(job.pending.expected)
		job.return_fuel_state.dst[1]=""
		if not core.native_village_store_set_job_fields(village_id, job.id,
					{pending=job.pending, return_fuel=job.return_fuel or false,
						return_fuel_state=job.return_fuel_state}) then
			return "wait"
		end
		if not state_matches(inventory, job.pending.expected) then return "wait" end
		inventory:set_stack("dst", 1, ItemStack(""))
		if inventory:get_stack("dst", 1):to_string() ~= "" then return "wait" end
		resident.carried = job.output
		core.native_village_store_set_resident_fields(village_id,
			resident_id, {carried=job.output})
		move_job(village, job, object, "to_stock", village.stockpile)
		return "wait"
	end
	return "retry"
end)

function api._on_village_job_completed(village, job, resident_id)
	if job.kind~="cook" or not job.return_fuel then return true end
	local site=api.get_default_furnace(village.id)
	if not site or site.actor~=job.actor or not same_position(site.pos,job.work_pos) or
			type(job.return_fuel)~="string" or type(job.return_fuel_state)~="table" or ItemStack(job.return_fuel):get_count()~=1 or
			not api._choose_default_fuel({job.return_fuel},{},nil,job.cook_time) then return false end
	for _,queued in ipairs(village.jobs) do
		if queued.kind=="return_fuel" then
			if queued.source_job_id == job.id then return true end
			if queued.source_job_id == nil and queued.resident == resident_id and
					queued.actor == job.actor and same_position(queued.work_pos, job.work_pos) and
					queued.item == job.return_fuel then
				queued.source_job_id = job.id
				return true
			end
			return false
		end
	end
	local stock_target=job.stock_target and copy(job.stock_target) or
		api.find_standing(village.stockpile,job.actor)
	if not stock_target then return false end
	local id=api.append_job_saved(village,{kind="return_fuel",target=copy(site.standing),
		work_pos=copy(site.pos),actor=site.actor,role="farmer",priority=85,resident=resident_id,
		item=job.return_fuel,expected=copy(job.return_fuel_state),stock_target=copy(stock_target),
		source_job_id=job.id})
	return id ~= nil
end

local return_fuel_fields = {"actor", "expected", "item", "pending", "phase",
	"resident", "work_pos"}

api.register_job_handler("return_fuel",function(snapshot,object,village_id,resident_id,lease)
	local village={id=village_id,
		stockpile=core.native_village_store_field(village_id,"stockpile")}
	local job=core.native_village_store_job_fields(village_id,lease.job_id,
		return_fuel_fields)
	local resident=core.native_village_store_resident(village_id,resident_id)
	if not job or not resident or job.resident~=resident_id or
			not api.has_job_lease(village_id,resident_id,lease.job_id,lease.token) then return "retry" end
	api.resolve_transfer(village_id,resident_id,job.actor)
	job=core.native_village_store_job_fields(village_id,lease.job_id,
		return_fuel_fields)
	resident=core.native_village_store_resident(village_id,resident_id)
	if not job or not resident then return "retry" end
	if resident.transfer then return "wait" end
	if job.phase=="to_stock" then
		if (resident.carried or "")~=job.item then return "retry" end
		if api.queue_delivery(village_id,resident_id,job.actor) then return "done" end
		if core.native_village_store_has_job_field(village_id, "deliver",
				"resident", resident_id) then return "done" end
		return "retry"
	end
	local site=api.get_default_furnace(village_id)
	if not site or site.actor~=job.actor or not same_position(site.pos,job.work_pos) or
			not at_furnace(object,site) then return "wait" end
	local inventory=core.get_meta(site.pos):get_inventory()
	if job.pending then
		local result=recover(village,job,resident,inventory)
		if result=="conflict" then return "wait" end
		if result=="committed" then move_job(village,job,object,"to_stock",village.stockpile) end
		return "wait"
	end
	if (resident.carried or "")~="" or not state_matches(inventory,job.expected) or
			inventory:get_stack("fuel",1):to_string()~=job.item then return "wait" end
	job.pending=new_pending(inventory,"fuel",job.item,"","",job.item)
	if not core.native_village_store_set_job_fields(village_id, job.id,
				{pending=job.pending}) then
		job.pending=nil
		return "wait"
	end
	if not state_matches(inventory,job.pending.expected) or (resident.carried or "")~="" then
		return "wait"
	end
	inventory:set_stack("fuel",1,ItemStack(""))
	if inventory:get_stack("fuel",1):to_string()~="" then return "wait" end
	resident.carried=job.item
	core.native_village_store_set_resident_fields(village_id,
		resident_id, {carried=job.item})
	move_job(village,job,object,"to_stock",village.stockpile)
	return "wait"
end)
