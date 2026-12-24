-- Terrestrial anchors only identify the shore. Fish admission rechecks the
-- complete underwater position and its depth before native insertion.
return function(core)
local function check_site(species, position)
	assert(type(core.native_earth_mob_aquatic_site) == "function",
		"native aquatic site API is unavailable")
	return core.native_earth_mob_aquatic_site(species, position)
end

local function habitat_reason(species, position)
	local clear, reason = check_site(species, position)
	if not clear then return reason end
	local maximum = species == "freeminer:reed_fish" and 5 or 8
	if type(core.native_mob_spawn_water_depth) ~= "function" then
		return "water_depth_probe_unavailable"
	end
	local cache = {}
	local ok, suitable = pcall(core.native_mob_spawn_water_depth,
		position, 1, maximum, cache)
	if not ok or type(suitable) ~= "boolean" then return "water_depth_probe_unavailable" end
	if not suitable then return "unsuitable_water_depth_or_floor" end
	return nil
end

return {habitat_reason = habitat_reason, check_site = check_site}
end
