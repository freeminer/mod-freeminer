local handler, clock, dug = nil, 0, 0
local protected, blocked, valid, can_dig = false, false, true, true
local item_groups = {}
local work = {x=0,y=1,z=0}
local current = {name="default:tree", param2=0}
local above = {name="air"}
local below = {name="default:tree"}
local tool = {get_name=function() return "" end, get_wear=function() return 0 end,
	to_string=function() return "" end}
local worker = {get_pos=function() return {x=1,y=1,z=0} end,
	get_wielded_item=function() return tool end,
	get_luaentity=function() return {village_id="village",resident_id="worker"} end}
local check = {kind="gather",area_id="woodlot",work_pos=work,expected={name="default:tree",param2=0}}
local phase, source_guid, carry = nil, nil, {stack=""}
local dropped_entity = {name="__builtin:item", itemstring="default:tree 1"}
local dropped = {get_guid=function() return "wood-guid" end,
	get_luaentity=function() return dropped_entity end}
freeminer_villagers = {
	register_job_handler=function(name, fn) assert(name == "gather"); handler=fn end,
	check_gather_job=function() if valid and current.name == check.expected.name then return check end end,
	get=function() return {resource_areas={{id="woodlot",kind="wood",
		min={x=-8,y=-8,z=-8},max={x=8,y=8,z=8}}}} end,
	_load=function() return freeminer_villagers.get() end,
	area_for=function(village,area_id)
		for _,area in ipairs(village.resource_areas or {}) do
			if area.id==area_id then return area end
		end
	end,
	in_approved_area=function(_, pos, area_id)
		return (area_id == "woodlot" or area_id == "quarry") and
			pos.x >= -8 and pos.x <= 8 and pos.y >= -8 and pos.y <= 8 and
			pos.z >= -8 and pos.z <= 8
	end,
	get_claimed_gather_job=function()
		return {kind="gather",harvest_phase=phase,source_guid=source_guid,work_pos=work,
			actor="alice",expected=check.expected}
	end,
	prepare_gather_harvest=function() phase="prepared"; return true end,
	finish_gather_harvest=function(_, _, _, _, guid) phase="harvested"; source_guid=guid; return true end,
	disperse_harvest=function(_, _, _, _, _, _, _, direct)
		assert(direct==true,"native player-style dig should commit its observed drops directly")
		phase="harvested"; source_guid="wood-guid"; return true
	end,
	get_resident_carry=function() return carry end,
	pickup_dropped_item=function(_, _, _, _, _, source)
		assert(source == dropped); carry={stack="default:tree 1",transfer={}}; return true
	end,
	queue_delivery=function() return 9 end,
	is_food_resource=function() return false end,
	unmet_stock_count=function(shortage)
		local locked = shortage.locked or shortage.reserved or 0
		return math.max(0, (shortage.shortage or 0) - locked - (shortage.carried or 0))
	end,
}
core = {
	get_modpath=function(name)
		if name == "default" then return "default" end
		return "mods/freeminer/freeminer_villagers"
	end,
	pos_to_string=function(pos) return string.format("(%d,%d,%d)",pos.x,pos.y,pos.z) end,
	register_on_mods_loaded=function() end,
	log=function() end,
	get_item_group=function(name, group) return item_groups[name .. ":" .. group] or 0 end,
	get_node_drops=function() return {} end,
	get_node_or_nil=function(p)
		if p.x ~= work.x or p.z ~= work.z then
			if p.y == 0 then return below end
			return {name="air"}
		end
		if p.y == 2 then return above end
		if p.y == 0 then return below end
		return current
	end,
	in_approved_area=function(_, pos, area_id)
		return (area_id == "woodlot" or area_id == "quarry") and
			pos.x >= -8 and pos.x <= 8 and
			pos.y >= -8 and pos.y <= 8 and pos.z >= -8 and pos.z <= 8
	end,
	is_protected=function() return protected end,
	line_of_sight=function() if blocked then return false,{x=1,y=1,z=0} end return true end,
	registered_nodes={["default:tree"]={groups={}, walkable=true, on_dig=function(_, node, digger)
		assert(node.name == "default:tree" and digger == worker)
		dug=dug+1; current={name="air",param2=0}
	end}},
	registered_items={[""]={tool_capabilities={}}},
	get_dig_params=function() return {diggable=can_dig,time=3.5} end,
	get_us_time=function() return clock*1000000 end,
	get_objects_inside_radius=function() return dug > 0 and {dropped} or {} end,
	node_dig=function(pos,node,digger)
		local def=core.registered_nodes[node.name]
		if not def or not def.on_dig then return false end
		def.on_dig(pos,node,digger)
		return true
	end,
}
ItemStack=function(value) return {get_name=function() return value:match("^%S+") end} end
dofile("mods/freeminer/freeminer_villagers/fm_async_jobs.lua")
dofile("mods/freeminer/freeminer_villagers/fm_default_gather.lua")
freeminer_villagers.worker_dig_tool=function()
	return {available=can_dig,time=3.5,source="wield"}
