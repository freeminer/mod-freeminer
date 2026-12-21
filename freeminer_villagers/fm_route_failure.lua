-- Persist bounded route failure counts on queued jobs for progressive retries.
return function(api, deps)
	api.record_route_failure = function(village_id, job_id)
		local village = deps.load(village_id)
		if not village or deps.expire(village_id)[job_id] then return nil end
		local index = deps.find_job_index(village.jobs, job_id)
		local job = index and village.jobs[index]
		if not job then return nil end
		local previous = job.route_failure_count
		local failures = math.min(8, math.max(0, tonumber(previous) or 0) + 1)
		job.route_failure_count = failures
		if not deps.save(village) then
			job.route_failure_count = previous
			return nil
		end
		return failures
	end
end
