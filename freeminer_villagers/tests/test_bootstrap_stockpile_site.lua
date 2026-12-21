local saved
local function copy(value)
	if type(value) ~= "table" then return value end
	local result = {}
	for key, entry in pairs(value) do result[key] = copy(entry) end
	return result
end

ItemStack = function(value)
	value = value or ""
	if type(value) == "table" then value = value:to_string() end
	local name, count = value:match("^(%S+)%s+(%d+)$")
	name, count = name or value, tonumber(count) or (value ~= "" and 1 or 0)
	return {
		get_name=function() return name end,
		get_count=function() return count end,
		is_empty=function() return name == "" or count == 0 end,
		to_string=function() return name ~= "" and (name .. " " .. count) or "" end,
		add_item=function(_, value)
			local item=ItemStack(value)
			if name ~= item:get_name() then return item end
			local taken=math.min(99-count,item:get_count())
			count=count+taken
			item:take_item(taken)
			return item
		end,
		take_item=function(_, amount)
			local taken = math.min(count, amount or 1)
			count = count - taken
			local result = ItemStack(taken > 0 and (name .. " " .. taken) or "")
			if count == 0 then name = "" end
			return result
		end,
	}
end

local nodes = {}
local function key(pos) return pos.x .. ":" .. pos.y .. ":" .. pos.z end
core = {
	registered_items={ ["freeminer_villagers:stockpile"]={} },
	registered_nodes={
		air={buildable_to=true},
		stone={walkable=true},
		["freeminer_villagers:stockpile"]={walkable=true},
	},
	get_node_or_nil=function(pos)
		return nodes[key(pos)] or {name=pos.y == 0 and "stone" or "air"}
	end,
	is_protected=function() return false end,
	get_objects_inside_radius=function() return {} end,
	pos_to_string=function(pos) return key(pos) end,
	log=function() end,
}

local village = {
	id="site", meeting={x=0,y=1,z=0}, stockpile={x=0,y=1,z=0}, setup_actor="test",
	bootstrap_stockpile_pending=false, residents={resident_1={inventory={}}},
	projects={}, jobs={}, resource_areas={}, next_project=1,
}
freeminer_villagers = {
	resident_inventory_size=8,
	register_build_template=function(_, definition) return definition ~= nil end,
	_copy=copy,
	_load=function() return village end,
	_save=function(record) village=record; return true end,
	register_build_template=function() return true end,
	resident_inventory_item_count=function(resident, name)
		local total=0
		for _, stack in ipairs(resident.inventory or {}) do
			local item=ItemStack(stack)
			if item:get_name() == name then total=total+item:get_count() end
		end
		return total
	end,
	inside_village=function() return true end,
	is_safe_node_position=function() return true end,
	is_stable_build_support=function() return true end,
	near=function(a,b,radius)
		local dx,dy,dz=a.x-b.x,a.y-b.y,a.z-b.z
		return dx*dx+dy*dy+dz*dz <= radius*radius
	end,
	find_standing=function(pos)
		if pos.x == 0 and pos.z == 0 then return nil end
		return {x=pos.x+1,y=pos.y,z=pos.z}
	end,
	check_build_site=function(_, _, pos) return pos.x ~= 0 end,
	add_build_project=function(_, template, origin, actor, _, _, adapter)
		local project_id="1"
		village.projects[project_id]={id=project_id,template=template,origin=copy(origin),
			actor=actor,managed_adapter=adapter,next_step=1,template_version=1}
		village.jobs[1]={id=1,kind="build",project=project_id,
			managed_adapter=adapter,goal_key="project:1:build",goal_step="1",
			goal_revision=1,goal_step_revision=1,work_pos=copy(origin),
			standing={x=origin.x+1,y=origin.y,z=origin.z}}
		return 1
	end,
	has_job_lease=function() return true end,
	attach_build_job_goal=function(_, job)
		job.goal_key, job.goal_step = "project:1:build", "1"
		job.goal_revision, job.goal_step_revision = 2, 2
		return true
	end,
	retarget_build=function() return true end,
}

