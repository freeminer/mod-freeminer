local status, calls, registered_step = "moving", {}, nil
core = {
 register_globalstep=function(fn) registered_step=fn end,
 pos_to_string=function(pos) return string.format("(%s,%s,%s)",pos.x,pos.y,pos.z) end,
 log=function() end,
 set_native_mob_task_target=function(obj,target,reach)
  calls[#calls+1]={target=target and {x=target.x,y=target.y,z=target.z},reach=reach}
  obj.status=target and "moving" or "idle"
  return true
 end,
 get_native_mob_task_status=function(obj) return obj.status end,
}
local job={id=1,kind="deliver",target={x=10,y=0,z=0}}
local current_village
local travel_api={
 claim=function() return job,"token" end,
 renew=function() return true end,
 release=function() return true end,
 complete=function() return true end,
 quarry_descent_travel_waypoints=function(_,origin,destination)
  assert(origin.x==0 and destination.x==10)
  return {{x=3,y=0,z=0},{x=7,y=0,z=0},{x=10,y=0,z=0}}
 end,
}
local deps={api=travel_api,copy=function(t) local o={} for k,v in pairs(t) do o[k]=v end return o end,
	 expire=function() return {} end,load=function() return current_village end,
 position=function(p) return p end,same_position=function(a,b) return a.x==b.x and a.y==b.y and a.z==b.z end,
 save=function() return true end}
local travel_state=dofile("mods/freeminer/freeminer_villagers/fm_travel.lua")(deps)
local object={status="idle",get_pos=function() return {x=0,y=0,z=0} end}
local travel=assert(travel_api.start_travel("v","r",object,10,1))
assert(calls[1].target.x==3 and calls[1].reach==1.0)
for i=2,3 do
 object.status="arrived"
 assert(travel_api.poll_travel(travel,10)=="moving")
 assert(calls[#calls].target.x==(i==2 and 7 or 10))
end
object.status="arrived"
assert(travel_api.poll_travel(travel,10)=="arrived")
assert(travel_api.end_travel(travel,true))
print("travel waypoint progression passed")

-- A native task can outlive its Lua travel record. Its moving state must not
-- reject every subsequent leased delivery without ever moving the worker.
local original_target = core.set_native_mob_task_target
local orphan_cancels = 0
core.set_native_mob_task_target=function(obj,target,reach)
	if target and obj.status == "moving" then return false end
	if not target then orphan_cancels = orphan_cancels + 1 end
	return original_target(obj,target,reach)
end
local orphan = {status="moving",get_pos=function() return {x=0,y=0,z=0} end}
local recovered_travel = assert(travel_api.start_travel("v","r",orphan,10,1))
assert(orphan_cancels == 1 and orphan.status == "moving" and recovered_travel.job == job)
assert(travel_api.end_travel(recovered_travel,false))
core.set_native_mob_task_target = original_target
print("orphaned native movement no longer blocks a delivery")

-- Persisted quarry-clearance jobs need enough arrival radius to work from the
-- preceding supported tread instead of climbing onto the cut lip.
job={id=3,kind="gather",target={x=10,y=0,z=0},reach=1,
	managed_adapter="quarry_descent_clearance"}
local clearance_object={status="idle",get_pos=function() return {x=0,y=0,z=0} end}
local clearance_travel=assert(travel_api.start_travel("v","r",clearance_object,10,1))
assert(clearance_travel.final_reach==2)
clearance_object.status="arrived"
assert(travel_api.poll_travel(clearance_travel,10)=="moving")
clearance_object.status="arrived"
assert(travel_api.poll_travel(clearance_travel,10)=="moving")
assert(calls[#calls].target.x==10 and calls[#calls].reach==2)
print("quarry clearance preserves the stair-tread interaction radius")

job={id=4,kind="deliver",target={x=10,y=0,z=0}}
local stair_object={status="idle",get_pos=function() return {x=0,y=0,z=0} end}
local stair_travel=assert(travel_api.start_travel("v","r",stair_object,10,1))
assert(calls[#calls].reach==1.0)
stair_object.status="arrived"
assert(travel_api.poll_travel(stair_travel,10)=="moving")
assert(calls[#calls].reach==1.0)
print("quarry stair waypoints accept safe landing tolerance")

-- If the quarry planner cannot produce a verified route inside the mine,
-- release the lease instead of asking native movement to cross the drop.
local blocked_job={id=2,kind="gather",target={x=10,y=0,z=0}}
local released=false
current_village={stockpile={x=0,y=0,z=0},jobs={}}
travel_api.claim=function() return blocked_job,"blocked-token" end
travel_api.release=function() released=true; return true end
travel_api.near=function(a,b,reach)
	local dx,dy,dz=a.x-b.x,a.y-b.y,a.z-b.z
	return dx*dx+dy*dy+dz*dz<=reach*reach
end
travel_api.in_approved_area=function() return true end
travel_api.quarry_descent_area_id="quarry_descent"
travel_api.quarry_descent_travel_waypoints=function() return nil end
local blocked_object={status="idle",get_pos=function() return {x=0,y=0,z=0} end}
local calls_before_blocked=#calls
local rejected,reason,returned_job=travel_api.start_travel("v","r",blocked_object,10,1)
assert(not rejected and reason=="quarry route unavailable" and
	returned_job==blocked_job and released)
assert(#calls==calls_before_blocked)
print("unreachable quarry route safely releases its job")

-- A courier may be blocked on its final movement leg while already close
-- enough to use the stockpile. Treat that as arrival so it can deposit cargo.
local delivery_job={id=5,kind="deliver",target={x=2,y=0,z=0},resident="r"}
local delivered=false
current_village={stockpile={x=0,y=0,z=0},jobs={delivery_job}}
travel_api.claim=function() return delivery_job,"delivery-token" end
travel_api.complete=function() delivered=true; return true end
travel_api.in_approved_area=function() return true end
travel_api.quarry_descent_travel_waypoints=function()
	return {{x=-1,y=0,z=0},{x=2,y=0,z=0}}
end
local delivery_object
delivery_object={status="idle",get_pos=function() return delivery_object.pos end,
	pos={x=-3,y=0,z=0}}
local delivery_travel=assert(travel_api.start_travel("v","r",delivery_object,10,1))
delivery_object.status="arrived"
assert(travel_api.poll_travel(delivery_travel,10)=="moving")
delivery_object.pos={x=1.5,y=0,z=0}
delivery_object.status="blocked"
assert(travel_api.poll_travel(delivery_travel,10)=="arrived")
assert(travel_api.end_travel(delivery_travel,true) and delivered)
print("blocked courier can deliver within stockpile interaction range")

-- Reaching a standing node with a one-node tolerance does not imply the
-- worker is close enough to interact with the stockpile itself.
travel_api.quarry_descent_area_id = nil
travel_api.quarry_descent_travel_waypoints = nil
delivery_job.target = {x=2,y=0,z=0}
local close_object
close_object = {status="idle",pos={x=2.7,y=0,z=0},
	get_pos=function() return close_object.pos end}
local close_travel = assert(travel_api.start_travel("v","r",close_object,10,1))
close_object.status = "arrived"
assert(travel_api.poll_travel(close_travel,10) == "moving" and
	calls[#calls].target.x == 2 and calls[#calls].reach == 0.25,
	"courier outside stockpile reach should approach its standing node closely")
close_object.pos = {x=1.9,y=0,z=0}
close_object.status = "arrived"
assert(travel_api.poll_travel(close_travel,10) == "arrived")
assert(travel_api.end_travel(close_travel,true))
print("courier closes the gap between movement arrival and stockpile reach")
