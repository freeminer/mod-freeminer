-- Advisory native terrain output must pass real Lua commit-side safety checks.
local world, protected = {}, {}
local function key(pos) return pos.x..":"..pos.y..":"..pos.z end
local function copy(value)
	if type(value)~="table" then return value end
	local result={} for k,v in pairs(value) do result[k]=copy(v) end return result
end
core = {
	get_node_or_nil=function(pos) return world[key(pos)] end,
	registered_nodes={
		["default:dirt"]={walkable=true},air={walkable=false},
		["default:water_source"]={liquidtype="source",walkable=false},
	},
	get_item_group=function() return 0 end,
	is_protected=function(_,actor) return protected[actor] == true end,
}
freeminer_villagers = {
	_copy=copy,
	_position=function(pos)
		return type(pos)=="table" and type(pos.x)=="number" and
			type(pos.y)=="number" and type(pos.z)=="number" and pos or nil
	end,
	is_safe_node_position=function(pos) return pos ~= nil end,
	inside_village=function() return true end,
	find_standing=function(pos) return copy(pos) end,
	get_template_cells=function(_, rotation)
		return {
			["0:0:0"]={pos={x=0,y=0,z=0}},
			["1:0:0"]={pos=rotation==90 and {x=0,y=0,z=1} or {x=1,y=0,z=0}},
		}
	end,
}
dofile("mods/freeminer/freeminer_villagers/fm_grade_safety.lua")
dofile("mods/freeminer/freeminer_villagers/fm_flexible_sites.lua")
local origin={x=10,y=2,z=10}
for x=8,13 do for z=8,13 do
	for y=-2,3 do world[key({x=x,y=y,z=z})]={name="air",param2=0} end
	world[key({x=x,y=-2,z=z})]={name="default:dirt",param2=0}
end end
world[key({x=10,y=1,z=10})]={name="default:dirt",param2=0}
world[key({x=10,y=2,z=10})]={name="default:dirt",param2=0}
-- One raised cut and a two-cell lower fill share the proposed grade y=1.
world[key({x=11,y=-1,z=10})]={name="default:dirt",param2=0}
local proposal = {
	origin=origin,grade=1,cuts={{pos={x=10,y=2,z=10},expected={name="default:dirt",param2=0}}},
	fills={{x=11,y=0,z=10},{x=11,y=1,z=10}},retained_supports={},
}
local surveyed_floor
core.native_village_plan_pads=function(_, floor) surveyed_floor=copy(floor);return {proposal} end
local plans = freeminer_villagers.plan_native_pads({}, "house", {origin}, "alice")
assert(plans and #plans==1)
assert(plans[1].cuts[1].standing.x==10 and #plans[1].fills==2)
protected.alice=true
assert(#freeminer_villagers.plan_native_pads({}, "house", {origin}, "alice")==0)
protected.alice=nil
local fluid_key=key({x=11,y=1,z=10})
world[fluid_key]={name="default:water_source",param2=0}
assert(#freeminer_villagers.plan_native_pads({}, "house", {origin}, "alice")==0)
world[fluid_key]={name="air",param2=0}
protected[""]=true
assert(#freeminer_villagers.plan_native_pads({}, "house", {origin}, "alice")==0)
protected[""]=nil
-- Native consumers never add a step when the proposal's expected node is stale.
proposal.cuts[1].expected.name="default:water_source"
assert(#freeminer_villagers.plan_native_pads({}, "house", {origin}, "alice")==0)
proposal.cuts[1].expected.name="default:dirt"
local rotated = freeminer_villagers.plan_native_pads({}, "house", {origin}, "alice",90)
assert(rotated and #rotated==1 and rotated[1].rotation==90)
assert(surveyed_floor[2].x==0 and surveyed_floor[2].z==1 and surveyed_floor[2].y==0)
print("native plot advisory validation passed")
