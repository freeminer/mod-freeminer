local old={x=0,y=0,z=0}
local alternate={x=2,y=0,z=0}
local job={id=5,kind="prepare_soil",actor="v",resident="a",target=old,
	work_pos={x=1,y=0,z=0},expected={name="default:dirt",param2=0}}
local village={jobs={job}}
local saved,routed=0,nil
local function copy(t) local r={};for k,v in pairs(t) do r[k]=v end;return r end
core={get_modpath=function(name)
	return name=="freeminer_villagers" and "mods/freeminer/freeminer_villagers" or "default"
end,
	get_node_or_nil=function() return {name="default:dirt",param2=0} end,
	is_protected=function() return false end,
	native_mob_has_ground_path=function(_,p) return p.x==2 end}
freeminer_villagers={_copy=copy,_load=function() return village end,
	_save=function() saved=saved+1;return true end, register_job_handler=function() end,
	has_job_lease=function() return true end,line_to_node_clear=function() return true end,
	find_reachable_standing=function(origin,_,_,_,accept_feet,accept_candidate,jump,drop)
		assert(origin.x==-1 and jump==1 and drop==1)
		for _,p in ipairs({old,alternate}) do
			if accept_feet(p,{name="air"}) and accept_candidate(p) and
					core.native_mob_has_ground_path(origin,p,jump,drop) then return p end
		end
	end,
	retarget_work=function(_,target) routed=target;return true end}
dofile("mods/freeminer/freeminer_villagers/fm_default_production.lua")
local worker={get_pos=function() return {x=-1,y=0,z=0} end}
local travel={village="v",resident="a",token=1,job={id=5,kind="prepare_soil"}}
assert(freeminer_villagers.refresh_soil_standing(travel,worker))
assert(saved==1 and routed.x==2 and job.target.x==2)
job.target=old;job.till_phase="prepared"
assert(not freeminer_villagers.refresh_soil_standing(travel,worker) and saved==1)
print("soil approach recovery checks passed")
