-- Choose a resident preference from current work, with staffing quotas as fallback.
local api = freeminer_villagers

local ROLE_ORDER = {"farmer", "lumberjack", "guard", "builder", "miner", "gatherer"}

local function role_targets(population)
	return {
		farmer = math.max(1, math.ceil(population / 6)),
		lumberjack = math.max(1, math.ceil(population / 8)),
		guard = math.max(1, math.ceil(population / 8)),
	}
end

local function quota_role(counts, targets)
	for _, role in ipairs({"farmer", "lumberjack", "guard"}) do
		if (counts[role] or 0) < targets[role] then return role end
	end
	return "gatherer"
end

local function job_priority(job)
	local priority = 0
	for _, field in ipairs({"inherited_priority", "effective_priority", "priority"}) do
		local value = job[field]
		if type(value) == "number" and value == value and value > priority then
			priority = value
		end
	end
	return math.min(100000, priority)
end

function api.select_resident_role(village, next_population, food)
	if type(core.native_village_select_resident_role) == "function" then
		local role = core.native_village_select_resident_role(village,
			next_population, food)
		if type(role) == "string" then return role end
	end
	local counts, demands, jobs = {}, {}, {}
	for _, resident in pairs(village.residents or {}) do
		local role = resident.role
		if type(role) == "string" then counts[role] = (counts[role] or 0) + 1 end
	end
	for _, job in ipairs(village.jobs or {}) do
		if type(job) == "table" and type(job.role) == "string" and
				job.role:match("^[%w_-]+$") and #job.role <= 64 then
			local priority = job_priority(job)
			demands[job.role] = math.max(demands[job.role] or 0, priority)
			jobs[job.role] = (jobs[job.role] or 0) + 1
		end
	end
	if village.alarm then demands.guard = 100000 end
	if type(food) == "table" and food.reliable and
			type(food.meals) == "number" and food.meals < next_population * 4 then
		demands.farmer = math.max(demands.farmer or 0, 100)
	end

	local targets = role_targets(next_population)
	if type(core.native_village_select_role) == "function" then
		local roles = {}
		for index, role in ipairs(ROLE_ORDER) do
			roles[index] = {
				role = role, current = counts[role] or 0,
				target = targets[role] or 0,
				demand = demands[role] or 0, jobs = jobs[role] or 0,
			}
		end
		local ok, decision = pcall(core.native_village_select_role, {
			population = next_population, threat = village.alarm ~= nil,
			fallback = "gatherer", roles = roles,
		})
		if ok and type(decision) == "table" and
				type(decision.role) == "string" then
			for _, role in ipairs(ROLE_ORDER) do
				if decision.role == role then return role end
			end
		end
	end
	return quota_role(counts, targets)
end
