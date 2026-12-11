-- Small, server-approved public destinations for directions and escorts.
-- Their standing positions are live observations, never player-supplied points.
local api = freeminer_villagers
local MAX_FIELD_DESTINATIONS = 2
local MAX_SQUARE_DESTINATIONS = 2

local function waypoint(village, id, label, point)
	local actor = village.setup_actor or ""
	local standing = api.find_standing(point, actor)
	if not standing or not api.is_safe_node_position(standing) or
			not api.inside_village(village, standing) or
			core.is_protected(standing, actor) or core.is_protected(standing, "") then
		return nil
	end
	return {id=id,label=label,waypoint=standing}
end

function api.get_village_destinations(village)
	if type(village) ~= "table" or not api.find_standing then return {} end
	local result = {}
	local stockpile = waypoint(village, "stockpile", "village stockpile", village.stockpile)
	if stockpile then result[#result + 1] = stockpile end
	if village.entrance then
		local entrance = waypoint(village, "entrance", "village entrance", village.entrance)
		if entrance then result[#result + 1] = entrance end
	end
	local fields = {}
	for _, area in ipairs(village.resource_areas or {}) do
		if area.kind == "field" and area.actor == village.setup_actor and area.min and area.max then
			fields[#fields + 1] = area
		end
	end
	table.sort(fields, function(a, b) return a.id < b.id end)
	for index = 1, math.min(MAX_FIELD_DESTINATIONS,#fields) do
		local area = fields[index]
		local middle_z = math.floor((area.min.z + area.max.z) / 2)
		local field = waypoint(village, "field_" .. area.id, "field " .. area.id,
			{x=area.min.x-1,y=area.min.y+1,z=middle_z})
		if field then result[#result + 1] = field end
	end
	local squares = {}
	for _, area in ipairs(village.resource_areas or {}) do
		if area.kind == "square" and area.actor == village.setup_actor and
				area.min and area.max then
			squares[#squares + 1] = area
		end
	end
	table.sort(squares, function(a, b) return a.id < b.id end)
	for index = 1, math.min(MAX_SQUARE_DESTINATIONS, #squares) do
		local area = squares[index]
		local square = waypoint(village, "square_" .. area.id, "square " .. area.id,
			{x=math.floor((area.min.x + area.max.x) / 2),y=area.min.y,
				z=math.floor((area.min.z + area.max.z) / 2)})
		if square then result[#result + 1] = square end
	end
	return result
end

function api.get_village_destination(village, id)
	if type(id) ~= "string" or #id > 96 or not id:match("^[%w_-]+$") then return nil end
	for _, destination in ipairs(api.get_village_destinations(village)) do
		if destination.id == id then return destination end
	end
	return nil
end
