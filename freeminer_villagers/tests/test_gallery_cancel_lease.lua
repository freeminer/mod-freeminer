local saves_ok = false
local released = 0
local active = {[7]={resident="r",token="t"}}
local village = {id="v",jobs={{id=7,kind="gather",gallery_plan_id="gallery_1"}}}
local api = {
	release=function(id,resident_id,job_id,token)
		assert(id=="v" and resident_id=="r" and job_id==7 and token=="t")
		released=released+1
		active[7]=nil
		return true
	end,
}
core={log=function() end}
dofile("mods/freeminer/freeminer_villagers/fm_gather_jobs.lua")({
	MAX_JOBS=512,api=api,copy=function(value) return value end,
	expire=function() return active end,
	load=function() return village end,
	position=function(value) return value end,
	same_position=function(a,b) return a==b end,
	save=function() return saves_ok end,
	valid_id=function(id) return type(id)=="string" and id~="" end,
})
assert(not api.cancel_gallery_gather_job("v","gallery_1"))
assert(#village.jobs==1 and village.jobs[1].id==7 and active[7] and released==0,
	"failed cancellation save must not release the lease or reservation")
saves_ok=true
assert(api.cancel_gallery_gather_job("v","gallery_1"))
assert(#village.jobs==0 and not active[7] and released==1,
	"successful cancellation must use the ordinary release path")
print("gallery cancellation lease cleanup checks passed")
