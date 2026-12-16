local maximum = 12
local schedule = "day"
local observed_center
local center = {x=20000, y=70, z=-5000}
local budget = dofile(
	"mods/freeminer/freeminer_earth_mobs/fm_population_budget.lua")({
	bounded_count_setting = function() return maximum end,
	schedule_state = function(position)
		observed_center = position
		return schedule
	end,
})

local function anchors(count, ways)
	local result = {}
	for index = 1, count do
		local route_id = ways and tostring((index-1) % ways + 1) or nil
		result[index] = {
			key="1:n:" .. index,
			anchor={kind=1, route_id=route_id, pos={x=index,y=0,z=0}},
		}
	end
	return result
end
assert(budget(center, {}) == 0)
assert(budget(center, anchors(4, 1)) == 1,
	"one mapped approach group should not create a crowd")
assert(observed_center == center)
assert(budget(center, anchors(8, 1)) == 2)
assert(budget(center, anchors(16, 1)) == 4,
	"a small route network should stay within the village target")
assert(budget(center, anchors(64, 1)) == 4,
	"repeated samples on one long way must not imply a city crowd")
assert(budget(center, anchors(64, 16)) == 12,
	"a dense street network should reach the ambient city cap")
assert(budget(center, anchors(256, 64)) == 12,
	"the budget must remain bounded beyond 128 anchors")

schedule = "weekend"
assert(budget(center, anchors(64, 16)) == 9)
schedule = "home"
assert(budget(center, anchors(64, 16)) == 6)
assert(budget(center, anchors(4, 1)) == 1,
	"night reductions must leave an existing anchor eligible")
schedule = "day"
maximum = 7
assert(budget(center, anchors(64, 16)) == 7,
	"the administrator cap is authoritative in dense districts")
maximum = 0
assert(budget(center, anchors(64, 16)) == 0)

print("Earth density- and schedule-aware citizen budget checks passed")
