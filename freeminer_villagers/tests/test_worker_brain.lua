local now, claims, decisions = 100, 0, 0
local selected = "rest"
local cargo_count, fail_decision = 0, false
local brain_check_after, brain_rest_until = 0, 0
local resident = {carried = ""}
local village = {residents = {r = resident}, jobs = {{id = 1, kind = "gather"}}}
core = {
	get_us_time = function() return now * 1000000 end,
	get_native_mob_task_status = function() return "idle" end,
	native_village_brain_mandatory = function(transfer, carried, cargo)
		return transfer or carried or cargo and 1 or 0
	end,
	native_village_brain_decide = function(_, count, _, mandatory)
		assert(count == 1)
		if mandatory > 0 then return "work", "work", nil, true end
		if now < brain_rest_until then return "rest", "rest", nil, false end
		if now < brain_check_after then return "work" end
		brain_check_after = now + 30
		decisions = decisions + 1
		if fail_decision then error("model unavailable") end
		if selected == "rest" then brain_rest_until = now + 5 end
		return selected, "rest", nil, selected ~= "rest"
	end,
	log = function() end,
}
local api = {
	get = function() return village end,
	resident_inventory_size = 8,
	resident_inventory_pending_delivery_count = function() return cargo_count end,
	start_travel = function() claims = claims + 1; return nil, "no available job" end,
}
local step = dofile("mods/freeminer/freeminer_villagers/fm_worker_step.lua")({
	api = api, village_brain = {villager = {}},
	retry_key = function() return "key" end,
	job_handlers = {}, copy = function(value) return value end,
	position = function(value) return value end, same_position = function() return false end,
	queue_path_hole_repair = function() end, postpone = function() end,
	record_postponed_failure = function() end,
})
local worker = {village = "v", resident = "r", object = {}}
step(worker, now)
assert(decisions == 1 and claims == 0)
now = 104
step(worker, now)
assert(decisions == 1 and claims == 0)
now = 105
step(worker, now)
assert(decisions == 1 and claims == 1)
now = 130
step(worker, now)
assert(decisions == 2 and claims == 1)
resident.transfer = {kind = "pending"}
now = 131
step(worker, now)
assert(decisions == 2 and claims == 2)
resident.transfer = nil
now = 160
selected = "work" -- Shadow mode reports rest but commits the rule choice.
step(worker, now)
assert(decisions == 3 and claims == 3)
now = 190
fail_decision = true
step(worker, now)
assert(decisions == 4 and claims == 4, "model failure must fall back to work")
now = 220
fail_decision = false
cargo_count = 1
step(worker, now)
assert(decisions == 4 and claims == 5, "cargo must bypass optional rest")
print("worker brain activity checks passed")
