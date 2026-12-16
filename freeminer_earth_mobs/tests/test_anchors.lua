local subscribed, generated, notification, command = false
DIR_DELIM = "/"
local stored = {}
local storage = {
	get_string=function(_,key) return stored[key] or "" end,
	set_string=function(_,key,value) stored[key]=value end,
}
local settings = {
	get=function() return "test" end,
	get_bool=function(_,_,default) return default end,
}
core = {
	registered_nodes = {
		air={walkable=false}, stone={walkable=true},
		fire={walkable=false,damage_per_second=1},
	},
	registered_items = {},
	registered_native_mobs = {},
	get_game_info = function() return {id="earth"} end,
	get_modpath = function() return "mods/freeminer/freeminer_earth_mobs" end,
	get_native_mob_position_limit = function() return 30000 end,
	get_mapgen_setting = function() return "earth" end,
	settings = settings,
	get_mod_storage = function() return storage end,
	register_on_mods_loaded = function() end,
	register_on_player_receive_fields = function() end,
	deserialize = function() return nil end,
	get_us_time = function() return 0 end,
	get_game_time = function() return 0 end,
	get_timeofday = function() return 0.5 end,
	get_day_count = function() return 0 end,
	get_connected_players = function() return {} end,
	get_item_group = function() return 0 end,
	set_gen_notify = function(_, _, keys) subscribed = keys[1] == "freeminer:earth_mob_anchors" end,
	register_on_generated = function(fn) generated = fn end,
	register_globalstep = function() end,
	register_on_native_mob_death = function() end,
	register_chatcommand = function(name, def) if name == "earth_mob_anchor_info" then command = def.func end end,
	get_player_by_name = function() return {get_pos=function() return {x=0,y=0,z=0} end} end,
	get_mapgen_object = function() return notification end,
	serialize = function() return "serialized" end,
	log = function() end,
}
dofile("mods/freeminer/freeminer_earth_mobs/init.lua")
assert(subscribed)
local validate = freeminer_earth_mobs.validate_batch
local low, high = {x=-16,y=-16,z=-16}, {x=15,y=15,z=15}
local a = {kind=1, source_type="w", source_id="18446744073709551615", pos={x=-16,y=0,z=15}}
local result = assert(validate({version=1, anchors={a}}, low, high))
assert(result[1].source_id == a.source_id and result[1].pos.x == -16)
local wetland = {kind=8, source_type="n", source_id="8",
	pos={x=1,y=0,z=1}, latitude=47, longitude=8}
local coast = {kind=9, source_type="n", source_id="9", pos={x=2,y=0,z=2}}
local station = {kind=7, source_type="n", source_id="10", pos={x=3,y=0,z=3},
	workplace_kind=8}
local invalid_workplace = {kind=7, source_type="n", source_id="11",
	pos={x=4,y=0,z=4}, workplace_kind=10}
local farm_workplace = {kind=7, source_type="w", source_id="12", pos={x=5,y=0,z=5},
	workplace_kind=9}
assert(validate({version=5, anchors={wetland, coast, station, farm_workplace}}, low, high))
assert(not validate({version=5, anchors={invalid_workplace}}, low, high))
assert(not validate({version=5, anchors={{
	kind=10, source_type="n", source_id="10", pos={x=3,y=0,z=3}
}}}, low, high))
core.registered_nodes = {air={walkable=false}, stone={walkable=true}, fire={walkable=false,damage_per_second=1}}
core.is_protected = function() return false end
core.get_node_boxes = function() return {{-.5,-.5,-.5,.5,.5,.5}} end
local nearby = {}
core.get_objects_inside_radius = function(_, radius) assert(radius > 0); return nearby end
core.get_node_or_nil = function(p) return {name=p.y == -1 and "stone" or "air"} end
assert(freeminer_earth_mobs.check_site(a, ""))
core.get_node_boxes = function() return {{-.1,-.5,-.1,.1,.5,.1}} end
assert(not freeminer_earth_mobs.check_site(a, ""))
core.get_node_boxes = function() return {{-.5,-.5,-.5,.5,.5,.5}} end
local in_range, range_reason = freeminer_earth_mobs.check_site(
	{pos={x=0,y=300001,z=0}}, "")
assert(not in_range and range_reason == "outside mob range")
nearby = {{get_pos=function() return {x=-16,y=0,z=15} end}}
local ok, reason = freeminer_earth_mobs.check_site(a, "")
assert(not ok and reason == "occupied")
nearby = {{get_pos=function() return nil end}}
assert(freeminer_earth_mobs.check_site(a, ""))
nearby = {}
core.get_node_or_nil = function(p)
	return {name=p.y == 0 and "fire" or (p.y == -1 and "stone" or "air")}
