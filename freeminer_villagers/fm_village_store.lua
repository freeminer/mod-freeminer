-- Durable village records, job queue primitives, and record validation.
return function(deps)
local api = deps.api
local leases = deps.leases
local storage = deps.storage
local MAX_COORD = deps.MAX_COORD
local MAX_FIELD_EXPANSION_CURSOR = deps.MAX_FIELD_EXPANSION_CURSOR
local MAX_JOBS = deps.MAX_JOBS
local MAX_RESIDENTS = deps.MAX_RESIDENTS
local MAX_RESOURCE_AREAS = deps.MAX_RESOURCE_AREAS or 32
local village_created_callbacks = {}

local function valid_id(id)
	return type(id) == "string" and #id > 0 and #id <= 64 and
		id:match("^[%w_-]+$") ~= nil
end

local function position(pos, fractional)
	if type(pos) ~= "table" then return nil end
	local result = {}
	for _, axis in ipairs({"x", "y", "z"}) do
		local value = pos[axis]
		if type(value) ~= "number" or value ~= value or (not fractional and value % 1 ~= 0) or
				value < -MAX_COORD or value > MAX_COORD then return nil end
		result[axis] = value
	end
	return result
end

local function copy(value)
	if type(value) ~= "table" then return value end
	local result = {}
	for k, v in pairs(value) do result[k] = copy(v) end
	return result
end
-- These helpers are private to this mod, including its separately loaded adapters.
api._copy = copy
api._valid_id = valid_id
api._position = position

local function key(id) return "village:" .. id end
local function load(id)
	if not valid_id(id) then return nil, "invalid village id" end
	local raw = storage:get_string(key(id))
	if raw == "" then return nil, "unknown village" end
	local ok, village = pcall(core.deserialize, raw, true)
	if not ok or type(village) ~= "table" or village.version ~= 1 or
			village.id ~= id or type(village.residents) ~= "table" or
			type(village.jobs) ~= "table" or type(village.next_job) ~= "number" then
		return nil, "invalid or unsupported village record"
	end
	return village
end
local function save(village)
	local serialized_ok, serialized = pcall(core.serialize, village)
	if not serialized_ok or type(serialized) ~= "string" then
		core.log("error", "[freeminer_villagers] failed to serialize village " ..
			tostring(village.id) .. (serialized_ok and "" or ": " .. tostring(serialized)))
		return false
	end
	local ok, result = pcall(function()
		local record_key = key(village.id)
		storage:set_string(record_key, serialized)
		return storage:get_string(record_key) == serialized
	end)
	if not ok or result ~= true then
		core.log("error", "[freeminer_villagers] failed to save village " ..
			tostring(village.id) .. (ok and ": readback mismatch" or ": " .. tostring(result)))
		return false
	end
	return true
