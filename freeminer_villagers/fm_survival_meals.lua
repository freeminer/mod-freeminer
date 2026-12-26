-- Exactly-once meals from unowned resident cargo or ordinary inventory stacks.
local api = freeminer_villagers
local function village_view(id, fields)
	if type(core) == "table" and
			type(core.native_village_store_fields) == "function" then
		local view = core.native_village_store_fields(id, fields)
		if view then return view end
	end
	return api._load(id)
end

local function now()
	return core.get_gametime and core.get_gametime() or os.time()
end

local function resident_info(object)
	local query = core.get_native_mob_summary or core.get_native_mob_info
	return object and query and query(object, {"name", "guid", "hunger"}) or nil
end

local function cargo_is_job_owned(village, resident_id)
	for _, job in ipairs(village.jobs or {}) do
		if job.resident == resident_id then return true end
	end
	return false
end

local function stack_at(resident, journal)
	if journal.source == "carried" then return resident.carried or "" end
	return resident.inventory and resident.inventory[journal.index] or ""
end

local function set_stack(resident, journal, value)
	if journal.source == "carried" then
		resident.carried = value
	else
		resident.inventory = resident.inventory or {}
		resident.inventory[journal.index] = value
	end
end

local function viable_stack(object, value)
	if type(core.can_feed_native_mob) ~= "function" then return false end
	local stack = ItemStack(value)
	if stack:is_empty() or stack:get_count() < 1 then return false end
	local meal = ItemStack(stack)
	meal:set_count(1)
	return core.can_feed_native_mob(object, meal)
end

function api.find_survival_carried_meal(village, resident_id, object)
	local resident = village and village.residents and village.residents[resident_id]
	if not resident or resident.transfer or resident.survival_meal then return nil end
	if not cargo_is_job_owned(village, resident_id) and
			viable_stack(object, resident.carried or "") then
		return {source = "carried", index = 0, before = ItemStack(resident.carried):to_string()}
	end
	for index = 1, api.resident_inventory_size or 8 do
		local value = resident.inventory and resident.inventory[index] or ""
		if viable_stack(object, value) then
			return {source = "inventory", index = index, before = ItemStack(value):to_string()}
		end
	end
	return nil
end

local function receipt_id(village_id, resident_id, journal)
	local full = table.concat({"fm_village_meal", village_id, resident_id, journal.id}, ":")
	if #full <= 128 then return full end
	if type(core.sha256) ~= "function" then return nil end
	return "fmvm1:" .. core.sha256(full)
end

local function close(value, expected)
	return type(value) == "number" and type(expected) == "number" and
		math.abs(value - expected) <= 0.25
end

local function finish_meal(village, resident, journal)
	if not journal.meal_counted then
		village.food = village.food or {meals = 0, healthy_checks = 0}
		journal.meal_counted = true
		village.food.meals = (village.food.meals or 0) + 1
		resident.next_meal = (journal.meal_time or now()) + 1200
	end
	resident.survival_meal = nil
	if type(core.native_village_store_set_village_fields) ~= "function" or
			not core.native_village_store_set_village_fields(village.id, {
				food=village.food, residents=village.residents}) then
		return nil, "could not save resident meal count"
	end
	return "committed"
end


