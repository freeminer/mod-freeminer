-- A prerequisite is a durable job owned by the same village as its parent.
local api = freeminer_villagers

local function item_name(value)
	if type(value) ~= "string" then return "" end
	return value:match("^([%w_-]+:[%w_-]+)") or ""
end

local function known_mismatched_material_dependency(parent, child)
	if parent.kind ~= "build" or child.kind ~= "process" then return false end
	local required = item_name(parent.item)
	local produced = item_name(child.output)
	return required ~= "" and produced ~= required
end

function api.job_dependencies_satisfied(job)
	if job.depends_on == nil then return true end
	return type(job.depends_on) == "table" and next(job.depends_on) == nil
end

local function world_time()
	if type(core.get_gametime) ~= "function" then return nil end
	local ok, value = pcall(core.get_gametime)
	if not ok or type(value) ~= "number" or value ~= value or
			value == math.huge or value == -math.huge or value < 0 then return nil end
	return value
end

function api.job_dependency_retry_ready(job, monotonic_now)
	local retry_at = type(job) == "table" and job.dependency_retry_at
	if type(retry_at) ~= "number" then return true end
	if job.dependency_retry_clock == "world" then
		local now = world_time()
		return now ~= nil and now >= retry_at
	end
	-- Legacy records stored monotonic uptime. If the machine rebooted, these
	-- future timestamps may be years away from the reset clock; let the linked
	-- prerequisite retry instead of freezing its parent chain.
	local now = world_time()
	if now and retry_at > now + 300 then return true end
	return type(monotonic_now) == "number" and monotonic_now >= retry_at
end

