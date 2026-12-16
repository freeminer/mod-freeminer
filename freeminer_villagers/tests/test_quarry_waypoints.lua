local area = {id="quarry_descent", kind="stone",
	min={x=3,y=990,z=-8}, max={x=12,y=1012,z=6}}
local village = {
	id="quarry_probe", resource_areas={area},
	quarry_descent={entry={x=4,y=1009,z=-3},dx=1,dz=0,steps=3,actor=""},
}
local function key(pos)
	return pos.x .. ":" .. pos.y .. ":" .. pos.z
end
local nodes = {}
local unknown_nodes = {}
local reject_route_origin
local reject_route_target
for step=0,3 do
	local tread={x=4+step,y=1009-step,z=-3}
	nodes[key(tread)]={name="air"}
	nodes[key({x=tread.x,y=tread.y+1,z=tread.z})]={name="air"}
	nodes[key({x=tread.x,y=tread.y-1,z=tread.z})]={name="default:stone"}
end
core = {
	registered_nodes={air={walkable=false},["default:stone"]={walkable=true}},
	get_node_or_nil=function(pos)
		if unknown_nodes[key(pos)] then return nil end
		return nodes[key(pos)] or {name="air"}
	end,
	get_item_group=function() return 0 end,
	is_protected=function() return false end,
	line_of_sight=function() return true end,
	node_dig=function() end,
	get_us_time=function() return 1000000 end,
	pos_to_string=function(pos) return key(pos) end,
	log=function() end,
}
core.registered_nodes["default:dirt"]={walkable=true}
local emerge_calls=0
core.emerge_area=function(minp,maxp)
	emerge_calls=emerge_calls+1
	assert(minp.x==4 and minp.y==1007 and minp.z==-4)
	assert(maxp.x==6 and maxp.y==1011 and maxp.z==-2)
end
freeminer_villagers = {
	quarry_descent_area_id="quarry_descent",
	_load=function(id) assert(id==village.id); return village end,
	_position=function(pos)
		return type(pos)=="table" and type(pos.x)=="number" and
			type(pos.y)=="number" and type(pos.z)=="number"
	end,
	_copy=function(pos) return {x=pos.x,y=pos.y,z=pos.z} end,
	near=function(a,b,r)
		local x,y,z=a.x-b.x,a.y-b.y,a.z-b.z
		return x*x+y*y+z*z <= r*r
	end,
	is_safe_node_position=function() return true end,
	inside_village=function() return true end,
	area_for=function(_,id) return id==area.id and area end,
	in_approved_area=function(_,pos,id)
		for _,candidate in ipairs(village.resource_areas) do
			if candidate.id==id and pos.x>=candidate.min.x and pos.x<=candidate.max.x and
					pos.y>=candidate.min.y and pos.y<=candidate.max.y and
					pos.z>=candidate.min.z and pos.z<=candidate.max.z then
				return candidate
			end
		end
	end,
	find_reachable_candidate=function(from, candidates)
		if reject_route_origin and freeminer_villagers.near(from,reject_route_origin,0.01) then
			return false
		end
		if reject_route_target and candidates and
				freeminer_villagers.near(candidates[1],reject_route_target,0.01) then
			return false
		end
		return true
	end,
	line_to_node_clear=function() return true end,
}
dofile("mods/freeminer/freeminer_villagers/fm_quarry_descent.lua")
local outside={x=1,y=1009,z=0}
local top={x=4,y=1009,z=-3}
local lower={x=7,y=1006,z=-3}
local down=assert(freeminer_villagers.quarry_descent_travel_waypoints(
	village.id,outside,lower))
assert(#down==4 and down[1].x==top.x and down[1].y==top.y and
	down[2].x==5 and down[3].x==6 and down[4].x==lower.x,
	"entry to deep quarry work should follow each safe stair tread")
nodes[key({x=5,y=1008,z=-2})]={name="default:stone"}
nodes[key({x=5,y=1008,z=-4})]={name="default:stone"}
reject_route_target={x=5,y=1008,z=-3}
local routed_around_tread=assert(freeminer_villagers.quarry_descent_travel_waypoints(
	village.id,outside,lower))
assert(routed_around_tread[2].x==5 and routed_around_tread[2].y==1009 and
	routed_around_tread[2].z==-4,
	"an unreachable tread should use its validated lateral landing")
reject_route_target=nil
local up=assert(freeminer_villagers.quarry_descent_travel_waypoints(
	village.id,lower,outside))
assert(#up==4 and up[1].x==6 and up[2].x==5 and up[3].x==top.x and
	up[4].x==outside.x,
	"deep quarry return should ascend each safe stair tread")
local deeper={x=6,y=1007,z=-3}
local local_step=assert(freeminer_villagers.quarry_descent_travel_waypoints(
	village.id,deeper,lower))
assert(#local_step==1 and local_step[1].x==lower.x,
	"movement between mine cuts should use adjacent stair treads")
local between_treads={x=6.5,y=1006.5,z=-4.5}
local tie=assert(freeminer_villagers.quarry_descent_travel_waypoints(
	village.id,between_treads,{x=1,y=1009,z=0}))
assert(tie[1].x==6 and tie[1].y==1007,
	"equal-distance stair choices should start from the shallower verified tread")
freeminer_villagers.is_gather_site_avoided=function() return false end
freeminer_villagers._active_workers={}
village.resource_areas[#village.resource_areas+1]={id="field_test",kind="field",
	min={x=4,y=1008,z=-3},max={x=4,y=1009,z=-3}}
nodes[key({x=5,y=1008,z=-4})]={name="default:stone"}
nodes[key({x=6,y=1007,z=-4})]={name="default:stone"}
local near_target={x=6,y=1008,z=-4}
local near_origin={x=6.087,y=1008.4,z=-3.996}
reject_route_origin=near_origin
local short_route=freeminer_villagers.quarry_descent_travel_waypoints(
	village.id,near_origin,near_target)
assert(short_route and #short_route==1 and
		freeminer_villagers.near(short_route[1],near_target,0.01),
	"a worker already beside the quarry target should get a short final waypoint")
local corrected_position={x=6.7,y=1007.4,z=-3.2}
reject_route_origin=corrected_position
local recovered_route=freeminer_villagers.quarry_descent_travel_waypoints(
	village.id,corrected_position,{x=1,y=1009,z=0})
assert(recovered_route and #recovered_route==3 and recovered_route[1].x==5 and
		recovered_route[1].y==1008,
	"a worker corrected slightly off a verified tread should still get an uphill route")
local clearance_origin={x=5.98,y=1008.4,z=-4.06}
reject_route_origin=clearance_origin
local clearance_route=freeminer_villagers.quarry_descent_travel_waypoints(
	village.id,clearance_origin,{x=1,y=1009,z=0})
assert(clearance_route and #clearance_route==3 and clearance_route[1].x==5 and
		clearance_route[1].y==1008,
	"a miner beside a cut landing should recover onto the nearest verified stair")
reject_route_origin=nil
nodes[key({x=5,y=1008,z=-3})]={name="default:dirt"}
unknown_nodes[key({x=6,y=1008,z=-3})]=true
freeminer_villagers.plan_quarry_descent(village)
assert(village.quarry_descent and village.quarry_descent.entry.x==4 and
		emerge_calls==1,
	"reserved field overlap at the walk-only entrance must not discard the saved stair plan")
freeminer_villagers.plan_quarry_descent(village)
assert(emerge_calls==1,
	"unknown terrain emergence should be throttled while the request is pending")
print("quarry descent, cut-to-cut and return waypoint checks passed")
