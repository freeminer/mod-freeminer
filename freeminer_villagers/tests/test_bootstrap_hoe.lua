-- Run from the repository root with lua.
local village = {jobs={},residents={a={role="farmer"},b={role="builder"}},
	resource_areas={{id="field",kind="field",actor="village",min={x=0,y=0,z=0},
		max={x=2,y=0,z=2}}}}
local stock = {"farming:seed_wheat", "farming:hoe_wood"}
local function stack(value)
	return {get_name=function() return value or "" end,
		get_count=function() return value and value~="" and 1 or 0 end,
		is_empty=function() return not value or value=="" end}
end
ItemStack = stack
local wield = {a="",b="farming:hoe_wood"}
local objects = {}
for _, id in ipairs({"a","b"}) do
	objects[id] = {get_wielded_item=function() return stack(wield[id]) end,
		get_pos=function() return {x=0,y=1,z=0} end}
end
local tilled, pickups, fetch_priority, dependency, planted, plant_resident,
	seed_pickups
local reachable = true
local worker_busy = true
local plantable = {}
core = {registered_items={["farming:hoe_wood"]={}},pos_to_string=function(p)
	return p.x..","..p.y..","..p.z
end}
freeminer_villagers = {
	_active_workers={},
	register_job_handler=function() end,
	get=function() return village end,
	get_active_resident=function(_, id) return objects[id] end,
	-- Farm planning should queue the next step for a leased resident instead
	-- of waiting for the whole village to become idle.
	is_resident_busy=function() return worker_busy end,
	survey_default_wheat_field=function() return {plantable=plantable} end,
	survey_default_tillable_field=function() return {tillable={{soil={x=1,y=0,z=1}}}} end,
	get_stockpile=function() return stock end,
	get_stockpile_slot_locks=function() return {} end,
	is_default_crop_climate_suitable=function() return true end,
	find_standing_candidates=function(pos)
		assert(pos.y == 1, "farm search should center on the crop cell")
		return {{x=2,y=1,z=1}}
	end,
	inspect_default_wheat_plant_site=function() return true end,
	find_reachable_candidate=function(_, candidates)
		return reachable and candidates[1] or nil
	end,
	is_farming_hoe=function(value)
		return (type(value)=="string" and value:match("^farming:hoe_wood")~=nil) or
			(type(value)=="table" and value:get_name()=="farming:hoe_wood")
	end,
	best_stockpile_hoe=function() return "farming:hoe_wood" end,
	is_till_site_avoided=function() return false end,
	is_plant_site_avoided=function() return false end,
	find_standing=function() return {x=2,y=1,z=1} end,
	line_to_node_clear=function() return true end,
	queue_wheat_till=function(_, _, _, _, resident) tilled=resident; return 42 end,
	queue_wheat_plant=function(_, _, _, _, _, resident)
		planted=true; plant_resident=resident; return 44
	end,
	queue_wheat_seed_pickup=function(_, resident, _, parent)
		seed_pickups=(seed_pickups or 0)+1
		dependency={parent=parent,resident=resident}
		return 45
	end,
	link_existing_job_prerequisite=function(_, parent, child)
		dependency={parent=parent,child=child}; return true
	end,
	retire_job_prerequisite=function() return true end,
	queue_tool_pickup=function(_, resident, _, _, priority)
		pickups=resident; fetch_priority=priority; return 43
	end,
}
dofile("mods/freeminer/freeminer_villagers/fm_default_farm.lua")
local plan = freeminer_villagers.plan_default_wheat
assert(plan("v") == 42 and tilled == "b" and not pickups)
reachable = false
tilled = nil
assert(not plan("v") and not tilled, "unreachable farm approaches must not be queued")
reachable = true
village.jobs = {{kind="gather",resident="b"}}
tilled = nil
assert(plan("v") == 42 and tilled == "b")
-- A ready wet tile should be planted while another resident-bound till job is
-- still queued; the till job must not block the rest of the food chain.
worker_busy = false
village.jobs = {{id=40,kind="prepare_soil",resident="a"}}
village.residents.b.carried = "farming:seed_wheat"
plantable = {{soil={x=1,y=0,z=1}}}
assert(plan("v") == 44 and planted,
	"queued tilling must not block planting an already prepared tile")
village.residents.b.carried = nil
plantable = {}
worker_busy = true
village.jobs = {}
tilled = nil
village.jobs = {{kind="replant",sapling="default:junglesapling",resident="a"}}
assert(plan("v") == 42 and tilled == "b")
village.jobs = {{kind="replant",sapling="farming:seed_wheat",resident="a"}}
assert(not plan("v"))
village.jobs = {}
tilled = nil
wield.b = ""
village.jobs = {{id=7,kind="fetch_tool",tool="farming:hoe_wood"}}
freeminer_villagers._active_workers = {{village="v",resident="a",
	travel={job={id=7}}}}
tilled, dependency = nil, nil
assert(plan("v") == 42 and tilled == "a" and not pickups and
	dependency.parent == 42 and dependency.child == 7,
	"field tilling should wait on the resident's hoe-fetch prerequisite")
freeminer_villagers._active_workers = {}
village.jobs = {}
stock = {"farming:seed_wheat"}
plantable = {{soil={x=1,y=0,z=1}}}
worker_busy = true
village.jobs = {{id=39,kind="gather",resident="a"}}
seed_pickups = 0
assert(not plan("v") and not pickups)
assert(seed_pickups == 0,
	"planting must leave the last seed available for harvesting and replanting")
stock = {"farming:seed_wheat", "farming:seed_wheat"}
assert(plan("v") == 44 and seed_pickups == 1 and plant_resident == "a" and
	dependency.parent == 44 and dependency.resident == "a",
	"planting must queue behind a busy farmer and depend on the same worker's seed pickup: plant="..
	tostring(plant_resident).." dep="..tostring(dependency and dependency.parent)..":"..
	tostring(dependency and dependency.resident).." pickups="..tostring(seed_pickups))
plantable = {}
worker_busy = true
stock = {"farming:seed_wheat", "farming:hoe_wood"}
assert(plan("v") == 43 and pickups == nil and fetch_priority == 100)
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
