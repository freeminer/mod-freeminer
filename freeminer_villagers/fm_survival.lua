-- Native survival decisions connected to the ordinary village adapters.
local api = freeminer_villagers
local function village_view(id, fields)
	if type(core) == "table" and
			type(core.native_village_store_fields) == "function" then
		local view = core.native_village_store_fields(id, fields)
		if view then return view end
	end
	return api._load(id)
end
local function survival_view(id)
	return village_view(id, {
		"alarm", "beds", "boundary", "id", "jobs", "meeting", "projects",
		"residents", "resource_areas", "sector_approach_bounds", "sectors",
		"setup_actor", "stockpile"})
end

local FORAGE_NO_PROGRESS_SECONDS = 10
local FORAGE_RETRY_SECONDS = 60

local function seconds()
	return core.get_us_time() / 1000000
end

local function game_time()
	return core.get_gametime and core.get_gametime() or os.time()
end

local function clear_survival(worker, cancel_task)
	local action = worker.survival_action
	worker.survival_action = nil
	worker.survival_reason = nil
	worker.survival_route_retry = nil
	worker.survival_started_at = nil
	worker.survival_last_hunger = nil
	worker.survival_shelter_candidate = nil
	if cancel_task and (action == "seek_shelter" or action == "flee" or
			action == "forage") then
		core.set_native_mob_task_target(worker.object, nil)
	end
end

local function handoff(worker)
	clear_survival(worker, false)
	return false
end

local function stock_meal_available(worker, village, resident, object)
	local now = seconds()
	if (resident.next_meal or 0) > game_time() or
			now < (worker.survival_stock_retry_at or 0) then return false end
	worker.survival_stock_check = worker.survival_stock_check or {}
	local cached = worker.survival_stock_check
	if cached.retry_at and now < cached.retry_at then return cached.available end
	cached.retry_at, cached.available = now + 1, false
	if not api.get_stockpile or not api.get_stockpile_slot_locks or
			type(core.can_feed_native_mob) ~= "function" then return false end
	local slots = api.get_stockpile(village.id, village.setup_actor or "")
	local locks = api.get_stockpile_slot_locks(village.id, village.setup_actor or "")
	if not slots or not locks then return false end
	for index, value in ipairs(slots) do
		local stack = ItemStack(value)
		if not locks[index] and not stack:is_empty() then
			local meal = ItemStack(stack)
			meal:set_count(1)
			if core.can_feed_native_mob(object, meal) then
				cached.available = true
				return true
			end
		end
	end
	return false
end

local function climate_filter(info)
	local definition = info and core.registered_native_mobs[info.name]
	if not definition or type(core.get_native_mob_climate) ~= "function" then
		return function() return false end
	end
	local cold = definition.cold_damage_rate > 0 and definition.cold_below or nil
	local hot = definition.hot_damage_rate > 0 and definition.hot_above or nil
	if not cold and not hot then return nil end
	return function(stand)
		local heat = core.get_native_mob_climate(stand, false, true)
		if type(heat) ~= "number" or heat ~= heat then return false end
		if cold and heat <= cold + 2 then return false end
		if hot and heat >= hot - 2 then return false end
		return true
	end
end

local function same_position(first, second)
	if not first or not second then return false end
	if api.near then return api.near(first, second, 0.01) end
	return first.x == second.x and first.y == second.y and first.z == second.z
end

local function admit_survival_target(worker, target)
	local status = type(core.get_native_mob_task_status) == "function" and
		core.get_native_mob_task_status(worker.object) or nil
	if target and same_position(worker.survival_shelter_candidate, target) and
			(status == "moving" or status == "arrived") then return true end
	if not target or not core.set_native_mob_task_target(worker.object, target, 0.5) then
		return false
	end
	worker.survival_shelter_candidate = api._copy and api._copy(target) or target
	return true
end

local function relocate_nearby(worker, village, filter)
	if not api.find_standing_candidates or not api.find_reachable_candidate then
		return false
	end
	local from = worker.object:get_pos()
	if not from then return false end
	local work = {x = math.floor(from.x + 0.5), y = math.floor(from.y + 0.5),
		z = math.floor(from.z + 0.5)}
	local accepted = function(pos)
		return (not filter or filter(pos)) and
			(not api.inside_village or api.inside_village(village, pos)) and
			not core.is_protected(pos, "")
	end
	local candidates = api.find_standing_candidates(work,
		village.setup_actor or "", 2, accepted, 4)
	local target = candidates and api.find_reachable_candidate(from, candidates, 1, 2)
	return target and admit_survival_target(worker, target)
end

local function step_shelter(worker, village, resident, info)
	local now = seconds()
	local status = type(core.get_native_mob_task_status) == "function" and
		core.get_native_mob_task_status(worker.object) or nil
	if now < (worker.survival_route_retry or 0) and
			(status == "moving" or status == "arrived") then return true end
	worker.survival_route_retry = now + (status == "blocked" and 5 or 2)
	local filter = climate_filter(info)
	if api.find_village_shelter then
		local shelter = api.find_village_shelter(village, worker, resident, filter)
		if shelter and admit_survival_target(worker, shelter.stand) then return true end
	end
	if relocate_nearby(worker, village, filter) then return true end
	core.set_native_mob_task_target(worker.object, nil)
	worker.survival_route_retry = now + 5
	if now >= (worker.survival_shelter_log_at or 0) then
		worker.survival_shelter_log_at = now + 60
		core.log("warning", "[fm_villagers] no reachable safe survival shelter village=" ..
			tostring(village.id) .. " resident=" .. tostring(worker.resident))
	end
	return true
