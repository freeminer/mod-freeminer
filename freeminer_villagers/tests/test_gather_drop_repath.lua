local api = {}
local source_pos = {x=2,y=1,z=0}
local standing = {x=1,y=1,z=0}
local alternate = {x=0,y=1,z=0}
local retarget_calls = 0
local retargeted_target, retargeted_reach
local dropped = {
	get_guid=function() return "harvest-guid" end,
	get_pos=function() return source_pos end,
	get_luaentity=function()
		return {name="__builtin:item",itemstring="default:apple 1"}
	end,
}
local job = {id=7,kind="gather",area_id="forage",work_pos={x=2,y=1,z=0},
	target=standing,expected={name="default:apple",param2=0},
	harvest_phase="harvested",source_guid="harvest-guid",actor="village"}
local village = {resource_areas={{id="forage",kind="wild_food",actor="village",
	min={x=-8,y=-8,z=-8},max={x=8,y=8,z=8}}}}
local worker_object = {
	get_pos=function() return {x=1,y=1,z=0} end,
	get_properties=function() return {collisionbox={-0.3,-0.9,-0.3,0.3,0.9,0.3}} end,
}
local worker = {object=worker_object,village="v",resident="r",
	travel={job={kind="gather",id=7,target=standing},token=1}}
api._active_workers = {worker}
api._load=function() return village end
api.area_for=function(_, area_id)
	return area_id == "forage" and village.resource_areas[1]
end
api.get_claimed_gather_job=function() return job end
api.find_reachable_standing=function(_,_,_,_,valid)
	if valid(standing) then return standing end
	return valid(alternate) and alternate or nil
end
api.near=function() return true end
api.inside_village=function() return true end
api.gather_pickup_visible=function(pos) return pos.x~=1 end
api.retarget_work=function(_,target,_,_,reach)
	retarget_calls=retarget_calls+1
	retargeted_target,retargeted_reach=target,reach
	return type(reach)=="number" and reach>=0.25 and reach<=3
end
api.register_job_handler=function(name)
	assert(name=="gather")
end
core={
	get_objects_inside_radius=function() return {dropped} end,
	get_node_or_nil=function() return {name="default:dirt"} end,
	get_item_group=function() return 0 end,
	is_protected=function() return false end,
	registered_nodes={default={}},
	get_us_time=function() return 1000000 end,
	pos_to_string=function(pos) return string.format("(%d,%d,%d)",pos.x,pos.y,pos.z) end,
	log=function() end,
}
dofile("mods/freeminer/freeminer_villagers/fm_default_gather_execution.lua")(
	api,{}, {}, {}, {}, {})

assert(api.refresh_gather_standing(worker.travel,worker_object),
	"a reached but obstructed pickup approach should be replaced")
assert(retarget_calls==1 and retargeted_target==alternate and retargeted_reach==0.25,
	"a failed reached stance must be replaced with a close alternate instead of cycled")

-- Raised clearance also must hold during every retarget admission, not just
-- its final validator. A safe, same-height alternative must still be usable.
local unsafe={x=2,y=1,z=0}
local safe={x=2,y=0,z=0}
local raised_checks,replacement=0,nil
local raised_job={kind="gather",area_id="forage",work_pos={x=1,y=0,z=0},
	target=unsafe,expected={name="default:dirt",param2=0},actor="village",
	managed_adapter="stuck_path_cut"}
api._load=function() return village end
api.get_claimed_gather_job=function() return raised_job end
api.inspect_resource_site=function() return {actor="village"} end
api.stuck_path_raised_support=function(work)
	raised_checks=raised_checks+1
	return work.y<0
end
api.find_reachable_standing=function(_,_,_,_,_,valid)
	if valid(unsafe) then return unsafe end
	if valid(safe) then return safe end
end
api.retarget_work=function(_,target)
	replacement=target
	return true
end
assert(api.refresh_gather_standing({village="v",resident="r",
	job=raised_job,token=1},worker_object))
assert(replacement==safe and raised_checks==1,
	"an unsupported raised approach must be skipped before persisting the retarget")
print("harvested drop route preservation checks passed")
