-- Native gallery shift advice validates results without loading delivery workflows.
local resident = {inventory={["default:cobble"]=4},carried=""}
local worker = {village="village",resident="miner",object={
	get_pos=function() return {x=8,y=1,z=0} end,
}}
local village = {id="village",residents={miner=resident}}
local api = {
	get=function() return village end,
	gallery_plan_return_position=function() return {x=0,y=1,z=0} end,
	gallery_ore_drops={},
}
freeminer_villagers = api

local plan = {id="gallery_1",column=1,phase="lower",length=3,
	start={x=0,y=0,z=0},direction_x=1,direction_z=0,actor="alice"}
core = {
	get_node_or_nil=function(pos)
		if pos.y == 1 then
			if pos.x == 1 then return {name="default:stone"} end
			if pos.x == 2 then return {name="example:unsupported"} end
			if pos.x == 3 then return {name="default:stone"} end
		end
		return {name="air"}
	end,
}
local native_result
core.native_village_plan_mine_shift = function() return native_result end

dofile("mods/freeminer/freeminer_villagers/fm_gallery_shift.lua")

local cuts = api.gallery_shift_cut_preview(plan)
assert(cuts and #cuts == 1 and cuts[1].node == "default:stone",
	"an unsupported preview node must stop after the valid prefix")

for _, action in ipairs({"work","resupply","return","evacuate","blocked"}) do
	native_result = {action=action,admitted_cuts=1,reason="test",deficits={}}
	local decision, detail = api.evaluate_gallery_shift(village,plan,worker)
	assert(decision and decision.action == action and decision.resident_id == "miner" and
		decision.worker == worker, detail or ("valid native action rejected: " .. action))
end

native_result = true
local decision, detail = api.evaluate_gallery_shift(village,plan,worker)
assert(not decision and detail, "a boolean native result was accepted")
native_result = {action=true,admitted_cuts=1,reason="test",deficits={}}
decision, detail = api.evaluate_gallery_shift(village,plan,worker)
assert(not decision and detail == "native shift budget returned malformed advice",
	"a boolean native action was accepted")
native_result.action = "unknown"
decision, detail = api.evaluate_gallery_shift(village,plan,worker)
assert(not decision and detail == "native shift budget returned malformed advice",
	"an unknown native action was accepted")

-- Cargo resupply forwards the forced-delivery flag without loading delivery code.
local delivery_args
api.queue_delivery = function(...)
	delivery_args = {n=select("#",...),...}
	return "delivery_job"
end
assert(resident.carried == "" and resident.inventory["default:cobble"] > 0 and
	api.gallery_shift_worker_available("village",worker) == resident,
	"cargo-resupply fixture is not an available worker with deliverable inventory")
local queued = api.gallery_shift_resupply("village","miner","cargo_capacity","alice")
assert(queued == "delivery" and delivery_args and delivery_args.n == 5,
	"cargo resupply did not make the direct five-argument delivery request")
assert(delivery_args[1] == "village" and delivery_args[2] == "miner" and
	delivery_args[3] == "alice" and delivery_args[4] == nil and delivery_args[5] == true,
	"cargo resupply lost the explicit forced-delivery argument")

print("gallery shift validation, preview, and cargo resupply checks passed")
