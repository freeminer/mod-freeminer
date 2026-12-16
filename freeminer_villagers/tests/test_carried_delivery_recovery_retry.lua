local now = 100
core = {
	get_us_time = function() return now * 1000000 end,
	log = function() end,
}

local village = {residents={r={carried="default:sapling"}},jobs={}}
local api = {
	get = function() return village end,
	recover_embedded_resident = function(worker)
		worker.last_recovery_reason = "stuck_position"
		return true
	end,
	end_travel = function() return true end,
}
local retry_after = {}
local function step_for(job)
	return dofile("mods/freeminer/freeminer_villagers/fm_worker_step.lua")({
		api=api,
		cargo_available_for_job=function() return false end,
		copy=function(value) return value end,
		job_handlers={},
		position=function(value) return value end,
		postpone=function() return true end,
		queue_path_hole_repair=function() end,
		record_postponed_failure=function() end,
		retry_after=retry_after,
		retry_key=function(_, candidate) return "job:" .. candidate.id end,
		same_position=function() return false end,
	})
end

local worker = {village="v",resident="r",object={},
	travel={village="v",resident="r",token=1,job={id=7,kind="deliver"}}}
step_for()(worker)
assert(worker.travel == nil)
assert(retry_after["job:7"] == now + 15,
	"blocked cargo delivery should retry before the ordinary blocked-job cooldown")

worker = {village="v",resident="r",object={},
	travel={village="v",resident="r",token=2,job={id=8,kind="build"}}}
step_for()(worker)
assert(retry_after["job:8"] == now + 60,
	"ordinary blocked jobs should keep their longer route safety cooldown")

local refreshed_build = false
api.refresh_build_standing = function(travel, object, blocked)
	assert(travel.job.kind == "build" and object and blocked,
		"recovered build route should be refreshed from the safe landing position")
	refreshed_build = true
	return true
end
worker = {village="v",resident="r",object={},
	travel={village="v",resident="r",token=3,job={id=9,kind="build"}}}
step_for()(worker)
assert(refreshed_build and worker.travel and not retry_after["job:9"],
	"a generic stuck recovery should retarget a build before applying the job-wide cooldown")

print("carried delivery recovery retry checks passed")