function api.recover_survival_meal(village_id, resident_id)
	local village = village_view(village_id, {"food", "id", "residents"})
	local resident = village and village.residents and village.residents[resident_id]
	local journal = resident and resident.survival_meal
	if not journal then return "none" end
	if type(journal.id) ~= "number" or type(journal.before) ~= "string" or
			type(journal.after) ~= "string" or type(journal.guid) ~= "string" or
			(journal.source ~= "carried" and journal.source ~= "inventory") or
			type(journal.index) ~= "number" then return nil, "invalid resident meal journal" end
	local object = api.get_active_resident(village_id, resident_id)
	local info = resident_info(object)
	if not info or info.guid ~= journal.guid or type(info.hunger) ~= "number" then
		return nil, "resident meal owner is unavailable"
	end
	local before, after = ItemStack(journal.before), ItemStack(journal.after)
	local expected_after = ItemStack(before)
	expected_after:take_item(1)
	if before:get_count() ~= after:get_count() + 1 or
			expected_after:to_string() ~= journal.after then
		return nil, "resident meal stack transition is invalid"
	end
	local current = stack_at(resident, journal)
	local meal = ItemStack(before)
	meal:set_count(1)
	if current == journal.before and journal.phase == "prepared" and
			close(info.hunger, journal.hunger_before) then
		if not core.native_village_store_clear_resident_fields(village_id,
				resident_id, {"survival_meal"}) then
			return nil, "could not abort resident meal"
		end
		return "aborted"
	end
	if current ~= journal.before and current ~= journal.after then
		return nil, "resident meal stack changed"
	end
	if current == journal.before then
		if not close(info.hunger, journal.hunger_after) then
			return nil, "resident meal has an ambiguous split state"
		end
		set_stack(resident, journal, journal.after)
		journal.phase = "inventory_committed"
		if not core.native_village_store_set_resident_fields(village_id,
				resident_id, {survival_meal=journal}) then
			return nil, "could not recover resident meal stack"
		end
	end
	if type(core.feed_native_mob_once) ~= "function" then
		return nil, "native one-shot meal API is unavailable"
	end
	local receipt = journal.receipt or receipt_id(village_id, resident_id, journal)
	if type(receipt) ~= "string" or #receipt > 128 then
		return nil, "resident meal receipt is unavailable or too long"
	end
	if not core.feed_native_mob_once(object, meal, receipt) then
		return nil, "could not commit resident meal"
	end
	journal.phase = "mob_committed"
	if not core.native_village_store_set_resident_fields(village_id,
			resident_id, {survival_meal=journal}) then
		return nil, "could not save resident meal phase"
	end
	return finish_meal(village, resident, journal)
end

function api.consume_survival_carried_meal(village_id, resident_id)
	local village = village_view(village_id,
		{"food", "id", "jobs", "next_transfer", "residents"})
	local resident = village and village.residents and village.residents[resident_id]
	if not resident or resident.transfer then return false end
	if resident.survival_meal then
		return api.recover_survival_meal(village_id, resident_id) == "committed"
	end
	local object = api.get_active_resident(village_id, resident_id)
	local info = resident_info(object)
	if not info or info.name ~= "freeminer_villagers:villager" or
			type(info.guid) ~= "string" or type(info.hunger) ~= "number" then return false end
	local selected = api.find_survival_carried_meal(village, resident_id, object)
	if not selected then return false end
	local before = ItemStack(selected.before)
	local meal = ItemStack(before)
	meal:set_count(1)
	local definition = core.registered_native_mobs[info.name]
	local gain = definition and definition.food_hunger
	local maximum = definition and definition.hunger_max
	if type(gain) ~= "number" or gain <= 0 or type(maximum) ~= "number" or
			maximum <= 0 or not core.can_feed_native_mob(object, meal) then return false end
	local id = village.next_transfer or 1
	if id > 2147483647 then return false end
	local after = ItemStack(before)
	after:take_item(1)
	local journal = {
		id = id, source = selected.source, index = selected.index, phase = "prepared",
		before = before:to_string(), after = after:to_string(), guid = info.guid,
		hunger_before = info.hunger, hunger_after = math.min(maximum, info.hunger + gain),
		meal_time = now(),
	}
	local receipt = receipt_id(village_id, resident_id, journal)
	if not receipt then return false end
	journal.receipt = receipt
	village.next_transfer = id + 1
	resident.survival_meal = journal
	if type(core.native_village_store_set_village_fields) ~= "function" or
			not core.native_village_store_set_village_fields(village_id, {
				next_transfer=id + 1, residents=village.residents}) then
		return false
	end
	resident = core.native_village_store_resident(village_id, resident_id)
	journal = resident and resident.survival_meal
	if not journal or journal.id ~= id or stack_at(resident, journal) ~= journal.before or
			api.get_active_resident(village_id, resident_id) ~= object or
			object:get_guid() ~= info.guid or not core.can_feed_native_mob(object, meal) then
		return false
	end
	set_stack(resident, journal, journal.after)
	journal.phase = "inventory_committed"
	if not core.native_village_store_set_resident_fields(village_id,
			resident_id, {survival_meal=journal, inventory=resident.inventory}) then
		return false
	end
	if not core.feed_native_mob_once(object, meal, receipt) then return false end
	journal.phase = "mob_committed"
	if not core.native_village_store_set_resident_fields(village_id,
			resident_id, {survival_meal=journal}) then return false end
	village = village_view(village_id, {"food", "id", "residents"})
	resident = village and village.residents and village.residents[resident_id]
	if not resident then return false end
	return finish_meal(village, resident, journal) == "committed"
end
