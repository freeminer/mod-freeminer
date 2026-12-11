local old = {x=1,y=1,z=0}
local job = {id=7,kind="plant_wheat",area_id="field",target=old,
	work_pos={x=0,y=0,z=0},expected={name="default:dirt"}}
local village = {jobs={job}}
local saved, routed, inspected = 0, nil, {}
local function copy(pos) return {x=pos.x,y=pos.y,z=pos.z} end
core = {native_mob_has_ground_path=function() error("single-route fallback used") end}
freeminer_villagers = {
	_copy=copy,
	_load=function() return village end,
	_save=function() saved=saved+1;return true end,
	register_job_handler=function() end,
	has_job_lease=function() return true end,
	inspect_default_wheat_plant_site=function(_,_,_,pos)
		inspected[#inspected+1]=copy(pos)
		return true
	end,
	find_reachable_candidate=function(origin,candidates,jump,drop)
		assert(origin.x==8 and jump==1 and drop==1)
		assert(#candidates==3 and candidates[1].x==-1 and
			candidates[2].z==1 and candidates[3].z==-1)
		return candidates[2]
	end,
	retarget_work=function(_,target) routed=target;return true end,
}
dofile("mods/freeminer/freeminer_villagers/fm_default_farm.lua")
local travel={village="v",resident="a",token=1,
	job={id=7,kind="plant_wheat"}}
local worker={get_pos=function() return {x=8,y=0,z=0} end}
assert(freeminer_villagers.refresh_wheat_standing(travel,worker))
assert(saved==1 and routed.z==1 and job.target.z==1 and #inspected==3)
print("wheat approach batch candidate ordering passed")
