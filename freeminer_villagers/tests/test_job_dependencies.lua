local saved = true
local village = {next_job=2,jobs={{id=1,kind="build"}}}
local function copy(t)
	if type(t) ~= "table" then return t end
	local result={}; for k,v in pairs(t) do result[k]=copy(v) end; return result
end
freeminer_villagers = {
	_load=function() return village end, _save=function() return saved end, _copy=copy,
	_valid_id=function(s) return type(s)=="string" and s:match("^[%w_]+$")~=nil end,
	_position=function(p) return p and p.x and p end,
	append_job=function(v, job) job.id=v.next_job; v.next_job=v.next_job+1;
		v.jobs[#v.jobs+1]=job; return job.id end,
}
dofile("mods/freeminer/freeminer_villagers/fm_job_dependencies.lua")
local api=freeminer_villagers
local child={kind="clear_water",target={x=1,y=2,z=3},priority=80}
assert(api.job_dependencies_satisfied(village.jobs[1]))
assert(api.add_job_prerequisite("v",1,child)==2)
assert(not api.job_dependencies_satisfied(village.jobs[1]))
assert(api.add_job_prerequisite("v",2,child)==3)
assert(not api.job_dependencies_satisfied(village.jobs[2]))
assert(api.add_job_prerequisite("v",1,child) == 2 and #village.jobs == 3 and
	village.jobs[1].depends_on[1] == 2 and village.next_job == 4)
local changes=api.resolve_completed_prerequisite(village,3)
assert(api.job_dependencies_satisfied(village.jobs[2]))
api.restore_prerequisite_changes(changes)
assert(not api.job_dependencies_satisfied(village.jobs[2]))
child.target.x = child.target.x + 10
saved=false
assert(not api.add_job_prerequisite("v",1,child) and #village.jobs==3 and village.next_job==4)
assert(not api.job_dependencies_satisfied(village.jobs[1]))
core = {get_us_time = function() return 100 * 1000000 end}
saved = true
village.jobs = {
	{id=1,kind="build",depends_on={2,99}},
	{id=2,kind="gather"},
}
core.native_mob_repair_job_dependencies = function(jobs)
	assert(#jobs == 2)
	return {
		{id=1,depends_on={2},changed=true},
		{id=2,depends_on={},changed=false},
	}
end
assert(api.repair_job_dependencies(village))
assert(#village.jobs[1].depends_on == 1 and village.jobs[1].depends_on[1] == 2,
	"native graph repair should remove dangling prerequisites")
village.jobs[1].depends_on = {2,99}
saved = false
assert(not api.repair_job_dependencies(village) and
	#village.jobs[1].depends_on == 2,
	"failed persistence must restore the original dependency edges")
saved = true
core.native_mob_repair_job_dependencies = nil
village.jobs = {
	{id=1,kind="build",priority=90,depends_on={2}},
	{id=2,kind="clear_water",priority=50,depends_on={3}},
	{id=3,kind="process",priority=30},
	{id=4,kind="gather",priority=20},
}
local priorities = api.inherited_job_priorities(village)
assert(priorities[3] >= 51 and priorities[2] >= 51 and priorities[4] == 20,
	"priorities " .. tostring(priorities[1]) .. "," .. tostring(priorities[2]) ..
	"," .. tostring(priorities[3]) .. "," .. tostring(priorities[4]))
local native_link_checks = 0
core.native_mob_job_dependency_link_allowed = function(jobs, parent_id, child_id)
	native_link_checks = native_link_checks + 1
	assert(#jobs == 4 and parent_id == 3)
	return child_id == 4
end
assert(not api.link_existing_job_prerequisite("v",3,1))
assert(api.link_existing_job_prerequisite("v",3,4))
assert(native_link_checks == 2 and village.jobs[3].depends_on[1] == 4,
	"native dependency admission should reject cycles and admit valid links")
assert(api.inherited_job_priorities(village)[4] >= 52)
local retry = assert(api.defer_failed_prerequisite(village,village.jobs[3],120))
assert(retry and #village.jobs == 4 and village.jobs[3].dependency_retry_at == 220,
	"retry " .. tostring(retry) .. " jobs=" .. #village.jobs ..
	" at=" .. tostring(village.jobs[3].dependency_retry_at))
assert(not api.job_dependencies_satisfied(village.jobs[1]))
saved = false
village.jobs[3].dependency_retry_at = nil
assert(api.defer_failed_prerequisite(village,village.jobs[3],120))
assert(village.jobs[3].dependency_retry_at == nil)
saved = true
assert(api.defer_failed_prerequisite(village,village.jobs[3],120))
local deferred, terminal = api.defer_failed_prerequisite(village,village.jobs[3],120)
assert(not deferred and terminal == "retire",
	"a repeatedly failing prerequisite must eventually return control to its parent planner")
assert(api.retire_job_prerequisite("v",3,"process") and #village.jobs == 3 and
	api.job_dependencies_satisfied(village.jobs[2]),
	"retiring a failed prerequisite must unlink it without deleting parent work")
village.jobs[1].depends_on = "invalid legacy value"
local resilience = api.inherited_job_priorities(village)
assert(type(resilience[2]) == "number" and
	not api.defer_failed_prerequisite(village,village.jobs[1],120))
village.jobs[1].depends_on = {2}
local old_job_count, old_next_job = #village.jobs, village.next_job
core.native_mob_job_dependency_link_allowed = function() return false end
assert(not api.add_job_prerequisite("v",4,
	{kind="gather",target={x=10,y=0,z=0},priority=50}) and
	#village.jobs == old_job_count and village.next_job == old_next_job,
	"native dependency rejection must roll back a newly appended prerequisite")
print("job dependency checks passed")