end
local hazardous, hazard_reason = freeminer_earth_mobs.check_site(a, "")
assert(not hazardous and hazard_reason == "hazard")
a.source_id = "18446744073709551616"
assert(not validate({version=1, anchors={a}}, low, high))
a.source_id = "01"
assert(not validate({version=1, anchors={a}}, low, high))
a.source_id = "1"; a.pos.x = 16
assert(not validate({version=1, anchors={a}}, low, high))
a.pos.x = 0
notification = {custom={["freeminer:earth_mob_anchors"]={version=1, anchors={a}}}}
generated(low, high)
core.get_node_or_nil = function(p) return {name=p.y == -1 and "stone" or "air"} end
local found, message = command("tester")
assert(found and message:find("source=w:1", 1, true) and message:find("site=clear", 1, true))
local cached = assert(freeminer_earth_mobs.get_chunk_anchors(low))
cached[1].pos.x = 99
assert(freeminer_earth_mobs.get_chunk_anchors(low)[1].pos.x == 0)
notification = {custom={["freeminer:earth_mob_anchors"]={version=2, anchors={a}}}}
generated(low, high)
-- A malformed replacement must not discard the last known-good cached batch.
cached = assert(freeminer_earth_mobs.get_chunk_anchors(low))
assert(#cached == 1 and cached[1].pos.x == 0)
notification = {custom={["freeminer:earth_mob_anchors"]={version=1, anchors={}}}}
generated(low, high)
assert(#freeminer_earth_mobs.get_chunk_anchors(low) == 0)
notification = nil
generated(low, high)
assert(#freeminer_earth_mobs.get_chunk_anchors(low) == 0)
found, message = command("tester")
assert(found and message:find("No cached", 1, true))
local low2, high2 = {x=-16,y=16,z=-16}, {x=15,y=47,z=15}
local first = {kind=1,source_type="n",source_id="17",pos={x=0,y=0,z=0}}
local second = {kind=1,source_type="n",source_id="17",pos={x=0,y=16,z=0}}
notification = {custom={['freeminer:earth_mob_anchors']={version=1,anchors={first}}}}
generated(low,high)
notification = {custom={['freeminer:earth_mob_anchors']={version=1,anchors={second}}}}
generated(low2,high2)
assert(#freeminer_earth_mobs.get_chunk_anchors(low)==0)
assert(#freeminer_earth_mobs.get_chunk_anchors(low2)==0)
found, message = command("tester")
assert(found and message:find("source=n:17",1,true) and message:find("ambiguous",1,true))
local replacement = {kind=1,source_type="n",source_id="18",pos={x=0,y=16,z=0}}
notification = {custom={['freeminer:earth_mob_anchors']={version=1,anchors={replacement}}}}
generated(low2,high2)
assert(#freeminer_earth_mobs.get_chunk_anchors(low)==1)
assert(#freeminer_earth_mobs.get_chunk_anchors(low2)==1)
notification=nil; generated(low2,high2)
generated(low,high)
notification = {custom={["freeminer:earth_mob_anchors"]={version=1, anchors={}}}}
for i = 1, 257 do
	local p = {x=i*16,y=0,z=0}
	generated(p, {x=p.x+15,y=15,z=15})
end
assert(not freeminer_earth_mobs.get_chunk_anchors({x=16,y=0,z=0}))
assert(freeminer_earth_mobs.get_chunk_anchors({x=257*16,y=0,z=0}))
local refreshed={x=257*16,y=0,z=0}
for _=1,140 do generated(refreshed,{x=refreshed.x+15,y=15,z=15}) end
assert(freeminer_earth_mobs.get_chunk_anchors(refreshed))
assert(freeminer_earth_mobs.get_chunk_anchors({x=128*16,y=0,z=0}))
notification = {custom={['freeminer:earth_mob_anchors']={version=1,anchors={first}}}}
generated(low,high)
notification = {custom={['freeminer:earth_mob_anchors']={version=1,anchors={second}}}}
generated(low2,high2)
assert(#freeminer_earth_mobs.get_chunk_anchors(low2)==0)
notification = {custom={['freeminer:earth_mob_anchors']={version=1,anchors={}}}}
for i=1,512 do
	local p={x=i*32,y=64,z=0}
	generated(p,{x=p.x+15,y=79,z=15})
	if not freeminer_earth_mobs.get_chunk_anchors(low) then break end
end
assert(not freeminer_earth_mobs.get_chunk_anchors(low))
assert(#freeminer_earth_mobs.get_chunk_anchors(low2)==1)
freeminer_earth_mobs = nil
subscribed = false
core.get_game_info = function() return {id="default"} end
dofile("mods/freeminer/freeminer_earth_mobs/init.lua")
assert(not subscribed and not freeminer_earth_mobs)
core.get_game_info = function() return {id="earth"} end
core.get_mapgen_setting = function() return "v7" end
dofile("mods/freeminer/freeminer_earth_mobs/init.lua")
assert(not subscribed and not freeminer_earth_mobs)
assert(validate({version=2, anchors={a}}, low, high))
assert(not validate({version=1, anchors={[1]=a, extra=a}}, low, high))
assert(not validate({version=1, anchors={a, a}}, low, high))
local oversized = {}
for i = 1, 257 do oversized[i] = a end
assert(not validate({version=1, anchors=oversized}, low, high))
print("earth mob anchor validation passed")
