local village = {
	id="v", setup_actor="alice", residents={resident_1={role="miner"}},
	quarry_descent={entry={x=4,y=1009,z=-3},dx=1,dz=0,steps=4},
}
freeminer_villagers = {
	_load=function(id) assert(id=="v"); return village end,
	register_job_handler=function() end,
	is_safe_node_position=function() return true end,
}
core = {}
dofile("mods/freeminer/freeminer_villagers/fm_path_repair.lua")

local id, reason = freeminer_villagers.queue_path_hole_repair("v", "resident_1",
	{x=5,y=1008,z=-3}, {x=4,y=1009,z=-4})
assert(not id and reason=="hole belongs to active quarry descent",
	"recovery must preserve intentional stair treads")

id, reason = freeminer_villagers.queue_path_hole_repair("v", "resident_1",
	{x=4,y=1008,z=-3}, {x=4,y=1009,z=-4})
assert(not id and reason=="hole belongs to active quarry descent",
	"recovery must preserve the quarry entry support")
print("quarry descent recovery protection checks passed")
