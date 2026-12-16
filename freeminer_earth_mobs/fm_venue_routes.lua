-- Bounded committed travel to mapped cafés, markets, parks, and luncheon venues.
return function(deps)
local next_workplace_leg = deps.next_workplace_leg

local function assign_venue_leg(object, route, goal, pos, route_graph, route_anchors)
	local next_leg = next_workplace_leg(pos, goal, route.home, route_graph,
		route_anchors, nil, route.failed_venue_legs)
	if not next_leg then return false end
	-- Keep venue_pos as the committed final destination. Only destination changes
	-- between legs, so meal consumption and social encounters remain local.
	core.set_native_mob_task_target(object, nil)
	if not core.set_native_mob_task_target(object, next_leg, 1.5) then return false end
	route.destination = next_leg
	return true
end

local function remember_failed_venue_leg(route, pos, expires)
	if not pos or type(pos.x) ~= "number" or type(pos.y) ~= "number" or
			type(pos.z) ~= "number" then return end
	route.failed_venue_legs = route.failed_venue_legs or {}
	route.failed_venue_legs[pos.x .. ":" .. pos.y .. ":" .. pos.z] = expires
end

local function expire_failed_venue_legs(route, now)
	for key, expires in pairs(route.failed_venue_legs or {}) do
		if expires <= now then route.failed_venue_legs[key] = nil end
	end
end

return {
	assign = assign_venue_leg,
	remember_failed = remember_failed_venue_leg,
	expire_failed = expire_failed_venue_legs,
}
end
