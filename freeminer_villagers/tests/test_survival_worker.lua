local clock = 0
local task_status = "blocked"
local action = "forage"
local reason = "test"
local decisions, movements, interrupts = 0, {}, 0
local forage_calls=0
local resident = {inventory = {}, carried = "", next_meal = 0}
local village = {residents = {r = resident}, jobs = {}}
local object = {get_guid = function() return "guid" end}
local worker = {village = "v", resident = "r", object = object,
	travel = {job = {id = 9}}}
core = {
	log = function() end,
	registered_native_mobs = {["freeminer_villagers:villager"] = {
		cold_damage_rate = 0.05, cold_below = -20,
		hot_damage_rate = 0.05, hot_above = 55,
	}},
	get_us_time = function() return clock * 1000000 end,
	get_gametime = function() return clock end,
	get_native_mob_summary = function() return {
		name = "freeminer_villagers:villager", guid = "guid", hunger = 30,
	} end,
	get_native_mob_climate = function() return 20 end,
	get_native_mob_task_status = function() return task_status end,
	native_village_survival_decision = function(_, facts)
		decisions = decisions + 1
		assert(facts.can_interrupt and not facts.transfer_pending)
		return {action = action, reason = reason}
	end,
	set_native_mob_task_target = function(_, target)
		movements[#movements + 1] = target or false
		return true
	end,
}
freeminer_villagers = {
	_load = function() return village end,
	find_survival_carried_meal = function() return nil end,
	plan_auto_forage = function() forage_calls=forage_calls+1;return 77 end,
	interrupt_worker = function(w)
		interrupts = interrupts + 1
		w.travel = nil
		core.set_native_mob_task_target(w.object, nil)
	end,
	find_village_shelter = function(_, _, _, filter)
		local stand = {x = 1, y = 2, z = 3}
		return filter and filter(stand) and {stand = stand} or nil
	end,
}
local api = freeminer_villagers
dofile("mods/freeminer/freeminer_villagers/fm_survival.lua")

assert(api.step_survival(worker))
assert(interrupts == 1 and not worker.travel and worker.survival_action == "forage")
action = "work"
assert(not api.step_survival(worker) and not worker.survival_action)

action = "seek_shelter"
assert(api.step_survival(worker))
assert(interrupts == 2 and worker.survival_action == "seek_shelter")
local target = movements[#movements]
assert(type(target) == "table" and target.x == 1 and target.y == 2)
task_status = "arrived"
clock = 3
local arrived_movements = #movements
assert(api.step_survival(worker) and #movements == arrived_movements,
	"revalidating an arrived shelter must not restart its movement")
task_status = "blocked"
action = "work"
assert(not api.step_survival(worker) and not worker.survival_action)

resident.transfer = {id = 1}
local before = decisions
assert(not api.step_survival(worker) and decisions == before,
	"ordinary transfer recovery must run before survival arbitration")
resident.transfer = nil
village.alarm = {id = 1}
assert(not api.step_survival(worker) and decisions == before,
	"alarm handling must retain defense priority")

village.alarm = nil
action = "forage"
clock = 20
assert(api.step_survival(worker) and worker.survival_action == "forage")
clock = 31
assert(not api.step_survival(worker) and not worker.survival_action,
	"unsuccessful native foraging must return control to ordinary food jobs")
assert(worker.survival_forage_retry_at == 91)
assert(forage_calls==1,"failed native forage should ask the village planner for a durable forage job")

clock = 32
action = "wait"
assert(not api.step_survival(worker) and worker.survival_action == nil,
	"forage cooldown should leave ordinary work available")
worker.travel = {job = {id = 10}}
village.alarm = {id = 2}
assert(not api.step_survival(worker))
village.alarm = nil
action = "work"
local movement_count = #movements
assert(not api.step_survival(worker) and worker.travel and #movements == movement_count,
	"controller handoff must not cancel a newly claimed job's movement")
worker.travel = nil

action, reason = "seek_shelter", "needs_air"
assert(api.step_survival(worker))
assert(#movements == movement_count + 1,
	"breath escape should be interrupted once without assigning competing movement")
assert(movements[#movements] == false and worker.survival_action == "seek_shelter")
print("survival worker checks passed")
