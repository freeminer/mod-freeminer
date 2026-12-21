freeminer_villagers = {
	in_approved_area = function(_, pos, area_id)
	return area_id == "single_tree" and pos.x == 0 and (pos.y == 1 or pos.y == 4) and
			pos.z == 0 or area_id == "quarry" and pos.x >= 0 and pos.x <= 2
	end,
	area_for = function(_, id)
		if id == "single_tree" then return {id=id,kind="wood"} end
		if id == "quarry" then return {id=id,kind="stone"} end
		if id == "path_repair" then return {id=id,kind="path_repair"} end
	end,
	get = function() return {resource_areas={
		{id="single_tree",kind="wood",actor="alice",
			min={x=0,y=1,z=0},max={x=0,y=1,z=0}},
		{id="quarry",kind="stone",actor="alice",
			min={x=0,y=0,z=0},max={x=2,y=2,z=2}},
		{id="path_repair",kind="path_repair",actor="alice",
			min={x=0,y=0,z=0},max={x=2,y=3,z=2}},
	}} end,
}
core = {registered_items={},registered_nodes={
	air={walkable=false},
	default={walkable=true},
}}
core.registered_nodes.air=core.registered_nodes.air
core.registered_nodes["default:tree"]={walkable=true}
core.registered_nodes.default={walkable=true}
core.registered_nodes.air={walkable=false}
core.get_item_group=function() return 0 end
freeminer_villagers.is_safe_node_position=function() return true end
core.get_node_or_nil=function(pos)
	if pos.x==0 and pos.y==1 and pos.z==0 then return {name="default:tree"} end
	if pos.x==2 and pos.y==2 and pos.z==1 then return {name="default"} end
	if pos.y == 0 then return {name="default"} end
	return {name="air"}
end
core.is_protected=function() return false end
dofile("mods/freeminer/freeminer_villagers/fm_resources.lua")

local village = {}
local work = {x=0,y=1,z=0}
assert(freeminer_villagers.resource_standing_allowed(village,"single_tree",
	work,{x=1,y=1,z=0}), "wood stance beside an approved trunk should be allowed")
assert(freeminer_villagers.resource_standing_allowed(village,"single_tree",
	work,{x=-1,y=1,z=0}), "wood stance on the other side should be allowed")
assert(not freeminer_villagers.resource_standing_allowed(village,"single_tree",
	work,{x=1,y=4,z=0}), "a stance beyond wood interaction reach must be rejected")
assert(freeminer_villagers.resource_standing_allowed(village,"single_tree",
	work,{x=1,y=2,z=0}), "a reachable stance beside an upper trunk should be allowed")
assert(freeminer_villagers.resource_standing_allowed(village,"single_tree",
	{x=0,y=4,z=0},{x=1,y=1,z=0}),
	"upper trunk should be reachable from an adjacent ground stance")
assert(freeminer_villagers.resource_standing_allowed(village,"single_tree",
	work,{x=1,y=1,z=1}), "reachable diagonal stance beside a trunk should be allowed")
assert(not freeminer_villagers.resource_standing_allowed(village,"single_tree",
	work,{x=3,y=1,z=0}), "distant stance must not extend wood approval")
assert(not freeminer_villagers.resource_standing_allowed(village,"quarry",
	{x=0,y=1,z=0},{x=3,y=1,z=0}),
	"the wood interaction extension must not apply to a quarry")
assert(freeminer_villagers.resource_standing_allowed(village,"quarry",
	{x=1,y=1,z=0},{x=2,y=1,z=0}), "in-area quarry stance should remain allowed")
assert(not freeminer_villagers.resource_standing_allowed(village,"single_tree",
	{x=2,y=1,z=0},{x=0,y=1,z=0}),
	"a stance inside the area must not authorize work outside it")
local repair_work={x=1,y=1,z=1}
local repair_stand={x=2,y=3,z=1}
assert(not freeminer_villagers.inspect_resource_site("village","path_repair",
	repair_work,repair_stand,nil),
	"path repair must keep the normal two-node interaction bound by default")
local repair_site,repair_error=freeminer_villagers.inspect_resource_site("village",
	"path_repair",repair_work,repair_stand,nil,2.5)
assert(repair_site,"verified path clearance may use the bounded 2.5-node reach: " ..
	tostring(repair_error))
local site, site_error = freeminer_villagers.inspect_resource_site("village",
	"single_tree", work, {x=1,y=1,z=0}, {name="default:tree",param2=0})
assert(site, "adjacent stance for trunk-only woodlot must pass site validation: " ..
	tostring(site_error))
print("resource standing approval checks passed")
