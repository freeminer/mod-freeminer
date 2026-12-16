-- Execution planner API contract and legacy-fallback boundary; no world edits.
freeminer_villagers={}
local moved=false
core={
	native_mob_execution_step=function(village,resident,job,token,now,movement)
		assert(village=="v" and resident=="worker" and job==7 and token==4 and now==10)
		return movement=="arrived" and "work" or "travel",movement=="arrived" and 3 or 0,
			movement=="arrived" and 70 or 60
	end,
	native_mob_execution_finish=function(village,resident,job,token,receipt,result,now)
		assert(village=="v" and resident=="worker" and job==7 and token==4)
		assert(receipt==3 and result=="wait" and now==10)
		return "wait"
	end,
	native_mob_execution_retarget=function(village,resident,job,token,now)
		assert(job==7 and token==4 and now==10)
		moved=true
		return true
	end,
	native_mob_execution_forget=function() return true end,
}
dofile("mods/freeminer/freeminer_villagers/fm_native_execution.lua")
local api=freeminer_villagers
assert(select("#",api._native_execution_step("v","worker",7,4,10,"moving"))==3)
local decision,receipt,deadline=api._native_execution_step("v","worker",7,4,10,"arrived")
assert(decision=="work" and receipt==3 and deadline==70)
assert(api._native_execution_finish("v","worker",7,4,3,"wait",10)=="wait")
assert(api._native_execution_retarget("v","worker",7,4,10)==true and moved)
assert(api._native_execution_forget("v","worker",7,4)==true)
core.native_mob_execution_step=function() return "work",0,70 end
local failed=api._native_execution_step("v","worker",7,4,10,"arrived")
assert(failed=="lost","receipt zero must not authorize a handler")
core.native_mob_execution_finish=function() return "unexpected" end
assert(api._native_execution_finish("v","worker",7,4,3,"wait",10)=="lost")
core={}
assert(api._native_execution_step("v","worker",7,4,10,"arrived")==nil)
assert(api._native_execution_finish("v","worker",7,4,3,"wait",10)==nil)
assert(api._native_execution_retarget("v","worker",7,4,10)==nil)
assert(api._native_execution_forget("v","worker",7,4)==nil)
print("native execution and fallback boundaries passed")
