-- Native lease ownership, renewal, retirement, and compatibility fallback.
freeminer_villagers = {}
local synchronized, acquired, released, renewed = 0, 0, 0, 0
core = {
	native_mob_sync_claim_leases = function(id, active, now)
		assert(id=="v" and type(active)=="table" and now==20)
		synchronized = synchronized+1
		assert(active[7].resident=="worker")
		assert(active[7].target.x==5)
		return true
	end,
	native_mob_acquire_lease = function(id, resident, job, duration, target, work, now)
		acquired=acquired+1
		assert(id=="v" and resident=="worker" and job==7 and duration==30)
		assert(target.x==5 and target.y==2 and target.z==0 and now==20 and work==nil)
		return 9
	end,
	native_mob_renew_lease = function(id, resident, job, token, duration, now)
		renewed=renewed+1
		assert(job==7 and token==9 and duration==45 and now==20)
		return 65
	end,
	native_mob_release_lease = function(id,resident,job,token,now)
		released=released+1
		assert(job==7 and token==9 and now==20)
		return true
	end,
	native_mob_execution_step = function() return "work",1,70 end,
	native_mob_execution_finish = function() return "wait" end,
	native_mob_execution_retarget = function() return true end,
	native_mob_execution_forget = function(village,resident,job,token)
		assert(job==7 and token==9)
		return true
	end,
}
dofile("mods/freeminer/freeminer_villagers/fm_native_leases.lua")
freeminer_villagers._native_execution_forget=function(village,resident,job,token)
	return core.native_mob_execution_forget(village,resident,job,token)
end
local api=freeminer_villagers
assert(api._native_acquire_lease("v",{[7]={resident="worker",target={x=5,y=2,z=0}}},
	"worker",7,30,{x=5,y=2,z=0},nil,20)==9)
assert(acquired==1 and synchronized==1)
local active={[7]={resident="worker",token=9,expires=50,target={x=5,y=2,z=0}}}
assert(api._native_renew_lease("v",active,"worker",7,9,45,20)==65)
local retired=api._native_retire_lease("v",active,"worker",7,9,20)
assert(retired==true and released==1 and renewed==1)
local rejected,reason=api._native_acquire_lease("v",active,"worker",7,30,nil,nil,20)
assert(not rejected and reason)
core = {}
local fallback=api._native_acquire_lease("v",active,"worker",7,30,nil,nil,20)
assert(fallback==nil,"missing API must use the legacy local path when available")
local expiry=assert(api._native_renew_lease("v",active,"worker",7,9,45,20))
assert(expiry==65 and active[7].expires==65)
local unsupported=api._native_retire_lease("v",active,"worker",7,9,20)
assert(unsupported==nil)
print("native lease API boundary and fixture fallback passed")
