-- Candidate-gate tracing. Enablement, validation, normalization and logging
-- live in the native trace controller; this file only binds it for the module.
return function(api)
	local trace = api.native_mob_spawn_trace and api.native_mob_spawn_trace()
	if type(trace) == "table" and type(trace.enabled) == "function" and
			type(trace.emit) == "function" then
		return trace
	end
	return {
		enabled = function() return false end,
		emit = function() return false end,
	}
end
