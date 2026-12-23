-- Persist bounded route failure counts on queued jobs for progressive retries.
return function(api, deps)
	api.record_route_failure = function(village_id, job_id)
		local village = deps.load(village_id)
		if not village or deps.expire(village_id)[job_id] then return nil end
		local index, previous, failures =
			core.native_village_record_route_failure(village.jobs, job_id)
		if not index then return nil end
		if not deps.save(village) then
			village.jobs[index].route_failure_count = previous
			return nil
		end
		return failures
	end
end