end
local lease = {job_id=1, token=1}
local function run() return handler({},worker,"village","worker",lease) end
assert(run() == "wait")
clock=3; assert(run() == "wait" and dug == 0)
protected=true; assert(run() == "retry" and dug == 0)
protected=false; blocked=true; assert(run() == "retry" and dug == 0)
blocked=false; valid=false; assert(run() == "retry" and dug == 0)
valid=true; above={name="default:tree"}; assert(run() == "retry" and dug == 0)
above={name="air"}; below={name="air"}; assert(run() == "retry" and dug == 0)
below={name="default:tree"}; can_dig=false; assert(run() == "retry" and dug == 0)
can_dig=true; clock=4; assert(run() == "done" and dug == 1 and phase == "harvested")
assert(source_guid == "wood-guid")
assert(run() == "wait" and carry.transfer)
assert(run() == "wait" and dug == 1)
carry.transfer=nil
assert(run() == "done" and dug == 1)
carry={stack=""}
dropped.get_pos=function() return {x=3.35,y=0,z=0} end
freeminer_villagers.near=function(a,b,r)
	return (a.x-b.x)^2+(a.y-b.y)^2+(a.z-b.z)^2<=r*r
end
freeminer_villagers.gather_pickup_visible=function() return true end
freeminer_villagers.get_claimed_gather_job=function()
	return {harvest_phase="harvested",source_guid="wood-guid",work_pos=work,
		actor="alice",expected=check.expected,target={x=1,y=1,z=0}}
end
assert(run()=="wait" and carry.transfer)
dropped.get_pos=nil
phase=nil; source_guid=nil; carry={stack=""}; dug=0; clock=10
current={name="default:stone",param2=0}; above={name="air"}; below={name="default:stone"}
check={kind="gather",area_id="quarry",work_pos=work,expected={name="default:stone",param2=0},drop_name="default:cobble"}
dropped_entity.itemstring="default:cobble 1"
freeminer_villagers.get=function() return {resource_areas={{id="quarry",kind="stone"}}} end
freeminer_villagers.check_gather_job=function() return check end
freeminer_villagers.get_claimed_gather_job=function()
	return {kind="gather",harvest_phase=phase,source_guid=source_guid,work_pos=work,
		actor="alice",expected=check.expected,drop_name=check.drop_name}
end
tool={get_name=function() return "default:pick_wood" end, get_wear=function() return 0 end,
	get_tool_capabilities=function() return {} end, to_string=function() return "default:pick_wood" end}
local quarry_job={kind="gather",expected={name="default:stone",param2=0},drop_name="default:cobble"}
check={area_id="quarry",work_pos=work,expected=quarry_job.expected,drop_name=quarry_job.drop_name}
freeminer_villagers.get=function() return {resource_areas={{id="quarry",kind="stone"}}} end
phase,source_guid,carry=nil,nil,{stack=""}
current={name="default:stone",param2=0}
below={name="default:stone"}
core.registered_nodes["default:stone"]={groups={},walkable=true,on_dig=function(_, node, digger)
	assert(node.name == "default:stone" and digger == worker)
	dug=dug+1; current={name="air",param2=0}
end}
can_dig=false; assert(not freeminer_villagers.can_worker_gather(quarry_job, worker))
can_dig=true; assert(freeminer_villagers.can_worker_gather(quarry_job, worker))
above={name="default:stone"}; assert(run() == "retry" and dug == 0)
above={name="air"}; assert(run() == "wait")
clock=12; tool.to_string=function() return "default:pick_wood 1 100" end
assert(run() == "wait" and dug == 0)
clock=14; assert(run() == "wait" and dug == 0)
clock=16; assert(run() == "done" and dug == 1 and source_guid == "wood-guid")
freeminer_villagers.pickup_dropped_item=function(_, _, _, _, _, source, name)
	assert(source == dropped and name == "default:cobble"); return true
end
assert(run() == "wait")
below={name="default:tree"}
current={name="default:tree",param2=0}
local jobs, wanted, queued = {}, 2, 0
freeminer_villagers.get=function() return {resource_areas={{id="woodlot",kind="wood",actor="alice",
	min={x=-8,y=-8,z=-8},max={x=8,y=8,z=8}}}, jobs=jobs} end
freeminer_villagers.get_stock_shortages=function() return {{name="default:tree", shortage=wanted,
		desired=wanted,carried=0,pending_transfers=0}} end
freeminer_villagers.update_gather_priorities=function() return true end
freeminer_villagers.survey_resource_area=function(_, _, names, cursor, limit)
	assert(names[1] == "default:tree" and cursor == 0 and limit == 32)
	return {matches={{pos=work,name="default:tree"}}}
