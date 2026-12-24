-- Loaded-support and local drainage checks for bounded grade edits. The native
-- controller owns node, liquid, protection, planned-fill, and neighbor checks.
local api = freeminer_villagers

function api.inspect_grade_change(pos, actor, mode, planned_support)
	assert(type(core.native_village_inspect_grade_change) == "function",
		"native grade safety API is unavailable")
	return core.native_village_inspect_grade_change(pos, actor, mode,
		planned_support)
end