end
api._load = load
api._save = save
local function equal_saved_values(first, second)
	local pending = {{first, second}}
	local visited = 0
	while #pending > 0 do
		local pair = pending[#pending]
		pending[#pending] = nil
		local left, right = pair[1], pair[2]
		if type(left) ~= type(right) then return false end
		if type(left) == "table" then
			visited = visited + 1
			if visited > 8192 then return false end
			for key, value in pairs(left) do
				local other = rawget(right, key)
				if other == nil then return false end
				pending[#pending + 1] = {value, other}
			end
			for key in pairs(right) do
				if rawget(left, key) == nil then return false end
			end
		elseif left ~= right then
			return false
		end
	end
	return true
end
function api._verify_operation(village_id, operation_id, expected)
	local ok, village, err = pcall(load, village_id)
	if not ok or not village then
		return nil, ok and (err or "village record unavailable") or tostring(village)
	end
	local actual = type(village.operations) == "table" and
		village.operations[operation_id]
	if actual == nil then return false end
	if type(actual) ~= "table" or not equal_saved_values(expected, actual) then
		return nil, "operation ID contains a conflicting record"
	end
	return true
end
function api._register_village_created_callback(callback)
	assert(type(callback) == "function", "invalid village creation callback")
	village_created_callbacks[#village_created_callbacks + 1] = callback
end

function api._notify_village_created(id, meeting)
	if api._on_village_created then api._on_village_created(id, meeting) end
	for _, callback in ipairs(village_created_callbacks) do
		local ok, err = pcall(callback, id, meeting)
		if not ok then
			core.log("error", "[freeminer_villagers] village creation callback failed: " ..
				tostring(err))
		end
	end
end
function api.append_job(village, job)
	if type(village.jobs) ~= "table" or #village.jobs >= 512 or type(village.next_job) ~= "number" or
			village.next_job % 1 ~= 0 or village.next_job < 1 or village.next_job > 2147483647 then
		return nil, "job limit reached"
	end
	job.id = village.next_job
	village.next_job = village.next_job + 1
	village.jobs[#village.jobs + 1] = job
	return job.id
end
function api.append_job_saved(village, job)
	local id, err = api.append_job(village, job)
	if not id then return nil, err end
	local goal_change
	if job.goal_key or job.goal_step then
		if not api._mark_goal_job_queued then
			table.remove(village.jobs, #village.jobs)
			village.next_job = id
			job.id = nil
			return nil, "goal job support is unavailable"
		end
		local marked, mark_error = api._mark_goal_job_queued(village, job)
		if marked == false then
			table.remove(village.jobs, #village.jobs)
			village.next_job = id
			job.id = nil
			return nil, mark_error
		end
		goal_change = marked
	end
	if not api._save(village) then
		for index = #village.jobs, 1, -1 do
			if village.jobs[index].id == id then
				table.remove(village.jobs, index)
				break
			end
		end
		job.id = nil
		if village.next_job == id + 1 then village.next_job = id end
		if goal_change then
			goal_change.step.status, goal_change.step.job_id =
				goal_change.status, goal_change.job_id
			job.priority = goal_change.priority
		end
		return nil, "village storage unavailable"
	end
	return id
end
-- A matching committed in-process transfer can finish without operator action;
-- original intents remain available after a crash and for conflict inspection.
function api.resolve_transfer(village_id, resident_id, actor)
	local village = load(village_id)
	local transfer = village and village.residents[resident_id] and
		village.residents[resident_id].transfer
	if not transfer then return true end
	if transfer.kind == "dropped" then
		if transfer.phase == "committed" and transfer.after == "" then
			return api.acknowledge_missing_dropped_transfer(village_id, resident_id, actor, transfer.id)
		end
		local job
		for _, candidate in ipairs(village.jobs) do
			if candidate.id == transfer.job_id then job = candidate; break end
		end
		if not job or not job.work_pos then return false end
		local objects = core.get_objects_inside_radius(job.work_pos, 2.5)
		if #objects > 64 then return false end
		for _, object in ipairs(objects) do
			if object:get_guid() == transfer.guid then
				return api.reconcile_dropped_transfer(village_id, resident_id, actor, object, true) ~= nil
			end
		end
		return false
	end
	if transfer.kind == "wield" or transfer.kind == "wield_swap" then
		return api.reconcile_wield_transfer(village_id, resident_id, actor, true) ~= nil
	end
	if transfer.kind == "meal" then
		return api.reconcile_household_meal(village_id, resident_id, actor) ~= nil
	end
	return api.reconcile_carry_transfer(village_id, resident_id, actor, true) ~= nil
end
local function expire(id)
	local entries = leases[id] or {}
	leases[id] = entries
	local now = core.get_us_time() / 1000000
	for job_id, lease in pairs(entries) do
		if lease.expires <= now then entries[job_id] = nil end
	end
	return entries, now
end
local function same_position(a, b)
	return a.x == b.x and a.y == b.y and a.z == b.z
end

-- IDs are caller-supplied stable identifiers, not transient active-object IDs.
function api.create(id, meeting, stockpile)
	local center, chest = position(meeting), position(stockpile)
	if not valid_id(id) or not center or not chest then return false, "invalid village" end
	if storage:get_string(key(id)) ~= "" then return false, "village already exists" end
	if not save({version = 1, id = id, meeting = center, stockpile = chest,
			residents = {}, jobs = {}, next_job = 1}) then
		return false, "village storage unavailable"
	end
	api._notify_village_created(id, center)
	return true
end

function api.get(id)
	local village, err = load(id)
	if not village then return nil, err end
	return copy(village)
end

-- Exact item names keep one stack from satisfying multiple group targets.
function api.set_stock_targets(id, targets)
	local village, err = load(id)
	if not village then return false, err end
	if type(targets) ~= "table" then return false, "invalid targets" end
	local checked, count = {}, 0
	for name, target in pairs(targets) do
		count = count + 1
		if count > 64 or type(name) ~= "string" or #name > 128 or
				not name:match("^[%w_-]+:[%w_-]+$") or type(target) ~= "table" then
			return false, "invalid targets"
		end
		local base = target.base == nil and 0 or target.base
		local per_resident = target.per_resident == nil and 0 or target.per_resident
		if type(base) ~= "number" or base ~= base or base % 1 ~= 0 or
				base < 0 or base > 1000000 or type(per_resident) ~= "number" or
				per_resident ~= per_resident or per_resident % 1 ~= 0 or
				per_resident < 0 or per_resident > 10000 then
			return false, "invalid targets"
		end
		checked[name] = {base = base, per_resident = per_resident}
	end
	village.stock_targets = checked
	if not save(village) then return false, "village storage unavailable" end
	return true
end

-- Define finite resource areas; actual edits still require protection checks
-- against the configured actor at the time of work.
function api.set_resource_areas(id, areas, field_expansion)
	local village, err = load(id)
	if not village then return false, err end
	if type(areas) ~= "table" or #areas > MAX_RESOURCE_AREAS then return false, "invalid areas" end
	for index in pairs(areas) do
		if type(index) ~= "number" or index % 1 ~= 0 or index < 1 or index > #areas then
			return false, "invalid areas"
		end
	end
	local result, ids = {}, {}
	for _, area in ipairs(areas) do
		if type(area) ~= "table" or not valid_id(area.id) or ids[area.id] or
				not valid_id(area.kind) or type(area.actor) ~= "string" or #area.actor > 64 then
			return false, "invalid area"
		end
		local minp, maxp = position(area.min), position(area.max)
		if not minp or not maxp then return false, "invalid area bounds" end
		local volume = 1
		for _, axis in ipairs({"x", "y", "z"}) do
			local size = maxp[axis] - minp[axis] + 1
			if size < 1 or size > 32 then return false, "invalid area bounds" end
			volume = volume * size
		end
		if volume > 4096 then return false, "area too large" end
		ids[area.id] = true
		result[#result + 1] = {id = area.id, kind = area.kind, actor = area.actor,
			min = minp, max = maxp}
	end
	local grade = village.grade_plan and village.grade_plan.area
	if grade and not ids[grade.id] then
		local minp, maxp = position(grade.min), position(grade.max)
		if type(grade.id) ~= "string" or not valid_id(grade.id) or grade.kind ~= "grade" or
				type(grade.actor) ~= "string" or grade.actor ~= village.grade_plan.actor or
				not minp or not maxp or #result >= MAX_RESOURCE_AREAS then
			return false, "invalid saved grading area"
		end
		local volume = 1
		for _, axis in ipairs({"x", "y", "z"}) do
			local size = maxp[axis] - minp[axis] + 1
			if size < 1 or size > 32 then return false, "invalid saved grading bounds" end
			volume = volume * size
		end
		if volume > 4096 then return false, "saved grading area too large" end
		result[#result + 1] = {id=grade.id,kind="grade",actor=grade.actor,min=minp,max=maxp}
	end
	if field_expansion ~= nil then
		if type(field_expansion) ~= "table" or not valid_id(field_expansion.id) or
				(village.field_expansions ~= nil and type(village.field_expansions) ~= "table") or
				not valid_id(field_expansion.parent) or
				type(field_expansion.next_sequence) ~= "number" or
				field_expansion.next_sequence % 1 ~= 0 or
				field_expansion.next_sequence < 2 or
				field_expansion.next_sequence > 2147483648 or
				type(field_expansion.cursor) ~= "number" or
				field_expansion.cursor % 1 ~= 0 or field_expansion.cursor < 0 or
				field_expansion.cursor > MAX_FIELD_EXPANSION_CURSOR then
			return false, "invalid field expansion state"
		end
		local sequence = field_expansion.next_sequence - 1
		if field_expansion.id ~= "field_ext_" .. sequence or
				not ids[field_expansion.id] then
			return false, "field expansion area is missing"
		end
		local parent
		for _, area in ipairs(result) do
			if area.id == field_expansion.parent and area.kind == "field" and
					area.actor == village.setup_actor then
				parent = area
				break
			end
		end
		local expansion_count = 0
		for _ in pairs(village.field_expansions or {}) do expansion_count = expansion_count + 1 end
		if not parent or expansion_count >= 2 or
				(village.field_expansions and village.field_expansions[field_expansion.id]) then
			return false, "field expansion authorization changed"
		end
		if field_expansion.observed_at ~= nil then
			local observed_at = field_expansion.observed_at
			if type(observed_at) ~= "number" or observed_at ~= observed_at or
					observed_at < 0 or math.abs(observed_at) == math.huge then
				return false, "invalid field expansion time"
			end
			village.food = village.food or {}
			village.food.field_low_checks = 0
			village.food.last_expansion_at = observed_at
			village.last_field_expansion = observed_at
		end
		village.next_field_expansion = field_expansion.next_sequence
		village.field_expansion_cursor = field_expansion.cursor
		village.field_expansions = village.field_expansions or {}
		village.field_expansions[field_expansion.id] = {parent = field_expansion.parent}
	end
	if api._validate_road_repair_areas then
		local valid, failure = api._validate_road_repair_areas(village, result)
		if not valid then return false, failure end
	end
	village.resource_areas = result
	if not save(village) then return false, "village storage unavailable" end
	return true
end


return {
	valid_id = valid_id,
	position = position,
	copy = copy,
	key = key,
	load = load,
	save = save,
	expire = expire,
	same_position = same_position,
}
end
