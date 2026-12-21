local api = {}
local village = {jobs={{id=7,kind="build"}}}
local lease
local save_ok = true
dofile("mods/freeminer/freeminer_villagers/fm_route_failure.lua")(api, {
	load=function() return village end,
	expire=function() return {[7]=lease} end,
	find_job_index=function(_, id) return id == 7 and 1 or nil end,
	save=function() return save_ok end,
})

assert(api.record_route_failure("v",7) == 1 and
	village.jobs[1].route_failure_count == 1,
	"route failures should persist on the queued job")
village.jobs[1].route_failure_count = 8
assert(api.record_route_failure("v",7) == 8,
	"the durable route failure count should remain capped")
lease = {resident="worker"}
assert(api.record_route_failure("v",7) == nil and
	village.jobs[1].route_failure_count == 8,
	"do not mutate a job while a resident still holds its lease")
lease = nil
save_ok = false
assert(api.record_route_failure("v",7) == nil and
	village.jobs[1].route_failure_count == 8,
	"a failed save must restore the prior route failure count")
save_ok = true
village.jobs = {}
assert(api.record_route_failure("v",7) == nil,
	"missing jobs must not create retry state")
print("durable route failure checks passed")