dofile("mods/freeminer/freeminer_villagers/fm_bootstrap_stockpile.lua")
local queued = assert(freeminer_villagers.queue_bootstrap_stockpile("site"))
assert(queued == 1 and village.bootstrap_stockpile_pending)
assert(village.stockpile.x ~= 0 and village.projects["1"].origin.x == village.stockpile.x,
	"initial stockpile site should move when its original location has no standing approach")
assert(village.residents.resident_1.inventory[1] == "freeminer_villagers:stockpile 1",
	"resident 1 should carry the stockpile item")

-- A retry while placement is committed or in flight must retain the saved
-- target and must not replace a consumed starter item.
local initial_site = copy(village.stockpile)
village.residents.resident_1.inventory = {}
village.jobs[1].build_phase = "prepared"
assert(freeminer_villagers.queue_bootstrap_stockpile("site") == queued)
assert(#village.residents.resident_1.inventory == 0 and
	freeminer_villagers.near(village.stockpile, initial_site, 0.01),
	"bootstrap retry duplicated cargo or moved the in-flight project")

local old = copy(village.stockpile)
local object = {get_pos=function() return {x=old.x+1,y=old.y,z=old.z} end}
freeminer_villagers.find_reachable_standing=function(_, work)
	return {x=work.x+1,y=work.y,z=work.z}
end
assert(freeminer_villagers.retarget_bootstrap_stockpile("site", "resident_1",
	{job_id=1,token="lease"}, object))
assert(not freeminer_villagers.near(village.stockpile,old,0.01),
	"blocked stockpile placement should retarget to another safe location")
assert(freeminer_villagers.near(village.projects["1"].origin,village.stockpile,0.01))
assert(freeminer_villagers.near(village.jobs[1].work_pos,village.stockpile,0.01))
assert(village.projects["1"].template_version == 2 and village.jobs[1].goal_revision == 2,
	"relocated build target should refresh its persisted goal revision")

-- An established village can recover at the original position using an item
-- held by its sole survivor, regardless of the survivor's identifier.
village = {id="site",meeting={x=2,y=1,z=0},stockpile={x=2,y=1,z=0},
	setup_actor="test",residents={resident_3={inventory={"freeminer_villagers:stockpile 1"}}},
	projects={},jobs={},resource_areas={},next_project=1}
freeminer_villagers.get_active_resident=function() return object end
freeminer_villagers.is_resident_busy=function() return false end
assert(freeminer_villagers.plan_destroyed_stockpile_recovery("site") == 1)
assert(village.bootstrap_stockpile_recovery and
	village.bootstrap_stockpile_resident == "resident_3" and
	village.jobs[1].resident == "resident_3")
assert(village.stockpile.x == 2 and village.residents.resident_3.inventory[1] ==
	"freeminer_villagers:stockpile 1")

village = {id="site",meeting={x=2,y=1,z=0},stockpile={x=2,y=1,z=0},
	setup_actor="test",residents={resident_3={inventory={"default:wood 9"}}},
	projects={},jobs={},resource_areas={},next_project=1}
core.get_item_group=function(name, group)
	return name == "default:wood" and group == "wood" and 1 or 0
end
core.get_craft_result=function(recipe)
	assert(recipe.width == 3 and recipe.items[5]:is_empty())
	for i=1,9 do if i ~= 5 then assert(recipe.items[i]:get_name() == "default:wood") end end
	local remaining = {}
	for i=1,9 do remaining[i] = ItemStack("") end
	return {item=ItemStack("freeminer_villagers:stockpile 1")}, {items=remaining}
end
assert(freeminer_villagers.plan_destroyed_stockpile_recovery("site") == 1)
assert(village.residents.resident_3.inventory[1] == "default:wood 1" and
	village.residents.resident_3.inventory[2] == "freeminer_villagers:stockpile 1",
	"crafting should consume eight wood and retain the remaining stack")

