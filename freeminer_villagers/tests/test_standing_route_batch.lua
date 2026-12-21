local api = {}
freeminer_villagers = api
api._copy = function(value) return value end
api.is_safe_node_position = function() return true end
core = {
	registered_nodes = {
		air = {walkable=false},
	stone = {walkable=true},
	ignore = {walkable=true},
	},
	get_node_or_nil = function(pos)
		if pos.y == -2 and math.abs(pos.x) + math.abs(pos.z) == 1 then
			return {name="stone"}
		end
		if (pos.y == -1 or pos.y == 0) and math.abs(pos.x) + math.abs(pos.z) == 1 then
			return {name="air"}
		end
		return {name="ignore"}
	end,
	is_protected = function() return false end,
}
dofile("mods/freeminer/freeminer_villagers/fm_village_rules.lua")

local work = {x=0,y=0,z=0}
local candidates = assert(api.find_standing_candidates(work, "tester"))
assert(#candidates == 4)
assert(candidates[1].x == 1 and candidates[2].z == 1 and
	candidates[3].x == -1 and candidates[4].z == -1)

local feet_checks = 0
local first = assert(api.find_standing(work, "tester", nil, function()
	feet_checks = feet_checks + 1
	return true
end))
assert(first.x == 1 and feet_checks == 1)

-- An empty native scan is not proof that no local standing position exists.
-- Keep the Lua node-definition scan as a fallback for adjacent safe ground.
core.native_mob_standing_candidates = function() return {} end
local fallback = assert(api.find_standing(work, "tester"))
assert(fallback.x == 1 and fallback.y == -1,
	"empty native standing results must fall back to the adjacent Lua scan")
core.native_mob_standing_candidates = nil

local origin = {x=8,y=0,z=0}
local batch_from, batch_targets, batch_limits, batch_stop, batch_clearance
core.native_mob_has_ground_paths = function(from, targets, jump, drop, stop_after_first,
		clearance)
	batch_from, batch_targets = from, targets
	batch_limits, batch_stop = {jump, drop}, stop_after_first
	batch_clearance = clearance
	return {false, true}
end
local selected = assert(api.find_reachable_standing(origin, work, "tester", nil,
	nil, nil, 1, 2))
assert(selected.z == 1 and batch_from == origin and batch_targets[1].x == 1 and
	batch_targets[2].z == 1 and batch_limits[1] == 1 and batch_limits[2] == 2 and
	batch_stop and batch_clearance == 2)

local many_candidates = {}
for index = 1, 20 do many_candidates[index] = {x=index,y=0,z=0} end
local chunk_calls = 0
core.native_mob_has_ground_paths = function(_, targets)
	chunk_calls = chunk_calls + 1
	assert(#targets == (chunk_calls == 1 and 16 or 4))
	if chunk_calls == 1 then
		local misses = {}
		for index = 1, #targets do misses[index] = false end
		return misses
	end
	return {false, true}
end
selected = assert(api.find_reachable_candidate(origin, many_candidates, 1, 1))
assert(selected.x == 18 and chunk_calls == 2)

local goal = {x=30,y=0,z=0}
local origins = {{x=1,y=0,z=0}, {x=2,y=0,z=0}}
core.native_mob_has_ground_paths_to = function(starts, target, jump, drop,
		stop_after_first, clearance)
	assert(#starts == 2 and starts[1] == origins[1] and starts[2] == origins[2] and
		target == goal and jump == 2 and drop == 1 and
		stop_after_first and clearance == 2)
	return {false, true}
end
selected = assert(api.find_reachable_origin(origins, goal, 2, 1))
assert(selected == origins[2])

local path_calls = 0
core.native_mob_has_ground_path = function(_, target, _, _, clearance)
	path_calls = path_calls + 1
	assert(clearance == 2)
	return target.z == -1
end
core.native_mob_has_ground_paths = nil
selected = assert(api.find_reachable_standing(origin, work, "tester"))
assert(selected.z == -1 and path_calls == 4)

core.native_mob_has_ground_paths = function() return {"malformed"} end
path_calls = 0
selected = assert(api.find_reachable_standing(origin, work, "tester"))
assert(selected.z == -1 and path_calls == 4)

core.native_mob_has_ground_paths_to = function() return {"malformed"} end
path_calls = 0
core.native_mob_has_ground_path = function(start, target, _, _, clearance)
	path_calls = path_calls + 1
	assert(clearance == 2)
	return start == origins[2] and target == goal
end
selected = assert(api.find_reachable_origin(origins, goal, 2, 1))
assert(selected == origins[2] and path_calls == 2)

core.native_mob_has_ground_path = nil
assert(not api.find_reachable_standing(origin, work, "tester"))

print("standing candidate order, early stop, route batch and fallbacks passed")
