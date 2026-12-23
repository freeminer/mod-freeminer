local saves = 0
local village = {
	id = "v", setup_actor = "alice", residents = {r = {}}, jobs = {},
	quarry_descent = {entry={x=4,y=1009,z=-3},dx=1,dz=0,steps=4},
}
local object = {get_pos=function() return {x=7,y=1004,z=-3} end}
freeminer_villagers = {
	_load=function() return village end,
	get=function() return village end,
	_save=function() saves=saves+1; return false end,
	_active_workers={{village="v",resident="r",object=object}},
	is_safe_node_position=function() return false end,
}
core = {
	get_us_time=function() return 1000000 end,
	pos_to_string=function() return "entry" end,
	log=function() end,
}
dofile("mods/freeminer/freeminer_villagers/fm_quarry_descent.lua")
freeminer_villagers.resident_is_in_quarry=function() return true end
assert(freeminer_villagers.plan_quarry_descent(village)==nil)
assert(village.quarry_descent and village.quarry_descent.steps==4 and saves==0,
	"an invalid descent must remain saved while an active resident is still inside")
print("quarry descent resident-exit guard checks passed")
