freeminer_villagers = {}
core = {}
local api = freeminer_villagers
local save_ok = true
local log_lines = {}
core.log = function(_, message) log_lines[#log_lines + 1] = message end
local village = {next_job=1,jobs={},goals={bootstrap={
	revision=1,priority=85,
	steps={
		foundation={key="foundation",revision=1,status="planned",depends_on={},
			action={kind="build",priority=20,target={x=0,y=1,z=0}}},
		wall={key="wall",revision=1,status="planned",depends_on={"foundation"},
			action={kind="build",target={x=1,y=1,z=0}}},
		field={key="field",revision=1,status="planned",depends_on={},
			action={kind="plant_wheat",target={x=2,y=1,z=0}}},
	},
}}}

local function copy(value)
	if type(value) ~= "table" then return value end
	local result = {}
	for key, child in pairs(value) do result[key] = copy(child) end
	return result
end

api._copy = copy
api._position = function(value)
	return type(value) == "table" and type(value.x) == "number" and
		type(value.y) == "number" and type(value.z) == "number" and value or nil
end
api._load = function(id) assert(id == "village"); return village end
api._save = function() return save_ok end
api.append_job = function(current, job)
	local id = current.next_job
	current.next_job = id + 1
	job.id = id
	current.jobs[#current.jobs + 1] = job
	return id
end

dofile("mods/freeminer/freeminer_villagers/fm_goal_tree.lua")
local admitted = api.admit_goal_jobs("village", "bootstrap", 3)
assert(admitted == 3, "admission result should count jobs once")
assert(#village.jobs == 3, "all three ready goal steps should be queued")
assert(village.jobs[3].depends_on[1] == village.jobs[2].id,
	"dependent step should wait on its prerequisite job")
assert(village.jobs[1].priority==85 and village.jobs[2].priority==85 and
	village.jobs[3].priority==85,
	"goal urgency should flow to every admitted dependency step")
assert(village.goals.bootstrap.steps.field.status == "queued",
	"independent field work should also enter the admitted batch")

local fan_in_steps, fan_in_jobs, fan_in_keys = {}, {}, {}
for index = 1, 17 do
	local step_key = string.format("source_%02d", index)
	local job_id = 100 + index
	fan_in_keys[#fan_in_keys + 1] = step_key
	fan_in_steps[step_key] = {key=step_key,revision=1,status="queued",job_id=job_id,
		depends_on={},action={kind="gather",target={x=index,y=1,z=0}}}
	fan_in_jobs[#fan_in_jobs + 1] = {id=job_id,kind="gather"}
end
fan_in_steps.consumer = {key="consumer",revision=1,status="planned",
	depends_on=fan_in_keys,action={kind="build",target={x=20,y=1,z=0}}}
village.goals.fan_in = {key="fan_in",revision=1,priority=75,steps=fan_in_steps}
for _, job in ipairs(fan_in_jobs) do village.jobs[#village.jobs + 1] = job end
village.next_job = 200
assert(api.admit_goal_jobs("village","fan_in",1) == 0 and
	#village.jobs == 20 and village.goals.fan_in.steps.consumer.status == "planned" and
	village.goals.fan_in.steps.consumer.blocker ==
		"waiting for prerequisite jobs to finish (limit 16)",
	"goal admission should keep a wide prerequisite fan-in out of the runnable queue")
village.goals.fan_in.steps.source_01.status = "complete"
assert(api.admit_goal_jobs("village","fan_in",1) == 1 and
	village.goals.fan_in.steps.consumer.status == "queued" and
	#village.jobs[21].depends_on == 16 and
	village.goals.fan_in.steps.consumer.blocker == nil,
	"the consumer should admit once completed prerequisites bring its fan-in within the queue limit")
village.goals.blocked = {key="blocked",revision=1,priority=80,steps={
	work={key="work",revision=1,status="planned",plan_blocker="site is unsafe",
		blocker="site is unsafe",action={kind="build",target={x=30,y=1,z=0}}},
}}
assert(api.admit_goal_jobs("village","blocked",1) == 0 and
	village.goals.blocked.steps.work.status == "planned" and
	village.goals.blocked.steps.work.blocker == "site is unsafe",
	"goal admission must preserve planner blockers instead of queueing unsafe work")

village.goals.direct = {key="direct",revision=1,priority=95,steps={
	step={key="step",revision=1,status="planned"},
}}
local direct_job = {id=4,kind="build",priority=75,goal_key="direct",
	step=1,goal_step="step",goal_revision=1,goal_step_revision=1}
assert(api._mark_goal_job_queued(village,direct_job))
assert(direct_job.priority==95,
	"directly queued construction steps should inherit their goal priority")
direct_job.priority=75
assert(api.attach_build_job_goal(village,direct_job) and direct_job.priority==95,
	"saved build steps should migrate to their goal priority when relinked")

core.serialize = function() return "serialized" end
core.get_gametime = function() return 1 end
village.goals.first = {key="first",kind="bounded",revision=1,priority=1,
	desired={},steps={}}
village.goals.second = {key="second",kind="bounded",revision=1,priority=1,
	desired={},steps={}}
local admission_calls = 0
local plan_phase, plan_blocker, plan_complete = "planned", "waiting for access", false
api.register_goal_planner("bounded",function()
	return {phase=plan_phase,blocker=plan_blocker,complete=plan_complete,
		steps={{key="work",action={kind="build",target={x=3,y=0,z=0}}}}}
end)
api.register_goal_admission("bounded",function()
	admission_calls = admission_calls + 1
	return 1
end)
local bounded = api.reconcile_goals("village",1)
assert(bounded == 1 and admission_calls == 1,
	"admission across multiple goals must share the total work budget")

village.goals.drops_queued = {key="drops_queued",kind="drops_queued",
	revision=1,priority=50,desired={},steps={active={key="active",revision=1,
		status="queued",job_id=900,depends_on={},
		action={kind="build",target={x=9,y=0,z=0}}}}}
village.jobs[#village.jobs + 1] = {id=900,kind="build",goal_key="drops_queued",
	goal_step="active",goal_revision=1,goal_step_revision=1}
api.register_goal_planner("drops_queued",function()
	return {phase="replanned",steps={}}
end)
local dropped_plan, dropped_error = api.reconcile_goal("village","drops_queued",8)
assert(not dropped_plan and dropped_error == "goal plan removes queued step: active" and
	village.goals.drops_queued.steps.active.status == "queued" and
	village.jobs[#village.jobs].id == 900,
	"replanning must preserve a queued job's goal link until it completes or is explicitly retired")
table.remove(village.jobs)

assert(api.reconcile_goal("village","first",8))
local first_goal=village.goals.first
local saved_phase,saved_blocker=first_goal.phase,first_goal.blocker
local saved_step=copy(first_goal.steps.work)
plan_phase,plan_blocker="blocked","road surface disappeared"
save_ok=false
local failed_reconcile, reconcile_error=api.reconcile_goal("village","first",8)
assert(not failed_reconcile and reconcile_error=="could not save reconciled goal")
first_goal=village.goals.first
assert(first_goal.phase==saved_phase and first_goal.blocker==saved_blocker and
	first_goal.steps.work.status==saved_step.status and
	first_goal.steps.work.definition==saved_step.definition,
	"failed reconciliation must not expose uncommitted phase, blocker, or steps")

local old_priority=village.goals.first.priority
local failed_upsert, upsert_error=api.upsert_goal("village","first",{
	kind="bounded",revision=1,priority=99,desired={}})
assert(not failed_upsert and upsert_error=="could not save goal")
assert(village.goals.first.priority==old_priority,
	"failed upsert must restore the prior in-memory goal")
local wide_ids = {}
for index = 1, 17 do wide_ids[index] = index end
village.goals.invalid_dependencies = {key="invalid_dependencies",kind="wide_dependencies",
	revision=1,priority=50,desired={},steps={}}
api.register_goal_planner("wide_dependencies",function()
	return {steps={{key="work",action={kind="build",target={x=0,y=0,z=0},
		depends_on=wide_ids}}}}
end)
local invalid_dependencies, dependency_error =
	api.reconcile_goal("village","invalid_dependencies",8)
assert(not invalid_dependencies and dependency_error == "invalid goal step",
	"goal actions must reject dependency lists larger than the native job queue limit")
save_ok=true
plan_complete=true
local invalid_complete, complete_error=api.reconcile_goal("village","first",8)
assert(not invalid_complete and
	complete_error=="planner completed a goal with pending steps" and
	village.goals.first.phase==saved_phase and
	village.goals.first.blocker==saved_blocker and
	village.goals.first.steps.work.status==saved_step.status,
	"invalid completion claims must not partially mutate the goal")

village.goals["000_diagnostic"] = {key="000_diagnostic",kind="diagnostic",
	revision=1,priority=50,desired={},steps={}}
api.register_goal_planner("diagnostic",function()
	return nil,"test blocker: missing safe work site"
end)
api.reconcile_goals("village",1)
assert(#log_lines == 1 and log_lines[1]:find(
	"event=goal_reconcile_blocked village=village goal=000_diagnostic reason=test blocker: missing safe work site",
	1,true), "goal reconciliation blockers should be logged with goal identity and reason")
api.reconcile_goals("village",1)
assert(#log_lines == 1, "repeated goal blockers should be rate limited")
return true
