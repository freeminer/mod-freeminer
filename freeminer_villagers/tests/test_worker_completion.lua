local now=200
local status="arrived"
local registered,leased=false,false
local object={}
local completed_calls,release_calls,postponed=0,0,0
local renewal_attempts=0
local recovery_recorded=0
local errors={}
local invalidate_on_done=true
core={
	get_us_time=function() return now*1000000 end,
	get_native_mob_task_status=function() return status end,
	get_node_or_nil=function() return {name="air"} end,
	pos_to_string=function() return "target" end,
	log=function(level,message) errors[#errors+1]={level,message} end,
}
local function retire(travel,completed)
	if completed then completed_calls=completed_calls+1 end
	if completed and status~="arrived" then return false,"resident has not arrived" end
	-- The real end_travel clears its object entry before api.release. Keep this
	-- fixture's ownership model faithful to that ordering.
	if registered then registered=false end
	leased=false
	if not completed then release_calls=release_calls+1 end
	return true
end
local api={
	get=function() return {residents={r={}},jobs={}} end,
	is_safe_node_position=function() return true end,
	resident_inventory_pending_delivery_count=function() return 0 end,
	poll_travel=function() return status end,
	should_preempt=function() return false end,
	refresh_build_standing=function() return false end,
	refresh_gather_standing=function() return false end,
	refresh_soil_standing=function() return false end,
	refresh_wheat_standing=function() return false end,
	refresh_cook_standing=function() return false end,
	refresh_water_standing=function() return false end,
	refresh_bootstrap_standing=function() return false end,
	refresh_stock_standing=function() return false end,
	end_travel=retire,
	start_travel=function()
		renewal_attempts=renewal_attempts+1
		assert(not registered and not leased,"object already assigned")
		return nil,"no available job"
	end,
}
local jobs={fixture=function()
	if invalidate_on_done then
		status="moving" -- Handler invalidates a previously observed arrival.
	end
	return "done"
end}
local step=dofile("mods/freeminer/freeminer_villagers/fm_worker_step.lua")({
	api=api,cargo_available_for_job=function() return true end,
	copy=function(value) return value end,job_handlers=jobs,
	position=function(value) return value end,
	postpone=function() postponed=postponed+1;return true end,
	queue_path_hole_repair=function() end,
	record_postponed_failure=function() recovery_recorded=recovery_recorded+1 end,
	retry_after={},retry_key=function() return "retry" end,village_brain={},
	retry_set=function() return true end,same_position=function() return false end,
})
local travel
for _=1,3 do
	travel={village="v",resident="r",object=object,token="t",started=100,
		job={id=53,kind="fixture",target={x=7,y=5,z=0}}}
	registered,leased=true,true
	status="arrived"
	step({village="v",resident="r",object=object,travel=travel,started=100},now)
	assert(not registered and not leased,"completion left a self-renewing orphan")
	step({village="v",resident="r",object=object,started=100},now)
	assert(registered==false and leased==false,"next travel rejected its own registration")
end
assert(completed_calls==3 and release_calls==3 and postponed==3)
assert(recovery_recorded==3 and renewal_attempts==3)

-- Successful completion does not use failure release a second time.
invalidate_on_done=false
status="arrived"
registered,leased=true,true
travel={village="v",resident="r",object=object,token="t",started=100,
	job={id=54,kind="fixture",target={x=7,y=5,z=0}}}
step({village="v",resident="r",object=object,travel=travel,started=100},now)
assert(not registered and not leased and completed_calls==4 and release_calls==3)
print("worker terminal travel ownership checks passed")
