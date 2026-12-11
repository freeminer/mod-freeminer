-- Quarry rim selection, durable admission and shared road verification.
-- Real worker construction is covered by test_village_work.lua.
local function copy(value)
	if type(value)~="table" then return value end
	local result={}
	for key,entry in pairs(value) do result[key]=copy(entry) end
	return result
end
local function pos(x,y,z) return {x=x,y=y,z=z} end
local function same(a,b)
	return a and b and a.x==b.x and a.y==b.y and a.z==b.z
end
local records,settings,opts={},{},{}
local api
api={_copy=copy,
	_load=function(id)
		local result=copy(records[id])
		if result then result.id=id end
		return result
	end,
	_save=function(village) records[village.id]=copy(village); return true end,
	_position=function(p)
		return p and type(p.x)=="number" and type(p.y)=="number" and
			type(p.z)=="number" and copy(p) or nil
	end,
	is_safe_node_position=function(p) return freeminer_villagers._position(p)~=nil end,
	inside_village=function() return true end,
	area_for=function(v,id)
		for _,area in ipairs(v.resource_areas or {}) do if area.id==id then return area end end
	end,
	find_standing=function(point,actor)
		if opts.unloaded or opts.no_standing then return nil end
		local below=pos(point.x,point.y-1,point.z)
		local node=core.get_node_or_nil(point)
		local ground=core.get_node_or_nil(below)
		local head=core.get_node_or_nil(pos(point.x,point.y+1,point.z))
		local ground_def=ground and core.registered_nodes[ground.name]
		local head_def=head and core.registered_nodes[head.name]
		if not node or node.name~="air" or not head_def or head_def.walkable or
				not ground_def or not ground_def.walkable or
				core.is_protected(point,actor) or core.is_protected(below,actor) then return nil end
		return copy(point)
	end,
	get_stockpile=function()
		return settings.stockpile and copy(settings.stockpile) or nil
	end,
	add_build_project=function(id,template,origin,actor,rotation,on_created)
		if opts.fail_project then return nil end
		local v=records[id]
		local project_id=tostring(v.next_project or 1)
		v.projects[project_id]={id=project_id,complete=false,origin=copy(origin),rotation=rotation}
		if on_created and not on_created(v,project_id) then return nil end
		if not api._save(v) then return nil end
		records[id].next_project=(records[id].next_project or 1)+1
		if opts.defer_job then opts.defer_job=nil return nil end
		return "job_"..project_id
	end,
	set_resource_areas=function(id,areas)
		records[id].resource_areas=copy(areas)
		return true
	end,
}
freeminer_villagers=api
api.find_service_road_link=function(village,entrance,actor)
	settings.trace[#settings.trace+1]=entrance and copy(entrance)
	if not entrance then return nil,"invalid entrance" end
	if opts.route_reject and same(entrance,opts.route_reject) then return nil,"rim unavailable" end
	if opts.fail_route then return nil,"corridor unavailable" end
	local cell=pos(entrance.x,entrance.y-1,entrance.z)
	return {template="road",stair_template="stair_link",stair_param2=0,rotation=0,
		cells={cell},origin=copy(cell),entrance=copy(entrance),source_road=pos(0,2,0),
		area={id="road",kind="road",actor=actor,min=copy(cell),max=copy(entrance)}}
end
core={
	registered_nodes={air={walkable=false},["default:dirt"]={walkable=true},
		["default:gravel"]={walkable=true},["default:stone"]={walkable=true}},
	get_node_or_nil=function(point)
		if opts.unloaded then return nil end
		local quarry=records.town.service_paths and records.town.service_paths.quarry
		local project=quarry and records.town.projects[quarry.project_id]
		if same(point,pos(5,6,0)) and project and project.complete then
			return {name=opts.road_name or "default:gravel",param2=opts.road_param2 or 0}
		end
		return {name=(point.y==5 or point.y==4) and "default:dirt" or "air",param2=0}
	end,
	get_item_group=function() return 0 end,
	is_protected=function(point)
		return opts.protect_all or (opts.protected_point and same(point,opts.protected_point)) or false
	end,
	native_mob_has_ground_path=function(source,target)
		settings.route_target=copy(target)
		return opts.reachable~=false
	end,
}
function ItemStack(value)
	if type(value)=="table" then return value end
	local name,count=value:match("^([^ ]+)%s*(%d*)$")
	return {get_name=function() return name or "" end,get_count=function() return tonumber(count) or 0 end}
end

local function reset()
	records.town={id="town",meeting=pos(0,1,0),stockpile=pos(0,1,0),setup_actor="alice",
		resource_areas={
			{id="road",kind="road",actor="alice",min=pos(0,2,0),max=pos(0,2,0)},
			{id="quarry",kind="stone",actor="alice",min=pos(6,0,-2),max=pos(10,6,2)},
		},projects={},next_project=1}
	settings,opts={stockpile={"default:gravel 4"},trace={}},{}
end
local function started()
	return api.start_quarry_road_link("town","quarry")
end
dofile("mods/freeminer/freeminer_villagers/fm_service_paths.lua")

reset()
opts.defer_job=true
local ok,project_id=started()
assert(ok==true and project_id=="1" and not opts.defer_job)
local path=records.town.service_paths.quarry
assert(path.kind=="stone" and path.quarry_id=="quarry" and
	path.entrance.x==5 and path.entrance.y==7 and path.entrance.z==0)
assert(path.area.id=="quarry_road_1" and not path.ready)
assert(records.town.projects["1"] and not records.town.projects["1"].complete)
local duplicate,duplicate_reason=started()
assert(not duplicate and duplicate_reason=="quarry approach already exists")

reset()
opts.route_reject=pos(5,7,0)
assert(started())
assert(settings.trace[1].x==5 and settings.trace[2].x==8 and settings.trace[2].z==-3)
assert(records.town.service_paths.quarry.entrance.x==8)
reset()
opts.protect_all=true
assert(not started() and #settings.trace==0)
reset()
opts.unloaded=true
assert(not started() and not records.town.service_paths)
reset()
opts.no_standing=true
assert(not started() and not records.town.projects["1"])
reset()
opts.fail_route=true
assert(not started() and not records.town.service_paths)
reset()
settings.stockpile=nil
assert(not started() and not records.town.service_paths)
reset()
settings.stockpile={"default:gravel 0"}
assert(not started())
reset()
opts.fail_project=true
assert(not started() and not records.town.service_paths)
reset()
records.town.resource_areas[#records.town.resource_areas+1]={
	id="field_a",kind="field",actor="alice",min=pos(15,5,0),max=pos(15,5,0)}
assert(not api.start_quarry_road_link("town","field_a"))
records.town.resource_areas[2].actor="other"
assert(not started())
records.town.resource_areas[2].actor="alice"
assert(api.start_field_road_link("town","field_a"))

-- A legacy record without an explicit kind remains a field, not another quarry.
reset()
records.town.service_paths={wheat={ready=true}}
assert(started())
reset()
records.town.service_paths={wheat={ready=false}}
local pending_job,pending_reason=started()
assert(not pending_job and pending_reason=="another service path is pending")
reset()
records.town.service_paths={first={ready=true},second={ready=true,kind="field"}}
records.town.resource_areas[#records.town.resource_areas+1]={
	id="field_c",kind="field",actor="alice",min=pos(15,5,0),max=pos(15,5,0)}
local field_job,field_reason=api.start_field_road_link("town","field_c")
assert(not field_job and field_reason=="field approach limit reached")
reset()
reset()
assert(started())
records.town.projects["1"].complete=true
opts.road_name="default:stone"
local changed,changed_reason=api.advance_service_paths("town")
assert(not changed and changed_reason=="quarry approach changed or became protected; repair is required")
opts.road_name=nil
opts.protected_point=pos(5,6,0)
assert(not api.advance_service_paths("town"))
assert(not records.town.service_paths.quarry.ready)
reset()
records.town.resource_areas[#records.town.resource_areas+1]={
	id="other_quarry",kind="stone",actor="alice",min=pos(20,0,-2),max=pos(24,6,2)}
assert(started())
records.town.service_paths.quarry.ready=true
assert(not api.start_quarry_road_link("town","other_quarry"))

-- Alternate an unserviceable field and a viable quarry in one bounded pass.
reset()
local v=records.town
v.stockpile_start=true
v.resource_areas[#v.resource_areas+1]={
	id="unsafe_field",kind="field",actor="other",min=pos(15,4,0),max=pos(15,4,0)}
local automatic_job,automatic_project=api.advance_service_paths("town")
local delivered=records.town
assert(automatic_job and automatic_project=="1" and delivered.service_paths.quarry)
assert(not delivered.service_paths.unsafe_field and delivered.projects["1"])
print("quarry entrance, durable road admission and verification checks passed")
