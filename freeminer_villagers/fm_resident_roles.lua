-- Choose a resident preference from current work, with staffing quotas as fallback.
local api = freeminer_villagers

function api.select_resident_role(village, next_population, food)
	assert(type(core.native_village_select_resident_role) == "function",
		"native resident role API is unavailable")
	return core.native_village_select_resident_role(village, next_population, food)
end
