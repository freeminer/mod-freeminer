-- Run from the repository root with lua.
local village = {id="v",stockpile_start=true,setup_actor="village",meeting={x=0,y=1,z=0},
	stockpile={x=0,y=1,z=0},resource_areas={},projects={}}
local registered, planned, configured = {}, 0, 0
core = {
	registered_nodes={["default:furnace"]={}}, registered_items={["default:furnace"]={},
		["default:stone"]={}, ["default:water_source"]={}},
	register_on_mods_loaded=function(fn) fn() end,
	get_node_or_nil=function(p) return {name=p.y == 0 and "soil" or "air"} end,
	get_item_group=function(name, group) return name == "soil" and group == "soil" and 1 or 0 end,
	is_protected=function() return false end,
}
freeminer_villagers = {
	_load=function() return village end, _save=function() end,
	register_build_template=function(id, def) registered[id]=def end,
	get_template_materials=function(id) return registered[id] and {["default:furnace"]=1} end,
	get_template_bounds=function() return {min_x=0,max_x=0,min_y=0,max_y=0,min_z=0,max_z=0} end,
	is_safe_node_position=function() return true end,
	inside_village=function() return true end,
	default_wheat_irrigation_near=function() return true end,
	set_resource_areas=function(_, areas) village.resource_areas=areas; return true end,
	add_build_project=function(_, template, origin)
		planned=planned+1
		village.projects.one={template=template,origin=origin,complete=false}
		-- The project can be durable before its first job becomes available.
		return nil, "job deferred"
	end,
	set_default_furnace=function(_, pos)
		configured=configured+1; village.furnace=pos; return true
	end,
}
dofile("mods/freeminer/freeminer_villagers/fm_bootstrap_food.lua")
local api = freeminer_villagers
assert(registered.bootstrap_furnace and registered.bootstrap_furnace.steps[1].item == "default:furnace")
for _ = 1, 4 do api.plan_bootstrap_food("v") end
assert(planned == 1 and not village.furnace)
assert(#village.resource_areas == 1 and village.resource_areas[1].kind == "field")
local area = village.resource_areas[1]
assert(not (area.min.x <= 0 and area.max.x >= 0 and area.min.z <= 0 and area.max.z >= 0))
village.projects.one.complete = true
api.plan_bootstrap_food("v")
assert(configured == 1 and village.furnace and planned == 1)
api.plan_bootstrap_food("v")
assert(configured == 1 and planned == 1)
assert(registered.bootstrap_cistern and #registered.bootstrap_cistern.steps == 5)
assert(registered.bootstrap_cistern.steps[1].item == "default:stone")
assert(registered.bootstrap_cistern.steps[5].item == "default:water_source")
village.resource_areas = {}
village.projects = {}
api.default_wheat_irrigation_near = function() return false end
api.plan_bootstrap_food("v")
assert(planned == 2 and village.projects.one.template == "bootstrap_cistern")
api.plan_bootstrap_food("v")
assert(planned == 2)
village.projects.one.id = "cistern"
village.projects.one.origin = {x=6,y=1,z=0}
village.projects.one.complete = true
village.bootstrap_field_cursor = 2000
api.default_wheat_irrigation_near = function(p) return p.x >= 4 and p.x <= 8 end
api.plan_bootstrap_food("v")
assert(village.bootstrap_field_anchor == "cistern" and #village.resource_areas == 1)
assert(village.resource_areas[1].min.x >= 3 and village.resource_areas[1].max.x >= 6)
print("bootstrap food planning checks passed")