end

function api.step_survival(worker)
	local village = survival_view(worker.village)
	local resident = village and village.residents and village.residents[worker.resident]
	if not resident then return handoff(worker) end
	if resident.survival_meal and api.recover_survival_meal then
		api.recover_survival_meal(worker.village, worker.resident)
		village = survival_view(worker.village)
		resident = village and village.residents and village.residents[worker.resident]
		if not resident then return true end
		if resident.survival_meal then return true end
	end
	if type(core.native_village_survival_decision) ~= "function" or
			worker.gallery_retreat or resident.gallery_retreat or resident.transfer or
			(worker.pause_until or 0) > seconds() or village.alarm then return handoff(worker) end
	local object = worker.object
	if not object or type(object.get_guid) ~= "function" then return handoff(worker) end
	local info_query = core.get_native_mob_summary or core.get_native_mob_info
	local info = info_query and info_query(object, {"name", "guid", "hunger"})
	if not info then return handoff(worker) end
	local now = seconds()
	if worker.survival_action == "forage" then
		if type(info.hunger) == "number" and
				info.hunger > (worker.survival_last_hunger or info.hunger) + 0.001 then
			worker.survival_started_at = now
		end
		worker.survival_last_hunger = info.hunger
		if now - (worker.survival_started_at or now) >= FORAGE_NO_PROGRESS_SECONDS then
			clear_survival(worker, true)
			worker.survival_forage_retry_at = now + FORAGE_RETRY_SECONDS
			-- If the native emergency target was unreachable, register a normal
			-- village forage job through the same route-aware gather pipeline used
			-- by food planning. This gives another resident a chance to gather and
			-- bring food to the stockpile instead of repeating the same failed
			-- personal movement target every minute.
			if api.plan_auto_forage then
				local ok, planned, reason = pcall(api.plan_auto_forage, worker.village)
				if not ok then
					core.log("warning", "[fm_villagers] survival forage fallback failed village=" ..
						tostring(worker.village) .. " resident=" .. tostring(worker.resident) ..
						": " .. tostring(planned))
				elseif planned then
					core.log("action", "[fm_villagers] event=survival_forage_fallback village=" ..
						tostring(worker.village) .. " resident=" .. tostring(worker.resident) ..
						" result=planned")
				elseif reason then
					core.log("action", "[fm_villagers] event=survival_forage_fallback village=" ..
						tostring(worker.village) .. " resident=" .. tostring(worker.resident) ..
						" result=unavailable reason=" .. tostring(reason))
				end
			end
			return false
		end
	end
	local carried = now >= (worker.survival_carried_retry_at or 0) and
		api.find_survival_carried_meal and
		api.find_survival_carried_meal(village, worker.resident, object)
	local facts = {
		threat = false, transfer_pending = false, can_interrupt = true,
		carried_meal = carried ~= nil,
		stock_meal = stock_meal_available(worker, village, resident, object),
		forage_available = now >= (worker.survival_forage_retry_at or 0),
		shelter_available = type(api.find_village_shelter) == "function" or
			type(api.find_reachable_candidate) == "function",
		previous_action = worker.survival_action or "work", thermal_margin = 2,
	}
	local ok, decision, detail = pcall(core.native_village_survival_decision, object, facts)
	if not ok or type(decision) ~= "table" or type(decision.action) ~= "string" then
		if now >= (worker.survival_error_log_at or 0) then
			worker.survival_error_log_at = now + 60
			core.log("warning", "[fm_villagers] native survival decision failed: " ..
				tostring(detail or decision))
		end
		return handoff(worker)
	end
	local action = decision.action
	if action == "work" then
		clear_survival(worker, not worker.travel)
		return false
	end
	if action == "wait" then return handoff(worker) end
	if action ~= "flee" and action ~= "eat_carried" and action ~= "seek_meal" and
			action ~= "forage" and action ~= "seek_shelter" then return handoff(worker) end
	if worker.survival_action ~= action then
		if worker.survival_action then
			core.set_native_mob_task_target(object, nil)
		else
			api.interrupt_worker(worker)
		end
		worker.survival_action = action
		worker.survival_reason = decision.reason
		worker.survival_route_retry = nil
		worker.survival_started_at = now
		worker.survival_last_hunger = info.hunger
		core.log("action", "[fm_villagers] event=survival_interrupt village=" ..
			tostring(worker.village) .. " resident=" .. tostring(worker.resident) ..
			" action=" .. action .. " reason=" .. tostring(decision.reason))
	end
	if decision.reason == "needs_air" then return true end
	if action == "eat_carried" then
		if api.consume_survival_carried_meal and
				api.consume_survival_carried_meal(worker.village, worker.resident) then
			clear_survival(worker, false)
		else
			village = survival_view(worker.village)
			resident = village and village.residents and village.residents[worker.resident]
			if not resident or not resident.survival_meal then
				worker.survival_carried_retry_at = now + 5
				clear_survival(worker, false)
			end
		end
		return true
	end
	if action == "seek_meal" then
		if api.consume_household_food and
				api.consume_household_food(worker.village, worker.resident) then
			clear_survival(worker, false)
		else
			worker.survival_stock_retry_at = now + 5
			worker.survival_stock_check = nil
			clear_survival(worker, false)
		end
		return true
	end
	if action == "forage" then return true end
	return step_shelter(worker, village, resident, info)
end
