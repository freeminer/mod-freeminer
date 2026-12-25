-- Persist bounded route failure counts on queued jobs for progressive retries.
return function(api, deps)
	api.record_route_failure = function(village_id, job_id)
		if deps.expire(village_id)[job_id] then return nil end
		return core.native_village_store_record_route_failure(village_id, job_id)
	end
end
