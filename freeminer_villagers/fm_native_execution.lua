-- Main-thread worker execution orchestration; Lua remains the game adapter.
local api = freeminer_villagers

local function available()
	return type(core.native_mob_execution_step) == "function" and
		type(core.native_mob_execution_retarget) == "function" and
		type(core.native_mob_execution_finish) == "function" and
		type(core.native_mob_execution_forget) == "function"
end

function api._native_execution_step(village, resident, job, token, now, movement)
	if not available() then return nil end
	local ok, decision, receipt, deadline = pcall(core.native_mob_execution_step,
		village, resident, job, token, now, movement)
	if not ok then return "lost" end
	if decision=="work" and type(receipt)=="number" and receipt>=1 and
			receipt%1==0 and receipt<=9007199254740991 then
		return decision,receipt,deadline
	end
	if decision=="travel" or decision=="release" or
			decision=="done" or decision=="lost" then
		return decision,0,deadline
	end
	return "lost",0,deadline
end

function api._native_execution_finish(village, resident, job, token, receipt, result, now)
	if not available() then return nil end
	local ok, decision = pcall(core.native_mob_execution_finish,village,resident,job,
		token,receipt,result,now)
	if not ok then return "lost" end
	if decision=="wait" or decision=="done" or decision=="release" or
			decision=="lost" then return decision end
	return "lost"
end

function api._native_execution_retarget(village, resident, job, token, now)
	if not available() then return nil end
	local ok, result = pcall(core.native_mob_execution_retarget,village,resident,job,token,now)
	if not ok then return false end
	-- Only successful retargets reset the native session deadline.
	return result == true
end

function api._native_execution_forget(village,resident,job,token)
	if not available() then return nil end
	local ok, result = pcall(core.native_mob_execution_forget,village,resident,job,token)
	return ok and result
end
