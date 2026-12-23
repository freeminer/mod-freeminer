-- A node inventory keeps supplies in the world and available to players.
local api = freeminer_villagers

-- Inventory interactions use one bounded player-like reach for both target
-- selection and transfer commits. Pickups already support normal player reach;
-- a safe interaction stance must not be invalidated by a narrower deposit gate.
function api.stockpile_target_in_range(stockpile, candidate)
	if not stockpile or not candidate then return false end
	local dx, dy, dz = candidate.x - stockpile.x, candidate.y - stockpile.y,
		candidate.z - stockpile.z
	return dx * dx + dy * dy + dz * dz <= 2.5 * 2.5
end

local function same_cell(first, second)
	return first and second and first.x == second.x and first.y == second.y and
		first.z == second.z
end

function api.find_stockpile_standing(stockpile, actor, origin, excluded)
	local function accepted(candidate)
		return api.stockpile_target_in_range(stockpile, candidate) and
			not same_cell(candidate, excluded) and
			(not core.is_protected or not core.is_protected(candidate, "")) and
			(not core.line_of_sight or not api.line_to_node_clear or
				api.line_to_node_clear(candidate, stockpile))
	end
	if origin and api.find_reachable_standing then
		local standing = api.find_reachable_standing(origin, stockpile, actor, nil, nil,
			accepted, 1, 1, 8)
		if standing then return standing end
	end
	if api.find_standing_candidates then
		for _, candidate in ipairs(api.find_standing_candidates(stockpile, actor,
				nil, nil, 4) or {}) do
			if accepted(candidate) then return candidate end
		end
	end
	local standing = api.find_standing and api.find_standing(stockpile, actor)
	return standing and accepted(standing) and standing or nil
end

function api.refresh_stock_standing(travel, object)
	if not travel then return false end
	local village = api._load(travel.village)
	local job
	for _, candidate in ipairs(village and village.jobs or {}) do
		if candidate.id == travel.job.id then job = candidate; break end
	end
	local resident = village and village.residents and village.residents[travel.resident]
	-- Path repair jobs first visit the stockpile to fetch fill material, then
	-- return to the hole with cargo. Retarget only the empty handed stock trip.
	local stock_trip = travel.job.kind == "fetch_wheat_seed" or
		travel.job.kind == "fetch_crop_seed" or travel.job.kind == "fetch_tool" or
		travel.job.kind == "deliver" or travel.job.kind == "process" or
		(travel.job.kind == "build" and resident and
			(resident.carried or "") == "") or
		(travel.job.kind == "path_repair_fill" and resident and
			(resident.carried or "") == "")
	if not stock_trip then return false end
	if not job or not api.has_job_lease(travel.village,travel.resident,job.id,travel.token) then return false end
	local origin, old, old_stock = object:get_pos(), job.target, job.stock_target
	if not origin or not old or not village.stockpile then return false end
	local target = api.find_stockpile_standing(village.stockpile, job.actor,
		origin, old)
	if not target then return false end
	job.target,job.stock_target=api._copy(target),api._copy(target)
	if not api._save(village) then job.target,job.stock_target=old,old_stock; return false end
	if api.retarget_work(object,target,travel.village,travel.resident) then
		travel.stockpile_close_approach = nil
		return true
	end
	job.target,job.stock_target=old,old_stock
	api._save(village)
	return false
end
local NODE = "freeminer_villagers:stockpile"
local reservations = {}
local active_reservations

local function pending_slots(village_id, except_resident, except_job)
	local village = api.get(village_id)
	if not village then return {}, {}, {} end
	return core.native_village_stock_pending_slots(village, except_resident,
		except_job)
end

function api._release_stock_reservation(id,resid,jobid,token)
	local entries=active_reservations(id)
	local existing=entries[jobid]
	if existing and existing.resident==resid and existing.token==token then entries[jobid]=nil end
end

