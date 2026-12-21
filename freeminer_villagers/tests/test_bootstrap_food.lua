-- Run from the repository root with lua.
local village = {id="v",stockpile_start=false,setup_actor="village",meeting={x=0,y=1,z=0},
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
	survey_resource_area=function() return {matches={{pos={x=1,y=0,z=1}}},next_cursor=nil} end,
	add_build_project=function(_, template, origin)
		planned=planned+1
		local key = template == "bootstrap_furnace" and "furnace" or "cistern"
		village.projects[key]={template=template,origin=origin,complete=false}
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
assert(planned == 2 and not village.furnace and village.projects.furnace and
	village.projects.cistern, "furnace and cistern prerequisites should stay durable")
assert(#village.resource_areas == 1 and village.resource_areas[1].kind == "field")
local area = village.resource_areas[1]
assert(not (area.min.x <= 0 and area.max.x >= 0 and area.min.z <= 0 and area.max.z >= 0))
village.projects.furnace.complete = true
api.plan_bootstrap_food("v")
assert(configured == 1 and village.furnace and planned == 2)
api.plan_bootstrap_food("v")
assert(configured == 1 and planned == 2)
assert(registered.bootstrap_cistern and #registered.bootstrap_cistern.steps == 5)
assert(registered.bootstrap_cistern.steps[1].item == "default:stone")
assert(registered.bootstrap_cistern.steps[4].item == "default:water_source",
	"cistern center must be placed before its last wall closes the access side")
assert(registered.bootstrap_cistern.steps[5].item == "default:stone")
village.resource_areas = {}
village.projects = {}
api.add_build_project=function(_,template,origin)
	planned=planned+1
	local key=template=="bootstrap_furnace" and "furnace" or "cistern"
	village.projects[key]={template=template,origin=origin,complete=false}
	return nil,"job deferred"
end
api.default_wheat_irrigation_near = function() return false end
api.plan_bootstrap_food("v")
assert(planned == 3 and village.projects.cistern.template == "bootstrap_cistern")
assert(village.projects.cistern.origin.x == 8 and village.projects.cistern.origin.z == 0,
	"cistern must leave room around the starter furnace worksite")
api.plan_bootstrap_food("v")
assert(planned == 3)
village.projects.cistern.id = "cistern"
village.projects.cistern.origin = {x=6,y=1,z=0}
village.projects.cistern.complete = true
village.bootstrap_field_cursor = 2000
api.default_wheat_irrigation_near = function(p) return p.x >= 4 and p.x <= 8 end
api.plan_bootstrap_food("v")
assert(village.bootstrap_field_anchor == "cistern" and #village.resource_areas == 1)
assert(village.resource_areas[1].min.x >= 3 and village.resource_areas[1].max.x >= 6)

-- A normal dirt-with-grass turf block above irrigated soil must become a
-- clearance job instead of making every bootstrap field survey come up empty.
village.resource_areas = {{id="quarry",kind="stone",actor="village",
	min={x=-8,y=0,z=-8},max={x=16,y=1,z=8}}}
village.projects = {cistern={id="cistern",template="bootstrap_cistern",
	origin={x=6,y=1,z=0},complete=true}}
village.furnace = {x=3,y=1,z=0}
village.bootstrap_field_anchor = nil
village.bootstrap_field_cursor = 0
village.jobs = {}
api._copy = function(value)
	if type(value) ~= "table" then return value end
	local result = {}
	for key, child in pairs(value) do result[key] = api._copy(child) end
	return result
end
api._save = function() return true end
api.find_standing = function(pos) return {x=pos.x,y=pos.y+0.9,z=pos.z} end
api.inspect_resource_site = function(_, _, work, standing)
	return {name="default:dirt_with_grass",param2=0,actor="village",
		work=work,standing=standing}
end
api.is_bootstrap_clearable = function(node)
	return node and node.name == "default:dirt_with_grass"
end
api.append_job_saved = function(current, job)
	job.id = #current.jobs + 1
	current.jobs[#current.jobs + 1] = job
	return job.id
end
core.get_node_or_nil = function(pos)
	if pos.y == 0 then return {name="soil"} end
	if pos.y == 1 then return {name="default:dirt_with_grass"} end
	return {name="air"}
end
api.default_wheat_irrigation_near = function() return true end
api.plan_bootstrap_food("v")
assert(village.bootstrap_field_clearance and
	village.bootstrap_field_clearance.cover == "default:dirt_with_grass" and
	#village.jobs == 1 and village.jobs[1].managed_adapter == "field_flora" and
	#village.resource_areas == 2,
	"bootstrap should clear irrigated turf even inside the stone survey footprint")
-- When terrain blocks the cistern, schedule its clearance through the same
-- durable work chain used for starter plots instead of abandoning the site.
village.resource_areas = {}
village.projects = {}
village.bootstrap_field_clearance = nil
village.stockpile_start = true
api.default_wheat_irrigation_near = function() return false end
api.add_build_project = function(_, template)
	assert(template == "bootstrap_cistern")
	return nil, "construction clearance is occupied"
end
local clearance_request
api.start_bootstrap_clearance = function(id, site, template, bounds)
	clearance_request = {id=id,site=site,template=template,bounds=bounds}
	return true
end
local _, reason = api.plan_bootstrap_food("v")
assert(reason == "cistern site clearance queued" and clearance_request and
	clearance_request.id == "v" and clearance_request.template == "bootstrap_cistern",
	"an obstructed cistern should schedule site clearance")

-- An unloaded soil candidate inside a stone-area footprint must be rejected
-- without indexing the missing node; later loaded soil can still start a field.
village.resource_areas = {{id="quarry",kind="stone",actor="village",
	min={x=-32,y=-16,z=-32},max={x=32,y=16,z=32}}}
village.projects = {}
village.bootstrap_field_cursor = 120
village.bootstrap_field_anchor = nil
village.jobs = {}
api.default_wheat_irrigation_near = function() return true end
core.get_node_or_nil = function(pos)
	if pos.x == -3 and pos.y == -2 and pos.z == -3 then return nil end
	return {name=pos.y <= -1 and "soil" or "air"}
end
api.plan_bootstrap_food("v")
local found_field = false
for _, area in ipairs(village.resource_areas) do
	if area.kind == "field" then found_field = true; break end
end
assert(found_field, "bootstrap should skip an unloaded candidate and continue surveying soil")

-- A stale incomplete cistern project with no active cursor must not block
-- trying the remaining nearby candidates after its first cell changed.
print("bootstrap food planning checks passed")
