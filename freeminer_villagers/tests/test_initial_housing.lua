local village={meeting={x=0,y=10,z=0},setup_actor="v",building_wood="default:wood",
	residents={a={}},projects={},resource_areas={}}
local attempts, accepted_origin = {}, nil
core={}
freeminer_villagers={_meal_values={},_house_plank_templates={["default:wood"]="starter_house_stairs"},
	_load=function() return village end,_save=function() return true end,
	get_template_bounds=function(name)
		if name=="starter_house_stairs" or name=="starter_house_stairs_flexible" then
			return {min_x=-1,max_x=3,min_y=-1,max_y=3,min_z=0,max_z=3}
		end
		if name=="starter_house" or name=="starter_house_flexible" then
			return {min_x=0,max_x=3,min_y=0,max_y=3,min_z=0,max_z=3}
		end
		if name=="bootstrap_cistern" then return {min_x=-1,max_x=1,min_y=0,max_y=0,min_z=-1,max_z=1} end
	end,
	add_build_project=function(_,name,origin,actor)
		attempts[#attempts+1]={name=name,origin=origin}
		assert(origin.y==10 and actor=="v")
		if (name=="starter_house" or name=="starter_house_flexible") and (not accepted_origin or
				(origin.x==accepted_origin.x and origin.z==accepted_origin.z)) then
			village.projects["1"]={template=name}
			return 42
		end
	end,
	start_bootstrap_clearance=function() return false end}
dofile("mods/freeminer/freeminer_villagers/fm_growth.lua")
local job,origin=freeminer_villagers.plan_initial_housing("v")
assert(job==42 and origin.y==10)
assert(attempts[1].name=="starter_house")
village.bootstrap_clearance={area_id="bootstrap_clearance"}
local advanced=false
freeminer_villagers.advance_bootstrap_clearance=function(id) assert(id=="v");advanced=true;return true end
assert(freeminer_villagers.plan_initial_housing("v") and advanced)
village.bootstrap_clearance=nil
village.projects={repair={repair=true,complete=false}}
attempts={}
job=freeminer_villagers.plan_initial_housing("v")
assert(job==42 and attempts[1].name=="starter_house")

-- A starter house must not reserve the cistern's footprint for clearance.
village.projects={cistern={template="bootstrap_cistern",origin={x=8,y=10,z=0}}}
accepted_origin={x=0,z=6}
attempts={}
job,origin=freeminer_villagers.plan_initial_housing("v")
assert(job==42 and origin.x==0 and origin.z==6,
	"housing should skip the active cistern footprint and use the next clear plot")
assert(attempts[1].name=="starter_house" and
	attempts[1].origin.x==0 and attempts[1].origin.z==6)
village.projects={}
village.resource_areas={}
village.initial_house_cursor=0
accepted_origin=nil
attempts={}
freeminer_villagers._house_plank_templates["default:wood"]="starter_house_stairs_flexible"
freeminer_villagers._house_variant_families={
	starter_house_stairs_flexible={"starter_house_stairs_flexible","starter_house_flexible"},
}
freeminer_villagers._copy=function(value)
	if type(value)~="table" then return value end
	local result={};for k,v in pairs(value) do result[k]=v end;return result
end
freeminer_villagers._position=function(pos)
	return type(pos)=="table" and type(pos.x)=="number" and type(pos.y)=="number" and
		type(pos.z)=="number" and pos or nil
end
freeminer_villagers.house_layout_alternatives=function(id)
	return freeminer_villagers._house_variant_families[id] or {id}
end
freeminer_villagers.house_layout_same_family=function(first,second)
	if first==second then return true end
	for _,id in ipairs(freeminer_villagers.house_layout_alternatives(first)) do
		if id==second then return true end
	end
	return false
end
dofile("mods/freeminer/freeminer_villagers/fm_flexible_layout.lua")
job=freeminer_villagers.plan_initial_housing("v")
assert(job==42 and #attempts==1 and attempts[1].name=="starter_house_flexible" and
	village.projects["1"].template=="starter_house_flexible",
	"the registered level variant must be tried once, before the flexible stair variant")
print("starter housing level-template fallback checks passed")
