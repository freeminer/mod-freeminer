-- Run from the repository root with lua.
local village

local function position(pos)
	return {x=pos.x,y=pos.y,z=pos.z}
end

local admit = true
local next_job = 0
local light_samples = {}
local target = 8
local protected = false
local globalsteps = {}
core = {
	get_modpath=function() return "mods/freeminer/freeminer_villagers" end,
	get_mod_storage=function()
		return {to_table=function() return {fields={["village:lit"]="saved"}} end}
	end,
	settings={get=function() return target end},
	registered_nodes={
		air={walkable=false,buildable_to=true},
		["default:stone"]={walkable=true},
		["default:torch"]={walkable=false},
	},
	register_globalstep=function(callback) globalsteps[#globalsteps+1]=callback end,
	get_item_group=function() return 0 end,
	get_node_or_nil=function(pos)
		local floor = pos.x >= 8 and pos.x <= 12 and pos.z >= 8 and pos.z <= 12 and 1 or 0
		return {name=pos.y <= floor and "default:stone" or "air",param2=0}
	end,
	get_node_light=function(pos, timeofday)
		light_samples[#light_samples+1]={pos=position(pos),timeofday=timeofday}
		return 1
	end,
	is_protected=function() return protected end,
	get_connected_players=function() return {} end,
}

freeminer_villagers = {
	_register_village_created_callback=function() end,
	register_build_template=function() return true end,
	_load=function() return village end,
	_save=function(value) village=value end,
	get=function() return village end,
	is_safe_node_position=function(pos)
		return type(pos)=="table" and pos.x~=nil and pos.y~=nil and pos.z~=nil
	end,
	is_safe_road_surface=function(node)
		return node and node.name=="default:stone"
	end,
	inspect_bed=function(_, bed) return bed.usable and position(bed.pos) or nil end,
	add_build_project=function(_, template, origin, actor, rotation, _, managed_adapter)
		if not admit then return nil, "admission disabled" end
		assert(template=="road_light" and actor=="village" and rotation==0)
		next_job=next_job+1
		assert(village.next_project)
		local id=tostring(village.next_project)
		village.next_project=village.next_project+1
		village.projects[id]={id=id,template=template,origin=position(origin),
			actor=actor,rotation=rotation,next_step=1}
		village.jobs[#village.jobs+1]={id=next_job,kind="build",project=id,target=position(origin),
			managed_adapter=managed_adapter}
		return next_job
	end,
}

local function reset(areas)
	village={id="lit",meeting={x=0,y=1,z=0},setup_actor="village",
		resource_areas=areas or {},projects={},jobs={},beds={},next_project=1}
	next_job=0
	light_samples={}
	admit=true
	protected=false
end

reset({{id="road",kind="road",actor="village",
	min={x=0,y=1,z=0},max={x=0,y=1,z=0}}})
dofile("mods/freeminer/freeminer_villagers/fm_lighting.lua")
local api=freeminer_villagers
assert(globalsteps[1])
local first=assert(api.plan_default_village_lighting("lit"))
assert(first==1 and #light_samples==1)
assert(light_samples[1].timeofday==0,"road lighting must sample night, not daylight")
assert(light_samples[1].pos.x==0 and light_samples[1].pos.y==1 and light_samples[1].pos.z==0)
assert(village.jobs[1].managed_adapter=="lighting")
assert(village.projects["1"].origin.x==1 and village.projects["1"].origin.y==1)
assert(not api.plan_default_village_lighting("lit"))
assert(next_job==1,"a pending light must not be queued twice")

-- A larger area is scanned in deterministic 32-cell slices when admission
-- remains unavailable. No unbounded whole-area light snapshot is performed.
local area={id="large",kind="road",actor="village",
	min={x=0,y=1,z=0},max={x=7,y=1,z=7}}
reset({area})
admit=false
assert(not api.plan_default_village_lighting("lit"))
assert(#light_samples==32)
assert(light_samples[1].timeofday==0)
assert(next_job==0)
assert(not api.plan_default_village_lighting("lit"))
assert(#light_samples==64)

-- Changing the same area ID's bounds resets its maintenance cursor.
area={id="large",kind="road",actor="village",min={x=0,y=1,z=0},max={x=0,y=1,z=0}}
village.resource_areas={area}
light_samples={}
api.plan_default_village_lighting("lit")
assert(#light_samples==1 and light_samples[1].pos.y==1)

-- Occupied indoor beds use a nearby supported floor and the exact same night
-- convention. The torch does not replace the bed itself.
reset()
village.beds={home={pos={x=10,y=2,z=10},resident="resident",usable=true}}
local indoor=assert(api.plan_default_village_lighting("lit"))
assert(indoor==1 and #light_samples==1)
assert(light_samples[1].pos.x==10 and light_samples[1].pos.y==3 and
	light_samples[1].pos.z==10 and light_samples[1].timeofday==0)
assert(village.projects["1"].origin.x==11 and village.projects["1"].origin.y==2 and
	village.projects["1"].origin.z==10)

reset({{id="protected_road",kind="road",actor="village",
	min={x=0,y=1,z=0},max={x=0,y=1,z=0}}})
protected=true
assert(not api.plan_default_village_lighting("lit"))
assert(next_job==0 and #village.jobs==0)

protected=false
village.alarm={last_seen=1}
light_samples={}
assert(not api.plan_default_village_lighting("lit"))
assert(#light_samples==0)
village.alarm=nil
target=0
assert(not api.plan_default_village_lighting("lit"))
assert(#light_samples==0)
target=8
assert(api.plan_default_village_lighting("lit"))
print("night lighting budget, protection and occupied-area checks passed")
