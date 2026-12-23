local calls={}
local connected={}
core={}
local reach=dofile("mods/freeminer/freeminer_earth_mobs/fm_venue_reach.lua")({
	route_component_for=function(home,id)
		assert(home.x==1 and id=="10")
		return {["10"]=true}
	end,
	anchor_in_route_component=function(anchor,component)
		return component[anchor.route_id]==true
	end,
	nearby_anchors=function(home,kind,radius,limit,batch)
		calls[#calls+1]={kind=kind,radius=radius,limit=limit,batch=batch}
		return {
			{key="10:1",anchor={route_id="10",pos={x=1,y=0,z=0}}},
			{key="99:1",anchor={route_id="99",pos={x=2,y=0,z=0}}},
		}
	end,
	venue_is_open=function(anchor) return anchor.route_id=="10" end,
})
local entries=reach.entries({home={x=1,y=0,z=0},home_route_id="10"},
	6,128,32,16)
assert(#entries==1 and entries[1].key=="10:1",
	"cross-district venue discovery must retain connected anchors only")
assert(calls[1].kind==6 and calls[1].radius==128 and calls[1].limit==32 and
	calls[1].batch==16,"venue discovery bounds must pass through unchanged")
local parks=reach.parks({home={x=1,y=0,z=0},home_route_id="10"},1,0.5,64)
assert(#parks==1 and parks[1].key=="10:1",
	"park discovery must apply route and opening-hours filters")
assert(calls[2].kind==3 and calls[2].radius==64 and calls[2].limit==32 and
	calls[2].batch==16)

local no_component=assert(dofile(
	"mods/freeminer/freeminer_earth_mobs/fm_venue_reach.lua"))({
	route_component_for=function() return nil end,
	anchor_in_route_component=function() return false end,
	nearby_anchors=function() return {{key="legacy",anchor={pos={x=0,y=0,z=0}}}} end,
	venue_is_open=function() return true end,
})
assert(#no_component.entries({home={x=0,y=0,z=0}},6,64,32,16)==1,
	"legacy anchors without a route component must retain local fallback")
core.native_earth_mob_venue_filter=function(found,kind,center,radius,component,
		check_open,day,timeofday,weekday_origin)
	assert(found and kind==6 and center.x==1 and radius==128 and component["10"] and
		check_open==false and day==0 and timeofday==0 and weekday_origin==0)
	return {1}
end
local native_result=reach.entries({home={x=1,y=0,z=0},home_route_id="10"},
	6,128,32,16)
assert(#native_result==1 and native_result[1].key=="10:1",
	"native venue filtering must map returned indices to anchor entries")
core.native_earth_mob_venue_filter=function() return {99} end
local fallback_result=reach.entries({home={x=1,y=0,z=0},home_route_id="10"},
	6,128,32,16)
assert(#fallback_result==1 and fallback_result[1].key=="10:1",
	"invalid native indices must fall back to the safe local route filter")
core.native_earth_mob_venue_filter=function() return {1,1} end
local duplicate_result=reach.entries({home={x=1,y=0,z=0},home_route_id="10"},
	6,128,32,16)
assert(#duplicate_result==1 and duplicate_result[1].key=="10:1",
	"duplicate native indices must fall back to the safe local route filter")
print("Earth cross-district venue reach checks passed")