active_reservations = function(village_id, snapshot)
	local entries = reservations[village_id] or {}
	reservations[village_id] = entries
	for job_id, reservation in pairs(entries) do
		local valid = api.has_job_lease(village_id, reservation.resident, job_id, reservation.token)
		if valid and snapshot then
			for index, entry in pairs(reservation.slots) do
				if snapshot[index] ~= entry.stack then valid = false; break end
			end
		end
		if not valid then entries[job_id] = nil end
	end
	return entries
end

local function slot_locked(pos, listname, index)
	if listname ~= "main" then return false end
	local meta = core.get_meta(pos)
	local village_id = meta:get_string("village_id")
	if village_id == "" then return false end
	if pending_slots(village_id)[index] then return true end
	local inventory = meta:get_inventory()
	local snapshot = {}
	for i = 1, 32 do snapshot[i] = inventory:get_stack("main", i):to_string() end
	for _, reservation in pairs(active_reservations(village_id, snapshot)) do
		if reservation.slots[index] then return true end
	end
	return false
end

function api.get_stockpile_slot_locks(village_id, actor, except_resident)
	local stacks, err = api.get_stockpile(village_id, actor)
	if not stacks then return nil, err end
	local locked = pending_slots(village_id, except_resident)
	for _, reservation in pairs(active_reservations(village_id, stacks)) do
		for index in pairs(reservation.slots) do locked[index] = true end
	end
	return locked
end

local function player_name(player)
	if player and player:is_player() then return player:get_player_name() end
	return nil
end
local function permitted(pos, player)
	local name = player_name(player)
	return name and not core.is_protected(pos, name)
end

core.register_node(NODE, {
	description = "Village Stockpile",
	tiles = {"fm_mob_npc.png^[resize:16x16"},
	groups = {choppy = 2, oddly_breakable_by_hand = 2},
	on_construct = function(pos)
		local meta = core.get_meta(pos)
		meta:get_inventory():set_size("main", 32)
		meta:set_string("formspec", "size[8,9]list[current_name;main;0,0;8,4;]" ..
				"list[current_player;main;0,5;8,4;]listring[]")
		local village_id = meta:get_string("village_id")
		meta:set_string("infotext", village_id ~= "" and
				("Village Stockpile: " .. village_id) or "Village Stockpile")
	end,
	can_dig = function(pos, player)
		return permitted(pos, player) and core.get_meta(pos):get_inventory():is_empty("main")
	end,
	allow_metadata_inventory_put = function(pos, listname, index, stack, player)
		return permitted(pos, player) and not slot_locked(pos, listname, index) and stack:get_count() or 0
	end,
	allow_metadata_inventory_take = function(pos, listname, index, stack, player)
		return permitted(pos, player) and not slot_locked(pos, listname, index) and stack:get_count() or 0
	end,
	allow_metadata_inventory_move = function(pos, from_list, from_index, to_list, to_index, count, player)
		return permitted(pos, player) and not slot_locked(pos, from_list, from_index) and
				not slot_locked(pos, to_list, to_index) and count or 0
	end,
})

if core.register_craft then
	core.register_craft({output=NODE, recipe={
		{"group:wood", "group:wood", "group:wood"},
		{"group:wood", "", "group:wood"},
		{"group:wood", "group:wood", "group:wood"},
	}})
end

-- A bind is explicit and checks both the village's configured position and
-- the actor's current protection. The metadata prevents two villages from
-- silently adopting the same stockpile.
function api.bind_stockpile(village_id, actor)
	if type(actor) ~= "string" or #actor > 64 then return false, "invalid actor" end
	local village, err = api.get(village_id)
	if not village then return false, err end
	local pos = village.stockpile
	if not api.is_safe_node_position(pos) then return false, "stockpile outside node API range" end
	local node = core.get_node_or_nil(pos)
	if not node or node.name ~= NODE then return false, "stockpile unavailable" end
	if core.is_protected(pos, actor) then return false, "stockpile protected" end
	local meta = core.get_meta(pos)
	local owner = meta:get_string("village_id")
	if owner ~= "" and owner ~= village_id then return false, "stockpile already bound" end
	if meta:get_inventory():get_size("main") ~= 32 then return false, "invalid stockpile inventory" end
	meta:set_string("village_id", village_id)
	meta:set_string("infotext", "Village Stockpile: " .. village_id)
	return true
