local village={meeting={x=0,y=10,z=0},setup_actor="v",building_wood="default:wood",
	residents={a={}},projects={},resource_areas={}}
local attempts={}
core={}
freeminer_villagers={_meal_values={},_house_plank_templates={["default:wood"]="starter_house_stairs"},
	_load=function() return village end,_save=function() return true end,
	get_template_bounds=function(name)
		if name=="starter_house_stairs" then return {min_x=-1,max_x=3,min_y=-1,max_y=3,min_z=0,max_z=3} end
		if name=="starter_house" then return {min_x=0,max_x=3,min_y=0,max_y=3,min_z=0,max_z=3} end
	end,
	add_build_project=function(_,name,origin,actor)
		attempts[#attempts+1]=name
		assert(origin.y==10 and actor=="v")
		if name=="starter_house" then
			village.projects["1"]={template=name}
			return 42
		end
	end,
	start_bootstrap_clearance=function() return false end}
dofile("mods/freeminer/freeminer_villagers/fm_growth.lua")
local job,origin=freeminer_villagers.plan_initial_housing("v")
assert(job==42 and origin.y==10)
assert(attempts[1]=="starter_house_stairs" and attempts[2]=="starter_house")
village.bootstrap_clearance={area_id="bootstrap_clearance"}
local advanced=false
freeminer_villagers.advance_bootstrap_clearance=function(id) assert(id=="v");advanced=true;return true end
assert(freeminer_villagers.plan_initial_housing("v") and advanced)
village.bootstrap_clearance=nil
village.projects={repair={repair=true,complete=false}}
attempts={}
job=freeminer_villagers.plan_initial_housing("v")
assert(job==42 and attempts[2]=="starter_house")
print("starter housing level-template fallback checks passed")
