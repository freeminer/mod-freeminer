local saved = 0
local job = {id=1, kind="cook", resident="nora", phase="to_fuel",
	work_pos={x=0,y=0,z=0}, target={x=1,y=0,z=0}, actor="village"}
local village = {jobs={job}, stockpile={x=0,y=0,z=0}}
core = {
	native_mob_has_ground_path=function(_, p) return p.x == -1 end,
	is_protected=function() return false end,
}
freeminer_villagers = {
	_copy=function(p) return {x=p.x,y=p.y,z=p.z} end,
	register_job_handler=function() end,
	_load=function() return village end,
	_save=function() saved=saved+1; return true end,
	has_job_lease=function() return true end,
	get_default_furnace=function() return {pos={x=0,y=0,z=0}} end,
	line_to_node_clear=function() return true end,
	find_reachable_standing=function(_, _, _, _, _, accept, jump, drop)
		assert(jump == 1 and drop == 1)
		for _, x in ipairs({1,-1}) do
			local p={x=x,y=0,z=0}
			if accept(p) and core.native_mob_has_ground_path(nil,p,1,1) then return p end
		end
	end,
	retarget_work=function(_, target) return target.x == -1 end,
}
dofile("mods/freeminer/freeminer_villagers/fm_cook_job.lua")
local travel={job=job, village="v", resident="nora", token="lease"}
local object={get_pos=function() return {x=-2,y=0,z=0} end}
assert(freeminer_villagers.refresh_cook_standing(travel, object))
assert(job.target.x == -1 and saved == 1)
job.phase, job.target = "to_stock", {x=1,y=0,z=0}
assert(freeminer_villagers.refresh_cook_standing(travel, object))
assert(job.target.x == -1 and job.stock_target.x == -1 and saved == 2)
job.pending = {}
assert(not freeminer_villagers.refresh_cook_standing(travel, object))
print("cooking approach recovery checks passed")