end

-- Return copies of each stack, preserving wear and metadata. Unloaded or
-- replaced nodes never look like empty stockpiles.
function api.get_stockpile(village_id, actor)
	if type(actor) ~= "string" or #actor > 64 then return nil, "invalid actor" end
	local village, err = api.get(village_id)
	if not village then return nil, err end
	local pos = village.stockpile
	if not api.is_safe_node_position(pos) then return nil, "stockpile outside node API range" end
	local node = core.get_node_or_nil(pos)
	if not node or node.name ~= NODE then return nil, "stockpile unavailable" end
	if core.is_protected(pos, actor) then return nil, "stockpile protected" end
	local meta = core.get_meta(pos)
	if meta:get_string("village_id") ~= village_id then return nil, "stockpile not bound" end
	local inventory = meta:get_inventory()
	if inventory:get_size("main") ~= 32 then return nil, "invalid stockpile inventory" end
	local result = {}
	for index = 1, 32 do
		result[index] = inventory:get_stack("main", index):to_string()
	end
	return result
end

function api.find_unreserved_stockpile_slot(village_id, actor, name)
	if type(name) ~= "string" or #name > 128 then return nil, "invalid item name" end
	local stacks, err = api.get_stockpile(village_id, actor)
	if not stacks then return nil, err end
	local locked, sapling_counts, hard_locked = pending_slots(village_id)
	for _, reservation in pairs(active_reservations(village_id, stacks)) do
		for index in pairs(reservation.slots) do
			locked[index], hard_locked[index] = true, true
		end
	end
	for index, value in ipairs(stacks) do
		local stack = ItemStack(value)
		if stack:get_name() == name and stack:get_count() > (sapling_counts[index] or 0) and
				(not locked[index] or (sapling_counts[index] or 0) > 0) and not hard_locked[index] then
			return index, value
		end
	end
	return nil, "no unreserved item"
end

function api.validate_sapling_job_reservation(village_id, resident_id, job_id, token, actor)
	if not api.has_job_lease(village_id, resident_id, job_id, token) then
		return false, "lease not held"
	end
	local village, err = api.get(village_id)
	if not village then return false, err end
	local saved
	for _, job in ipairs(village.jobs or {}) do
		if job.id == job_id then saved = job.sapling_reservation; break end
	end
	if not saved then return false, "sapling reservation missing" end
	local stacks, stock_error = api.get_stockpile(village_id, actor)
	if not stacks then return false, stock_error end
	local _, other_saplings, hard_locked = pending_slots(village_id, nil, job_id)
	for _, reservation in pairs(active_reservations(village_id, stacks)) do
		for index in pairs(reservation.slots) do hard_locked[index] = true end
	end
	local index = saved.index
	if type(index) ~= "number" or index % 1 ~= 0 or index < 1 or index > 32 then
		return false, "invalid sapling reservation"
	end
	local stack = ItemStack(stacks[index])
	if hard_locked[index] or stack:get_name() ~= saved.name or
			stack:get_count() - (other_saplings[index] or 0) < saved.count then
		return false, "reserved sapling stock changed"
	end
	return true
end

