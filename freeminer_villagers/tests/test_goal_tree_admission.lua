freeminer_villagers = {}
core = {}
local api = freeminer_villagers
local village = {next_job=1,jobs={},goals={bootstrap={
	revision=1,
	steps={
		foundation={key="foundation",revision=1,status="planned",depends_on={},
			action={kind="build",target={x=0,y=1,z=0}}},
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
api._load = function(id) assert(id == "village"); return village end
api._save = function() return true end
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
assert(village.goals.bootstrap.steps.field.status == "queued",
	"independent field work should also enter the admitted batch")
return true
