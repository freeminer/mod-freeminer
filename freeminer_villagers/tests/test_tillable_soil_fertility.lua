local api = {}
freeminer_villagers = api
farming = {registered_plants={wheat={fertility={"grassland"},steps=8}}}
default = {weather=true}
local nodes = {
	["default:dirt"]={groups={soil=1},soil={base="default:dirt",
		dry="farming:soil",wet="farming:soil_wet"}},
	["farming:soil"]={groups={soil=2}},
	["farming:soil_wet"]={groups={soil=3,grassland=1}},
	["farming:wheat_1"]={minlight=10},
	air={groups={}},
}
core = {
	registered_nodes=nodes,
	registered_items={"farming:seed_wheat"},
	get_item_group=function(name, group)
		return nodes[name] and nodes[name].groups and nodes[name].groups[group] or 0
	end,
	get_node_or_nil=function(pos)
		return pos.y==0 and {name="default:dirt"} or {name="air"}
	end,
	get_node_light=function(_,timeofday)
	assert(timeofday==0.5, "crop suitability should use daytime light")
	return 15
	end,
	is_protected=function() return false end,
}
dofile("mods/freeminer/freeminer_villagers/fm_resources.lua")
local soil={x=0,y=0,z=0}
api.get=function()
	return {resource_areas={{id="field",kind="field",actor="village",
		min={x=0,y=0,z=0},max={x=0,y=0,z=0}}}}
end
api.survey_resource_area=function()
	return {matches={{pos=soil,name="default:dirt"}},examined=1}
end
api.is_safe_node_position=function() return true end
api.default_wheat_irrigation_near=function() return true end
assert(api.is_default_crop_climate_suitable("farming:seed_wheat", soil))
local result=assert(api.survey_default_tillable_field(
	"village","field",0,1,"farming:seed_wheat"))
assert(#result.tillable==1 and result.tillable[1].soil.x==soil.x and
	result.tillable[1].soil.y==soil.y and result.tillable[1].soil.z==soil.z)
print("pre-till fertility checks use prepared wet soil")
