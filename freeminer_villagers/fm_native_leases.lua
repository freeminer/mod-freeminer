-- Native process-local lease ownership with a compatibility fallback for
-- non-engine fixtures. Durable jobs and inventory remain in Lua journals.
local api = freeminer_villagers

local function available()
	return type(core.native_mob_sync_claim_leases) == "function" and
		type(core.native_mob_acquire_lease) == "function" and
		type(core.native_mob_release_lease) == "function" and
		type(core.native_mob_renew_lease) == "function"
end

local function synchronize(id, active, now)
	if not available() then return nil end
	local ok, accepted, reason = pcall(core.native_mob_sync_claim_leases, id, active, now)
	if not ok then return false, tostring(accepted) end
	if accepted ~= true then return false, reason or "invalid lease mirror" end
	return true
end

function api._native_acquire_lease(id, active, resident_id, job_id, duration,
		target, work_pos, now)
	local synced, reason = synchronize(id, active, now)
	if synced == nil then return nil end
	if not synced then return nil, reason end
	local ok, token, error = pcall(core.native_mob_acquire_lease, id, resident_id,
		job_id, duration, target, work_pos, now)
	if not ok then return nil, tostring(token) end
	if type(token) ~= "number" or token % 1 ~= 0 or token < 1 then
		return nil, error or "native lease admission failed"
	end
	return token
end

local function retire(id, active, resident_id, job_id, token, now)
	local synced = synchronize(id, active, now)
	if not synced then return nil end
	local ok, released = pcall(core.native_mob_release_lease, id, resident_id,
		job_id, token, now)
	if ok and released == true and api._native_execution_forget then
		api._native_execution_forget(id,resident_id,job_id,token)
	end
	return ok and released == true or false
end

function api._native_renew_lease(id, active, resident_id, job_id, token, duration, now)
	local synced, reason = synchronize(id, active, now)
	if synced == nil then
		local lease = active[job_id]
		lease.expires = now+duration
		return lease.expires
	end
	if not synced then return nil, reason end
	local ok, expiry, error = pcall(core.native_mob_renew_lease, id, resident_id,
		job_id, token, duration, now)
	if not ok then return nil, tostring(expiry) end
	if type(expiry) ~= "number" then return nil, error or "native lease renewal failed" end
	return expiry
end

function api._native_retire_lease(id, active, resident_id, job_id, token, now)
	return retire(id, active, resident_id, job_id, token, now)
end
