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

-- Native shift budgets pin the admitted gather to the evaluated resident.
dofile("mods/freeminer/freeminer_villagers/fm_gallery_shift.lua")
local worker = api._active_workers[1]
worker.resident = "miner_1"
village.residents = {miner_1 = {inventory = {}}}
api._load = function() return village end
api._save = function() return true end
core.native_village_plan_mine_shift = function() return true end
local assigned, outcome = nil, "work"
local evaluations = 0
api.evaluate_gallery_shift = function(_, _, selected_worker)
	evaluations = evaluations + 1
	return {action=outcome,resident_id=selected_worker.resident,reason="tool_durability"}
end
api.queue_gather = function(_, _, _, _, _, _, _, _, _, resident)
	assigned = resident
	return "job_shift"
end
assert(api.plan_gallery_mining_step("village",village) == "job_shift" and
	assigned == "miner_1", "native gallery cut lost its evaluated resident")

village.residents.miner_1.carried = "default:cobble 1"
local before_exclusion = evaluations
assert(not api.plan_gallery_mining_step("village",village) and
	evaluations == before_exclusion,
	"pending carried cargo must be excluded from provisioning")
village.residents.miner_1.carried = ""

outcome = "resupply"
local supplied_village
api.plan_mining_supplies = function(id) supplied_village=id;return "supply-job" end
assert(not api.plan_gallery_mining_step("village",village) and
	supplied_village == "village", "entry-side durability deficit did not resupply")

outcome = "return"
local result, reason = api.plan_gallery_mining_step("village",village)
assert(not result and reason:match("returning for supplies"))
assert(worker.gallery_retreat and village.residents.miner_1.gallery_retreat,
	"idle underground return was not persisted before movement")
assert(not worker.travel and village.residents.miner_1.gallery_retreat.plan.id == plan.id)

-- Durable retreats hold the resident even if the transient worker marker is absent.
worker.gallery_retreat = nil
local durable_retreat = {plan_id=plan.id,target={x=0,y=1,z=0}}
village.residents.miner_1.gallery_retreat = durable_retreat
assigned = nil
local before_durable_exclusion = evaluations
assert(not api.plan_gallery_mining_step("village",village) and
	evaluations == before_durable_exclusion and assigned == nil,
	"a durable gallery retreat must not be assigned another gallery cut")
assert(village.residents.miner_1.gallery_retreat == durable_retreat and
	not worker.gallery_retreat, "a durable gallery retreat was reset during assignment")
village.residents.miner_1.gallery_retreat = nil

-- A supply return is independent of another resident's admissible gather work.
local second_worker = {village="village",resident="miner_2",object={
	get_pos=function() return {x=9,y=1,z=0} end,
}}
village.residents.miner_2 = {inventory={}}
api._active_workers = {worker,second_worker}
core.native_mob_has_ground_paths = function(_, targets)
	local routes = {}
	for index=1,#targets do routes[index]=true end
	return routes
end
local native_route_probe_sizes = {}
core.native_mob_has_ground_paths_to = function(starts)
	native_route_probe_sizes[#native_route_probe_sizes+1] = #starts
	local routes = {}
	for index=1,#starts do routes[index]=true end
	return routes
end
api.evaluate_gallery_shift = function(_, _, selected_worker)
	evaluations = evaluations + 1
	return {action=selected_worker.resident == "miner_1" and "return" or "work",
		resident_id=selected_worker.resident,reason="supplies"}
end
assigned = nil
local mixed_result, mixed_reason = api.plan_gallery_mining_step("village",village)
assert(mixed_result == "job_shift" and assigned == "miner_2" and not mixed_reason,
	"another resident's work displaced the supply return or was not queued")
assert(worker.gallery_retreat and village.residents.miner_1.gallery_retreat and
	not second_worker.gallery_retreat and
	not village.residents.miner_2.gallery_retreat,
	"the first resident's retreat was not persisted beside the second resident's work")

-- Failure to persist/initiate the transition must also suppress another one's work.
worker.gallery_retreat = nil
village.residents.miner_1.gallery_retreat = nil
assigned = nil
api._save = function() return false end
local failed_retreat, failed_retreat_reason = api.plan_gallery_mining_step("village",village)
assert(not failed_retreat and failed_retreat_reason:match("requires reconciliation") and
	assigned == nil and not worker.gallery_retreat and
	not village.residents.miner_1.gallery_retreat,
	"a failed supply return must suppress gathering and durable state")
api._save = function() return true end

-- An evaluation failure is returned only after an earlier return is persisted.
api.evaluate_gallery_shift = function(_, _, selected_worker)
	if selected_worker.resident == "miner_1" then
		return {action="return",resident_id="miner_1",reason="supplies"}
	end
	return nil,"snapshot unavailable"
end
assigned = nil
local error_result, error_reason = api.plan_gallery_mining_step("village",village)
assert(not error_result and error_reason:match("provisioning unavailable: snapshot unavailable") and
	assigned == nil and worker.gallery_retreat and
	village.residents.miner_1.gallery_retreat,
	"an evaluation error discarded a pending supply return")

-- Busy miners neither consume the native cap nor hide the seventeenth idle miner.
api._active_workers = {}
village.residents = {}
for index=1,17 do
	local resident_id = "miner_" .. index
	village.residents[resident_id] = {inventory={}}
	api._active_workers[index] = {village="village",resident=resident_id,object={
		get_pos=function() return {x=8+index,y=1,z=0} end,
	}}
end
api.is_resident_busy = function(_, resident_id) return resident_id ~= "miner_17" end
local evaluated_residents = {}
api.evaluate_gallery_shift = function(_, _, selected_worker)
	evaluated_residents[#evaluated_residents+1] = selected_worker.resident
	return {action="work",resident_id=selected_worker.resident,reason="ready"}
end
assigned = nil
native_route_probe_sizes = {}
local seventeenth_result = api.plan_gallery_mining_step("village",village)
assert(seventeenth_result == "job_shift" and assigned == "miner_17" and
	#evaluated_residents == 1 and evaluated_residents[1] == "miner_17",
	"sixteen busy miners hid the seventeenth available native worker")
assert(#native_route_probe_sizes == 2 and native_route_probe_sizes[1] == 1 and
	native_route_probe_sizes[2] == 1, "busy miners entered the native route probe")

-- With everyone available, the original route-probe cap remains sixteen.
api.is_resident_busy = nil
evaluated_residents = {}
assigned = nil
native_route_probe_sizes = {}
assert(api.plan_gallery_mining_step("village",village) == "job_shift" and
	assigned == "miner_1" and #evaluated_residents == 16 and
	evaluated_residents[16] == "miner_16",
	"the capable-worker route probe no longer stops at sixteen")
assert(#native_route_probe_sizes == 2 and native_route_probe_sizes[1] == 16 and
	native_route_probe_sizes[2] == 16, "the native route batch cap changed")

local preview_plan = {column=1,phase="upper",length=2,start={x=0,y=0,z=0},
	direction_x=1,direction_z=0}
local preview = api.gallery_shift_cut_preview(preview_plan)
assert(preview and #preview == 1 and preview[1].node == "default:stone",
	"an air current face and the next column should not add phantom cuts")
print("gallery mining shared-origin route batching and fallbacks passed")
