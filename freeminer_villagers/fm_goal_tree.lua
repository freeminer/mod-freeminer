-- Durable goal and step state shared by village planners.
local api = freeminer_villagers
local planners = {}
local admissions = {}
local MAX_GOALS = 512
local MAX_STEPS = 256

local function valid_key(value, limit)
	return type(value) == "string" and #value > 0 and #value <= limit and
		value:match("^[%w_:/%-%.]+$") ~= nil
end

local function serialized(value)
	local ok, result = pcall(core.serialize, value)
	if not ok or type(result) ~= "string" or #result > 32768 then return nil end
	return result
end

local function same_value(a, b, seen)
	if type(a) ~= type(b) then return false end
	if type(a) ~= "table" then return a == b end
	seen = seen or {}
	if seen[a] then return seen[a] == b end
	seen[a] = b
	for key, value in pairs(a) do
		if not same_value(value, b[key], seen) then return false end
	end
	for key in pairs(b) do
		if a[key] == nil then return false end
	end
	return true
end

local function goal_record(village, key, spec)
	if type(village) ~= "table" or type(spec) ~= "table" or
			not valid_key(key, 128) or not valid_key(spec.kind, 64) or
			type(spec.revision) ~= "number" or spec.revision % 1 ~= 0 or
			spec.revision < 1 or spec.revision > 2147483647 or
			type(spec.priority) ~= "number" or spec.priority % 1 ~= 0 or
			spec.priority < 0 or spec.priority > 100 or
			(spec.owner ~= nil and (type(spec.owner) ~= "string" or #spec.owner > 64)) or
			(spec.desired ~= nil and not serialized(spec.desired)) then
		return nil, "invalid goal specification"
	end
	village.goals = village.goals or {}
	local goal = village.goals[key]
	local desired_text = serialized({owner=spec.owner,desired=spec.desired})
	if not goal then
		local count = 0
		for _ in pairs(village.goals) do count = count + 1 end
		if count >= MAX_GOALS then return nil, "goal limit reached" end
		goal = {key=key, kind=spec.kind, revision=spec.revision,
			priority=spec.priority, owner=spec.owner, desired=api._copy(spec.desired),
			phase=spec.phase or "planned", steps={}}
		village.goals[key] = goal
	elseif goal.kind ~= spec.kind then
		return nil, "goal kind cannot change"
	else
	if goal.revision == spec.revision and not same_value(
			{owner=goal.owner,desired=goal.desired},
			{owner=spec.owner,desired=spec.desired}) then
			return nil, "goal changes require a new revision"
		end
		if goal.revision ~= spec.revision then
			for _, job in ipairs(village.jobs or {}) do
				if job.goal_key == key then
					return nil, "goal revision has queued work"
				end
			end
		end
		goal.priority, goal.owner, goal.desired = spec.priority, spec.owner,
			api._copy(spec.desired)
		if goal.revision ~= spec.revision then
			goal.revision = spec.revision
			goal.steps = {}
			goal.phase = spec.phase or "planned"
			goal.blocker = nil
		end
	end
	return goal
end

function api.register_goal_planner(kind, handler)
	if not valid_key(kind, 64) or type(handler) ~= "function" or planners[kind] then
		return false
	end
	planners[kind] = handler
	return true
end

function api.register_goal_admission(kind, handler)
	if not valid_key(kind, 64) or type(handler) ~= "function" or admissions[kind] then
		return false
	end
	admissions[kind] = handler
	return true
end

function api.upsert_goal(village_id, key, spec)
	local village = api._load(village_id)
	if not village then return nil, "unknown village" end
	local goal, err = goal_record(village, key, spec)
	if not goal then return nil, err end
	if not api._save(village) then return nil, "could not save goal" end
	return api._copy(goal)
end

local function valid_plan(steps)
	if type(steps) ~= "table" or #steps > MAX_STEPS then
		return nil, "invalid goal steps"
	end
	local by_key = {}
	for _, step in ipairs(steps) do
		if type(step) ~= "table" or not valid_key(step.key, 96) or by_key[step.key] or
				type(step.action) ~= "table" or not valid_key(step.action.kind, 64) or
				not api._position(step.action.target) or
				not serialized(step.action) or
				(step.revision ~= nil and (type(step.revision) ~= "number" or
					step.revision % 1 ~= 0 or step.revision < 1)) or
				(step.depends_on ~= nil and type(step.depends_on) ~= "table") or
				(step.complete ~= nil and type(step.complete) ~= "boolean") or
				(step.invalid ~= nil and type(step.invalid) ~= "boolean") or
				(step.complete == true and (type(step.receipt) ~= "table" or
					step.receipt.verified ~= true)) then
			return nil, "invalid goal step"
		end
		by_key[step.key] = step
	end
	for _, step in ipairs(steps) do
		local seen = {}
		for _, dependency in ipairs(step.depends_on or {}) do
			if not valid_key(dependency, 96) or not by_key[dependency] or
					dependency == step.key or seen[dependency] then
				return nil, "invalid goal dependency"
			end
			seen[dependency] = true
		end
	end
	local state = {}
	local function visit(key)
		if state[key] == 1 then return false end
		if state[key] == 2 then return true end
		state[key] = 1
		for _, dependency in ipairs(by_key[key].depends_on or {}) do
			if not visit(dependency) then return false end
		end
		state[key] = 2
		return true
	end
	for key in pairs(by_key) do
		if not visit(key) then return nil, "goal dependency cycle" end
	end
	return by_key
end

function api.reconcile_goal(village_id, key, budget)
	local village = api._load(village_id)
	local goal = village and village.goals and village.goals[key]
	local planner = goal and planners[goal.kind]
	if not goal or not planner then return nil, "goal planner unavailable" end
	budget = math.max(1, math.min(MAX_STEPS, math.floor(tonumber(budget) or 8)))
	local ok, plan, err = pcall(planner, api._copy(village), api._copy(goal), budget)
	if not ok then return nil, tostring(plan) end
	if type(plan) ~= "table" then return nil, err or "planner returned no plan" end
	local by_key, plan_error = valid_plan(plan.steps)
	if not by_key then return nil, plan_error end
	if #plan.steps > budget then return nil, "goal plan exceeds reconciliation budget" end
	local next_steps, old_steps = {}, goal.steps or {}
	for _, definition in ipairs(plan.steps) do
		local previous = old_steps[definition.key]
		local definition_text = serialized({action=definition.action,
			depends_on=definition.depends_on or {}, revision=definition.revision or goal.revision})
		local same = previous and previous.definition == definition_text
		local verified = definition.complete == true
		local status = same and previous.status or "planned"
		local receipt = same and api._copy(previous.receipt) or nil
		if definition.invalid == true then
			status, receipt = "planned", nil
		elseif verified then
			status, receipt = "complete", api._copy(definition.receipt)
		end
		local step = {key=definition.key, revision=definition.revision or goal.revision,
			definition=definition_text, action=api._copy(definition.action),
			depends_on=api._copy(definition.depends_on or {}),
			status=status,
			job_id=status == "queued" and same and previous.job_id or nil,
			receipt=receipt,
			blocker=definition.blocker}
		if step.job_id and step.status == "queued" then
			local found = false
			for _, job in ipairs(village.jobs or {}) do
				if job.id == step.job_id and job.goal_key == key and
						job.goal_step == step.key then found = true; break end
			end
			if not found then step.status, step.job_id = "planned", nil end
		end
		next_steps[step.key] = step
	end
	goal.steps = next_steps
	goal.phase = type(plan.phase) == "string" and plan.phase or goal.phase
	goal.blocker = type(plan.blocker) == "string" and plan.blocker or nil
	goal.updated_at = core.get_gametime and core.get_gametime() or 0
	if plan.complete == true then
		for _, step in pairs(goal.steps) do
			if step.status ~= "complete" then return nil, "planner completed a goal with pending steps" end
		end
		goal.phase, goal.blocker = "complete", nil
	end
	if not api._save(village) then return nil, "could not save reconciled goal" end
	return api._copy(goal)
end

function api.admit_goal_jobs(village_id, key, budget)
	local village = api._load(village_id)
	local goal = village and village.goals and village.goals[key]
	if not goal then return nil, "unknown goal" end
	budget = math.max(1, math.min(32, math.floor(tonumber(budget) or 4)))
	local admitted = 0
	local ordered = {}
	for step_key in pairs(goal.steps or {}) do ordered[#ordered + 1] = step_key end
	table.sort(ordered)
	for _, step_key in ipairs(ordered) do
		local step = goal.steps[step_key]
		if admitted >= budget then break end
		if step.status == "queued" and step.job_id then
			local exists = false
			for _, job in ipairs(village.jobs or {}) do
				if job.id == step.job_id then exists = true; break end
			end
			if not exists then step.status, step.job_id = "planned", nil end
		end
		if step.status == "planned" then
			local dependency_ids, ready = {}, true
			for _, dependency_key in ipairs(step.depends_on or {}) do
				local dependency = goal.steps[dependency_key]
				if not dependency then ready = false; break end
				if dependency.status == "queued" and dependency.job_id then
					dependency_ids[#dependency_ids + 1] = dependency.job_id
				elseif dependency.status ~= "complete" then
					ready = false; break
				end
			end
			if ready then
				local job = api._copy(step.action)
				job.goal_key, job.goal_step = key, step.key
				job.goal_revision, job.goal_step_revision = goal.revision, step.revision
				local dependencies, seen = {}, {}
				for _, dependency_id in ipairs(job.depends_on or {}) do
					if type(dependency_id) == "number" and not seen[dependency_id] then
						dependencies[#dependencies + 1] = dependency_id
						seen[dependency_id] = true
					end
				end
				for _, dependency_id in ipairs(dependency_ids) do
					if not seen[dependency_id] then
						dependencies[#dependencies + 1] = dependency_id
						seen[dependency_id] = true
					end
				end
				if #dependencies > 0 then job.depends_on = dependencies end
				local old_next, old_status, old_job = village.next_job, step.status, step.job_id
				local id, append_error = api.append_job(village, job)
				if not id then return nil, append_error end
				step.status, step.job_id = "queued", id
				if not api._save(village) then
					table.remove(village.jobs, #village.jobs)
					village.next_job = old_next
					step.status, step.job_id = old_status, old_job
					return nil, "could not save admitted goal job"
				end
				admitted = admitted + 1
				village = api._load(village_id)
				goal = village and village.goals and village.goals[key]
				if not goal then return nil, "goal disappeared after admission" end
			end
		end
	end
	return admitted
end

function api.reconcile_goals(village_id, budget)
	local village = api._load(village_id)
	if not village then return nil, "unknown village" end
	local keys = {}
	for key in pairs(village.goals or {}) do keys[#keys + 1] = key end
	table.sort(keys)
	local remaining = math.max(1, math.min(MAX_STEPS, math.floor(tonumber(budget) or 8)))
	local total, processed = 0, 0
	for _, key in ipairs(keys) do
		if processed >= remaining then break end
		local current = api._load(village_id)
		local goal = current and current.goals and current.goals[key]
		if goal and planners[goal.kind] then
			processed = processed + 1
			local reconciled = api.reconcile_goal(village_id, key, remaining)
			if reconciled then
				local admitted
				if admissions[goal.kind] then
					admitted = admissions[goal.kind](village_id,key,math.min(4,remaining))
				else
					admitted = api.admit_goal_jobs(village_id,key,math.min(4,remaining))
				end
				if type(admitted) == "number" then total = total + admitted end
			end
		end
	end
	return total
end

function api.explain_goal(village_id, key)
	local village = api._load(village_id)
	local goal = village and village.goals and village.goals[key]
	if not goal then return nil, "unknown goal" end
	local result = {key=goal.key,kind=goal.kind,revision=goal.revision,
		priority=goal.priority,phase=goal.phase,blocker=goal.blocker,owner=goal.owner,
		desired=api._copy(goal.desired),steps={}}
	for _, step in pairs(goal.steps or {}) do
		result.steps[#result.steps + 1] = {key=step.key,status=step.status,
			job_id=step.job_id,depends_on=api._copy(step.depends_on),
			blocker=step.blocker,receipt=api._copy(step.receipt)}
	end
	table.sort(result.steps, function(a,b) return a.key < b.key end)
	return result
end

function api.record_goal_result(village_id, key, step_key, revision, receipt)
	local village = api._load(village_id)
	local goal = village and village.goals and village.goals[key]
	local step = goal and goal.steps and goal.steps[step_key]
	if not step or goal.revision ~= revision or step.revision ~= revision or
			not serialized(receipt) then
		return false, "goal result is stale or unverified"
	end
	for _, dependency_key in ipairs(step.depends_on or {}) do
		local dependency = goal.steps[dependency_key]
		if not dependency or dependency.status ~= "complete" then
			return false, "goal prerequisites are not complete"
		end
	end
	if step.job_id then
		for _, job in ipairs(village.jobs or {}) do
			if job.id == step.job_id then return false, "goal job is still pending" end
		end
	end
	local previous = {status=step.status,job_id=step.job_id,receipt=step.receipt,
		phase=goal.phase,blocker=goal.blocker}
	step.status, step.job_id, step.receipt = "complete", nil, api._copy(receipt)
	local complete = true
	for _, candidate in pairs(goal.steps) do
		if candidate.status ~= "complete" then complete = false; break end
	end
	if complete then goal.phase, goal.blocker = "complete", nil end
	if not api._save(village) then
		step.status, step.job_id, step.receipt = previous.status, previous.job_id,
			previous.receipt
		goal.phase, goal.blocker = previous.phase, previous.blocker
		return false, "could not save goal result"
	end
	return true
end

function api._apply_goal_job_result(village, job)
	if not job.goal_key or not job.goal_step or type(job.goal_receipt) ~= "table" or
			job.goal_receipt.verified ~= true then return nil end
	local goal = village.goals and village.goals[job.goal_key]
	local step = goal and goal.steps and goal.steps[job.goal_step]
	if not step or goal.revision ~= job.goal_revision or
			step.revision ~= job.goal_step_revision or step.job_id ~= job.id then
		return nil
	end
	local previous = {goal=goal,step=step,status=step.status,job_id=step.job_id,
		receipt=step.receipt,phase=goal.phase,blocker=goal.blocker}
	step.status, step.job_id = "complete", nil
	step.receipt = api._copy(job.goal_receipt or {job_id=job.id,kind=job.kind,
		item=job.item,output=job.output,work_pos=job.work_pos or job.target})
	local complete = true
	for _, candidate in pairs(goal.steps) do
		if candidate.status ~= "complete" then complete = false; break end
	end
	if complete then goal.phase, goal.blocker = "complete", nil end
	return previous
end

function api._mark_goal_job_queued(village, job)
	if not job.goal_key and not job.goal_step then return nil end
	local goal = village.goals and village.goals[job.goal_key]
	local step = goal and goal.steps and goal.steps[job.goal_step]
	if not step or goal.revision ~= job.goal_revision or
			step.revision ~= job.goal_step_revision or step.status ~= "planned" then
		return false, "goal step is unavailable"
	end
	local previous = {goal=goal,step=step,status=step.status,job_id=step.job_id}
	step.status, step.job_id = "queued", job.id
	return previous
end

function api._restore_goal_job_result(change)
	if not change then return end
	change.step.status, change.step.job_id = change.status, change.job_id
	change.step.receipt, change.goal.phase = change.receipt, change.phase
	change.goal.blocker = change.blocker
end

-- Convert a construction template into a persistent, inspectable chain. The
-- existing project cursor remains the executor; this tree records each
-- verified placement and its support-order prerequisite.
function api.ensure_build_project_goal(village, project, template, active_step)
	if type(village) ~= "table" or type(project) ~= "table" or
			type(template) ~= "table" or type(template.steps) ~= "table" then
		return nil, "invalid build project goal"
	end
	local key = "project:" .. tostring(project.id) .. ":" ..
		(project.repair and ("repair:" .. tostring(village.next_job or 1)) or "build")
	local spec = {kind="build_project",revision=project.template_version or 1,
		priority=95,owner=project.actor,desired={project=project.id,
			template=project.template,origin=api._copy(project.origin)}}
	local goal, err = goal_record(village, key, spec)
	if not goal then return nil, err end
	local indices = project.repair and {active_step} or nil
	if not indices then
		indices = {}
		for index = 1, #template.steps do indices[#indices + 1] = index end
	end
	local steps, previous = {}, nil
	for _, index in ipairs(indices) do
		local step = template.steps[index]
		if step then
			local step_key = tostring(index)
			local dependencies = previous and {previous} or {}
			local action = {kind="build",project=project.id,step=index,item=step.item,
				node=api._copy(step.node),pos=api._copy(step.pos),
				support=api._copy(step.support)}
			local old = goal.steps and goal.steps[step_key]
			local same = old and old.revision == spec.revision and
				serialized(old.action) == serialized(action)
			local old_job_exists = false
			if same and old.status == "queued" and old.job_id then
				for _, job in ipairs(village.jobs or {}) do
					if job.id == old.job_id then old_job_exists = true; break end
				end
			end
			steps[step_key] = {key=step_key,revision=spec.revision,
				status=same and (old.status ~= "queued" or old_job_exists) and
					old.status or "planned",
				job_id=same and old_job_exists and old.job_id or nil,
				receipt=same and api._copy(old.receipt) or nil,
				depends_on=dependencies,action=action}
			previous = step_key
		end
	end
	goal.steps = steps
	goal.phase = project.complete and "complete" or "construction"
	return key
end

function api.attach_build_job_goal(village, job)
	if type(village) ~= "table" or type(job) ~= "table" or
			type(job.step) ~= "number" then return false, "invalid legacy build job" end
	if job.goal_key and job.goal_step then return true end
	local project = village.projects and
		(village.projects[job.project] or village.projects[tostring(job.project)])
	local template = project and api._project_template(project)
	local key = project and api.ensure_build_project_goal(village, project,
		template, job.step)
	local goal = key and village.goals and village.goals[key]
	local step_key = tostring(job.step)
	local step = goal and goal.steps and goal.steps[step_key]
	if not step then return false, "build step is absent from its goal" end
	local old = {key=job.goal_key,step=job.goal_step,revision=job.goal_revision,
		step_revision=job.goal_step_revision}
	job.goal_key, job.goal_step = key, step_key
	job.goal_revision, job.goal_step_revision = goal.revision, step.revision
	local marked, err = api._mark_goal_job_queued(village, job)
	if marked == false then
		job.goal_key, job.goal_step, job.goal_revision, job.goal_step_revision =
			old.key, old.step, old.revision, old.step_revision
		return false, err
	end
	if not api._save(village) then
		step.status, step.job_id = marked.status, marked.job_id
		job.goal_key, job.goal_step, job.goal_revision, job.goal_step_revision =
			old.key, old.step, old.revision, old.step_revision
		return false, "could not save legacy build goal"
	end
	return true
end