-- When all eight inventory slots are occupied by wood stacks, consuming the
-- recipe inputs does not open a slot. The separate carried slot must hold the
-- crafted stockpile so a last survivor can still rebuild storage.
local full_wood_inventory = {}
for index=1,8 do full_wood_inventory[index] = "default:wood 99" end
village = {id="site",meeting={x=2,y=1,z=0},stockpile={x=2,y=1,z=0},
	setup_actor="test",residents={resident_3={inventory=full_wood_inventory}},
	projects={},jobs={},resource_areas={},next_project=1}
assert(freeminer_villagers.plan_destroyed_stockpile_recovery("site") == 1)
assert(village.residents.resident_3.carried == "freeminer_villagers:stockpile 1" and
	village.residents.resident_3.inventory[1] == "default:wood 91" and
	village.bootstrap_stockpile_recovery and
	village.jobs[1].resident == "resident_3",
	"a full inventory survivor should craft and carry a stockpile without losing wood")

village = {id="site",meeting={x=2,y=1,z=0},stockpile={x=2,y=1,z=0},
	setup_actor="test",residents={resident_3={inventory={"default:tree 2"}}},
	projects={},jobs={},resource_areas={},next_project=1}
core.get_item_group=function(name, group)
	return (name == "default:tree" and group == "tree" or
		name == "default:wood" and group == "wood") and 1 or 0
end
local stockpile_recipe=core.get_craft_result
core.get_craft_result=function(recipe)
	if recipe.width == 1 then
		assert(recipe.items[1]:get_name() == "default:tree")
		return {item=ItemStack("default:wood 4")}, {items={ItemStack("")}}
	end
	return stockpile_recipe(recipe)
end
assert(not freeminer_villagers.plan_destroyed_stockpile_recovery("site"))
assert(village.residents.resident_3.inventory[1] == "default:tree 1" and
	village.residents.resident_3.inventory[2] == "default:wood 4")
assert(not freeminer_villagers.plan_destroyed_stockpile_recovery("site"))
assert(village.residents.resident_3.inventory[2] == "default:wood 8")
assert(freeminer_villagers.plan_destroyed_stockpile_recovery("site") == 1)
assert(village.residents.resident_3.inventory[1] == "freeminer_villagers:stockpile 1")

village = {id="site",meeting={x=2,y=1,z=0},stockpile={x=2,y=1,z=0},
	setup_actor="test",residents={resident_3={inventory={}}},
	projects={},jobs={},resource_areas={},next_project=1}
nodes[key({x=4,y=1,z=0})] = {name="default:tree"}
nodes[key({x=4,y=2,z=0})] = {name="default:tree"}
freeminer_villagers.resident_inventory_has_free_slot=function() return true end
freeminer_villagers.find_auto_woodlot=function()
	return {id="woodlot",kind="wood",actor="test",item="default:tree",
		min={x=4,y=1,z=0},max={x=4,y=2,z=0}}
end
freeminer_villagers.set_resource_areas=function(_, areas) village.resource_areas=areas; return true end
freeminer_villagers.inspect_resource_site=function() return {} end
freeminer_villagers.find_standing_candidates=function(work, _, _, accept, radius)
	assert(radius == 2 and not accept({x=work.x-2,y=1,z=work.z}),
		"tree recovery should reject a stance at the edge of reach where movement can stop short")
	local adjacent = {x=work.x-1,y=1,z=work.z}
	assert(accept(adjacent))
	return {adjacent}
end
freeminer_villagers.find_reachable_candidate=function(_, candidates) return candidates[1] end
freeminer_villagers.queue_gather=function(_, area, work, standing, name)
	village.jobs[1]={id=2,kind="gather",area_id=area,work_pos=work,target=standing,
		expected={name=name}}
	return 2
end
assert(freeminer_villagers.plan_destroyed_stockpile_recovery("site") == 2)
assert(village.jobs[1].stockpile_recovery_wood and village.jobs[1].resident == "resident_3" and
	village.jobs[1].priority == 100 and village.jobs[1].work_pos.y == 2,
	"survivor should receive a high priority job to gather the exposed trunk")
