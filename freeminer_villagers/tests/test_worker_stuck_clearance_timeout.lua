local now = 200
local position = {x=4.2,y=10.4,z=-2.1}
local clearance_calls, linked, ended = 0, nil, nil
local task_status, clear_result, release_result = "moving", 12, true
local postponed, failure_records, last_log = 0, 0, ""
local retry_deadlines = {}
local allow_clearance = true
local saved_route_failures = 0
local worker_object = {
	get_pos=function() return position end,
	get_properties=function()
		return {collisionbox={-0.3,-0.5,-0.3,0.3,1.4,0.3}}
	end,
}
local travel = {
	village="v",resident="r",object=worker_object,token="t",started=100,
	job={id=7,kind="build",target={x=12,y=10,z=-2}},
}
core = {
	get_us_time=function() return now*1000000 end,
	get_native_mob_task_status=function() return task_status end,
	get_node_or_nil=function() return {name="air"} end,
	pos_to_string=function(pos) return pos.x .. "," .. pos.y .. "," .. pos.z end,
	log=function(_, message) last_log=message end,
}
local api = {
	get=function() return {residents={r={}},jobs={}} end,
	resident_inventory_pending_delivery_count=function() return 0 end,
	start_travel=function() return nil,"no available job" end,
	recover_embedded_resident=function() return false end,
	should_preempt=function() return false end,
	refresh_build_standing=function() return false end,
	refresh_gather_standing=function() return false end,
	refresh_soil_standing=function() return false end,
	refresh_wheat_standing=function() return false end,
	refresh_cook_standing=function() return false end,
	refresh_water_standing=function() return false end,
	refresh_bootstrap_standing=function() return false end,
	refresh_stock_standing=function() return false end,
	poll_travel=function() return task_status end,
	plan_stuck_path_cut=function(worker, feet)
		clearance_calls = clearance_calls + 1
		assert(feet.x == 4 and feet.y == 10 and feet.z == -2,
			"clearance must use the resident's current feet cell")
		return allow_clearance and clear_result or nil
	end,
	link_stuck_path_clearance=function(_, job_id) linked = job_id; return true end,
	end_travel=function(value, success)
		ended = {travel=value,success=success}
		return release_result
	end,
	resident_inventory_pending_delivery_count=function() return 0 end,
	record_route_failure=function()
		saved_route_failures = saved_route_failures + 1
		return saved_route_failures
	end,
}
local step = dofile("mods/freeminer/freeminer_villagers/fm_worker_step.lua")({
	api=api,cargo_available_for_job=function() return true end,
	copy=function(value) return value end,job_handlers={},
	position=function(value) return value end,
	postpone=function() postponed=postponed+1; return true end,
	queue_path_hole_repair=function() end,
	record_postponed_failure=function() failure_records=failure_records+1 end,
	retry_after={},retry_key=function() return "retry" end,
	retry_set=function(key, deadline) retry_deadlines[key]=deadline; return true end,
	start_travel=function() return nil,"no available job" end,
	same_position=function() return false end,
})
local worker = {village="v",resident="r",object=worker_object,travel=travel,started=100}
step(worker)
assert(clearance_calls == 1 and linked == 12,
	"a long-running moving task must queue and link one safe clearance job")
assert(ended and ended.travel == travel and ended.success == false and not worker.travel,
	"successful timeout clearance must release the failed travel leg")
task_status, clear_result, release_result="blocked", 13, true
local blocked_travel={village="v",resident="r",object=worker_object,token="t",
	started=200,job={id=8,kind="gather",area_id="path_repair",
		managed_adapter="stuck_path_cut",resident="r",target={x=6,y=10,z=-2}}}
worker.travel,worker.started=blocked_travel,200
step(worker)
	assert(clearance_calls==2 and linked==13 and ended.travel==blocked_travel and
	ended.success==false and not worker.travel,
	"a blocked clearance must be able to chain a reachable next cut")
local repeated_clearance={village="v",resident="r",object=worker_object,token="t",
	started=200,job={id=8,kind="gather",area_id="path_repair",
		managed_adapter="stuck_path_cut",resident="r",target={x=6,y=10,z=-2}}}
worker.travel=repeated_clearance
step(worker)
assert(clearance_calls==2 and not worker.travel,
	"the same blocked clearance must not repeatedly queue cuts from one stance")

local nested_clearance={village="v",resident="r",object=worker_object,token="t",
	started=200,job={id=9,kind="gather",managed_adapter="stuck_path_cut",
		stuck_depth=1,target={x=6,y=10,z=-2}}}
clear_result=14
worker.travel=nested_clearance
step(worker)
assert(clearance_calls==3 and linked==14 and ended.travel==nested_clearance and
	ended.success==false and not worker.travel,
	"a blocked clearance should queue and link a bounded next cut")

local blocked_build = {id=31,kind="build",target={x=12,y=10,z=-2},
	work_pos={x=12,y=10,z=-2},standing={x=11,y=10,z=-2},
	expected={name="default:stone"},route_failure_count=0}
saved_route_failures = 0
local blocked_travel = {village="v",resident="r",object=worker_object,token="t",
	started=100,job=blocked_build,blocked_approach_retry=true}
task_status, release_result = "blocked", true
allow_clearance = false
worker.travel, worker.started = blocked_travel, 100
step(worker, 161)
assert(saved_route_failures == 1 and retry_deadlines["retry"] == 221 and
	last_log:find("route_failures=1",1,true) and
	last_log:find("retry_seconds=60",1,true) and
	last_log:find("work=12,10,-2",1,true) and
	last_log:find("expected=default:stone",1,true),
	"the first blocked approach should receive a one-minute resident/job backoff: " ..
		"saved=" .. tostring(saved_route_failures) .. " count=" ..
		tostring(blocked_build.route_failure_count) .. " deadline=" ..
		tostring(retry_deadlines["retry"]) .. " log=" .. last_log)
blocked_travel = {village="v",resident="r",object=worker_object,token="t",
	started=200,job=blocked_build}
worker.travel, worker.started = blocked_travel, 200
step(worker, 261)
assert(saved_route_failures == 2 and retry_deadlines["retry"] == 381,
	"repeated blocked approaches should progressively back off")
print("moving timeout path clearance checks passed")
