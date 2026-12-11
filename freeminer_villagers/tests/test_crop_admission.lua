-- Crop admission stays inside the approved field. Other tests exercise the
-- ordinary Farming callbacks and the complete harvest/delivery pipeline.
local village={id="town",setup_actor="alice",jobs={},resource_areas={{
	id="crops",kind="field",actor="alice",min={x=0,y=0,z=0},max={x=1,y=0,z=1}}}}
local seed_checks=0
local api={
	_copy=function(value)
		if type(value)~="table" then return value end
		local result={}
		for key,entry in pairs(value) do result[key]=freeminer_villagers._copy(entry) end
		return result
	end,
	_load=function() return village end,
	_save=function(value) village=value end,
	area_for=function(v,id)
		for _,area in ipairs(v.resource_areas or {}) do if area.id==id then return area end end
	end,
	in_approved_area=function(_,pos,area_id)
		local area=type(area_id)=="string" and (area_id=="crops" and village.resource_areas[1] or nil)
			or nil
		if not area then return nil end
		for _,axis in ipairs({"x","y","z"}) do
			if pos[axis]<area.min[axis] or pos[axis]>area.max[axis] then return nil end
		end
		return area
	end,
	is_safe_node_position=function(p)
		if type(p)~="table" then return false end
		for _,axis in ipairs({"x","y","z"}) do
			if type(p[axis])~="number" or p[axis]%1~=0 or math.abs(p[axis])>32766 then return false end
		end
		return true
	end,
	reserve_before_harvest=function()
		seed_checks=seed_checks+1
		assert(seed_checks<=1,"boundary checks must precede seed stock decisions")
		return true
	end,
	register_job_handler=function() end,
	find_standing=function(p) return freeminer_villagers._copy(p) end,
	find_unreserved_stockpile_slot=function()
		seed_checks=seed_checks+1
		assert(seed_checks<=1,"boundary checks must precede seed stock decisions")
		return 1
	end,
	line_to_node_clear=function() return true end,
	is_gather_site_avoided=function() return false end,
	queue_gather=function(_,area_id,work,standing,name,planned,expected,managed)
		local job={id="harvest",kind="gather",area_id=area_id,work_pos=freeminer_villagers._copy(work),
			target=freeminer_villagers._copy(standing),expected={name=name,param2=0},
			role="farmer",actor="alice",managed_adapter=managed and managed.adapter,
			sapling_name=managed and managed.seed}
		village.jobs[#village.jobs+1]=job
		return job.id
	end,
}
freeminer_villagers=api
core={get_modpath=function() return "tests/default" end,register_on_mods_loaded=function() end,
	get_node_or_nil=function(p) return {name=p.y==0 and "farming:soil_wet" or "farming:wheat_8",param2=0} end,
}
dofile("mods/freeminer/freeminer_villagers/fm_default_production.lua")

local missing,reason=api.queue_wheat_harvest("town","crops",nil,true)
assert(not missing and reason=="crop is outside its approved field" and seed_checks==0)
local outside,outside_reason=api.queue_wheat_harvest("town","crops",{x=40000,y=0,z=0},true)
assert(not outside and outside_reason=="crop is outside its approved field" and seed_checks==0)
local not_field,error_kind=api.queue_wheat_harvest("town","crops",{x=4,y=0,z=0},true)
assert(not not_field and error_kind=="crop is outside its approved field" and seed_checks==0)
local job=assert(api.queue_wheat_harvest("town","crops",{x=1,y=0,z=1},true))
assert(job.id=="harvest" and job.managed_adapter=="wheat" and job.sapling_name=="farming:seed_wheat")
assert(job.work_pos.x==1 and job.work_pos.y==1 and job.work_pos.z==1)
assert(seed_checks==1 and #village.jobs==1)
print("crop boundary and valid harvest admission checks passed")
