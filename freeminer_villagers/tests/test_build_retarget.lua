local old = {x=0,y=0,z=0}
local replacement = {x=1,y=1,z=0}
local job = {id=1,kind="build",build_item="default:stone",project="1",step=1,
	standing=old,target=old,work_pos={x=1,y=0,z=1},expected={name="air"},actor="v"}
local village = {jobs={job},projects={["1"]={}}}
local saved, routed = 0, nil
local function copy(t)
	if type(t) ~= "table" then return t end
	local c = {}; for k,v in pairs(t) do c[k]=copy(v) end; return c
end
core = {
	get_modpath=function() return "mods/freeminer/freeminer_villagers" end,
	registered_nodes={},
	get_item_group=function() return 0 end,
}
freeminer_villagers = {
	_copy=copy, _load=function() return village end,
	_save=function() saved=saved+1; return true end,
	register_job_handler=function() end,
	has_job_lease=function() return true end,
	find_standing=function(_, _, _, accept) if accept then return nil end return replacement end,
	validate_template_step=function(_, candidate) return candidate.target.x == 1 end,
	retarget_work=function(_, target) routed=target; return true end,
}
dofile("mods/freeminer/freeminer_villagers/fm_build.lua")
local travel = {village="v",resident="a",token=1,job=copy(job)}
freeminer_villagers.refresh_build_standing(travel,{})
assert(saved == 1 and routed.x == 1 and job.standing.y == 1 and travel.job.standing.x == 1)
freeminer_villagers.find_standing=function(_, _, _, accept)
	if accept and accept(replacement) then return replacement end
end
freeminer_villagers.refresh_build_standing(travel,{})
assert(saved == 1)
job.standing,job.target,travel.job.standing,travel.job.target = old,old,old,old
core.native_mob_has_ground_path=function() return true end
freeminer_villagers.find_reachable_standing=function(_, _, _, _, _, accept)
	if accept and accept(replacement) and core.native_mob_has_ground_path() then
		return replacement
	end
end
assert(freeminer_villagers.refresh_build_standing(travel,{get_pos=function() return old end},true))
assert(saved == 2 and job.standing.x == 1)
local far_replacement = {x=3,y=0,z=1}
freeminer_villagers.validate_template_step=function(_, candidate)
	return candidate.target.x == far_replacement.x
end
freeminer_villagers.find_reachable_standing=function(_, _, _, _, _, accept,
		max_jump, max_drop, radius)
	assert(max_jump == 1 and max_drop == 1 and radius == 2,
		"blocked build recovery should search one extra reachable standing ring")
	if accept and accept(far_replacement) and core.native_mob_has_ground_path() then
		return far_replacement
	end
end
job.standing,job.target,travel.job.standing,travel.job.target = old,old,old,old
assert(freeminer_villagers.refresh_build_standing(travel,
	{get_pos=function() return old end},true))
assert(saved == 3 and job.standing.x == far_replacement.x,
	"build recovery should retarget to a reachable in-range approach around a blocked side")
print("build approach recovery checks passed")
