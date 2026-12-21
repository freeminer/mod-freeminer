-- Village records are durable. Task leases are deliberately process-local:
-- restored workers must claim their work again before changing the world.
local storage = core.get_mod_storage()
local leases = {}
local MAX_RESIDENTS, MAX_JOBS = 128, 512
local MAX_RESOURCE_AREAS = 32
local MAX_COORD = 300000
local MAX_FIELD_EXPANSION_CURSOR = 447
local api = {}
assert(type(core.native_village_retry_context) == "function" and
		type(core.native_village_retry_get) == "function" and
		type(core.native_village_retry_set) == "function" and
		type(core.native_village_retry_clear_prefix) == "function" and
		type(core.native_village_retry_states) == "function" and
		type(core.native_village_retry_key) == "function",
	"native villager retry APIs are unavailable")
local retry_context = core.native_village_retry_context()
assert(type(retry_context) == "userdata", "native villager retry context creation failed")
local function retry_get(key, now)
	return core.native_village_retry_get(retry_context, key, now)
end
local function retry_set(key, deadline)
	return core.native_village_retry_set(retry_context, key, deadline) == true
end
local function retry_clear_prefix(prefix)
	return core.native_village_retry_clear_prefix(retry_context, prefix)
end
local cached_ground_route_costs
local cancel_route_queries_for_owner
local job_preempt_priority_delta = tonumber(
		core.settings:get("fm_village_job_preempt_priority_delta")) or 20
if job_preempt_priority_delta ~= job_preempt_priority_delta then
	job_preempt_priority_delta = 20
end
job_preempt_priority_delta = math.floor(math.max(1,
		math.min(100, job_preempt_priority_delta)))
freeminer_villagers = api
api.MAX_RESOURCE_AREAS = MAX_RESOURCE_AREAS
api._meal_values = { ["farming:bread"] = 1 }
local reservable_food_groups = {
	food = true, food_apple = true, food_berry = true, food_blueberries = true,
	food_bread = true, food_meat = true, food_mushroom = true,
	fm_ambient_meal = true,
}
core.register_on_mods_loaded(function()
	for name, definition in pairs(core.registered_items or {}) do
		for group in pairs(reservable_food_groups) do
			if definition.groups and (definition.groups[group] or 0) > 0 then
				api._meal_values[name] = 1
				break
			end
		end
	end
end)
local mod_path = assert(core.get_modpath("freeminer_villagers"),
	"freeminer_villagers mod path is unavailable")
local async_jobs_path = mod_path .. DIR_DELIM .. "fm_async_jobs.lua"
if core.register_async_dofile then
	local ok, result = pcall(core.register_async_dofile, async_jobs_path)
	api.async_jobs_enabled = ok and result ~= false
	if not api.async_jobs_enabled then
		core.log("warning", "[freeminer_villagers] async ranking unavailable; " ..
			"using inline ranking: " .. tostring(result))
	end
else
	api.async_jobs_enabled = false
end
dofile(async_jobs_path)

-- Leave one node of headroom for adjacent floor, head and resource probes.
function api.is_safe_node_position(pos)
	if type(pos) ~= "table" then return false end
	for _, axis in ipairs({"x", "y", "z"}) do
		local n = pos[axis]
		if type(n) ~= "number" or n ~= n or n < -32767 or n > 32766 then return false end
	end
	return true
end

-- Road resource areas are explicit village approval. Accept any solid,
-- non-damaging surface there so game-specific paving and stairs can be
-- maintained without maintaining a hard-coded node-name list.
function api.is_safe_road_surface(node)
	if type(node) ~= "table" or type(node.name) ~= "string" or
			node.name == "ignore" then
		return false
	end
	local def = core.registered_nodes[node.name]
	return def ~= nil and def.walkable and
			(def.liquidtype or "none") == "none" and
			(def.damage_per_second or 0) <= 0 and
			core.get_item_group(node.name, "water") <= 0 and
			core.get_item_group(node.name, "lava") <= 0
end

local village_store = dofile(core.get_modpath("freeminer_villagers") ..
	"/fm_village_store.lua")({
	api = api,
	leases = leases,
	storage = storage,
	MAX_COORD = MAX_COORD,
	MAX_FIELD_EXPANSION_CURSOR = MAX_FIELD_EXPANSION_CURSOR,
	MAX_JOBS = MAX_JOBS,
	MAX_RESIDENTS = MAX_RESIDENTS,
	MAX_RESOURCE_AREAS = MAX_RESOURCE_AREAS,
})
local valid_id = village_store.valid_id
local position = village_store.position
local copy = village_store.copy
local key = village_store.key
local load = village_store.load
local save = village_store.save
local expire = village_store.expire
local same_position = village_store.same_position

local resident_given_names = {
	"Ada", "Amir", "Anika", "Bo", "Clara", "Dara", "Eli", "Farah",
	"Hana", "Ivo", "Jonas", "Kira", "Lea", "Milan", "Nora", "Omar",
	"Pavel", "Rina", "Sam", "Tomas", "Uma", "Vera", "Yara", "Zane",
}
local resident_family_names = {
	"Arden", "Bauer", "Chen", "Dalen", "Elias", "Falk", "Grove", "Hale",
	"Ivers", "Jansen", "Kovac", "Linden", "Moreau", "Novak", "Ortega", "Petrov",
	"Quinn", "Reed", "Sato", "Turner", "Upton", "Vale", "Wong", "Young",
}

