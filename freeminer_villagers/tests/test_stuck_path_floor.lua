-- Run from the repository root with lua.
local village={id="v",setup_actor="village",resource_areas={},projects={},
	residents={worker={role="builder",inventory={}}},jobs={}}
local queued
core={registered_nodes={air={walkable=false},["default:dirt"]={walkable=true}},
	get_node_or_nil=function(p) return {name=p.y<0 and "default:dirt" or "air"} end,
	get_item_group=function() return 0 end,is_protected=function() return false end,
	get_us_time=function() return 100000000 end,pos_to_string=function() return "pos" end,
	log=function() end}
freeminer_villagers={_load=function() return village end,_save=function() return true end,
	register_job_handler=function() end,
	is_safe_node_position=function() return true end,inside_village=function() return true end,
	in_approved_area=function() return true end,
	is_stable_build_support=function(node) return node.name=="default:dirt" end,
	line_to_node_clear=function() return true end,
	resident_inventory_has_free_slot=function() return true end,
	queue_gather=function(...) queued={...}; return 1 end}
dofile("mods/freeminer/freeminer_villagers/fm_path_repair.lua")
local api=freeminer_villagers
local feet={x=0,y=0,z=0}
local worker={village="v",resident="worker",travel={job={target={x=3,y=0,z=0}}}}
assert(not api.plan_stuck_path_cut(worker,feet) and not queued,
	"an open path must not cause the adjacent floor to be dug")
village.resource_areas={{id="path_repair",kind="path_repair",actor="village"}}
assert(not api.stuck_path_cut_valid("v",{area_id="path_repair",actor="village",
	target=feet,work_pos={x=1,y=-1,z=0},expected={name="default:dirt",param2=0}}),
	"a saved floor-cut job must not be executed")
print("stuck path floor preservation checks passed")
