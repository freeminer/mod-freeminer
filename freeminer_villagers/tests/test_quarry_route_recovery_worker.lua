local now=100
local position={x=6,y=1007.4,z=-3}
local failure="quarry route unavailable"
core={get_us_time=function() return now*1000000 end,
	log=function() end}
local resident={}
local village={setup_actor="v",residents={r=resident},jobs={}}
local object={get_pos=function() return position end}
local api={get=function() return village end,
	resident_inventory_deliverable_count=function() return 0 end,
	resident_inventory_pending_delivery_count=function() return 0 end,
	start_travel=function() return nil,failure end}
local step=dofile("mods/freeminer/freeminer_villagers/fm_worker_step.lua")({
	api=api,cargo_available_for_job=function() return false end,
	copy=function(value) return value end,job_handlers={},position=function(value) return value end,
	postpone=function() return false end,queue_path_hole_repair=function() end,
	record_postponed_failure=function() end,retry_after={},
	retry_key=function() return "retry" end,same_position=function() return false end,
})
local worker={village="v",resident="r",object=object}
step(worker)
assert(worker.quarry_route_blocked_at==100 and worker.quarry_route_blocked_pos.x==6,
	"quarry route failure was not recorded for recovery")
now=101; failure="no available job"
step(worker)
assert(worker.quarry_route_blocked_at==100,
	"temporary lack of another job erased the persistent quarry blockage")
now=102; failure="movement rejected"
step(worker)
assert(worker.quarry_route_blocked_at==100,
	"a failed movement retry erased the unresolved quarry blockage")
now=103; position={x=5,y=1008,z=-3}; failure="quarry route unavailable"
step(worker)
assert(worker.quarry_route_blocked_at==100,
	"small movement near the failed route restarted blockage timing")
now=104; position={x=9,y=1008,z=-3}
step(worker)
assert(worker.quarry_route_blocked_at==104 and worker.quarry_route_blocked_pos.x==9,
	"a substantial move did not restart quarry blockage timing")
print("quarry route blockage recovery tracking checks passed")