end
freeminer_villagers.is_gather_site_avoided=function() return false end
freeminer_villagers.queue_gather=function(_, area, pos, standing, name, planned, drop)
	assert(area == "woodlot" and name == "default:tree" and standing.x == 1 and planned and drop == name)
	queued=queued+1; jobs[#jobs+1]={kind="gather",expected={name=name}}; return queued
end
assert(freeminer_villagers.plan_default_gather("village") == 1)
assert(freeminer_villagers.plan_default_gather("village") == 2)
assert(not freeminer_villagers.plan_default_gather("village") and queued == 2)
freeminer_villagers.get=function() return {stockpile_start=true,
	resource_areas={{id="woodlot",kind="wood",actor="alice"}},jobs={}} end
assert(not freeminer_villagers.plan_default_gather("bootstrap") and queued == 2)
wanted=3
jobs={{kind="gather", expected={name="default:tree"}, harvest_phase="harvested",
	harvest_resident="worker", drop_name="default:tree"}}
freeminer_villagers.get=function() return {resource_areas={{id="woodlot",kind="wood",actor="alice"}},
	jobs=jobs, residents={worker={carried="default:tree 1"}}} end
freeminer_villagers.get_stock_shortages=function() return {{name="default:tree", shortage=3,
		desired=3, carried=1, pending_transfers=0}} end
assert(freeminer_villagers.plan_default_gather("village") == 3)
freeminer_villagers.get=function() return {resource_areas={{id="woodlot",kind="wood",actor="alice"}}, jobs=jobs} end
freeminer_villagers.get_stock_shortages=function() return {{name="default:tree", shortage=wanted,
		desired=wanted, carried=0, pending_transfers=0}} end
wanted=3; protected=true
assert(not freeminer_villagers.plan_default_gather("village") and queued == 3)
protected=false; jobs={}
freeminer_villagers.get=function() return {resource_areas={
	{id="inaccessible",kind="wood",actor="denied"},
	{id="woodlot",kind="wood",actor="alice"}}, jobs=jobs} end
freeminer_villagers.get_stock_shortages=function(_, actor)
	if actor == "denied" then return nil, "stockpile protected" end
	return {{name="default:tree", shortage=1, desired=1, carried=0, pending_transfers=0}}
end
local result, reason = freeminer_villagers.plan_default_gather("village")
assert(not result and reason == "stockpile protected")
assert(freeminer_villagers.plan_default_gather("village") == 4)
freeminer_villagers.get=function() return {resource_areas={
	{id="woodlot",kind="wood",actor="alice"},{id="quarry",kind="stone",actor="alice"}}, jobs={}} end
freeminer_villagers.get_stock_shortages=function() return {{name="default:cobble", shortage=1,
		desired=1, carried=0, pending_transfers=0}} end
freeminer_villagers.survey_resource_area=function(_, area, names)
	assert(area == "quarry" and names[1] == "default:stone")
	return {matches={{pos=work,name="default:stone"}}}
end
freeminer_villagers.get=function() return {resource_areas={
	{id="woodlot",kind="wood",actor="alice",min={x=-8,y=-8,z=-8},max={x=8,y=8,z=8}},
	{id="quarry",kind="stone",actor="alice",min={x=-8,y=-8,z=-8},max={x=8,y=8,z=8}}}, jobs={}} end
freeminer_villagers.queue_gather=function(_, area, _, _, name, planned, drop)
	assert(area == "quarry" and name == "default:stone" and planned and drop == "default:cobble")
	return 5
end
current={name="default:stone",param2=0};below={name="default:stone"}
assert(not freeminer_villagers.plan_default_gather("other"))
assert(freeminer_villagers.plan_default_gather("other") == 5)
freeminer_villagers.get=function() return {resource_areas={
	{id="quarry",kind="stone",actor="alice",min={x=-8,y=-8,z=-8},max={x=8,y=8,z=8}}},jobs={}} end
freeminer_villagers.get_stock_shortages=function() return {{name="default:cobble",shortage=1,
	desired=1,carried=0,pending_transfers=0}} end
freeminer_villagers.survey_resource_area=function() return {matches={{pos=work,name="default:stone"}}} end
local group_checks={"falling_node","water","lava"}
for _, group in ipairs(group_checks) do
	item_groups["default:stone:" .. group]=1
	freeminer_villagers.get=function() return {resource_areas={
		{id="quarry",kind="stone",actor="alice",min={x=-8,y=-8,z=-8},max={x=8,y=8,z=8}}},jobs={}} end
	assert(not freeminer_villagers.plan_default_gather("unsafe_" .. group),
		"mining must reject " .. group .. " floor support")
	item_groups["default:stone:" .. group]=nil
end
phase,source_guid,carry="harvested","expired-food",{stack=""}
current={name="default:stone",param2=0}
freeminer_villagers.get_claimed_gather_job=function()
	return {kind="gather",harvest_phase="harvested",source_guid="expired-food",
		work_pos=work,expected={name="default:stone",param2=0},
		actor="alice",drop_name="default:apple",loose_drop=true}
end
assert(run()=="done",
	"an expired loose-food pickup should finish instead of retrying against an unchanged node")
print("default gather tests passed")
