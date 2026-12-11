local time, visible = 100, true
local village={meeting={x=0,y=0,z=0},setup_actor="v",residents={a={role="farmer"}}}
local threat={get_guid=function() return "wolf" end,get_pos=function() return {x=2,y=0,z=0} end,
	is_player=function() return false end,get_luaentity=function() return nil end}
local object={get_guid=function() return "resident" end,get_pos=function() return {x=0,y=0,z=0} end}
core={get_us_time=function() return time*1000000 end,
	get_objects_inside_radius=function() return {threat} end,
	get_native_mob_identity=function() return {name="freeminer:wolf"} end,
	line_of_sight=function() return visible end,
	native_mob_has_ground_path=function() return true end,
	set_native_mob_task_target=function() end}
freeminer_villagers={_load=function() return village end,_save=function() return true end,
	_copy=function(t) local result={}; for k,v in pairs(t) do result[k]=v end; return result end,
	is_safe_node_position=function() return true end,inspect_bed=function() return nil end,
	near=function(a,b,r) return (a.x-b.x)^2+(a.y-b.y)^2+(a.z-b.z)^2<=r*r end}
dofile("mods/freeminer/freeminer_villagers/fm_defense.lua")
local worker={village="v",resident="a",object=object}
assert(freeminer_villagers.step_defense(worker) and village.alarm)
time=112
assert(freeminer_villagers.step_defense(worker) and village.alarm)
visible=false
time=118
assert(freeminer_villagers.step_defense(worker) and village.alarm)
time=123
assert(not freeminer_villagers.step_defense(worker) and not village.alarm)
print("defense sighting expiry checks passed")
