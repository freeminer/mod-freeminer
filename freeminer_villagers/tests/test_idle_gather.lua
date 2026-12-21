local now=100
local village={id="v",setup_actor="builder",meeting={x=0,y=0,z=0},
	stockpile={x=0,y=0,z=0},resource_areas={},jobs={},residents={
	resident_1={},resident_2={},resident_3={}}}
local apple_positions={{x=40,y=0,z=0},{x=2,y=0,z=0}}
local dropped_items={}
local scanned
core={registered_nodes={air={walkable=false},["default:apple"]={
	walkable=true,on_dig=function() end}},
	registered_items={["default:apple"]={}},
	get_us_time=function() return now*1000000 end,
	find_nodes_in_area=function(minp,maxp,names)
		scanned={min=minp,max=maxp,names=names}
		return apple_positions
	end,
	get_node_or_nil=function(pos)
		if pos.x==2 or pos.x==40 or pos.x==50 then return {name="default:apple",param2=0} end
		return {name=pos.y<0 and "stone" or "air",param2=0}
	end,
	get_objects_inside_radius=function() return dropped_items end,
	is_protected=function() return false end,
	registered_items={ ["default:apple"]={} },
	pos_to_string=function(pos) return pos.x..","..pos.y..","..pos.z end,
	log=function() end,
}
freeminer_villagers={
	MAX_RESOURCE_AREAS=32,
	_load=function() return village end,
	_save=function() return true end,
	_copy=function(value)
		local result={};for key,child in pairs(value) do result[key]=child end;return result
	end,
	inside_village=function() return true end,
	is_safe_node_position=function() return true end,
	set_resource_areas=function(_,areas) village.resource_areas=areas;return true end,
	get_wild_food_nodes=function() return {{node="default:apple",drop="default:apple"}} end,
	get_wild_resource_nodes=function() return {} end,
	is_gather_site_avoided=function(_,pos)
		if pos.x==2 then return true end
		for _,job in ipairs(village.jobs) do
			if job.kind=="gather" and job.work_pos.x==pos.x and
					job.work_pos.y==pos.y and job.work_pos.z==pos.z then return true end
		end
		return false
	end,
	find_reachable_standing=function(_,work)
		return {x=work.x,y=work.y+1,z=work.z}
	end,
	inspect_resource_site=function(_,_,work,standing,expected)
		return {name=expected.name,param2=0,actor="builder",work=work,standing=standing}
	end,
	queue_gather=function(_,area,work,standing,name,planned,drop)
		local id=#village.jobs+1
		village.jobs[#village.jobs+1]={id=id,kind="gather",area_id=area,work_pos=work,
			target=standing,expected={name=name},planned=planned,drop_name=drop}
		return id
	end,
	is_food_resource=function(name) return name=="default:apple" end,
	resident_inventory_can_store=function() return true end,
	append_job_saved=function(current,job)
		job.id=#current.jobs+1
		current.jobs[#current.jobs+1]=job
		return job.id
	end,
}
ItemStack=function(value)
	local name,count=tostring(value):match("^(%S+)%s*(%d*)$")
	count=tonumber(count) or (name and 1 or 0)
	return {get_name=function() return name or "" end,
		get_count=function() return count end,
		is_empty=function() return not name or count==0 end}
end
dofile("mods/freeminer/freeminer_villagers/fm_idle_gather.lua")
local queued=freeminer_villagers.plan_idle_gather("v","resident_1",{
	get_pos=function() return {x=0,y=0,z=0} end})
assert(queued==1,"idle resident should select a reachable forage candidate")
assert(scanned.max.x==24 and scanned.min.x==-24 and scanned.max.y==8 and scanned.min.y==-8,
	"idle forage should survey the expanded local area")
assert(village.jobs[1].work_pos.x==40,
	"candidate cursor should skip an avoided nearby node and continue surveying")
apple_positions={{x=50,y=0,z=0},{x=40,y=0,z=0}}
local second=freeminer_villagers.plan_idle_gather("v","resident_2",{
	get_pos=function() return {x=0,y=0,z=0} end})
assert(second==2 and #village.jobs==2,
	"a second idle resident should queue a distinct forage site while the first is active")
assert(village.jobs[1].area_id=="idle_gather" and
	village.jobs[2].area_id=="idle_gather" and
	village.resource_areas[1].min.x==38 and village.resource_areas[1].max.x==52,
	"the shared idle forage area should cover every queued site")
local dropped={}
function dropped:get_pos() return {x=45,y=0,z=0} end
function dropped:get_guid() return "food-drop-1" end
function dropped:get_luaentity()
	return {name="__builtin:item",itemstring="default:apple 2"}
end
dropped_items={dropped}
local recovered=freeminer_villagers.plan_idle_gather("v","resident_3",{
	get_pos=function() return {x=0,y=0,z=0} end})
assert(recovered==3 and village.jobs[3].loose_drop and
	village.jobs[3].harvest_phase=="harvested" and
	village.jobs[3].source_guid=="food-drop-1" and
	village.jobs[3].drop_name=="default:apple",
	"idle residents should claim useful nearby food drops as durable pickup jobs")
print("idle gather coverage checks passed")
