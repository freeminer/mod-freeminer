-- Estimate an ambient target from mapped route space, not world coordinates.
-- The configured maximum remains a hard cap; existing residents are not retired
-- when the estimate falls. Native admission still decides each insertion.
return function(deps)
local bounded_count_setting = deps.bounded_count_setting
local schedule_state = deps.schedule_state

return function(center, anchors)
	local maximum = bounded_count_setting("fm_earth_mob_max_pedestrians", 12, 64)
	if maximum == 0 or type(anchors) ~= "table" or #anchors == 0 then return 0 end
	local ways, count = {}, math.min(#anchors, 128)
	for index = 1, count do
		local entry = anchors[index]
		local anchor = entry and entry.anchor
		local route_id = anchor and anchor.route_id
		if type(route_id) == "string" and route_id ~= "" then ways[route_id] = true end
	end
	local independent_ways = 0
	for _ in pairs(ways) do independent_ways = independent_ways + 1 end
	local target = math.min(maximum, math.ceil(count / 4))
	if count < 16 or independent_ways <= 2 then target = math.min(target, 4) end
	local schedule = schedule_state(center)
	if schedule == "home" then
		target = math.max(1, math.ceil(target / 2))
	elseif schedule == "weekend" then
		target = math.max(1, math.ceil(target * 0.75))
	end
	return target
end
end
