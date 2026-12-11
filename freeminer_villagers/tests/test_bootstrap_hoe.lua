-- Run from the repository root with lua.
local village = {jobs={},residents={a={role="farmer"},b={role="builder"}},
	resource_areas={{id="field",kind="field",actor="village",min={x=0,y=0,z=0},
		max={x=2,y=0,z=2}}}}
local stock = {"farming:seed_wheat", "farming:hoe_wood"}
local function stack(value)
	return {get_name=function() return value or "" end,is_empty=function() return not value or value=="" end}
end
ItemStack = stack
local wield = {a="",b="farming:hoe_wood"}
local objects = {}
for _, id in ipairs({"a","b"}) do
	objects[id] = {get_wielded_item=function() return stack(wield[id]) end}
end
local tilled, pickups
core = {registered_items={["farming:hoe_wood"]={}}}
freeminer_villagers = {
	register_job_handler=function() end,
	get=function() return village end,
	get_active_resident=function(_, id) return objects[id] end,
	is_resident_busy=function() return false end,
	survey_default_wheat_field=function() return {plantable={}} end,
	survey_default_tillable_field=function() return {tillable={{soil={x=1,y=0,z=1}}}} end,
	get_stockpile=function() return stock end,
	get_stockpile_slot_locks=function() return {} end,
	is_default_crop_climate_suitable=function() return true end,
	is_till_site_avoided=function() return false end,
	find_standing=function() return {x=2,y=1,z=1} end,
	line_to_node_clear=function() return true end,
	queue_wheat_till=function(_, _, _, _, resident) tilled=resident; return 42 end,
	queue_tool_pickup=function(_, resident) pickups=resident; return 43 end,
}
dofile("mods/freeminer/freeminer_villagers/fm_default_farm.lua")
local plan = freeminer_villagers.plan_default_wheat
assert(plan("v") == 42 and tilled == "b" and not pickups)
tilled = nil
village.jobs = {{kind="replant",sapling="default:junglesapling",resident="a"}}
assert(plan("v") == 42 and tilled == "b")
village.jobs = {{kind="replant",sapling="farming:seed_wheat",resident="a"}}
assert(not plan("v"))
village.jobs = {}
tilled = nil
wield.b = ""
village.jobs = {{kind="fetch_tool",tool="farming:hoe_wood",resident="a"}}
assert(not plan("v") and not pickups)
village.jobs = {}
stock = {"farming:seed_wheat"}
assert(not plan("v") and not pickups)
stock = {"farming:seed_wheat", "farming:hoe_wood"}
assert(plan("v") == 43 and pickups == "a")
local acknowledgements = 0
village.stockpile_start = true
village.jobs = {{id=8,kind="plant_wheat",plant_phase="committed",actor="village"}}
freeminer_villagers.acknowledge_wheat_plant = function(_, id, actor)
	assert(id == 8 and actor == "village")
	acknowledgements = acknowledgements + 1
	village.jobs = {}
	return true
end
wield.b = "farming:hoe_wood"
assert(plan("v") == 42 and acknowledgements == 1)
village.jobs = {{id=9,kind="plant_wheat",plant_phase="prepared",actor="village"}}
assert(not plan("v") and acknowledgements == 1)
print("bootstrap hoe scheduling checks passed")
