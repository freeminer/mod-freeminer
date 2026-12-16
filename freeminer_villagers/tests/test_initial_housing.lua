local village={meeting={x=0,y=10,z=0},setup_actor="v",building_wood="default:wood",
	residents={a={}},projects={},resource_areas={}}
local attempts, accepted_origin = {}, nil
core={}
freeminer_villagers={_meal_values={},_house_plank_templates={["default:wood"]="starter_house_stairs"},
	_load=function() return village end,_save=function() return true end,
	get_template_bounds=function(name)
		if name=="starter_house_stairs" then return {min_x=-1,max_x=3,min_y=-1,max_y=3,min_z=0,max_z=3} end
		if name=="starter_house" then return {min_x=0,max_x=3,min_y=0,max_y=3,min_z=0,max_z=3} end
		if name=="bootstrap_cistern" then return {min_x=-1,max_x=1,min_y=0,max_y=0,min_z=-1,max_z=1} end
	end,
	add_build_project=function(_,name,origin,actor)
		attempts[#attempts+1]={name=name,origin=origin}
		assert(origin.y==10 and actor=="v")
		if name=="starter_house" and (not accepted_origin or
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
print("starter housing level-template fallback checks passed")
