-- Gallery miner route checks reuse one terrain snapshot for shared origins.
local function copy(value)
	if type(value) ~= "table" then return value end
	local result = {}
	for key, entry in pairs(value) do result[key] = copy(entry) end
	return result
end

local area = {id = "stone", kind = "stone", actor = "alice"}
local plan = {id = "gallery_1", area_id = "stone", actor = "alice",
	start = {x = 0, y = 0, z = 0}, direction_x = 1, direction_z = 0,
	length = 3, column = 2, phase = "lower"}
local village = {id = "village", quarry_gallery = plan, jobs = {}}
local single_calls, batch_calls, batch_to_calls, queued = {}, {}, {}, false
local api = {
	_active_workers = {{village = "village", object = {
		get_pos = function() return {x = 8, y = 1, z = 0} end,
	}}},
	get = function() return village end,
	area_for = function(_, id) return id == area.id and area or nil end,
	can_worker_gather = function() return true end,
	is_safe_node_position = function() return true end,
	inspect_resource_site = function() return {} end,
	get_stock_shortages = function()
		return {{name = "default:cobble", pending_transfers = 0}}
	end,
	unmet_stock_count = function() return 1 end,
	queue_gather = function()
		queued = true
		return "job_1"
	end,
	_copy = copy,
}
freeminer_villagers = api
core = {
	registered_nodes = {air = {walkable = false}, ["default:stone"] = {walkable = true}},
	settings = {get = function() return "8" end},
	registered_native_mob_spawns = {},
	get_node_light = function() return 15 end,
	get_node_or_nil = function(pos)
		return pos.x == 2 and pos.y == 1 and pos.z == 0 and
			{name = "default:stone"} or {name = "air"}
	end,
	get_item_group = function() return 0 end,
	is_protected = function() return false end,
	native_mob_has_ground_path = function(from, to)
		single_calls[#single_calls + 1] = {from = copy(from), to = copy(to)}
		return true
	end,
	native_mob_has_ground_paths = function(from, targets)
		batch_calls[#batch_calls + 1] = {from = copy(from), targets = copy(targets)}
		local routes = {}
		for index = 1, #targets do routes[index] = true end
		return routes
	end,
	native_mob_has_ground_paths_to = function(starts, target)
		batch_to_calls[#batch_to_calls + 1] = {starts = copy(starts), target = copy(target)}
		return {true}
	end,
	register_chatcommand = function() end,
	log = function() end,
}

dofile("mods/freeminer/freeminer_villagers/fm_gallery_mining.lua")
local result = api.plan_gallery_mining_step("village", village)
assert(result == "job_1" and queued)
assert(#batch_calls == 1 and #batch_calls[1].targets == 1)
assert(batch_calls[1].from.x == 0 and batch_calls[1].targets[1].x == 8)
assert(#batch_to_calls == 2 and #batch_to_calls[1].starts == 1 and
	batch_to_calls[1].target.x == 0 and batch_to_calls[2].target.x == 1)
assert(#single_calls == 2 and single_calls[1].from.x == 0 and
	single_calls[1].to.x == 1 and single_calls[2].from.x == 1 and
	single_calls[2].to.x == 0,
	"admission must retain only the ordered entrance and reverse route checks")

core.native_mob_has_ground_paths = nil
core.native_mob_has_ground_paths_to = nil
single_calls, queued = {}, false
result = api.plan_gallery_mining_step("village", village)
assert(result == "job_1" and queued and #single_calls == 5,
	"missing batch API must retain single-target path behavior")
assert(single_calls[3].from.x == 8 and single_calls[3].to.x == 0 and
	single_calls[4].from.x == 0 and single_calls[4].to.x == 8 and
	single_calls[5].from.x == 8 and single_calls[5].to.x == 1,
	"single-query fallback must retain route check order")

core.native_mob_has_ground_paths = function(from, targets)
	batch_calls[#batch_calls + 1] = {from = copy(from), targets = copy(targets)}
	return {true}
end
core.native_mob_has_ground_paths_to = function(starts, target)
	batch_to_calls[#batch_to_calls + 1] = {starts = copy(starts), target = copy(target)}
	return {}
end
single_calls, batch_calls, queued = {}, {}, false
result = api.plan_gallery_mining_step("village", village)
assert(result == "job_1" and queued and #batch_calls == 1 and #single_calls == 5,
	"malformed batch results must fall back to single-target checks")

print("gallery mining shared-origin route batching and fallbacks passed")
