local pos={x=0,y=0,z=0}
local moved, blocked, floor_y, now, raised = nil, false, -2, 0, false
local object = {
	get_pos=function() return pos end,
	get_properties=function() return {collisionbox={-0.3,-0.9,-0.3,0.3,0.9,0.3}} end,
	set_pos=function(_, target) moved=target end,
}
local solid={walkable=true,liquidtype="none"}
local air={walkable=false,liquidtype="none"}
core = {
	registered_nodes={stone=solid,air=air},
	get_node_or_nil=function(p)
		if p.x==0 and p.y==0 and p.z==0 then return {name="stone"} end
		if raised then return {name=p.y==-1 and "stone" or "air"} end
		if p.y==floor_y then return {name="stone"} end
		return {name="air"}
	end,
	get_node_boxes=function(_, _, node)
		if node.name=="stone" then return {{-0.5,-0.5,-0.5,0.5,0.5,0.5}} end
		return {}
	end,
	is_protected=function() return blocked end,
	get_item_group=function() return 0 end,
	get_native_mob_info=function() return {last_failure="unsafe_ground"} end,
	get_native_mob_task_status=function() return "moving" end,
	get_us_time=function() return now*1000000 end,
	log=function() end,
}
freeminer_villagers = {
	is_safe_node_position=function() return true end,
	get=function() return {setup_actor="v",stockpile={x=0,y=0,z=0}} end,
	inside_village=function() return true end,
	object_intersects_box=function() return false end,
}
dofile("mods/freeminer/freeminer_villagers/fm_resident_recovery.lua")
local worker={object=object,village="v",resident="a"}
assert(freeminer_villagers.recover_embedded_resident(worker) and moved and moved.y==-0.6)
moved=nil; blocked=true
assert(not freeminer_villagers.recover_embedded_resident(worker) and not moved)
blocked=false; pos={x=0.5,y=0,z=0}
assert(not freeminer_villagers.recover_embedded_resident(worker) and not moved)
pos={x=0,y=1.4,z=0}; floor_y=0
assert(not freeminer_villagers.recover_embedded_resident(worker) and not moved)
now=16
assert(freeminer_villagers.recover_embedded_resident(worker) and moved)
moved=nil; raised=true; now=0
freeminer_villagers.get=function() return {setup_actor="v",stockpile={x=10,y=0,z=0}} end
worker={object=object,village="v",resident="a",travel={}}
assert(not freeminer_villagers.recover_embedded_resident(worker) and not moved)
now=16
assert(freeminer_villagers.recover_embedded_resident(worker) and moved)
moved=nil; pos={x=-0.56,y=1.4,z=0}; now=0
worker={object=object,village="v",resident="a"}
assert(not freeminer_villagers.recover_embedded_resident(worker) and not moved)
now=16
assert(freeminer_villagers.recover_embedded_resident(worker) and moved)
print("embedded resident recovery checks passed")
