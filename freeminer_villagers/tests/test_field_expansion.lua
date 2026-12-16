-- Run from the repository root with lua.
local village
local irrigation = true
local path = true
local protected = false
local path_batches = 0
local path_batch_targets = 0
local path_batch_positions
local path_single_calls = 0
core = {
	registered_nodes={air={buildable_to=true,walkable=false}},
	get_node_or_nil=function(pos)
		return {name=pos.y==1 and "default:dirt" or "air",param2=0}
	end,
	get_item_group=function(name,group)
		return group=="soil" and name=="default:dirt" and 1 or 0
	end,
	is_protected=function() return protected end,
	native_mob_has_ground_path=function() path_single_calls=path_single_calls+1; return path end,
	native_mob_has_ground_paths=function(_, targets)
		path_batches=path_batches+1
		path_batch_targets=#targets
		path_batch_positions=targets
		local routes={}
		for i=1,#targets do routes[i]=path end
		return routes
	end,
}

local function copy(value)
	if type(value)~="table" then return value end
	local result={} for k,v in pairs(value) do result[k]=copy(v) end return result
end
freeminer_villagers = {
	_copy=copy,
	is_safe_node_position=function(pos)
		return type(pos)=="table" and pos.x~=nil and pos.y~=nil and pos.z~=nil
	end,
	_load=function() return village end,
	_save=function(value) village=value; return true end,
	area_for=function(record,id)
		for _,area in ipairs(record.resource_areas) do if area.id==id then return area end end
	end,
	inside_village=function() return true end,
	get_template_bounds=function() return nil end,
	default_wheat_irrigation_near=function() return irrigation end,
	is_default_crop_climate_suitable=function() return true end,
	find_standing=function(pos) return {x=pos.x,y=pos.y,z=pos.z} end,
	line_to_node_clear=function() return true end,
	set_resource_areas=function(_, areas, expansion)
		if #areas>8 then return false end
		village.resource_areas=areas
		if expansion then
			village.field_expansions=village.field_expansions or {}
			village.field_expansions[expansion.id]={parent=expansion.parent}
			village.next_field_expansion=expansion.next_sequence
			village.field_expansion_cursor=expansion.cursor
			village.last_field_expansion=expansion.observed_at
			village.food.field_low_checks=0
		end
		return true
	end,
}
dofile("mods/freeminer/freeminer_villagers/fm_field_expansion.lua")
local api=freeminer_villagers
local function reset(fields)
	village={id="v",setup_actor="alice",stockpile_start=false,projects={},
		resource_areas=fields or {{id="original",kind="field",actor="alice",
			min={x=0,y=1,z=0},max={x=3,y=1,z=0}}},food={}}
	irrigation=true path=true protected=false
	path_batches=0 path_batch_targets=0 path_batch_positions=nil path_single_calls=0
end
local short_food={reliable=true,residents=2,daily_budget=6,meals=1}
reset()
assert(not api.observe_food_reserve("v",short_food,0))
assert(village.food.field_low_checks==1 and #village.resource_areas==1)
assert(not api.observe_food_reserve("v",short_food,0))
assert(village.food.field_low_checks==1,"duplicate timestamps must not add a shortage check")
assert(not api.observe_food_reserve("v",short_food,60))
assert(village.food.field_low_checks==2 and #village.resource_areas==1)
local id,area=api.observe_food_reserve("v",short_food,120)
assert(id=="field_ext_1" and area.kind=="field")
assert(path_batches==1 and path_batch_targets==2 and path_single_calls==0)
assert(path_batch_positions[1].x==4 and path_batch_positions[2].x==5 and
	path_batch_positions[1].z==0 and path_batch_positions[2].z==0)
assert(area.min.x==4 and area.max.x==5 and area.min.z==0 and area.max.z==0 and
	#village.resource_areas==2)
assert(village.food.field_low_checks==0 and village.field_expansions.field_ext_1.parent=="original")
-- A healthy budget clears the deficit counter. Uncertain pending transfers
-- also do not count as a reliable shortage or trigger admission.
local enough={reliable=true,residents=2,daily_budget=6,meals=6}
api.observe_food_reserve("v",enough,180)
assert(village.food.field_low_checks==0)
api.observe_food_reserve("v",short_food,240)
local uncertain={reliable=false,residents=2,daily_budget=6,meals=0}
api.observe_food_reserve("v",uncertain,300)
assert(village.food.field_low_checks==0)
local second=assert(api.designate_food_field("v","field_ext_1"))
assert(second=="field_ext_2")
assert(not api.designate_food_field("v","field_ext_2"))
assert(not api.observe_food_reserve("v",short_food,20000))

reset()
protected=true
assert(not api.designate_food_field("v","original"))
protected=false
irrigation=false
assert(not api.designate_food_field("v","original"))
irrigation=true
path=false
assert(not api.designate_food_field("v","original"))
path=true
reset({{id="original",kind="field",actor="other",
	min={x=0,y=1,z=0},max={x=3,y=1,z=0}}})
assert(not api.designate_food_field("v","original"))
reset()
core.native_mob_has_ground_paths=nil
assert(api.designate_food_field("v","original"))
assert(path_single_calls==2,"rejected batch API must retain single-route fallback")
reset({})
assert(not api.observe_food_reserve("v",short_food,0))
assert(not api.observe_food_reserve("v",short_food,60))
assert(not api.observe_food_reserve("v",short_food,120))
assert(village.food.field_low_checks==3 and #village.resource_areas==0)
print("field expansion food, irrigation, protection and route checks passed")
