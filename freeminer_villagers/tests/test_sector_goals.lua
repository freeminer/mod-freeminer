-- Sector goal graph receipts, bounded house admission and live invalidation.
local saved, bed_sequence, recruited = 0, 0, 0
local nodes, protected = {}, {}
local function key(pos) return pos.x..":"..pos.y..":"..pos.z end
local function copy(value)
	if type(value) ~= "table" then return value end
	local result = {} for k,v in pairs(value) do result[k] = copy(v) end return result
end
local function serialize(value)
	if type(value) ~= "table" then return type(value)..":"..tostring(value) end
	local names = {} for k in pairs(value) do names[#names+1] = k end
	table.sort(names,function(a,b) return tostring(a)<tostring(b) end)
	local parts = {}
	for _,k in ipairs(names) do parts[#parts+1] = tostring(k).."="..serialize(value[k]) end
	return "{"..table.concat(parts,",").."}"
end
local origin = {x=32,y=10,z=0}
local village = {
	id="v",version=1,meeting={x=0,y=10,z=0},stockpile={x=0,y=10,z=0},
	setup_actor="alice",building_wood="default:wood",residents={},beds={},jobs={},next_job=1,
	next_project=1,projects={},goals={},population_cap=8,
	sectors={east={id="east",anchor=copy(origin),actor="alice",
		boundary={min={x=24,y=6,z=-8},max={x=40,y=14,z=8}},
		population_base=4,population_target=8,road_ready=false,
		path={source_road={x=30,y=10,z=0},entrance={x=33,y=10,z=0}}}},
}
for index=1,4 do village.residents["resident_"..index]={bed={x=index,y=1,z=0}} end
core = {
	get_gametime=function() return 100 end,
	serialize=serialize,
	is_protected=function(pos) return protected[key(pos)] == true end,
	get_node_or_nil=function(pos) return nodes[key(pos)] end,
	native_mob_has_ground_path=function() return true end,
}
local function position(pos)
	return type(pos)=="table" and type(pos.x)=="number" and type(pos.y)=="number" and
		type(pos.z)=="number" and copy(pos) or nil
end
local api = {
	_copy=copy,_position=position,
	near=function(a,b) return a and b and a.x==b.x and a.y==b.y and a.z==b.z end,
	is_safe_node_position=function(pos) return position(pos) ~= nil end,
	_load=function(id) assert(id=="v"); return village end,
	sector_for_origin=function(current,pos,id)
		local boundary=current.sectors[id] and current.sectors[id].boundary
		return boundary and pos.x>=boundary.min.x and pos.x<=boundary.max.x and
			pos.y>=boundary.min.y and pos.y<=boundary.max.y and
			pos.z>=boundary.min.z and pos.z<=boundary.max.z and id or nil
	end,
	_save=function(current) assert(current==village); saved=saved+1; return true end,
	_house_plank_templates={["default:wood"]="test_house"},
	sector_housing_offsets=function(v)
		local result={}
		for _,plot in ipairs({{-6,-6},{-6,2},{2,-6},{2,2}}) do
			result[#result+1]={x=origin.x+plot[1],z=origin.z+plot[2]}
		end
		return result
	end,
	get_build_template_definition=function(template,definition)
		return definition or {steps={}}
	end,
	get_template_cells=function() return {{pos={x=1,y=1,z=1},bed=true}} end,
	inspect_bed=function(_,bed) return bed.usable == true end,
	guest_bed_is_reserved=function() return false end,
	_meal_values={bread=1},
	get_food_reserve=function() return {reliable=true,meals=99} end,
}
freeminer_villagers=api
function api.plan_goal_house(id,sector_id,slot,origin,template,grade_retry)
	assert(not village.goal_house_target,"duplicate goal target")
	village.goal_house_target={sector_id=sector_id,slot=slot,origin=copy(origin),template=template,
		sector_grade_retry=grade_retry or nil}
	return api.plan_plot(id,template)
end
function api.plan_plot(id,template)
	local target=assert(village.goal_house_target)
	local id_=tostring(village.next_project)
	village.next_project=village.next_project+1
	village.projects[id_]={id=id_,template=template,origin=copy(target.origin),
		sector_id=target.sector_id,sector_slot=target.slot,
		sector_grade_retry=target.sector_grade_retry,actor="alice",complete=false}
	village.goal_house_target=nil
	assert(api._save(village))
	return tonumber(id_)
end
function api.recruit_resident(id,bed_id)
	recruited=recruited+1
	local ids={} for id_ in pairs(village.beds or {}) do ids[#ids+1]=id_ end table.sort(ids)
	local first
	for _,candidate in ipairs(ids) do
		if village.beds[candidate].resident == nil then first=candidate;break end
	end
	assert(first, "no vacant bed for recruit "..recruited)
	assert(village.beds[first].resident==nil)
	village.beds[first].resident="arrival_"..recruited
	village.residents["arrival_"..recruited]={bed=copy(village.beds[first].pos)}
	return {guid=recruited},village.beds[first].resident
end
local function set_bed(project)
	project.complete=true
	bed_sequence=bed_sequence+1
	local id="bed_"..bed_sequence
	local pos={x=project.origin.x+1,y=project.origin.y+1,z=project.origin.z+1}
	village.beds[id]={id=id,pos=pos,usable=true}
	nodes[key(pos)]={name="test:bed",param2=0}
end
local function complete_road()
	village.sectors.east.road_ready=true
	village.sectors.east.road_project_id="road"
	village.sectors.east.road_cells={{x=32,y=10,z=0},{x=33,y=10,z=0}}
	village.sectors.east.road_surfaces={
		["32:10:0"]={name="default:cobble",param2=0},
		["33:10:0"]={name="default:stonebrick",param2=0},
	}
	village.sectors.east.road_entrance={x=33,y=10,z=0}
	village.projects.road={id="road",template="test_road",origin={x=32,y=10,z=0},
		complete=true,template_definition={version=1,steps={
			{pos={x=0,y=0,z=0},node={name="default:cobble"}},
			{pos={x=1,y=0,z=0},node={name="default:stonebrick"}},
		}}}
	for _,cell in ipairs(village.sectors.east.road_cells) do
		nodes[key(cell)]=village.sectors.east.road_surfaces[key(cell)]
	end
end
complete_road()
-- A newer failed slot record must not hide an older failed slot in pairs() order.
for index,slot in ipairs({1,2}) do
	local pos=slot==1 and {x=26,y=10,z=-6} or {x=26,y=10,z=2}
	village.projects["failed_"..index]={id=89+index,complete=true,grade_failed=true,
		sector_id="east",sector_slot=slot,origin=pos}
end
dofile("mods/freeminer/freeminer_villagers/fm_goal_tree.lua")
dofile("mods/freeminer/freeminer_villagers/fm_sector_goal_data.lua")
dofile("mods/freeminer/freeminer_villagers/fm_sector_goals.lua")
local goal
for slot=1,4 do
	local job,reason=api.reconcile_sector_goals("v",8)
	assert(job==slot,tostring(job)..": "..tostring(reason))
	goal=village.goals["sector:east"]
	assert(goal.steps.road.status=="complete")
	local created=village.projects[tostring(slot)]
	assert(created and created.sector_slot==slot,"goal admitted the wrong sector plot")
	if slot <= 2 then
		assert(created.sector_grade_retry==true and created.origin.y==7,
			"failed grade must admit one bounded lower-floor alternative")
	end
	set_bed(created)
end
for expected=5,8 do
	local job,reason=api.reconcile_sector_goals("v",8)
	assert(job==1,"recruit "..expected.." returned "..tostring(job)..": "..tostring(reason))
	local count=0 for _ in pairs(village.residents) do count=count+1 end
	assert(count==expected)
end
goal=village.goals["sector:east"]
assert(goal.phase=="complete" and goal.steps.houses.status=="complete" and
	goal.steps.recruit.status=="complete")
assert(goal.steps.houses.receipt.count==4)
local saved_keys = 0 for _ in pairs(goal.steps) do saved_keys=saved_keys+1 end
assert(saved_keys==3,"only three aggregate sector steps should be saved")
local before=0 for _ in pairs(village.projects) do before=before+1 end
local first_pos=village.sectors.east.road_cells[1]
nodes[key(first_pos)]={name="air",param2=0}
assert(api.reconcile_sector_goals("v",8)==0)
goal=village.goals["sector:east"]
assert(goal.phase=="access")
assert(goal.steps.road.status=="planned" and goal.steps.road.receipt==nil)
assert(goal.steps.houses.status=="planned","lost access must invalidate dependent work")
assert(goal.steps.recruit.receipt==nil)
local count=0 for _ in pairs(village.projects) do count=count+1 end
assert(count==before and recruited==4)
nodes[key(first_pos)]={name="default:cobble",param2=0}
assert(api.reconcile_sector_goals("v",8)==0)
assert(village.goals["sector:east"].phase=="complete")
assert(saved>0)
local commands={}
core.register_chatcommand=function(name,spec) commands[name]=spec end
dofile("mods/freeminer/freeminer_villagers/fm_goal_commands.lua")
local command_ok,report=commands.village_goal.func("admin","v east")
assert(command_ok and report:match("complete") and report:match("verified_population"),tostring(report))
assert(report:match("road") and report:match("houses") and report:match("recruit"))
local missing_ok,missing=commands.village_goal.func("admin","v invalid_sector")
assert(missing_ok and missing:match("Unknown goal"))
print("sector access, four houses, recruitment receipts and live invalidation passed")

