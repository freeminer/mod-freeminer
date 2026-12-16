if core.settings:get_bool("fm_village_survivor_probe", false) then
	dofile(core.get_modpath("village_probe") .. "/fm_survivor.lua")
	return
end
if core.settings:get_bool("fm_village_retry_probe", false) then
	dofile(core.get_modpath("village_probe") .. "/fm_retry.lua")
	return
end
if core.settings:get_bool("fm_village_forage_probe", false) then
	dofile(core.get_modpath("village_probe") .. "/fm_forage.lua")
	return
end
if core.settings:get_bool("fm_village_bootstrap_inspect", false) then
	dofile(core.get_modpath("village_probe") .. "/bootstrap_inspect.lua")
	return
end
if core.settings:get_bool("fm_village_bootstrap_probe", false) then
	dofile(core.get_modpath("village_probe") .. "/bootstrap.lua")
	return
end
local cooking_mode = core.settings:get("fm_village_cooking_mode")
if cooking_mode == "live" or cooking_mode == "once" or cooking_mode == "restart" then
	dofile(core.get_modpath("village_probe") .. "/cooking.lua")
	return
end
local growth_mode = core.settings:get("fm_village_growth_mode")
if growth_mode == "once" or growth_mode == "restart" or growth_mode == "client" or
		growth_mode == "sapling" or growth_mode == "replay" then
	dofile(core.get_modpath("village_probe") .. "/growth.lua")
	return
end

core.register_on_mods_loaded(function()
 local api = freeminer_villagers
 assert(core.registered_native_mobs["freeminer_villagers:villager"])
 assert(core.registered_nodes["freeminer_villagers:stockpile"])
 local sheep = assert(core.registered_native_mobs["freeminer:sheep"])
 local sheep_rule = assert(core.registered_native_mob_spawns["freeminer:sheep"])
 assert(sheep.spawn_max_population == sheep_rule.max_population and
  sheep.spawn_max_per_block == sheep_rule.max_per_block and sheep.spawn_max_per_block == 3)
 local expected_rat_mode = core.settings:get("fm_probe_rat_brain_mode")
 if expected_rat_mode then
  assert(core.registered_native_mobs["freeminer:rat"].brain_mode == expected_rat_mode)
  assert(core.registered_native_mobs["freeminer:cave_rat"].brain_mode == "rules")
 end
 local planks = assert(api.find_processing_recipe("default:tree", "default:wood", 1))
 assert(ItemStack(planks.output):get_name() == "default:wood" and ItemStack(planks.output):get_count() > 0)
 local flour = assert(api.find_processing_recipe("farming:wheat", "farming:flour", 4))
 assert(ItemStack(flour.output):get_name() == "farming:flour")
 local old_get, old_furnace, old_stock, old_locks = api.get, api.get_default_furnace,
  api.get_stockpile, api.get_stockpile_slot_locks
 api.get = function() return {} end
 api.get_default_furnace = function() return {actor="", pos={x=0,y=0,z=0}} end
 local old_meta = core.get_meta
 core.get_meta = function() return {get_inventory=function() return {is_empty=function() return true end} end} end
 api.get_stockpile = function() return {"farming:flour", "default:tree"} end
 api.get_stockpile_slot_locks = function() return {} end
 local cooking = assert(api.find_default_cooking_inputs("probe"))
 assert(ItemStack(cooking.output):get_name() == "farming:bread" and cooking.fuel_time >= cooking.cook_time)
 api.get, api.get_default_furnace, api.get_stockpile, api.get_stockpile_slot_locks =
  old_get, old_furnace, old_stock, old_locks
 core.get_meta = old_meta
 assert(api.create("probe2", {x=0,y=1,z=0}, {x=1,y=1,z=0}))
 assert(api.add_resident("probe2", "worker", {x=2,y=1,z=0}, "builder"))
 assert(api.set_stock_targets("probe2", {["freeminer_villagers:stockpile"]={base=2,per_resident=1}}))
 local inventory = core.create_detached_inventory("probe_stock", {})
 inventory:set_size("main", 32)
 local fields = {}
 local meta = {get_inventory=function() return inventory end,
  get_string=function(_, k) return fields[k] or "" end,
  set_string=function(_, k, v) fields[k]=v end}
 local get_node, get_meta, is_protected = core.get_node_or_nil, core.get_meta, core.is_protected
 core.get_node_or_nil = function() return {name="freeminer_villagers:stockpile"} end
 core.get_meta = function() return meta end
 core.is_protected = function() return false end
 assert(api.bind_stockpile("probe2", ""))
 local item = ItemStack("freeminer_villagers:stockpile 5")
 item:get_meta():set_string("marker", "exact metadata")
 inventory:set_stack("main", 1, item)
 local report = assert(api.get_stock_shortages("probe2", ""))
 assert(report[1].available == 5 and report[1].desired == 3)
 assert(api.enqueue("probe2", "visit", {x=2,y=1,z=0}, 50, "builder"))
 local job, token = api.claim("probe2", "worker", 10)
 assert(api.reserve_stockpile("probe2", "worker", job.id, token, "", {["freeminer_villagers:stockpile"]=2}))
 local slots = assert(api.get_stockpile_reservation("probe2", "worker", job.id, token, ""))
 assert(ItemStack(slots[1].stack):get_meta():get_string("marker") == "exact metadata")
 report = assert(api.get_stock_shortages("probe2", ""))
 assert(report[1].available == 0 and report[1].reserved == 2 and report[1].locked == 5)
 local npc = {set_properties=function() end, get_pos=function() return {x=1,y=1,z=0} end}
 local instance = {object=npc}
 local species = core.registered_native_mobs["freeminer_villagers:villager"]
 species.on_activate(instance, core.serialize({version=1,village="probe2",resident="worker"}))
 assert(api.pickup_reserved_slot("probe2", "worker", job.id, token, "", 1))
 local carried = assert(api.get_resident_carry("probe2", "worker"))
 local carried_stack = ItemStack(carried.stack)
 assert(carried_stack:get_count() == 2)
 assert(carried_stack:get_meta():get_string("marker") == "exact metadata")
 assert(inventory:get_stack("main", 1):get_count() == 3)
 assert(api.reconcile_carry_transfer("probe2", "worker", "", true) == "committed")
 assert(api.deposit_carried("probe2", "worker", job.id, token, ""))
 local returned = inventory:get_stack("main", 1)
 assert(returned:get_count() == 5 and returned:get_meta():get_string("marker") == "exact metadata")
 assert(api.reconcile_carry_transfer("probe2", "worker", "", true) == "committed")
 species.on_deactivate(instance)
 core.get_node_or_nil, core.get_meta, core.is_protected = get_node, get_meta, is_protected
 core.log("action", "VILLAGE_INVENTORY_PROBE_PASSED")
 core.request_shutdown("probe complete", false, 1)
end)