village.jobs = {}
village.resource_areas[1].max.y = 3
freeminer_villagers.find_auto_woodlot=function() error("existing trunk should be reused") end
assert(freeminer_villagers.plan_destroyed_stockpile_recovery("site") == 2 and
	village.jobs[1].work_pos.y == 2,
	"the next exposed trunk should be gathered without another distant survey")

-- A survivor with no free inventory slots can accumulate recovery planks in
-- the durable emergency buffer while carrying and harvesting successive logs.
village = {id="site",meeting={x=2,y=1,z=0},stockpile={x=2,y=1,z=0},
	setup_actor="test",residents={resident_3={inventory={
		"default:stone 99","default:stone 99","default:stone 99","default:stone 99",
		"default:stone 99","default:stone 99","default:stone 99","default:stone 99",
	},carried="default:tree 1"}},projects={},jobs={},resource_areas={},next_project=1}
freeminer_villagers.resident_inventory_has_free_slot=function() return false end
freeminer_villagers.find_auto_woodlot=function()
	return {id="woodlot",kind="wood",actor="test",item="default:tree",
		min={x=4,y=1,z=0},max={x=4,y=2,z=0}}
end
assert(not freeminer_villagers.plan_destroyed_stockpile_recovery("site"))
assert(village.residents.resident_3.bootstrap_recovery_wood == "default:wood 4" and
	village.residents.resident_3.carried == "",
	"planks from a carried trunk should be saved without a free inventory slot")
assert(freeminer_villagers.plan_destroyed_stockpile_recovery("site") == 2,
	"a full inventory survivor should still be assigned another recovery trunk")
village.jobs = {}
village.residents.resident_3.carried = "default:tree 1"
assert(not freeminer_villagers.plan_destroyed_stockpile_recovery("site"))
assert(village.residents.resident_3.bootstrap_recovery_wood == "default:wood 8" and
	village.residents.resident_3.carried == "",
	"successive trunks should accumulate enough durable planks for the stockpile")
assert(freeminer_villagers.plan_destroyed_stockpile_recovery("site") == 1)
assert(village.residents.resident_3.carried == "freeminer_villagers:stockpile 1" and
	not village.residents.resident_3.bootstrap_recovery_wood,
	"the full inventory recovery chain should finish by carrying the crafted stockpile: " ..
	tostring(village.residents.resident_3.carried) .. "/" ..
	tostring(village.residents.resident_3.bootstrap_recovery_wood))

village.stockpile = {x=2,y=1,z=0}
village.bootstrap_stockpile_recovery = true
village.bootstrap_stockpile_pending = true
village.jobs = {}
village.residents.resident_3.carried = ""
village.residents.resident_3.bootstrap_recovery_wood = "default:wood 4"
nodes[key(village.stockpile)] = {name="freeminer_villagers:stockpile"}
core.get_meta=function()
	return {get_inventory=function() return {get_size=function() return 32 end} end}
end
freeminer_villagers.bind_stockpile=function() return true end
assert(freeminer_villagers.complete_bootstrap_stockpile(village,
	{managed_adapter="bootstrap_stockpile"}, {resident="resident_3",work_pos=village.stockpile}))
assert(not village.bootstrap_stockpile_pending and #village.resource_areas == 0,
	"completed recovery should release its temporary woodlot")
assert(village.residents.resident_3.bootstrap_recovery_wood == "default:wood 4" and
	village.residents.resident_3.carried == "",
	"bootstrap completion should retain leftover recovery wood until its own save")
assert(not freeminer_villagers.plan_destroyed_stockpile_recovery("site"))
assert(village.residents.resident_3.carried == "default:wood 4" and
	not village.residents.resident_3.bootstrap_recovery_wood,
	"leftover emergency wood should return to ordinary stockpile delivery")
print("bootstrap stockpile site recovery checks passed")
