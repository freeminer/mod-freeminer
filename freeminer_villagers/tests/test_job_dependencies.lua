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
	{id=1,kind="build",priority=90,depends_on={2}},
	{id=2,kind="clear_water",priority=50,depends_on={3}},
	{id=3,kind="process",priority=30},
	{id=4,kind="gather",priority=20},
}
local priorities = api.inherited_job_priorities(village)
assert(priorities[3] >= 51 and priorities[2] >= 51 and priorities[4] == 20,
	"priorities " .. tostring(priorities[1]) .. "," .. tostring(priorities[2]) ..
	"," .. tostring(priorities[3]) .. "," .. tostring(priorities[4]))
assert(not api.link_existing_job_prerequisite("v",3,1))
assert(api.link_existing_job_prerequisite("v",3,4))
assert(village.jobs[3].depends_on[1] == 4)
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
village.jobs[1].depends_on = "invalid legacy value"
local resilience = api.inherited_job_priorities(village)
assert(type(resilience[2]) == "number" and
	not api.defer_failed_prerequisite(village,village.jobs[1],120))
village.jobs[1].depends_on = {2}
print("job dependency checks passed")