-- Jobs can be removed by an administrator or by older planner code without
-- completing them. Older planners could also connect unrelated build and
-- processing jobs. Remove those dead edges; handlers still verify real inputs.
function api.repair_job_dependencies(village)
	if type(village) ~= "table" or type(village.jobs) ~= "table" then
		return nil, "invalid village job queue"
	end
	local live, jobs, replacements, changed = {}, {}, {}, false
	local native_repairs
	if type(core.native_mob_repair_job_dependencies) == "function" then
		local ok, result = pcall(core.native_mob_repair_job_dependencies, village.jobs)
		if ok and type(result) == "table" and #result == #village.jobs then
			local valid = true
			for index, job in ipairs(village.jobs) do
				local repair = result[index]
				if type(job) ~= "table" or type(repair) ~= "table" or
						repair.id ~= job.id or type(repair.changed) ~= "boolean" or
						type(repair.depends_on) ~= "table" then
					valid = false
					break
				end
				for _, dependency in ipairs(repair.depends_on) do
					if type(dependency) ~= "number" or dependency % 1 ~= 0 then
						valid = false
						break
					end
				end
				if not valid then break end
			end
			if valid then native_repairs = result end
		end
	end
	for _, job in ipairs(village.jobs) do
		if type(job) == "table" and type(job.id) == "number" and
				job.id % 1 == 0 then
			live[job.id] = true
			jobs[job.id] = job
		end
	end
	local cyclic_edges = {}
	if not native_repairs then
		local state = {}
		local function visit(job)
			state[job.id] = 1
			if type(job.depends_on) == "table" then
				for index, child_id in pairs(job.depends_on) do
					if type(index) == "number" and index % 1 == 0 and index >= 1 and
							type(child_id) == "number" and child_id % 1 == 0 then
						if state[child_id] == 1 then
							cyclic_edges[job] = cyclic_edges[job] or {}
							cyclic_edges[job][child_id] = true
						elseif state[child_id] == nil and jobs[child_id] then
							visit(jobs[child_id])
						end
					end
				end
			end
			state[job.id] = 2
		end
		for _, job in pairs(jobs) do
			if state[job.id] == nil then visit(job) end
		end
	end
	for job_index, job in ipairs(village.jobs) do
		if type(job) == "table" and job.depends_on ~= nil then
			local clean = native_repairs and native_repairs[job_index].depends_on or {}
			local seen, malformed = {}, type(job.depends_on) ~= "table"
			if native_repairs then
				malformed = native_repairs[job_index].changed
			elseif type(job.depends_on) == "table" then
				clean = {}
				local ordered = {}
				for index, id in pairs(job.depends_on) do
					if type(index) ~= "number" or index % 1 ~= 0 or index < 1 or
							type(id) ~= "number" or id % 1 ~= 0 then
						malformed = true
					else
						ordered[#ordered + 1] = {index=index, id=id}
					end
				end
				table.sort(ordered, function(a, b) return a.index < b.index end)
				for index, entry in ipairs(ordered) do
					if entry.index ~= index then malformed = true end
				end
				for _, entry in ipairs(ordered) do
					local id = entry.id
					if type(id) == "number" and id % 1 == 0 and id ~= job.id and
							live[id] and not seen[id] and
							not known_mismatched_material_dependency(job, jobs[id]) and
							not (cyclic_edges[job] and cyclic_edges[job][id]) then
						clean[#clean + 1] = id
						seen[id] = true
					else
						malformed = true
					end
				end
			end
			if malformed or #clean ~= #job.depends_on then
				replacements[#replacements + 1] = {job=job, depends_on=clean}
				changed = true
			end
		end
		if type(job) == "table" and job.dependency_retry_at ~= nil and
				job.dependency_retry_clock == nil then
			local now = world_time()
			if now and type(job.dependency_retry_at) == "number" and
					job.dependency_retry_at > now + 300 then
				replacements[#replacements + 1] = {job=job,
					depends_on=job.depends_on, clear_retry=true}
				changed = true
			end
		end
	end
	if not changed then return true, false end
	for _, replacement in ipairs(replacements) do
		replacement.previous = replacement.job.depends_on
		if replacement.clear_retry then
			replacement.previous_retry = replacement.job.dependency_retry_at
			replacement.job.dependency_retry_at = nil
		else
			replacement.job.depends_on = replacement.depends_on
		end
	end
	if not api._save(village) then
		for _, replacement in ipairs(replacements) do
			if replacement.clear_retry then
				replacement.job.dependency_retry_at = replacement.previous_retry
			else
				replacement.job.depends_on = replacement.previous
			end
		end
		return nil, "could not save repaired job dependencies"
	end
	return true, true
end

-- Insert a new child and link it to its parent in one village save. Reuse the
-- exact matching water-cleanup request when one is already queued.
function api.add_job_prerequisite(village_id, parent_id, child, parent_resident)
	local village = api._load(village_id)
	if not village or type(child) ~= "table" or child.id ~= nil or
			type(child.kind) ~= "string" or not api._valid_id(child.kind) or
			not api._position(child.target, true) or type(child.priority) ~= "number" or
			child.priority % 1 ~= 0 or child.priority < 0 or child.priority > 100 or
			child.depends_on ~= nil then return nil, "invalid prerequisite" end
	if parent_resident ~= nil and
			(type(parent_resident) ~= "string" or not village.residents[parent_resident]) then
		return nil,"invalid prerequisite resident"
	end
	if child.kind == "clear_water" then
		for _, candidate in ipairs(village.jobs) do
			local expected, other = child.expected, candidate.expected
			if candidate.kind == child.kind and candidate.id ~= parent_id and
					candidate.tool_item == child.tool_item and
					candidate.target and child.target and
					candidate.target.x == child.target.x and
					candidate.target.y == child.target.y and
					candidate.target.z == child.target.z and
					(candidate.work_pos == nil) == (child.work_pos == nil) and
					(not child.work_pos or
					candidate.work_pos.x == child.work_pos.x and
					candidate.work_pos.y == child.work_pos.y and
					candidate.work_pos.z == child.work_pos.z) and
					(expected == nil) == (other == nil) and
					(not expected or expected.name == other.name and
					(expected.param2 or 0) == (other.param2 or 0)) then
				local linked, link_error = api.link_existing_job_prerequisite(
					village_id, parent_id, candidate.id)
				if linked then return candidate.id end
				return nil, link_error or "could not link existing cleanup"
			end
		end
	end
	local parent
	for _, job in ipairs(village.jobs) do
		if job.id == parent_id then parent = job; break end
	end
	if not parent or (parent.depends_on ~= nil and type(parent.depends_on) ~= "table") then
		return nil, "parent job unavailable"
	end
	if parent_resident and parent.resident and parent.resident~=parent_resident then
		return nil,"parent assigned to another resident"
	end
	local old_dependencies = api._copy(parent.depends_on)
	local old_resident = parent.resident
	local id, err = api.append_job(village, api._copy(child))
	if not id then return nil, err end
	if type(core) == "table" and
			type(core.native_mob_job_dependency_link_allowed) == "function" then
		local ok, allowed = pcall(core.native_mob_job_dependency_link_allowed,
			village.jobs, parent_id, id)
		if not ok or allowed ~= true then
			table.remove(village.jobs)
			village.next_job = id
			return nil, "native dependency graph rejected link"
		end
	end
	parent.depends_on = parent.depends_on or {}
	parent.depends_on[#parent.depends_on + 1] = id
	if parent_resident then parent.resident=parent_resident end
	if not api._save(village) then
		table.remove(village.jobs)
		village.next_job = id
		parent.depends_on = old_dependencies
		parent.resident = old_resident
		return nil, "could not save prerequisite"
	end
	return id
end

-- Only successful completion removes a dependency. A missing or cancelled
-- prerequisite therefore cannot accidentally make its parent runnable.
function api.resolve_completed_prerequisite(village, completed_id)
	local changes = {}
	for _, job in ipairs(village.jobs) do
		if type(job.depends_on) == "table" then
			for index = #job.depends_on, 1, -1 do
				if job.depends_on[index] == completed_id then
					changes[#changes + 1] = {job=job, previous=api._copy(job.depends_on)}
					table.remove(job.depends_on, index)
					break
				end
			end
		end
	end
	return changes
end

function api.restore_prerequisite_changes(changes)
	for _, change in ipairs(changes) do change.job.depends_on = change.previous end
end

-- Retire a prerequisite whose observed precondition no longer exists. The
-- caller must first return any carried resources and release its lease.
function api.retire_job_prerequisite(village_id, job_id, kind)
	local village=api._load(village_id)
	if not village then return false end
	for index, job in ipairs(village.jobs) do
		if job.id==job_id and job.kind==kind then
			local changes=api.resolve_completed_prerequisite(village,job_id)
			table.remove(village.jobs,index)
			if api._save(village) then return true end
			table.insert(village.jobs,index,job)
			api.restore_prerequisite_changes(changes)
			return false
		end
	end
	return false
end

-- Link work that is already queued. This is used by supply planners to expose
-- the actual critical path instead of duplicating a producer for every parent.
function api.link_existing_job_prerequisite(village_id, parent_id, child_id)
	local village = api._load(village_id)
	if not village or parent_id == child_id then return false, "invalid prerequisite" end
	local jobs, parent, child = {}, nil, nil
	for _, job in ipairs(village.jobs or {}) do
		if type(job.id) ~= "number" or jobs[job.id] then
			return false, "invalid dependency graph"
		end
		jobs[job.id] = job
		if job.id == parent_id then parent = job end
		if job.id == child_id then child = job end
	end
	if not parent or not child or
			(parent.depends_on ~= nil and type(parent.depends_on) ~= "table") or
			(child.depends_on ~= nil and type(child.depends_on) ~= "table") then
		return false, "parent or prerequisite unavailable"
	end
	local old_dependencies = api._copy(parent.depends_on)
	local dependencies = parent.depends_on or {}
	for _, id in ipairs(dependencies) do if id == child_id then return true end end
	if type(core) == "table" and
			type(core.native_mob_job_dependency_link_allowed) == "function" then
		local ok, allowed = pcall(core.native_mob_job_dependency_link_allowed,
			village.jobs, parent_id, child_id)
		if not ok or allowed ~= true then
			return false, "native dependency graph rejected link"
		end
	else
		if #dependencies >= 16 then return false, "prerequisite limit reached" end
		-- Walk from the child toward its parents. Reaching the new parent would
		-- create a cycle and leave the whole chain unclaimable.
		local pending, seen = {child_id}, {}
		while #pending > 0 do
			local id = table.remove(pending)
			if id == parent_id then return false, "prerequisite cycle" end
			if not seen[id] then
				seen[id] = true
				local job = jobs[id]
				for _, next_id in ipairs(type(job and job.depends_on) == "table" and
						job.depends_on or {}) do
					pending[#pending + 1] = next_id
				end
			end
		end
	end
	parent.depends_on = dependencies
	parent.depends_on[#parent.depends_on + 1] = child_id
	if not api._save(village) then
		parent.depends_on = old_dependencies
		return false, "could not save prerequisite"
	end
	return true
end

function api.unlink_existing_job_prerequisite(village_id, parent_id, child_id)
	local village = api._load(village_id)
	if not village then return false, "unknown village" end
	for _, job in ipairs(village.jobs or {}) do
		if job.id == parent_id then
			if job.depends_on == nil then return true end
			if type(job.depends_on) ~= "table" then return false, "invalid dependency list" end
			local previous = api._copy(job.depends_on)
			local changed = false
			for index = #job.depends_on, 1, -1 do
				if job.depends_on[index] == child_id then
					table.remove(job.depends_on, index)
					changed = true
				end
			end
			if not changed then return true end
			if api._save(village) then return true end
			job.depends_on = previous
			return false, "could not save prerequisite removal"
		end
	end
	return false, "parent job unavailable"
end

-- Urgency travels from each blocked parent down to the leaves that can run.
-- Invalid references and cycles are bounded and cannot recurse forever.
function api.inherited_job_priorities(village)
	if type(core.native_mob_inherited_job_priorities) == "function" then
		local ok, result = pcall(core.native_mob_inherited_job_priorities, village)
		if ok and type(result) == "table" then return result end
	end
	local jobs, parents = {}, {}
	for _, job in ipairs(village.jobs or {}) do
		if type(job.id) == "number" and jobs[job.id] == nil then jobs[job.id] = job end
	end
	for id, job in pairs(jobs) do
		parents[id] = parents[id] or {}
		for _, child_id in ipairs(type(job.depends_on) == "table" and
				job.depends_on or {}) do
			if jobs[child_id] then
				parents[child_id] = parents[child_id] or {}
				parents[child_id][job] = true
			end
		end
	end
	local memo = {}
	local function priority(job, visiting)
		if memo[job.id] then return memo[job.id] end
		local own = type(job.priority) == "number" and job.priority or 0
		if job.kind == "build" then
			local project = village.projects and
				(village.projects[job.project] or village.projects[tostring(job.project)])
			local template = project and project.template
			if type(template) == "string" and
					(template:match("^starter_house") or template:match("^starter_room")) then
				own = math.max(own, 95)
			end
		end
		if visiting[job.id] then return own end
		visiting[job.id] = true
		local result = own
		for parent in pairs(parents[job.id] or {}) do
			result = math.max(result, priority(parent, visiting) + 1)
		end
		visiting[job.id] = nil
		result = math.min(100, result)
		memo[job.id] = result
		return result
	end
	local result = {}
	for id, job in pairs(jobs) do result[id] = priority(job, {}) end
	return result
end

-- Give a failed prerequisite two delayed retries so the owning planner can
-- repair transient problems. A third failed cycle lets its caller retire the
-- job and unlink it from parents instead of freezing the whole dependency tree.
function api.defer_failed_prerequisite(village, job, seconds)
	for _, parent in ipairs(village.jobs or {}) do
		for _, child_id in ipairs(type(parent.depends_on) == "table" and
				parent.depends_on or {}) do
			if child_id == job.id then
				local failures = math.min(3, (job.dependency_failure_count or 0) + 1)
				if failures >= 3 then return false, "retire" end
				local previous_count, previous_retry, previous_clock =
					job.failure_count, job.dependency_retry_at, job.dependency_retry_clock
				local previous_dependency_failures = job.dependency_failure_count
				job.failure_count = 0
				job.dependency_failure_count = failures
				local delay = math.max(15, math.min(300, tonumber(seconds) or 120))
				local now = world_time()
				if now then
					job.dependency_retry_at = now + delay
					job.dependency_retry_clock = "world"
				else
					job.dependency_retry_at = core.get_us_time() / 1000000 + delay
					job.dependency_retry_clock = nil
				end
				if api._save(village) then return true end
				job.failure_count, job.dependency_retry_at, job.dependency_retry_clock =
					previous_count, previous_retry, previous_clock
				job.dependency_failure_count = previous_dependency_failures
				return true, "could not save prerequisite retry"
			end
		end
	end
	return false
end