function api.reserve_stockpile(village_id, resident_id, job_id, token, actor, requested)
	if not api.has_job_lease(village_id, resident_id, job_id, token) then
		return false, "lease not held"
	end
	if type(requested) ~= "table" then return false, "invalid request" end
	local names = {}
	for name, count in pairs(requested) do
		if type(name) ~= "string" or #name > 128 or not name:match("^[%w_-]+:[%w_-]+$") or
				type(count) ~= "number" or count ~= count or count % 1 ~= 0 or
				count < 1 or count > 1000000 then return false, "invalid request" end
		names[#names + 1] = name
		if #names > 32 then return false, "invalid request" end
	end
	if #names == 0 then return false, "invalid request" end
	table.sort(names)
	local stacks, err = api.get_stockpile(village_id, actor)
	if not stacks then return false, err end
	local entries = active_reservations(village_id, stacks)
	if entries[job_id] then return false, "job already reserved" end
	local village = api.get(village_id)
	local sapling_reservation = village and core.native_village_job_field(
		village.jobs, job_id, "sapling_reservation")
	if sapling_reservation then
		local name, index = sapling_reservation.name, sapling_reservation.index
		if #names ~= 1 or requested[name] ~= sapling_reservation.count or
				type(index) ~= "number" or index % 1 ~= 0 or index < 1 or index > 32 then
			return false, "request does not match the saved sapling reservation"
		end
		local _, other_saplings, hard_locked = pending_slots(village_id, nil, job_id)
		for _, reservation in pairs(entries) do
			for reserved_index in pairs(reservation.slots) do hard_locked[reserved_index] = true end
		end
		local stack = ItemStack(stacks[index])
		if hard_locked[index] or stack:get_name() ~= name or
				stack:get_count() - (other_saplings[index] or 0) < requested[name] then
			return false, "saved sapling reservation changed"
		end
		entries[job_id] = {resident=resident_id, token=token, slots={
			[index]={stack=stacks[index],name=name,count=requested[name],locked=stack:get_count()}}}
		return true
	end
	local used = pending_slots(village_id)
	for _, entry in pairs(entries) do
		for index in pairs(entry.slots) do used[index] = true end
	end
	local selected = {}
	for _, name in ipairs(names) do
		local remaining = requested[name]
		for index, value in ipairs(stacks) do
			local stack = ItemStack(value)
			if not used[index] and not stack:is_empty() and stack:get_name() == name then
				local amount = math.min(remaining, stack:get_count())
				selected[index] = {stack = value, name = name, count = amount,
					locked = stack:get_count()}
				used[index] = true
				remaining = remaining - amount
				if remaining == 0 then break end
			end
		end
		if remaining > 0 then return false, "insufficient unreserved stock" end
	end
	entries[job_id] = {resident = resident_id, token = token, slots = selected}
	return true
end

function api.release_stockpile(village_id, resident_id, job_id, token)
	if not api.has_job_lease(village_id, resident_id, job_id, token) then
		return false, "lease not held"
	end
	local entries = active_reservations(village_id)
	local reservation = entries[job_id]
	if not reservation or reservation.resident ~= resident_id or reservation.token ~= token then
		return false, "reservation not held"
	end
	entries[job_id] = nil
	return true
end

function api.get_stockpile_reservation(village_id, resident_id, job_id, token, actor)
	if not api.has_job_lease(village_id, resident_id, job_id, token) then
		return nil, "lease not held"
	end
	local stacks, err = api.get_stockpile(village_id, actor)
	if not stacks then return nil, err end
	local reservation = active_reservations(village_id, stacks)[job_id]
	if not reservation or reservation.resident ~= resident_id or reservation.token ~= token then
		return nil, "reservation not held"
	end
	local result = {}
	for index, entry in pairs(reservation.slots) do
		result[index] = {stack = entry.stack, name = entry.name, count = entry.count}
	end
	return result
end

function api.get_stock_shortages(village_id, actor)
	local village, err = api.get(village_id)
	if not village then return nil, err end
	local stacks, stock_error = api.get_stockpile(village_id, actor)
	if not stacks then return nil, stock_error end
	local locked_slots = pending_slots(village_id)
	local locks = active_reservations(village_id, stacks)
	local inputs = core.native_village_stock_inputs(village, stacks, locks,
		locked_slots)
	if not inputs then return nil, "native stock inputs unavailable" end
	local counts, locked, reserved = inputs.counts, inputs.locked, inputs.reserved
	local residents, carried = inputs.residents, inputs.carried
	local pending_by_item = inputs.pending_by_item
	local pending_transfer_count = inputs.pending_transfer_count
	local unknown_pending_count = inputs.unknown_pending_count
	local max_targets, add_targets = {}, {}
	-- A flexible starter house cannot be admitted until its whole bill is in
	-- stock. Advertise the bill while someone is homeless and no house project
	-- has been admitted; once admitted the normal project bill takes over.
	local homeless, house_project = false, false
	for _, resident in pairs(village.residents or {}) do
		if not resident.bed then homeless = true; break end
	end
	for _, project in pairs(village.projects or {}) do
		if not project.complete and type(project.template) == "string" and
				project.template:match("^starter_house") then
			house_project = true
			break
		end
	end
	if homeless and not house_project and api.get_template_materials then
		local template = api._house_plank_templates and
			api._house_plank_templates[village.building_wood or "default:wood"]
		local bill = template and api.get_template_materials(template)
		for name, count in pairs(bill or {}) do
			if type(name) == "string" and type(count) == "number" and count > 0 then
				max_targets[name] = math.max(max_targets[name] or 0, count)
			end
		end
	end
	-- Keep the next material for every active project visible to gathering and
	-- processing even when it is not part of the village's standing reserve.
	if api.get_build_bill then
		local bills = api.get_build_bill(village_id)
		for _, bill in ipairs(bills or {}) do
			if bill.actor == actor then
				for name, count in pairs(bill) do
					if name ~= "actor" and name ~= "project" and
							type(count) == "number" and count > 0 then
						add_targets[name] = (add_targets[name] or 0) + count
					end
				end
			end
		end
	end
	return core.native_village_stock_shortages(village, inputs, max_targets,
		add_targets)
end

-- Older game adapters may expose only the unlocked-stock shortage. That
-- amount includes locked stock, so subtract the locked count before cargo.
function api.unmet_stock_count(shortage)
	if type(shortage) ~= "table" then return 0 end
	local function nonnegative(value)
		if type(value) ~= "number" or value ~= value or value == math.huge or
				value == -math.huge then
			return 0
		end
		return math.max(0, value)
	end
	local unmet = shortage.unmet
	if type(unmet) == "number" and unmet == unmet and unmet ~= math.huge and
			unmet ~= -math.huge and unmet >= 0 then
		return unmet
	end
	local locked = shortage.locked
	if type(locked) ~= "number" or locked ~= locked or locked == math.huge or
			locked == -math.huge or locked < 0 then
		locked = shortage.reserved
	end
	return math.max(0, nonnegative(shortage.shortage) - nonnegative(locked) -
		nonnegative(shortage.carried))
end

-- Values are whole meals per item, supplied by the game food adapter.
function api.get_food_reserve(village_id, actor, meal_values, meals_per_resident)
	if type(meal_values) ~= "table" or type(meals_per_resident) ~= "number" or
			meals_per_resident ~= math.floor(meals_per_resident) or
			meals_per_resident < 1 or meals_per_resident > 1000 then
		return nil, "invalid food budget"
	end
	local entries = 0
	for name, value in pairs(meal_values) do
		entries = entries + 1
		if entries > 128 or type(name) ~= "string" or #name == 0 or #name > 256 or
				type(value) ~= "number" or value ~= math.floor(value) or
				value < 1 or value > 1000 then return nil, "invalid meal value" end
	end
	local village, err = api.get(village_id)
	if not village then return nil, err end
	local stacks, stock_error = api.get_stockpile(village_id, actor)
	if not stacks then return nil, stock_error end
	local locks = active_reservations(village_id, stacks)
	local locked = pending_slots(village_id)
	for _, reservation in pairs(locks) do
		for index in pairs(reservation.slots) do locked[index] = true end
	end
	return core.native_village_food_reserve(stacks, village.residents, locks, locked,
		meal_values, meals_per_resident)
end
