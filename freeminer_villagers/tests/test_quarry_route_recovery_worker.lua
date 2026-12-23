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
	retry_key=function() return "retry" end,village_brain={},
	same_position=function(a,b) return a and b and a.x==b.x and a.y==b.y and a.z==b.z end,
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
-- Invalid restored retreats remain durable and hold the resident for repair.
local saved_resident = {gallery_retreat={target={x=1,y=1,z=1},
	standing={x=0,y=1,z=0},plan_id="gallery_1",plan={id="gallery_1"}}}
local saved_village = {residents={r=saved_resident},setup_actor="v",jobs={}}
local saves = 0
api.get = function() return saved_village end
api._save = function() saves=saves+1;return true end
api.gallery_plan_return_position = function() return nil end
local blocked_worker = {village="v",resident="r",object=object}
step(blocked_worker)
assert(blocked_worker.gallery_retreat and blocked_worker.gallery_retreat.blocked and
	saved_resident.gallery_retreat and saves == 0,
	"invalid gallery restoration was dismissed into ordinary work")

-- An unrelated arrived task cannot clear the retreat without actual arrival.
saved_resident = {gallery_retreat={target={x=1,y=1,z=1},
	standing={x=0,y=1,z=0},plan_id="gallery_1",plan={id="gallery_1"}}}
saved_village.residents.r = saved_resident
api.gallery_plan_return_position = function() return {x=1,y=1,z=1} end
api.gallery_plan_return_path_valid = function() return true end
api.is_safe_node_position = function() return true end
core.get_native_mob_task_status = function() return "arrived" end
core.set_native_mob_task_target = function() return true end
position = {x=20,y=20,z=20}
local arrival_worker = {village="v",resident="r",object=object}
step(arrival_worker)
assert(arrival_worker.gallery_retreat and saved_resident.gallery_retreat and saves == 0,
	"stale movement arrival acknowledged an unvisited retreat destination")
print("quarry route blockage recovery tracking checks passed")
