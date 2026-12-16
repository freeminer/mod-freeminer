local now=100
local position={x=4,y=1009.4,z=-2}
local village={residents={r={}},jobs={}}
local object={get_pos=function() return position end}
local travel={village="v",resident="r",object=object,token="t",started=now,
	job={id=7,kind="deliver",target={x=0,y=1009,z=0}},
	waypoints={{x=4,y=1009,z=-2},{x=0,y=1009,z=0}},waypoint_index=2}
core={get_us_time=function() return now*1000000 end,
	get_native_mob_task_status=function() return "blocked" end,
	log=function() end}
local api={get=function() return village end,
	poll_travel=function() return "blocked" end,
	recover_embedded_resident=function() return false end,
	refresh_stock_standing=function() return false end,
	quarry_cargo_return_needed=function() return true end}
local step=dofile("mods/freeminer/freeminer_villagers/fm_worker_step.lua")({
	api=api,cargo_available_for_job=function() return true end,
	copy=function(value) return value end,job_handlers={},position=function(value) return value end,
	postpone=function() error("blocked quarry route was released before recovery") end,
	queue_path_hole_repair=function() end,record_postponed_failure=function() end,
	retry_after={},retry_key=function() return "retry" end,
	same_position=function() return false end,
})
local worker={village="v",resident="r",object=object,travel=travel}
step(worker)
assert(worker.travel==travel and worker.quarry_route_blocked_at==now and
	worker.quarry_route_blocked_pos.x==position.x,
	"blocked quarry delivery must retain movement evidence for resident rescue")
print("blocked quarry delivery remains active for resident rescue")