function api.resident_name_for(village, resident_id)
	local total = #resident_given_names * #resident_family_names
	local hash = 5381
	for _, value in ipairs({tostring(village.id or ""), tostring(resident_id)}) do
		for index = 1, #value do
			hash = (hash * 33 + value:byte(index)) % 2147483647
		end
		hash = (hash * 33 + 124) % 2147483647
	end
	local start = hash % total
	for offset = 0, total - 1 do
		local candidate_index = (start + offset) % total
		local candidate = resident_given_names[math.floor(candidate_index /
			#resident_family_names) + 1] .. " " ..
			resident_family_names[candidate_index % #resident_family_names + 1]
		local used = false
		for id, resident in pairs(village.residents or {}) do
			if id ~= resident_id and type(resident) == "table" and
					resident.name == candidate then
				used = true
				break
			end
		end
		if not used then return candidate end
	end
	return "Resident " .. tostring(resident_id)
end

function api.ensure_resident_name(village, resident_id)
	local resident = village and village.residents and village.residents[resident_id]
	if type(resident) ~= "table" then return nil, false end
	if type(resident.name) == "string" and #resident.name > 0 and
			#resident.name <= 48 and resident.name:match("^[%w%s'-]+$") then
		return resident.name, false
	end
	resident.name = api.resident_name_for(village, resident_id)
	return resident.name, true
end

local function add_resident(id, resident_id, bed, role, homeless)
	local village, err = load(id)
	if not village then return false, err end
	local bed_pos = bed and position(bed)
	if not valid_id(resident_id) or (not bed_pos and not (homeless and bed == nil)) or not valid_id(role) then
		return false, "invalid resident"
	end
	if village.residents[resident_id] then return false, "resident already exists" end
	if bed_pos and api.guest_bed_reserved_at and
			api.guest_bed_reserved_at(village, bed_pos) then
		return false, "bed is booked by a visitor"
	end
	local count = 0
	for _, resident in pairs(village.residents) do
		count = count + 1
		if resident.bed and bed_pos and same_position(resident.bed, bed_pos) then return false, "bed already assigned" end
	end
	if count >= MAX_RESIDENTS then return false, "resident limit reached" end
	local name = api.resident_name_for(village, resident_id)
	village.residents[resident_id] = {bed = bed_pos, role = role, name = name}
	if not save(village) then
		village.residents[resident_id] = nil
		return false, "village storage unavailable"
	end
	return true
end

function api.add_resident(id, resident_id, bed, role)
	return add_resident(id, resident_id, bed, role, false)
end

function api.add_homeless_resident(id, resident_id, role)
	return add_resident(id, resident_id, nil, role, true)
end

-- Kinds and roles are adapter-defined. Work is not executed by the queue.
function api.enqueue(id, kind, target, priority, role)
	local village, err = load(id)
	if not village then return nil, err end
	local pos = position(target)
	if not valid_id(kind) or not pos or not valid_id(role) or
			type(priority) ~= "number" or priority ~= priority or
			priority % 1 ~= 0 or priority < 0 or priority > 100 then
		return nil, "invalid job"
	end
	if #village.jobs >= MAX_JOBS then return nil, "job limit reached" end
	if village.next_job > 2147483647 then return nil, "job id limit reached" end
	local job = {id = village.next_job, kind = kind, target = pos,
		priority = priority, role = role}
	village.next_job = village.next_job + 1
	village.jobs[#village.jobs + 1] = job
	if not save(village) then
		village.jobs[#village.jobs] = nil
		village.next_job = job.id
		return nil, "village storage unavailable"
	end
	local retry_prefix = id .. ":" .. job.id .. ":"
	retry_clear_prefix(retry_prefix)
	return job.id
end

local function cargo_available_for_job(job, resident, resident_id, village)
	local carried = resident.carried or ""
	if resident.transfer and (job.resident ~= resident_id or
			(resident.transfer.job_id and resident.transfer.job_id ~= job.id)) then
		return false
	end
	if carried ~= "" then
		if job.kind == "deliver" then
			if job.resident ~= resident_id then return false end
			for _, pending in ipairs(village.jobs or {}) do
				if pending.returning_seed and pending.resident == resident_id and
						pending.return_item == carried then
					return job.actor == pending.actor and
						(not job.returning_seed_job or
							job.returning_seed_job == pending.id) and
						(not pending.return_delivery_id or
							pending.return_delivery_id == job.id)
				end
			end
			return true
		end
		if job.kind == "gather" then
			return job.harvest_phase == "harvested" and
					(job.harvest_resident == resident_id or job.resident == resident_id)
		end
		if job.kind == "build" then
			local material = ItemStack(carried)
			if job.build_item then
				return job.resident == resident_id and job.build_item == carried
			end
		return (not job.resident or job.resident == resident_id) and
				material:get_name() == job.item and material:get_count() == 1
		end
		if job.kind == "path_repair_fill" then
			return job.resident == resident_id and job.fill_item == carried and
				ItemStack(carried):get_count() == 1
		end
		if job.kind == "cook" or job.kind == "return_fuel" then
			if job.resident ~= resident_id then return false end
			local pending = job.pending
			if type(pending) == "table" and
					(carried == pending.carry_before or carried == pending.carry_after) then
				return true
			end
			if job.kind == "return_fuel" then
				return job.phase == "to_stock" and carried == job.item
			end
			return ((job.phase == nil or job.phase == "to_input") and carried == job.input_item) or
					((job.phase == "fuel_pickup" or job.phase == "to_fuel") and carried == job.fuel_item) or
					(job.phase == "to_stock" and (carried == job.output or
						job.delivery_complete and carried == ""))
		end
		if job.kind == "process" then
			return job.resident == resident_id and (job.processed == carried or
					job.delivery_complete and carried == "")
		end
		if job.kind == "prepare_soil" then
			local seed = ItemStack(carried)
			return job.resident == resident_id and seed:get_count() == 1 and
					seed:get_name() == (job.crop_seed or "farming:seed_wheat")
		end
		if job.kind == "clear_water" then
			return job.resident == resident_id and
					(job.bucket_before == carried or job.bucket_after == carried or
							(not job.bucket_before and ItemStack(carried):get_name() ==
									(job.tool_item or "bucket:bucket_empty")))
		end
		if job.kind == "replant" then
			local seed = ItemStack(carried)
			return not job.returning_seed and
					(not job.resident or job.resident == resident_id) and
					(job.seed_before == carried or (not job.seed_before and
						seed:get_name() == job.sapling and seed:get_count() == 1))
		end
		if job.kind == "plant_wheat" then
			local seed = ItemStack(carried)
			return not job.returning_seed and
					(not job.resident or job.resident == resident_id) and
					(job.plant_phase == "prepared" and job.resident == resident_id and
						job.seed_before == carried or
						not job.plant_phase and seed:get_name() == "farming:seed_wheat" and
						seed:get_count() == 1)
		end
		if job.kind == "plant_crop" then
			local seed = ItemStack(carried)
			return not job.returning_seed and job.resident == resident_id and
					(job.plant_phase == "prepared" and job.seed_before == carried or
						(not job.plant_phase and job.seed_name == seed:get_name() and
							seed:get_count() == 1))
		end
		return false
	end
	local available = job.kind ~= "gather" or job.resident == resident_id or
			(not resident.transfer and carried == "")
	if job.kind == "deliver" and job.inventory_delivery then
		available = job.resident == resident_id and not resident.transfer and
			(carried ~= "" or api.resident_inventory_pending_delivery_count and
				api.resident_inventory_pending_delivery_count(village,resident) > 0)
	end
	if job.kind == "build" and job.build_item then
		available = not resident.transfer and resident.carried == job.build_item
	end
	if job.kind == "replant" then
		available = not job.returning_seed and
				(not job.resident or job.resident == resident_id) and
				not resident.transfer and
				((job.plant_phase == "committed" and carried == "") or
					(job.seed_before ~= nil and carried == job.seed_before) or
					(job.seed_before == nil and carried == ""))
	end
	if job.kind == "plant_wheat" then
		local seed = ItemStack(resident.carried or "")
		available = not job.returning_seed and not job.plant_phase and
				not resident.transfer and
				seed:get_name() == "farming:seed_wheat" and seed:get_count() == 1
	end
	if job.kind == "plant_crop" then
		local seed = ItemStack(resident.carried or "")
		available = not job.returning_seed and not resident.transfer and
				(job.plant_phase == "committed" and seed:is_empty() or
						(not job.plant_phase and seed:get_name() == job.seed_name and
								seed:get_count() == 1))
	end
	return available
end

local function clear_returned_planting(village, resident_id, carried, delivery_job_id)
	local changed = false
	for index = #(village.jobs or {}), 1, -1 do
		local job = village.jobs[index]
		if (job.kind == "replant" or job.kind == "plant_crop" or
				job.kind == "plant_wheat") and job.returning_seed and
				job.resident == resident_id and job.return_item == carried then
			if not job.return_delivery_id and delivery_job_id then
				for _, delivery in ipairs(village.jobs) do
					if delivery.id == delivery_job_id and delivery.kind == "deliver" and
							delivery.resident == resident_id and delivery.actor == job.actor and
							(not delivery.returning_seed_job or
								delivery.returning_seed_job == job.id) then
						job.return_delivery_id = delivery.id
						delivery.returning_seed_job = job.id
						changed = true
						break
					end
				end
			end
			if delivery_job_id and job.return_delivery_id == delivery_job_id then
				local return_target
				if job.kind == "replant" then
					return_target = job.return_target or
							(api.find_standing and api.find_standing(village.stockpile, job.actor))
					if not return_target then return changed end
				end
				for _, delivery in ipairs(village.jobs) do
					if delivery.id == job.return_delivery_id and
							delivery.returning_seed_job == job.id then
						delivery.returning_seed_job = nil
					end
				end
				if job.kind == "replant" then
					job.seed_before, job.plant_phase = nil, nil
					job.resident, job.returning_seed, job.return_item = nil, nil, nil
					job.return_delivery_id = nil
					job.target = copy(return_target)
					job.return_target = nil
				else
					-- The unprepared field job can be replanned after the seed returns.
					table.remove(village.jobs, index)
				end
				changed = true
			end
		end
	end
	return changed
end

dofile(core.get_modpath("freeminer_villagers") .. "/fm_native_execution.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_native_leases.lua")
dofile(core.get_modpath("freeminer_villagers") ..
	"/fm_job_claim.lua")({
	api = api,
	cargo_available_for_job = cargo_available_for_job,
	copy = copy,
	expire = expire,
	job_preempt_priority_delta = job_preempt_priority_delta,
	load = load,
	position = position,
	save = save,
	same_position = same_position,
	cached_ground_route_costs = function(origin, targets, object)
		return cached_ground_route_costs(origin, targets, object)
	end,
	cancel_route_queries_for_owner = function(object)
		return cancel_route_queries_for_owner(object)
	end,
})

function api.release(id, resident_id, job_id, token)
	if not valid_id(id) then return false, "invalid village id" end
	local active, now = expire(id)
	local lease = active[job_id]
	if not lease or lease.resident ~= resident_id or lease.token ~= token then
		return false, "lease not held"
	end
	if api._release_stock_reservation then api._release_stock_reservation(id,resident_id,job_id,token) end
	if api._native_retire_lease then api._native_retire_lease(id,active,resident_id,job_id,token,now) end
	active[job_id] = nil
	return true
end

function api.has_job_lease(id, resident_id, job_id, token)
	if not valid_id(id) then return false end
	local active = expire(id)
	local lease = active[job_id]
	return lease ~= nil and lease.resident == resident_id and lease.token == token
end

function api.is_resident_busy(id, resident_id)
	if not valid_id(id) or not valid_id(resident_id) then return true end
	for _, lease in pairs(expire(id)) do
		if lease.resident == resident_id then return true end
	end
	return false
end

function api.get_resident_job(id, resident_id)
	local village = load(id)
	if not village or not valid_id(resident_id) then return nil end
	for job_id, lease in pairs(expire(id)) do
		if lease.resident == resident_id then
			for _, job in ipairs(village.jobs) do
				if job.id == job_id then return copy(job) end
			end
		end
	end
	return nil
end

function api.renew(id, resident_id, job_id, token, duration)
	if not valid_id(id) then return false, "invalid village id" end
	if type(duration) ~= "number" or duration ~= duration or duration < 1 or duration > 300 then
		return false, "invalid lease duration"
	end
	local active, now = expire(id)
	local lease = active[job_id]
	if not lease or lease.resident ~= resident_id or lease.token ~= token then
		return false, "lease not held"
	end
	local expiry, expiry_error
	if api._native_renew_lease then
		expiry,expiry_error = api._native_renew_lease(id,active,resident_id,job_id,token,
			duration,now)
	end
	if expiry_error then return false,expiry_error end
	lease.expires = expiry or now+duration
	return true
end

-- Call only after the adapter has completed and verified the work on the server thread.
function api.complete(id, resident_id, job_id, token)
	local village, err = load(id)
	if not village then return false, err end
	local active, now = expire(id)
	local lease = active[job_id]
	if not lease or lease.resident ~= resident_id or lease.token ~= token then
		return false, "lease not held"
	end
	for i, job in ipairs(village.jobs) do
		if job.id == job_id then
			if job.kind == "plant_wheat" and job.plant_phase or
					job.kind == "plant_crop" and job.plant_phase == "prepared" then
				return false, "planting requires reconciliation"
			end
			if api._on_village_job_completed and
					not api._on_village_job_completed(village, job, resident_id) then
				return false, "completion handoff pending"
			end
			local delivered_producer
			if job.kind == "deliver" and type(job.source_job_id) == "number" then
				for _, source in ipairs(village.jobs) do
					if source.id == job.source_job_id and
							(source.kind == "process" or source.kind == "cook") and
							source.delivery_job_id == job.id and
							source.resident == resident_id then
						delivered_producer = source
						break
					end
				end
				if not delivered_producer then
					return false, "production delivery source unavailable"
				end
			end
			local previous_delivery_complete = delivered_producer and
				delivered_producer.delivery_complete
			if delivered_producer then delivered_producer.delivery_complete = true end
			local goal_change = api._apply_goal_job_result and
				api._apply_goal_job_result(village, job) or nil
			local dependency_changes = api.resolve_completed_prerequisite and
					api.resolve_completed_prerequisite(village, job.id) or nil
			table.remove(village.jobs, i)
			if not save(village) then
				table.insert(village.jobs, i, job)
				if delivered_producer then
					delivered_producer.delivery_complete = previous_delivery_complete
				end
				if dependency_changes then api.restore_prerequisite_changes(dependency_changes) end
				if goal_change and api._restore_goal_job_result then
					api._restore_goal_job_result(goal_change)
				end
				return false, "village storage unavailable"
			end
			if api._untrack_harvest_drop then api._untrack_harvest_drop(job.source_guid) end
			if api._release_stock_reservation then api._release_stock_reservation(id,resident_id,job_id,token) end
			if api._native_retire_lease then api._native_retire_lease(id,active,resident_id,job_id,token,now) end
			active[job_id] = nil
			return true
		end
	end
	if api._native_retire_lease then api._native_retire_lease(id,active,resident_id,job_id,token,now) end
	active[job_id] = nil
	return false, "job no longer exists"
end

-- The adapter owns polling and work commits. Movement and leases are transient,
-- so unloading a resident or restarting leaves the durable job queued.
local travel_state = dofile(core.get_modpath("freeminer_villagers") ..
	"/fm_travel.lua")({
	api = api,
	copy = copy,
	expire = expire,
	load = load,
	position = position,
	same_position = same_position,
	save = save,
})
local travel_by_object = travel_state.travel_by_object

-- Active object references are transient. The stable village/resident pair is
-- saved in the mob's own static data and rebound on each activation.
local worker_scheduler
if type(core.native_mob_worker_scheduler_context) == "function" then
	local ok, context = pcall(core.native_mob_worker_scheduler_context)
	if ok and type(context) == "userdata" then worker_scheduler = context end
end
local native_worker_scheduler = worker_scheduler and
	type(core.native_mob_worker_scheduler_step) == "function"
local villager_entity = dofile(core.get_modpath("freeminer_villagers") ..
	"/fm_villager_entity.lua")({
	api = api,
	copy = copy,
	expire = expire,
	load = load,
	position = position,
	save = save,
	travel_by_object = travel_by_object,
	worker_scheduler = worker_scheduler,
	valid_id = valid_id,
})
local active_workers = villager_entity.active_workers

local job_handlers = {}
local route_cache_context
if type(core.native_mob_route_cache_context) == "function" then
	local ok, context = pcall(core.native_mob_route_cache_context, 128)
	if ok and type(context) == "userdata" then route_cache_context = context end
end
cancel_route_queries_for_owner = function(object)
	if not object or not route_cache_context or
			type(core.native_mob_route_cache_clear) ~= "function" then
		return false
	end
	local ok, cleared = pcall(core.native_mob_route_cache_clear,
		route_cache_context, object)
	return ok and cleared == true
end
function api.cancel_route_queries_for_object(object)
	return cancel_route_queries_for_owner(object)
end

cached_ground_route_costs = function(origin, targets, object)
	local function synchronous_costs()
		if type(core.native_mob_ground_path_costs_sync) == "function" and
				#targets > 0 and #targets <= 16 then
			local ok, costs = pcall(core.native_mob_ground_path_costs_sync,
				origin, targets, 1, 2)
			if ok and type(costs) == "table" and #costs == #targets then
				local valid = true
				for index = 1, #targets do
					local cost = costs[index]
					if type(cost) ~= "number" or cost ~= cost or cost % 1 ~= 0 or
							cost < -1 or cost > 4096 then
						valid = false
						break
					end
				end
				if valid then return costs end
			end
		end
		if type(core.native_mob_has_ground_path) ~= "function" then return nil end
		local costs = {}
		for index, target in ipairs(targets) do
			local ok, reachable, length = pcall(core.native_mob_has_ground_path,
					origin, target, 1, 2)
			if not ok or type(reachable) ~= "boolean" or type(length) ~= "number" or
					length ~= length or length % 1 ~= 0 or length < 0 or length > 4096 then
				return nil
			end
			costs[index] = reachable and length or -1
		end
		return costs
	end
	local function route_costs_or_unknown()
		-- Route scoring is advisory. If both path APIs fail, let the normal
		-- priority and distance ranking choose work; returning nil here leaves
		-- every resident idle while an async request is recreated indefinitely.
		return synchronous_costs() or {}
	end
	if type(core.native_mob_route_cache_context) ~= "function" or
			type(core.native_mob_route_cache_query) ~= "function" or
			type(core.native_mob_route_cache_clear) ~= "function" or
			not route_cache_context then
		return synchronous_costs()
	end
	if #targets == 0 or #targets > 16 then return synchronous_costs() end
	if not object then return synchronous_costs() end
	local ok, costs, status = pcall(core.native_mob_route_cache_query,
		route_cache_context, object, origin, targets, false)
	if ok and type(costs) == "table" and #costs == #targets then
		return costs
	end
	if ok and costs == nil and status == "pending" then return nil end
	cancel_route_queries_for_owner(object)
	-- A stalled or malformed worker result must not leave a resident idle.
	return route_costs_or_unknown()
end
local failed_planned_gathers = {}
local avoided_gather_sites = {}
local failed_planned_plantings = {}
local avoided_plant_sites = {}
local failed_planned_tillings = {}
local avoided_till_sites = {}
function api.register_job_handler(kind, handler)
	assert(valid_id(kind) and type(handler) == "function", "invalid village job handler")
	assert(not job_handlers[kind], "village job handler already registered")
	job_handlers[kind] = handler
end

function api.has_job_handler(kind)
	return job_handlers[kind] ~= nil
end

-- A visit job is a minimal worksite task useful for testing routes.
api.register_job_handler("visit", function() return "done" end)

local function retry_key(village_id, job, resident_id)
	local native_key = core.native_village_retry_key(village_id, job, resident_id)
	assert(type(native_key) == "string", "native villager retry key generation failed")
	return native_key
end
local function gather_site_key(village_id, pos)
	return village_id .. ":" .. pos.x .. ":" .. pos.y .. ":" .. pos.z
end

local function find_job_index(jobs, job_id)
	if core.native_mob_job_index then
		local index = core.native_mob_job_index(jobs, job_id)
		if type(index) == "number" and index % 1 == 0 and index >= 1 and
				index <= #jobs and type(jobs[index]) == "table" and
				jobs[index].id == job_id then
			return index
		end
	end
	for index, job in ipairs(jobs) do
		if job.id == job_id then return index end
	end
	return nil
end

dofile(core.get_modpath("freeminer_villagers") .. "/fm_route_failure.lua")(api, {
	load = load,
	expire = expire,
	find_job_index = find_job_index,
	save = save,
})

function api.is_gather_site_avoided(village_id, pos)
	local key_id = gather_site_key(village_id, pos)
	local until_time = avoided_gather_sites[key_id]
	if until_time and until_time <= core.get_us_time() / 1000000 then
		avoided_gather_sites[key_id] = nil
		return false
	end
	return until_time ~= nil
end

-- Called after releasing the lease. Never discard an ambiguous harvest or a
-- caller-queued job; those require their normal recovery path.
function api.record_planned_gather_failure(village_id, job_id)
	local village = load(village_id)
	if not village or expire(village_id)[job_id] then return false end
	local index = find_job_index(village.jobs, job_id)
	if index then
		local job = village.jobs[index]
		local eligible
		if core.native_mob_gather_recovery_eligible then
			eligible = core.native_mob_gather_recovery_eligible(job)
		else
			eligible = job.kind == "gather" and (job.planned or
				job.managed_adapter == "quarry_descent" or job.area_id == "idle_gather" or
				job.area_id == "auto_forage") and
				not job.harvest_phase and not job.resident
		end
		-- A resident field can represent durable assignment after travel has
		-- released its lease. Count failed routes for assigned planned work too;
		-- expire() above already proved this job has no live lease.
		local recovery_adapter = job.managed_adapter == "stuck_path_cut" or
			job.managed_adapter == "path_repair_cut"
		if job.kind == "gather" and (job.planned or recovery_adapter) and
				not job.harvest_phase then
			eligible = true
		end
		-- Any durably assigned, untouched gather job can otherwise remain pinned
		-- to a resident after repeated blocked routes, even when it came from a
		-- non-planner caller. Let the planner choose a reachable replacement.
		local assigned_resident = job.resident and village.residents[job.resident]
		if job.kind == "gather" and job.resident and not job.harvest_phase and
				(not assigned_resident or (not assigned_resident.transfer and
					(assigned_resident.carried or "") == "")) then
			eligible = true
		end
		if job.area_id == "auto_forage" then
			eligible = job.kind == "gather" and not job.harvest_phase
		end
		if job.id == job_id and eligible then
			local key_id = village_id .. ":" .. job_id
			local previous_route_failures = job.route_failure_count
			local previous_memory_failures = failed_planned_gathers[key_id]
			local failures = math.min(3, math.max(job.route_failure_count or 0,
				failed_planned_gathers[key_id] or 0) + 1)
			job.route_failure_count = failures
			failed_planned_gathers[key_id] = failures
			if not save(village) then
				job.route_failure_count = previous_route_failures
				failed_planned_gathers[key_id] = previous_memory_failures
				return false
			end
			if job.area_id == "auto_forage" then
				api.note_auto_forage_failure(village_id, job_id, failures)
				-- Let the forage planner retire this generated site and search a
				-- different patch after three blocked route attempts.
				if failures < 3 then return false end
				return false
			end
			if failures < 3 then return false end
			if api.defer_failed_prerequisite then
				local deferred, reason = api.defer_failed_prerequisite(village, job, 120)
				if deferred then return false end
				if reason == "retire" and api.retire_job_prerequisite and
						api.retire_job_prerequisite(village_id, job.id, job.kind) then
					failed_planned_gathers[key_id] = nil
					if job.work_pos then
						avoided_gather_sites[gather_site_key(village_id, job.work_pos)] =
								core.get_us_time() / 1000000 + 300
					end
					return true
				end
			end
			table.remove(village.jobs, index)
			if not save(village) then
				table.insert(village.jobs, index, job)
				failed_planned_gathers[key_id] = failures
				return false
			end
			failed_planned_gathers[key_id] = nil
			if job.work_pos then
				avoided_gather_sites[gather_site_key(village_id, job.work_pos)] =
						core.get_us_time() / 1000000 + 300
			end
			return true
		end
	end
	return false
end
function api.is_plant_site_avoided(village_id, pos)
	local key = gather_site_key(village_id, pos)
	local until_time = avoided_plant_sites[key]
	if until_time and until_time <= core.get_us_time() / 1000000 then
		avoided_plant_sites[key] = nil
		return false
	end
	return until_time ~= nil
end

function api.record_planned_plant_failure(village_id, job_id)
	local village = load(village_id)
	local index = find_job_index(village.jobs, job_id)
	if index then
		local job = village.jobs[index]
		local resident = job.resident and village.residents[job.resident]
		if job.id == job_id and job.planned and
				((job.kind == "plant_wheat" or job.kind == "plant_crop") and
						not job.plant_phase or job.kind == "fetch_crop_seed") and
				not (resident and (resident.transfer or (resident.carried or "") ~= "")) and
				(not api.job_dependencies_satisfied or api.job_dependencies_satisfied(job)) then
			local key = village_id .. ":" .. job_id
			local failures = math.min(3, (failed_planned_plantings[key] or 0) + 1)
			if failures < 3 then failed_planned_plantings[key] = failures; return false end
			if api.defer_failed_prerequisite then
				local deferred, reason = api.defer_failed_prerequisite(village, job, 120)
				if deferred then return false end
				if reason == "retire" and api.retire_job_prerequisite and
						api.retire_job_prerequisite(village_id, job.id, job.kind) then
					failed_planned_plantings[key] = nil
					if job.work_pos then
						avoided_plant_sites[gather_site_key(village_id, job.work_pos)] =
								core.get_us_time() / 1000000 + 300
					end
					return true
				end
			end
			table.remove(village.jobs, index)
			if not save(village) then
				table.insert(village.jobs, index, job)
				failed_planned_plantings[key] = failures
				return false
			end
			failed_planned_plantings[key] = nil
			if job.work_pos then
				avoided_plant_sites[gather_site_key(village_id, job.work_pos)] =
						core.get_us_time() / 1000000 + 300
			end
			return true
		end
	end
	return false
end

function api.is_till_site_avoided(village_id, pos)
	local key = gather_site_key(village_id, pos)
	local until_time = avoided_till_sites[key]
	if until_time and until_time <= core.get_us_time() / 1000000 then
		avoided_till_sites[key] = nil
		return false
	end
	return until_time ~= nil
end

function api.record_planned_till_failure(village_id, job_id)
	local village = load(village_id)
	if not village or expire(village_id)[job_id] then return false end
	local index = find_job_index(village.jobs, job_id)
	if index then
		local job = village.jobs[index]
		if job.id == job_id and job.kind == "prepare_soil" and job.planned and
				not job.till_phase and (not api.job_dependencies_satisfied or
						api.job_dependencies_satisfied(job)) then
			local key = village_id .. ":" .. job_id
			local failures = math.min(3, (failed_planned_tillings[key] or 0) + 1)
			if failures < 3 then failed_planned_tillings[key] = failures; return false end
			if api.defer_failed_prerequisite then
				local deferred, reason = api.defer_failed_prerequisite(village, job, 120)
				if deferred then return false end
				if reason == "retire" and api.retire_job_prerequisite and
						api.retire_job_prerequisite(village_id, job.id, job.kind) then
					failed_planned_tillings[key] = nil
					avoided_till_sites[gather_site_key(village_id, job.work_pos)] =
							core.get_us_time() / 1000000 + 300
					return true
				end
			end
			table.remove(village.jobs, index)
			if not save(village) then
				table.insert(village.jobs, index, job)
				failed_planned_tillings[key] = failures
				return false
			end
			failed_planned_tillings[key] = nil
			avoided_till_sites[gather_site_key(village_id, job.work_pos)] =
					core.get_us_time() / 1000000 + 300
			return true
		end
	end
	return false
end
local function postpone(travel, resident_scoped)
	if (travel.job.kind == "replant" or travel.job.kind == "plant_crop" or
			travel.job.kind == "plant_wheat") and api.return_unplanted_seed and
			api.return_unplanted_seed(travel.village, travel.resident,
				travel.job.id, travel.job.actor, travel.token) then
		return false
	end
	if travel.resident and
			(resident_scoped or travel.job.managed_adapter == "bootstrap_flora" or
				travel.job.managed_adapter == "field_flora") then
		-- A blocked approach by one resident must not prevent another worker
		-- from attempting the same work. Keep bootstrap flora's longer delay.
		local bootstrap_flora = travel.job.managed_adapter == "bootstrap_flora" or
			travel.job.managed_adapter == "field_flora"
		retry_set(retry_key(travel.village, travel.job, travel.resident),
				core.get_us_time() / 1000000 +
				(bootstrap_flora and 30 or 15))
		-- Still report the failure so retry accounting can retire deadlocked work.
		if bootstrap_flora then return true end
	end
	if not resident_scoped then
		retry_set(retry_key(travel.village, travel.job),
				core.get_us_time() / 1000000 + 15)
	end
	return true
end

local function record_postponed_failure(travel)
	api.record_planned_gather_failure(travel.village, travel.job.id)
	api.record_planned_plant_failure(travel.village, travel.job.id)
	api.record_planned_till_failure(travel.village, travel.job.id)
end

local function queue_path_hole_repair(worker, recovery_reason)
	if recovery_reason ~= "one_node_hole" or not worker.last_recovery_hole or
			not api.queue_path_hole_repair then return end
	local hole = worker.last_recovery_hole
	worker.last_recovery_hole = nil
	local ok, repair_id, reason = pcall(api.queue_path_hole_repair, worker.village,
		worker.resident, hole, worker.object:get_pos())
	if not ok then
		core.log("warning", "[fm_villagers] event=path_repair_queue_failed village=" ..
			tostring(worker.village) .. " resident=" .. tostring(worker.resident) ..
			" reason=" .. tostring(repair_id))
	elseif repair_id then
		core.log("action", "[fm_villagers] event=path_repair_queued village=" ..
			tostring(worker.village) .. " resident=" .. tostring(worker.resident) ..
			" job=" .. tostring(repair_id) .. " hole=" .. core.pos_to_string(hole))
	else
		core.log("action", "[fm_villagers] event=path_repair_queue_skipped village=" ..
			tostring(worker.village) .. " resident=" .. tostring(worker.resident) ..
			" reason=" .. tostring(reason))
	end
end

local village_brains = {}
local village_brain_job_models = {}
local village_brain_roles = {"villager", "farmer", "lumberjack", "guard", "builder", "miner", "gatherer"}
if type(core.native_village_brain_configured_context) == "function" then
	for _, role in ipairs(village_brain_roles) do
		local ok, context, has_job_model =
			pcall(core.native_village_brain_configured_context, role)
		if ok and type(context) == "userdata" then
			village_brains[role] = context
			village_brain_job_models[role] = has_job_model == true
		elseif role == "villager" then
			core.log("warning", "[freeminer_villagers] NPC brain unavailable; using rules")
		end
	end
elseif type(core.native_village_brain_context) == "function" then
	local village_brain_mode = core.settings:get("fm_village_brain_mode") or "rules"
	local model = core.settings:get("fm_village_brain_model") or ""
	local job_model = core.settings:get("fm_village_brain_job_model") or ""
	for _, role in ipairs(village_brain_roles) do
		local role_mode = role == "villager" and village_brain_mode or
			(core.settings:get("fm_village_brain_" .. role .. "_mode") or "")
		if role_mode == "" then role_mode = village_brain_mode end
		if role_mode ~= "rules" and role_mode ~= "shadow" and role_mode ~= "active" then
			role_mode = village_brain_mode
		end
		local role_model = role == "villager" and model or
			(core.settings:get("fm_village_brain_" .. role .. "_model") or "")
		if role_model == "" then role_model = model end
		local role_job_model = role == "villager" and job_model or
			(core.settings:get("fm_village_brain_" .. role .. "_job_model") or "")
		if role_job_model == "" then role_job_model = job_model end
		local ok, context = pcall(core.native_village_brain_context, role_mode,
			role_model, role, role_job_model)
		if (not ok or type(context) ~= "userdata") and role ~= "villager" and
				(role_model ~= model or role_mode ~= village_brain_mode) then
			ok, context = pcall(core.native_village_brain_context, village_brain_mode,
				model, role, job_model)
		end
		if ok and type(context) == "userdata" then
			village_brains[role] = context
			village_brain_job_models[role] = role_job_model ~= "" or role_model ~= ""
		elseif role == "villager" then
			core.log("warning", "[freeminer_villagers] NPC brain unavailable; using rules")
		end
	end
end
local village_brain = village_brains.villager
local step_worker = dofile(core.get_modpath("freeminer_villagers") ..
	"/fm_worker_step.lua")({
	api = api,
	cargo_available_for_job = cargo_available_for_job,
	copy = copy,
	job_handlers = job_handlers,
	position = position,
	postpone = postpone,
	queue_path_hole_repair = queue_path_hole_repair,
	record_postponed_failure = record_postponed_failure,
	retry_context = retry_context,
	retry_get = retry_get,
	retry_set = retry_set,
	retry_key = retry_key,
	same_position = same_position,
	village_brain = village_brains,
	village_brain_job_models = village_brain_job_models,
})
local ordinary_step_worker = step_worker
step_worker = function(worker)
	if api.step_survival and api.step_survival(worker) then return end
	return ordinary_step_worker(worker)
end

-- Change the destination of the worker's existing leased job. A second route
-- never creates a second claim, and the next leg receives its own time budget.
function api.retarget_work(object, target, village_id, resident_id, reach)
	if not position(target,true) then return false end
	for _, worker in ipairs(active_workers) do
		local travel = worker.object == object and worker.village == village_id and
			worker.resident == resident_id and worker.travel
		if travel then
			if not api.has_job_lease(village_id, resident_id, travel.job.id, travel.token) then
				return false
			end
			local previous_target = travel.job.target
			local village = load(village_id)
			local queued_job
			for _, job in ipairs(village and village.jobs or {}) do
				if job.id == travel.job.id then queued_job = job; break end
			end
			if not queued_job then return false end
			local queued_target = copy(queued_job.target)
			local waypoints = travel.waypoints and
				api.quarry_descent_travel_waypoints and
				api.quarry_descent_travel_waypoints(village_id,
					object.get_pos and object:get_pos() or nil, target)
			local movement_target = waypoints and waypoints[1] or target
			local movement_reach = waypoints and 1.0 or reach or 1
			if not core.set_native_mob_task_target(object, nil) then return false end
			if not core.set_native_mob_task_target(object, movement_target, movement_reach) then
				core.set_native_mob_task_target(object, previous_target, travel.reach or 1)
				return false
			end
			queued_job.target = copy(target)
			if not save(village) then
				queued_job.target = queued_target
				core.set_native_mob_task_target(object, nil)
				core.set_native_mob_task_target(object, previous_target, travel.reach or 1)
				return false
			end
			local lease = expire(village_id)[travel.job.id]
			if lease and lease.token == travel.token then lease.target = copy(target) end
			worker.started = core.get_us_time() / 1000000
			local native_retargeted
			if api._native_execution_retarget then
				native_retargeted = api._native_execution_retarget(worker.village,worker.resident,
					travel.job.id,travel.token,worker.started)
			end
			if native_retargeted == false then
				core.set_native_mob_task_target(object, nil)
				return false
			end
			travel.job.target = copy(target)
			travel.waypoints = waypoints
			travel.waypoint_index = waypoints and 1 or nil
			travel.final_reach = reach or travel.job.reach or 1
			return true
		end
	end
	return false
end

api._step_worker = step_worker
api._active_workers = active_workers

local worker_cursor = 0
local worker_elapsed = 0
local planner_elapsed = 0
local planner_last_village = ""
local planner_last_active_village = ""
local planner_scan_cursor = ""
local planner_pass_count = 0
local known_planner_villages = {}
local planner_villages = {}
local planner_decision_log_at = {}
local function run_planner(name, fn, ...)
	if type(fn) ~= "function" then return end
	local args = {...}
	local village_id = args[1]
	local ok, result, detail = pcall(fn, ...)
	if not ok then
		core.log("error", "[freeminer_villagers] planner " .. name ..
			" failed: " .. tostring(result))
		return
	end
	if type(village_id) == "string" and (result ~= nil or detail ~= nil) then
		local now = core.get_gametime and core.get_gametime() or os.time()
		local key = village_id .. ":" .. name
		if now >= (planner_decision_log_at[key] or 0) then
			planner_decision_log_at[key] = now + 60
			core.log("action", "[fm_villagers] event=planner_decision village=" ..
				village_id .. " planner=" .. name .. " result=" ..
				tostring(result) .. " reason=" .. tostring(detail))
		end
	end
end

local function remember_planner_village(id)
	if valid_id(id) and not known_planner_villages[id] then
		known_planner_villages[id] = true
		planner_villages[#planner_villages + 1] = id
		table.sort(planner_villages)
	end
end
local saved_villages = storage:to_table() or {}
for stored_key in pairs(saved_villages.fields or {}) do
	local id = stored_key:match("^village:(.+)$")
	if id then remember_planner_village(id) end
end
api._register_village_created_callback(remember_planner_village)

local function next_idle_village(excluded)
	local count = #planner_villages
	if count == 0 then return nil end
	local start = 1
	for index, id in ipairs(planner_villages) do
		if id > planner_scan_cursor then
			start = index
			break
		end
	end
	-- Check at most 64 saved villages per planner pass, and never load terrain.
	for offset = 0, math.min(64, count) - 1 do
		local index = (start + offset - 1) % count + 1
		local id = planner_villages[index]
		planner_scan_cursor = id
		local village = api.get(id)
		if village and not (excluded and excluded[id]) and
				core.get_node_or_nil(village.meeting) then
			return id
		end
	end
	return nil
end

local function scheduled_worker_step(worker, scheduler_now)
	if native_worker_scheduler then
		-- The native scheduler already protects this callback with lua_pcall and
		-- owns rate-limited error reporting. Avoid a second Lua xpcall per step.
		step_worker(worker, scheduler_now)
		return
	end
	local ok, err = xpcall(function() return step_worker(worker) end, function(failure)
		return debug and debug.traceback and debug.traceback(tostring(failure), 2) or
			tostring(failure)
	end)
	if not ok then
		local now = core.get_us_time() / 1000000
		if now >= (worker.step_error_log_at or 0) then
			worker.step_error_log_at = now + 10
			core.log("error", "[freeminer_villagers] resident step failed village=" ..
				tostring(worker.village) .. " resident=" ..
				tostring(worker.resident) .. ": " .. tostring(err))
		end
	end
	-- Native task movement advances every server step. Lua only needs to poll a
	-- traveling worker periodically for lease renewal, preemption, and recovery.
	local now = core.get_us_time() / 1000000
	local next_step_at = now + (worker.travel and 0.5 or 0.25)
	local retry_at = not ok and now + 1 or worker.step_retry_at or 0
	worker.step_retry_at = retry_at
	worker.next_step_at = next_step_at
	return next_step_at, retry_at
end

local periodic_worker_step = false
local periodic_planner_step = false
local planner_due = false
local function worker_scheduler_tick(dtime)
	if not periodic_planner_step then
		planner_elapsed = planner_elapsed + dtime
		if planner_elapsed >= 10 then
			planner_elapsed = 0
			planner_due = true
		end
	end
	if not periodic_worker_step then
		worker_elapsed = worker_elapsed + dtime
		if worker_elapsed < 0.25 then return end
		worker_elapsed = 0
	end
	if native_worker_scheduler then
		core.native_mob_worker_scheduler_step(worker_scheduler, scheduled_worker_step)
	elseif type(core.native_mob_schedule_workers) == "function" then
		worker_cursor = core.native_mob_schedule_workers(active_workers,
			worker_cursor, scheduled_worker_step)
	else
		-- A round-robin budget prevents a crowded settlement from monopolizing a step.
		for _ = 1, math.min(8, #active_workers) do
			if #active_workers == 0 then break end
			worker_cursor = worker_cursor % #active_workers + 1
			local worker = active_workers[worker_cursor]
			local now = core.get_us_time() / 1000000
			if (worker.step_retry_at or 0) <= now and
					(worker.next_step_at or 0) <= now then
				scheduled_worker_step(worker)
			end
		end
	end
	if planner_due and api.plan_default_gather then
		planner_due = false
		-- The cursor is runtime scheduling state, not village data. Normalize it
		-- before comparison so stale or malformed state cannot abort this step.
		if not valid_id(planner_last_active_village) then
			planner_last_active_village = ""
		end
		local first, next_village, active_ids = nil, nil, {}
		for _, worker in ipairs(active_workers) do
			local id = type(worker) == "table" and worker.village or nil
			if valid_id(id) then
				active_ids[id] = true
				if not first or id < first then first = id end
				if id > planner_last_active_village and
						(not next_village or id < next_village) then
					next_village = id
				end
			end
		end
		local active_village = next_village or first
		if active_village then
			planner_last_active_village = active_village
			planner_pass_count = planner_pass_count + 1
			if planner_pass_count % 4 == 0 then
				planner_last_village = next_idle_village(active_ids) or active_village
			else
				planner_last_village = active_village
			end
		else
			planner_last_village = next_idle_village() or ""
		end
		if planner_last_village == "" then return end
		if api.plan_destroyed_stockpile_recovery then
			run_planner("stockpile recovery", api.plan_destroyed_stockpile_recovery,
				planner_last_village)
		end
		local planning_village = api.get(planner_last_village)
		if planning_village and planning_village.bootstrap_stockpile_pending then return end
		if planning_village and planning_village.stockpile and
				api.is_safe_node_position(planning_village.stockpile) then
			local stock_node = core.get_node_or_nil(planning_village.stockpile)
			if stock_node and stock_node.name ~= "ignore" and
					stock_node.name ~= "freeminer_villagers:stockpile" then return end
		end
		if api.refresh_need_priorities then
			local ok, refreshed, refresh_error = pcall(api.refresh_need_priorities,
				planner_last_village,
				(api.get(planner_last_village) or {}).setup_actor or "")
			if not ok then
				core.log("error", "[freeminer_villagers] need refresh failed: " ..
					tostring(refreshed))
			elseif not refreshed and refresh_error then
				core.log("warning", "[freeminer_villagers] need refresh failed: " ..
					tostring(refresh_error))
			end
		end
		run_planner("death drops", api.flush_resident_death_drops, planner_last_village)
		run_planner("auto forage", api.plan_auto_forage, planner_last_village)
		run_planner("gather", api.plan_default_gather, planner_last_village)
		run_planner("field clearance", api.plan_field_clearance, planner_last_village)
		run_planner("wheat planting", api.plan_default_wheat, planner_last_village)
		run_planner("registered crop planting", api.plan_registered_crop_plant,
			planner_last_village)
		run_planner("construction", api.plan_build, planner_last_village)
		run_planner("water cleanup", api.plan_water_cleanup, planner_last_village)
		run_planner("mining supplies", api.plan_mining_supplies, planner_last_village)
		run_planner("road repair", api.plan_road_surface_repairs,
			planner_last_village, 16)
		run_planner("homeless bed assignment", api.assign_homeless_beds,
			planner_last_village)
		run_planner("village growth", api.tick_village_growth, planner_last_village)
		run_planner("wheat harvest", api.plan_default_wheat_harvest, planner_last_village)
		run_planner("lumber", api.plan_lumber, planner_last_village)
		run_planner("food processing", api.plan_default_food, planner_last_village)
		run_planner("bootstrap food", api.plan_bootstrap_food, planner_last_village)
		-- Existing residents need shelter before optional paths or village
		-- expansion consume the remaining construction slot.
		run_planner("housing", api.plan_default_housing, planner_last_village)
		run_planner("bootstrap paths", api.plan_bootstrap_paths, planner_last_village)
		run_planner("service paths", api.advance_service_paths, planner_last_village)
		run_planner("sector expansion", api.plan_sector_expansion, planner_last_village)
		run_planner("material processing", api.plan_material_processing, planner_last_village)
		run_planner("guard equipment", api.plan_guard_weapon, planner_last_village)
		run_planner("goal trees", api.reconcile_sector_goals or api.reconcile_goals, planner_last_village, 8)
	end
end
if type(core.register_native_periodic_step) == "function" then
	periodic_worker_step = core.register_native_periodic_step(
		0.25, worker_scheduler_tick) == true
	periodic_planner_step = core.register_native_periodic_step(
		10, function() planner_due = true end) == true
end
if not periodic_worker_step then core.register_globalstep(worker_scheduler_tick) end

dofile(core.get_modpath("freeminer_villagers") .. "/fm_stockpile.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_resources.lua")

dofile(core.get_modpath("freeminer_villagers") ..
	"/fm_resident_transfers.lua")({
	api = api,
	clear_returned_planting = clear_returned_planting,
	copy = copy,
	expire = expire,
	load = load,
	position = position,
	same_position = same_position,
	save = save,
	MAX_JOBS = MAX_JOBS,
})

dofile(core.get_modpath("freeminer_villagers") ..
	"/fm_gather_jobs.lua")({
	api = api,
	copy = copy,
	expire = expire,
	load = load,
	position = position,
	same_position = same_position,
	save = save,
	valid_id = valid_id,
	MAX_JOBS = MAX_JOBS,
})

dofile(core.get_modpath("freeminer_villagers") .. "/fm_harvest_drop_guard.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_managed_harvest.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_resident_inventory.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_village_rules.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_build.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_perimeter.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_gallery_support.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_grade_safety.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_village_roads.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_service_paths.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_road_repair.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_plots.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_process.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_furnace.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_cook_job.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_defense.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_guard_patrol.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_guest_beds.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_resident_roles.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_growth.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_flexible_identity.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_flexible_build.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_flexible_layout.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_flexible_sites.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_room_extension.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_destinations.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_sectors.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_interactions.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_delivery.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_shop.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_default_gather.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_idle_gather.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_auto_forage.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_gallery_mining.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_gallery_shift.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_gallery_stairs.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_default_production.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_snow.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_lighting.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_perimeter_retirement.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_default_placement.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_default_farm.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_field_expansion.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_bootstrap_food.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_bootstrap_paths.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_bootstrap_clear.lua")
	dofile(core.get_modpath("freeminer_villagers") .. "/fm_bootstrap_stockpile.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_auto_village.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_quarry_descent.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_miner.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_resident_recovery.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_survival_meals.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_survival.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_job_dependencies.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_job_recovery.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_path_repair.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_water_cleanup.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_goal_tree.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_sector_goal_data.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_sector_goals.lua")
dofile(core.get_modpath("freeminer_villagers") .. "/fm_goal_commands.lua")

dofile(core.get_modpath("freeminer_villagers") ..
	"/fm_dropped_item_recovery.lua")(api, {
	load = load,
	save = save,
	same_position = same_position,
})
