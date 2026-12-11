local route_graph = dofile(
	"mods/freeminer/freeminer_earth_mobs/fm_route_graph.lua")
local function source_key(anchor)
	return table.concat({anchor.kind, anchor.source_type, anchor.source_id}, ":")
end
local function street(source_id, routes)
	return {kind=1, source_type="n", source_id=tostring(source_id),
		pos={x=source_id, y=0, z=0}, connected_routes=routes}
end

local home_anchor = street(1, {"10", "11"})
local district_anchor = street(2, {"11", "12"})
local distant_anchor = street(3, {"12", "13"})
local unrelated_anchor = street(4, {"99"})
local local_entries = {{anchor=home_anchor, key=source_key(home_anchor)}}
local batches = {far={district_anchor, distant_anchor, unrelated_anchor}}
local counts = {
	[source_key(home_anchor)]=1,
	[source_key(district_anchor)]=1,
	[source_key(distant_anchor)]=1,
	[source_key(unrelated_anchor)]=1,
}
local collected = route_graph.collect_cached(local_entries, batches, counts,
	source_key, 16)
assert(#collected == 4)
local component = assert(route_graph.compute(collected, "10"))
assert(component["10"] and component["11"] and component["12"] and component["13"])
assert(not component["99"], "disconnected route must stay outside the component")

local fanout = {}
for index = 1, 50 do
	fanout[#fanout + 1] = tostring(1000 + index)
end
local fanout_entries = {{anchor=street(100, fanout), key="fanout"}}
local fanout_component = assert(route_graph.compute(fanout_entries, fanout[1], 256))
assert(fanout_component[fanout[50]],
	"all routes on a shared junction should be reachable within the graph cap")

local oversized = {}
for index = 1, 200 do
	oversized[#oversized + 1] = "oversized_" .. index
end
local bounded_component = assert(route_graph.compute(
	{{anchor=street(101, oversized), key="oversized"}}, oversized[1], 256))
local bounded_count = 0
for _ in pairs(bounded_component) do bounded_count = bounded_count + 1 end
assert(bounded_count <= 64,
	"modded junctions must not exceed the per-anchor route input bound")

local capped = route_graph.collect_cached(local_entries, batches, counts,
	source_key, 2)
assert(#capped == 2 and capped[1].key == source_key(home_anchor))
local limited = route_graph.compute(collected, "10", 3)
local route_count = 0
for _ in pairs(limited) do route_count = route_count + 1 end
assert(route_count == 3 and limited["13"] ~= true)

counts[source_key(distant_anchor)] = 2
local unique_only = route_graph.collect_cached(local_entries, batches, counts,
	source_key, 16)
assert(#unique_only == 3, "ambiguous cached source anchors must be skipped")

local storage = {
	get_string = function() return "" end,
	set_string = function() end,
}
core = {
	get_modpath = function() return "mods/freeminer/freeminer_earth_mobs" end,
	register_on_player_receive_fields = function() end,
	register_chatcommand = function() end,
}
local function default_setting(_, default) return default end
local function position_key(pos)
	return pos.x .. ":" .. pos.y .. ":" .. pos.z
end
local local_candidates = {}
local citizen_routes = dofile(
	"mods/freeminer/freeminer_earth_mobs/fm_citizen_routes.lua")({
	MAX_ROUTE_RANK_PENDING = 32,
	ROUTE_GRAPH_BATCH_LIMIT = 64,
	ROUTE_GRAPH_LOCAL_ANCHOR_LIMIT = 512,
	ROUTE_GRAPH_RADIUS = 256,
	batches = {},
	bounded_integer_setting = default_setting,
	cache_identity = "test",
	clear_storage = function() return true end,
	earth_async_jobs_enabled = false,
	local_calendar = function() return 0, 0.5 end,
	native_mob_route_costs = function(_, targets)
		local costs = {}
		for index = 1, #targets do costs[index] = 2 end
		return costs
	end,
	nearby_anchors = function() return {} end,
	nearby_parks = function() return {} end,
	nearby_persistent_batches = function() end,
	nearby_street_anchors = function() return local_candidates end,
	next_route_rank = 0,
	position_key = position_key,
	read_spawn_record = function() return "" end,
	route_actors = {},
	route_graph = route_graph,
	route_graph_anchor_limit = function() return 2048 end,
	route_graph_cache = {},
	route_graph_persistent_batch_limit = function() return 128 end,
	route_graph_persistent_radius = function() return 1024 end,
	route_graph_route_limit = function() return 1024 end,
	route_rank_cache = {},
	route_rank_pending = {},
	same_pos = function(a, b)
		return a and b and a.x == b.x and a.y == b.y and a.z == b.z
	end,
	schedule_state = function() return "day", 9 end,
	source_counts = {},
	source_key = source_key,
	storage = storage,
	work_start_time = function() return 0.333 end,
	write_spawn_record = function() return true end,
	write_storage = function() return true end,
	find_indoor_rest_target = function() return nil end,
})
freeminer_earth_mobs = {check_site = function() return true end}

local origin = {x=0, y=0, z=0}
local destination = {x=36, y=0, z=0}
local function linked_street(id, routes)
	return {anchor={kind=1, source_type="n", source_id=tostring(id),
		pos={x=id*4, y=0, z=0}, route_id=routes[1], connected_routes=routes},
		key="1:n:" .. id}
end
local progress = linked_street(2, {"10"})
local_candidates = {progress}
local next_leg = assert(citizen_routes.next_workplace_leg(
	origin, destination, origin, {["10"]=true}, nil, nil))
assert(next_leg.x == progress.anchor.pos.x,
	"geometric fallback must advance toward a distant workplace")

local junction = linked_street(2, {"10", "11"})
local goal = linked_street(9, {"12"})
local_candidates = {junction}
local graph_entries = {progress, junction, goal}
next_leg = assert(citizen_routes.next_workplace_leg(origin, destination, origin,
	{["10"]=true, ["11"]=true, ["12"]=true}, graph_entries, {"12"}))
assert(next_leg.x == junction.anchor.pos.x,
	"route-hop fallback must advance through a connected junction")

print("Earth cached cross-district route graph and workplace-leg checks passed")
