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
core={get_modpath=function() return "mods/freeminer/freeminer_villagers" end,
	register_on_mods_loaded=function() end,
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

-- Bootstrap field clearance jobs retain the supporting soil in the village
-- plan rather than copying it to job.field_soil. The managed adapter must use
-- that saved coordinate so a natural dirt cover can actually be removed.
local soil={x=4,y=0,z=0}
local cover={x=4,y=1,z=0}
local clearance={id="field_clear",kind="field_clearance",actor="alice",
	min=cover,max=cover}
local flora_job={id="clear_dirt",kind="gather",area_id="field_clear",
	work_pos=cover,target={x=5,y=1,z=0},expected={name="default:dirt",param2=0},
	actor="alice",managed_adapter="field_flora"}
village.resource_areas={clearance}
village.bootstrap_field_clearance={area_id="field_clear",soil=soil,
	cover="default:dirt"}
village.jobs={flora_job}
village.residents={worker={inventory={}}}
api.get_resident_carry=function() return {stack="",transfer=nil} end
api.resident_inventory_deliverable_count=function() return 0 end
api.resident_inventory_pending_delivery_count=function() return 0 end
api.resident_inventory_has_free_slot=function() return true end
api.check_gather_job=function() return flora_job end
api.area_for=function(current,id)
	for _,area in ipairs(current.resource_areas or {}) do
		if area.id==id then return area end
	end
end
api.in_approved_area=function() return clearance end
api.is_safe_node_position=function() return true end
api.inside_village=function() return true end
api.near=function(a,b,radius)
	local dx,dy,dz=a.x-b.x,a.y-b.y,a.z-b.z
	return dx*dx+dy*dy+dz*dz<=(radius or 0)^2
end
api.is_bootstrap_clearable=function(node) return node.name=="default:dirt" end
api.worker_dig_tool=function() return {available=true,time=1,source="wielded"} end
api.line_to_node_clear=function() return false end
core.registered_nodes={ ["default:dirt"]={walkable=true} }
core.get_node_or_nil=function(pos)
	return {name=pos.y==0 and "farming:soil_wet" or
		pos.y==1 and "default:dirt" or "air",param2=0}
end
core.get_item_group=function(name,group)
	return name=="farming:soil_wet" and group=="soil" and 1 or 0
end
core.is_protected=function() return false end
core.get_us_time=function() return 1000000 end
core.log=function() end
local object={get_pos=function() return {x=5,y=1,z=0} end,
	get_wielded_item=function()
		return {is_empty=function() return true end,
			to_string=function() return "default:pick_wood" end}
	end}
local cleared=api.perform_managed_harvest(flora_job,object,"town","worker",
	{job_id="clear_dirt",token=1})
assert(cleared=="wait",
	"bootstrap field dirt should pass managed validation before its dig timer starts")

-- Stuck-path cuts are validated against the saved escape plan and can be
-- adjacent to the resident even when the obstacle itself blocks line of sight.
local path_job={id="cut_path",kind="gather",area_id="path_repair",
	work_pos={x=6,y=1,z=0},target={x=5,y=1,z=0},
	expected={name="default:dirt",param2=0},actor="alice",
	managed_adapter="stuck_path_cut",drop_name="default:dirt"}
village.jobs={path_job}
api.check_gather_job=function() return path_job end
api.stuck_path_cut_valid=function(_,job) return job==path_job end
api.worker_dig_tool=function() return {available=true,time=1,source="wield"} end
core.line_of_sight=function() return false,{x=6,y=1,z=0} end
core.registered_nodes["default:dirt"].groups={}
core.registered_nodes["default:dirt"].on_dig=function() end
core.node_dig=function() return true end
core.get_node_drops=function() return {"default:dirt"} end
core.add_item=function() end
core.get_objects_inside_radius=function() return {} end
core.line_of_sight=function() return false,{x=6,y=1,z=0} end
local path_object={get_pos=function() return {x=5,y=1,z=0} end,
	get_wielded_item=function()
		return {is_empty=function() return true end,
			to_string=function() return "" end}
	end}
api.get_resident_carry=function() return {stack="",transfer=nil} end
api.resident_inventory_deliverable_count=function() return 0 end
api.resident_inventory_has_free_slot=function() return true end
api.ensure_best_stockpile_dig_tool=nil
api.prepare_gather_harvest=function() return true end
api.disperse_harvest=function() return true end
api.get_resident_carry=function() return {stack="",transfer=nil} end
core.get_node_or_nil=function(pos)
	if pos.x==path_job.work_pos.x and pos.y==path_job.work_pos.y and
			pos.z==path_job.work_pos.z then return {name="default:dirt",param2=0} end
	return {name="air",param2=0}
end
core.is_protected=function() return false end
core.get_us_time=function() return 2000000 end
assert(api.perform_managed_harvest(path_job,path_object,"town","worker",
	{job_id="cut_path",token=1})=="wait",
	"validated close-range escape cuts must pass even if the obstacle blocks line of sight")
print("crop boundary and valid harvest admission checks passed")
