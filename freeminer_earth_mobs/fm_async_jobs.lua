-- Read-only ranking jobs shared by the server and isolated async Lua states.
freeminer_earth_mobs_async = {}

function freeminer_earth_mobs_async.finite_number(value)
	return type(value) == "number" and value == value and
		value ~= math.huge and value ~= -math.huge
end

function freeminer_earth_mobs_async.rank_route_anchors(snapshot)
	if type(snapshot) ~= "table" or type(snapshot.origin) ~= "table" or
		type(snapshot.candidates) ~= "table" or #snapshot.candidates > 128 then
		return {}
	end
	local origin = snapshot.origin
	if not freeminer_earth_mobs_async.finite_number(origin.x) or
		not freeminer_earth_mobs_async.finite_number(origin.y) or
		not freeminer_earth_mobs_async.finite_number(origin.z) then
		return {}
	end
	local ranked = {}
	for index, candidate in ipairs(snapshot.candidates) do
		local pos = type(candidate) == "table" and candidate.pos
		if type(pos) == "table" and
			freeminer_earth_mobs_async.finite_number(pos.x) and
			freeminer_earth_mobs_async.finite_number(pos.y) and
			freeminer_earth_mobs_async.finite_number(pos.z) then
			local dx, dy, dz = pos.x-origin.x, pos.y-origin.y, pos.z-origin.z
			ranked[#ranked + 1] = {index=index, distance2=dx*dx+dy*dy+dz*dz}
		end
	end
	table.sort(ranked, function(a, b)
		if a.distance2 ~= b.distance2 then return a.distance2 < b.distance2 end
		return a.index < b.index
	end)
	local result = {}
	for _, entry in ipairs(ranked) do
		result[#result + 1] = entry.index
	end
	return result
end
