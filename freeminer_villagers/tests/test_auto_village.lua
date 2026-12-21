local nodes, saved, meta, placed, registered = {}, {}, {}, 0, {}
local fail_bind = false
local fail_bootstrap_queue = false
local additions = {}
local serialized, next_serial = {}, 0
local logs = {}
local function key(p) return p.x .. ":" .. p.y .. ":" .. p.z end
local function pos(x,y,z) return {x=x,y=y,z=z} end
ItemStack=function(value)
	local name,count=value:match("^(%S+)%s+(%d+)$")
	return {get_name=function() return name or value end,
		get_count=function() return tonumber(count) or 1 end}
end
local function inv()
	return {add_item=function(_, _, stack)
		additions[stack:get_name()] = (additions[stack:get_name()] or 0) + stack:get_count()
	end,get_list=function() return {} end,get_size=function(_, list)
		return ({main=32,src=1,fuel=1,dst=4})[list] or 0
	end}
end
local storage = {get_string=function(_, k) return saved[k] or "" end,
	set_string=function(_, k, v) saved[k]=v end,
	to_table=function() return {fields={["village:saved"]="record"}} end}
core = {
	get_modpath=function() return "mods/freeminer/freeminer_villagers" end,
	get_us_time=function() return 0 end,
	get_item_group=function() return 0 end,
	get_mod_storage=function() return storage end,
	get_node_or_nil=function(p)
		return nodes[key(p)] or {name=p.y <= 0 and "default:dirt_with_grass" or "air"}
	end,
	is_protected=function(p) return p.x == 50 end,
	get_objects_inside_radius=function() return {} end,
	set_node=function(p,n) nodes[key(p)]=n; placed=placed+1 end,
	remove_node=function(p) nodes[key(p)]={name="air"} end,
	get_meta=function(p)
		local k=key(p)
		if not meta[k] then meta[k]={get_inventory=inv} end
		return meta[k]
	end,
	registered_nodes={ ["default:dirt_with_grass"]={walkable=true},
		["default:grass_1"]={buildable_to=true,groups={flora=1}},
		["test:replaceable"]={buildable_to=true,groups={}},
		["default:wood"]={}, ["beds:bed_bottom"]={},
		["beds:bed_top"]={}, ["freeminer_villagers:stockpile"]={}, ["default:furnace"]={walkable=true},
		["farming:soil_wet"]={}, ["default:water_source"]={} },
	registered_items={["farming:seed_wheat"]={}},
	facedir_to_dir=function() return {x=0,y=0,z=1} end,
	serialize=function(value)
		next_serial = next_serial + 1
		local key = "intent" .. next_serial
		serialized[key] = value
		return key
	end,
	deserialize=function(value) return serialized[value] end,
	pos_to_string=function() return "position" end,
	log=function(_, message) logs[#logs+1] = message end,
	register_globalstep=function(f) registered[#registered+1]=f end,
}
local records = {saved={meeting=pos(-1000,1,0)}}
local spawn_pos
freeminer_villagers = {
	_load=function(id) return records[id] end,
	_save=function(village) records[village.id]=village; return true end,
	is_safe_node_position=function() return true end,
	get=function(id) return records[id] end,
	near=function(a,b,radius)
		local x,y,z=a.x-b.x,a.y-b.y,a.z-b.z
		return x*x+y*y+z*z<=radius*radius
	end,
	create=function(id, meeting, stockpile)
			records[id]={id=id,meeting=meeting,stockpile=stockpile,residents={},beds={},jobs={},projects={}}
		return true
	end,
	configure_village=function() return true end,
	bind_stockpile=function() if fail_bind then return false end return true end,
	add_resident=function(id, resident_id, bed, role)
		records[id].residents[resident_id]={bed=bed,role=role}
		records[id].beds[resident_id]={pos=bed}
		return true
	end,
	add_homeless_resident=function(id, resident_id, role)
		records[id].residents[resident_id]={role=role}
		return true
	end,
	install_bed=function(village, bed, options)
		village.beds[options.bed_id]={pos=bed,usable=true,complete=true}
		return true, options.bed_id
	end,
	set_resource_areas=function(id, areas) records[id].areas=areas; return true end,
	set_village_entrance=function(id, entrance) records[id].entrance=entrance; return true end,
	set_stock_targets=function(id, targets) records[id].stock_targets=targets; return true end,
	queue_bootstrap_stockpile=function(id)
		if fail_bootstrap_queue then return nil end
		local village=records[id]
		village.bootstrap_stockpile_pending=true
		village.bootstrap_stockpile_resident="resident_1"
		village.jobs[#village.jobs+1]={id="bootstrap_stockpile",kind="build",
			managed_adapter="bootstrap_stockpile",resident="resident_1",
			standing=pos(village.stockpile.x+1,village.stockpile.y,village.stockpile.z)}
		return "bootstrap_stockpile"
	end,
	get_template_materials=function() return {} end,
	add_build_project=function(id, template, origin)
		records[id].projects[template]={template=template,origin=origin,complete=false}
		return template
	end,
	queue_build=function() return true end,
	set_default_furnace=function(id, p) records[id].furnace=p; return true end,
	get_active_resident=function() return nil end,
	resident_spawn_rejected=function() return false end,
	spawn_resident=function(_, _, p) spawn_pos=p; return {} end,
}
dofile("mods/freeminer/freeminer_villagers/fm_auto_village.lua")
core.registered_nodes["test:rock"] = {walkable=true}
core.registered_nodes["test:tree"] = {walkable=true}
local get_site_node = core.get_node_or_nil
core.get_node_or_nil = function(p)
	if p.x == 7000 and p.y == 0 and p.z == 0 then return {name="test:rock"} end
	return get_site_node(p)
end
local non_grass_site = assert(freeminer_villagers._find_site(7000, 0, 1))
assert(non_grass_site.x == 7000 and non_grass_site.y == 1 and non_grass_site.z == 0)
core.get_node_or_nil = get_site_node
core.registered_nodes["test:platform"] = {walkable=true}
core.get_node_or_nil = function(p)
	if p.x == 9000 and p.y == 5 and p.z == 0 then return {name="test:platform"} end
	return get_site_node(p)
end
local lower_site = assert(freeminer_villagers._find_site(9000, 0, 10,
	function(candidate) return candidate.y < 6 end))
assert(lower_site.y == 1)
core.get_node_or_nil = get_site_node
local create=freeminer_villagers._auto_village_candidate
assert(not create("near_saved", pos(-1100,1,0)) and placed == 0)
freeminer_villagers._on_village_created("manual", pos(1000,1,0))
assert(not create("near_manual", pos(1100,1,0)) and placed == 0)
assert(not create("protected", pos(50,1,0)) and placed == 0)
nodes[key(pos(1,1,0))] = {name="default:chest"}
assert(not create("occupied", pos(0,1,0)) and placed == 0)
nodes[key(pos(1,1,0))] = nil
nodes[key(pos(2,1,0))] = {name="test:replaceable"}
assert(not create("non_flora", pos(0,1,0)) and placed == 0)
nodes[key(pos(2,1,0))] = {name="default:grass_1"}
local created = create("settlement", pos(0,1,0))
if not created then for _, message in ipairs(logs) do print(message) end end
assert(created)
assert(nodes[key(pos(2,1,0))].name == "air")
local count=placed
assert(create("settlement", pos(0,1,0)) and placed == count)
assert(nodes[key(pos(1,1,0))].name == "beds:bed_bottom")
assert(nodes[key(pos(1,1,1))].name == "beds:bed_top")
assert(nodes[key(pos(4,1,-4))].name == "freeminer_villagers:stockpile")
assert(nodes[key(pos(4,1,-3))].name == "default:furnace" and records.settlement.furnace.x == 4)
assert(nodes[key(pos(4,0,0))].name == "farming:soil_wet")
assert(nodes[key(pos(3,0,2))].name == "default:water_source")
assert(spawn_pos.y == 1.4)
assert(records.settlement.areas[1].kind == "field")
records.retry = {residents={resident_1={}}}
assert(freeminer_villagers._retry_auto_village_resident("retry", pos(20,1,0), "resident_1"))
assert(spawn_pos.x == 19 and spawn_pos.y == 1.4 and spawn_pos.z == -6)
records.retry.residents.resident_1.spawned = true
assert(not freeminer_villagers._retry_auto_village_resident("retry", pos(20,1,0), "resident_1"))
local visits = {0,0}
core.settings = {get_bool=function() return true end}
core.get_connected_players = function()
	return {
		{get_pos=function() visits[1]=visits[1]+1; return pos(0,1,0) end},
		{get_pos=function() visits[2]=visits[2]+1; return pos(0,1,0) end},
	}
end
registered[1](30)
registered[1](30)
assert(visits[1] == 1 and visits[2] == 1)
freeminer_villagers._house_plank_templates = {["default:wood"]="starter_house"}
freeminer_villagers.get_template_materials = function() return {["default:cobble"]=4} end
local forced_near_manual = assert(freeminer_villagers.force_auto_village(
	"forced_near_manual", {x=1100,y=1,z=0}))
assert(forced_near_manual.x and records.forced_near_manual.bootstrap_stockpile_pending,
	"explicit admin spawn should not inherit natural village spacing")
core.registered_items["default:cobble"] = {}
core.registered_items["default:water_source"] = {}
local before_bootstrap = placed
local old_cobble, old_water = additions["default:cobble"] or 0, additions["default:water_source"] or 0
nodes[key(pos(3001,1,-2))] = {name="default:grass_1"}
assert(freeminer_villagers._bootstrap_village_candidate("new_start", pos(3000,1,0)))
assert(placed == before_bootstrap)
assert(nodes[key(pos(3001,1,-2))].name == "default:grass_1")
assert((additions["default:cobble"] or 0) == old_cobble and (additions["default:water_source"] or 0) == old_water)
assert((nodes[key(pos(3000,1,0))] or {name="air"}).name == "air")
assert(records.new_start.bootstrap_stockpile_pending and
	records.new_start.bootstrap_stockpile_resident == "resident_1")
assert(#records.new_start.jobs == 1 and
	records.new_start.jobs[1].managed_adapter == "bootstrap_stockpile")
assert(saved["auto_complete:new_start"] == "1")
for _, resident in pairs(records.new_start.residents) do assert(not resident.bed) end
assert(records.new_start.residents.resident_1.role == "builder")
assert(freeminer_villagers._bootstrap_village_candidate("new_start", pos(3000,1,0)))
assert(placed == before_bootstrap)
assert((additions["default:cobble"] or 0) == old_cobble and (additions["default:water_source"] or 0) == old_water)

nodes[key(pos(7000,0,0))] = {name="test:rock"}
local before_rock_start = placed
local rock_start, rock_error = freeminer_villagers.force_auto_village("rock_start",
	{x=7000,y=1,z=0,exact=true})
assert(rock_start and rock_start.x == 7000 and not rock_error)
assert(placed == before_rock_start and (nodes[key(pos(7000,1,0))] or {name="air"}).name == "air")
for _, resident in pairs(records.rock_start.residents) do assert(not resident.bed) end

-- Bootstrap requires a safe stockpile footing, not a pre-cleared level pad.
-- The raised neighboring rock must be left for ordinary housing preparation.
nodes[key(pos(12002,1,0))] = {name="test:rock"}
local rough_start = assert(freeminer_villagers._bootstrap_village_candidate(
	"rough_start", pos(12000,1,0)))
assert(rough_start and (nodes[key(pos(12000,1,0))] or {name="air"}).name == "air")
assert(nodes[key(pos(12002,1,0))].name == "test:rock")

-- A nearby entity does not occupy the one-node stockpile footprint.
local get_objects = core.get_objects_inside_radius
core.get_objects_inside_radius = function(p, radius)
	local dx, dy, dz = p.x-13001.5, p.y-1, p.z
	return dx*dx+dy*dy+dz*dz <= radius*radius and {{}} or {}
end
local single_node_start, single_node_error = freeminer_villagers.force_auto_village(
	"single_node_start", {x=13000,y=1,z=0,exact=true})
core.get_objects_inside_radius = get_objects
assert(single_node_start and single_node_start.x == 13000 and not single_node_error)
assert((nodes[key(pos(13000,1,0))] or {name="air"}).name == "air")

-- The spawn anchor may be obstructed; resident_1 finds a separate stockpile
-- site and the bootstrap command leaves the existing terrain untouched.
nodes[key(pos(14000,1,0))] = {name="test:tree"}
local rough_anchor, rough_anchor_error = freeminer_villagers.force_auto_village(
	"rough_anchor", {x=14000,y=1,z=0,exact=true})
assert(rough_anchor and rough_anchor.x == 14000 and not rough_anchor_error)
assert(nodes[key(pos(14000,1,0))].name == "test:tree")
assert(records.rough_anchor.bootstrap_stockpile_pending)

core.get_objects_inside_radius = function(p, radius)
	local dx, dy, dz = p.x-8000, p.y-1, p.z
	return dx*dx+dy*dy+dz*dz <= radius*radius and {{}} or {}
end
local close_start = assert(freeminer_villagers.force_auto_village("rock_close",
	{x=8000,y=1,z=0}))
core.get_objects_inside_radius = get_objects
assert(close_start.x == 8000 and close_start.z == 0)

nodes[key(pos(10012,0,0))] = {name="test:rock"}
local ring_start = assert(freeminer_villagers.force_auto_village("rock_ring",
	{x=10000,y=1,z=0}))
assert(ring_start.x == 10000 and (nodes[key(pos(10000,1,0))] or {name="air"}).name == "air")

fail_bootstrap_queue = true
assert(not freeminer_villagers._bootstrap_village_candidate("retry_start", pos(4000,1,0)))
assert(saved["auto_site:retry_start"] and not saved["auto_complete:retry_start"])
local after_interruption = placed
fail_bootstrap_queue = false
assert(freeminer_villagers._bootstrap_village_candidate("retry_start", pos(4000,1,0)))
assert(placed == after_interruption and saved["auto_complete:retry_start"] == "1")
core.registered_items["default:junglesapling"] = {}
core.registered_items["default:junglewood"] = {}
core.registered_items["default:sapling"] = {}
freeminer_villagers._house_plank_templates["default:junglewood"] = "jungle_house"
freeminer_villagers.get_template_materials = function(template)
	if template == "jungle_house" then return {["default:junglewood"]=3} end
	return {["default:cobble"]=4}
end
freeminer_villagers.find_standing = function(p) return pos(p.x+1,p.y,p.z) end
-- A nearby visible cliff may be unreachable without hiding the whole wood and
-- stone supply chain. Continue to a stone face with a reachable standing cell.
core.registered_nodes["default:stone"] = {walkable=true}
nodes[key(pos(8002,1,0))] = {name="default:stone"}
nodes[key(pos(8010,1,0))] = {name="default:stone"}
local quarry_routes=0
local reverse_quarry_routes=0
local saved_reachable_standing=freeminer_villagers.find_reachable_standing
freeminer_villagers.find_reachable_standing=function(_, work)
	return pos(work.x+1,work.y,work.z)
end
core.native_mob_has_ground_path=function(from, target)
	quarry_routes=quarry_routes+1
	assert(target)
	if from.x >= 8008 then
		reverse_quarry_routes=reverse_quarry_routes+1
		return target.x==8001
	end
	return target.x >= 8008
end
local quarry= freeminer_villagers.find_auto_quarry(pos(8000,1,0),"alice")
assert(quarry)
assert(quarry.min.x==8008 and quarry.max.x==8012 and quarry.entrance and
	quarry_routes>=2 and reverse_quarry_routes>0,
	"quarry did not require a verified return route to the village")
freeminer_villagers.find_reachable_standing=saved_reachable_standing
local expanded_quarry=freeminer_villagers.find_auto_quarry(pos(8000,1,0),"alice",{
	{id="quarry",kind="stone",min=pos(8000,-2,-2),max=pos(8004,2,2)},
})
assert(expanded_quarry and expanded_quarry.id=="quarry_8010_1_0" and
	expanded_quarry.min.x==8008 and expanded_quarry.max.x==8012,
	"quarry expansion did not skip an overlapping registered seam")
local saved_quarry_routes=core.native_mob_has_ground_path
for y=1,3 do nodes[key(pos(4998,y,1))] = {name="default:tree"} end
for y=1,3 do nodes[key(pos(4998,y,2))] = {name="default:jungletree"} end
local batched_woodlot_targets
core.native_mob_has_ground_path=function(from, target)
	return target.z == from.z+2 or target.x == from.x+3
end
core.native_mob_has_ground_paths=function(from, targets, _, _, stop_after_first)
	assert(stop_after_first==true)
	batched_woodlot_targets=targets
	local routes={}
	for i,target in ipairs(targets) do
		routes[i]=target.z == from.z+2 or target.x == from.x+3
		if stop_after_first and routes[i] then break end
	end
	return routes
end
local timber_ok = freeminer_villagers._bootstrap_village_candidate("timber_start", pos(5000,1,0))
if not timber_ok then for _, message in ipairs(logs) do print(message) end end
assert(timber_ok)
assert(records.timber_start.building_wood == "default:junglewood")
assert(batched_woodlot_targets and #batched_woodlot_targets >= 3)
assert(batched_woodlot_targets[1].z == 1 and batched_woodlot_targets[3].z == 2)
assert(records.timber_start.stock_targets["default:jungletree"].base == 4)
assert(records.timber_start.stock_targets["default:junglesapling"].base == 2)
assert((additions["default:junglewood"] or 0) == 0)
for y=1,3 do nodes[key(pos(6003,y,0))] = {name="default:jungletree"} end
fail_bootstrap_queue = true
assert(not freeminer_villagers._bootstrap_village_candidate("timber_retry", pos(6000,1,0)))
for y=1,3 do nodes[key(pos(6003,y,0))] = {name="air"} end
fail_bootstrap_queue = false
assert(freeminer_villagers._bootstrap_village_candidate("timber_retry", pos(6000,1,0)))
assert(records.timber_retry.building_wood == "default:junglewood")
print("automatic village placement checks passed")
