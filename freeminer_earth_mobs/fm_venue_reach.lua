-- Bounded venue discovery across directly connected route districts.
return function(deps)
	local function component_for(route)
		return deps.route_component_for(route.home,
			route.home_route_id or route.route_id)
	end

	local function native_filter(found, kind, center, radius, component, check_open,
			day, timeofday)
		if type(core.native_earth_mob_venue_filter) ~= "function" then return nil end
		local ok, indexes = pcall(core.native_earth_mob_venue_filter, found, kind,
			center, radius, component, check_open, day or 0, timeofday or 0,
			deps.weekday_origin and deps.weekday_origin() or 0)
		if not ok or type(indexes) ~= "table" then return nil end
		local result, seen = {}, {}
		for _, index in ipairs(indexes) do
			if type(index) ~= "number" or index % 1 ~= 0 or index < 1 or
					index > #found or seen[index] then return nil end
			seen[index] = true
			result[#result + 1] = found[index]
		end
		return result
	end

	local function entries(route, kind, radius, limit, batch_limit, check_open,
			day, timeofday)
		local found = deps.nearby_anchors(route.home, kind, radius,
			limit or 32, batch_limit or 16)
		local component = component_for(route)
		local native = native_filter(found, kind, route.home, radius, component,
			check_open, day, timeofday)
		if native then return native end
		if type(component) ~= "table" then return found end
		local result = {}
		for _, entry in ipairs(found) do
			if deps.anchor_in_route_component(entry.anchor, component) and
					(not check_open or deps.venue_is_open(entry.anchor,
						day or 0, timeofday or 0)) then
				result[#result + 1] = entry
			end
		end
		return result
	end

	local function parks(route, day, timeofday, radius, limit, batch_limit)
		return entries(route, 3, radius, limit, batch_limit, true, day, timeofday)
	end

	return {entries=entries, parks=parks}
end
