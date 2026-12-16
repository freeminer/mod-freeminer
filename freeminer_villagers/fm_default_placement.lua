-- Default Game seed/sapling callbacks use player-only logging helpers. Native
-- villagers remain ordinary ObjectRefs; do not borrow a player's identity or
-- privileges, and do not pass a non-player replacement into native item APIs.
local api = freeminer_villagers
if not core.get_modpath("default") then return end

local known_callbacks = {
	["farming:seed_wheat"] = true,
	["default:sapling"] = true,
	["default:junglesapling"] = true,
	["default:pine_sapling"] = true,
	["default:acacia_sapling"] = true,
	["default:aspen_sapling"] = true,
}

local function native_worker(object)
	for _, worker in ipairs(api._active_workers or {}) do
		if worker.object == object then return worker end
	end
end

local unpack_values = table.unpack or unpack
local function pack(...)
	return {n=select("#",...),...}
end

local active_native_call = false
local function with_native_logging(worker, name, callback, ...)
	if active_native_call or type(default) ~= "table" or
			type(default.log_player_action) ~= "function" then
		return callback(...)
	end
	-- These are synchronous server-thread Lua calls. Adapt only this callback,
	-- preserving the original native object, protection checks and item handling.
	active_native_call = true
	local default_table = default
	local previous_log = default_table.log_player_action
	default_table.log_player_action = function()
		core.log("action","[fm_villagers] native node placement village="..worker.village..
			" resident="..worker.resident.." item="..name)
	end
	local result = pack(pcall(callback,...))
	active_native_call = false
	default_table.log_player_action = previous_log
	if not result[1] then error(result[2],0) end
	return unpack_values(result,2,result.n)
end

local original_place = api.place_village_node
function api.place_village_node(stack, object, pointed, param2, actor_name)
	local name = stack and stack:get_name()
	local definition = name and core.registered_items[name]
	local worker = definition and known_callbacks[name] and native_worker(object)
	if not worker or type(definition.on_place) ~= "function" then
		return original_place(stack,object,pointed,param2,actor_name)
	end
	return with_native_logging(worker,name,definition.on_place,stack,object,pointed,param2)
end

function api.place_default_wheat_seed(stack, object, pointed)
	local seed_callback = type(farming) == "table" and farming.place_seed
	if type(seed_callback) ~= "function" then return nil end
	local worker = native_worker(object)
	if not worker then return seed_callback(stack,object,pointed,"farming:wheat_1") end
	return with_native_logging(worker,"farming:seed_wheat",seed_callback,
		stack,object,pointed,"farming:wheat_1")
end

function api.place_registered_farming_seed(stack, object, pointed)
	local name = stack and stack:get_name()
	local modname, plantname
	if type(name) == "string" then
		modname, plantname = name:match("^([%w_-]+):seed_([%w_-]+)$")
	end
	local farming_mod = rawget(_G, "farming")
	if not modname or not farming_mod or type(farming_mod.place_seed) ~= "function" or
			not (farming_mod.registered_plants and
				farming_mod.registered_plants[plantname]) or
			not core.registered_items[name] then
		return nil
	end
	local callback = farming_mod.place_seed
	-- Farming's placement callback adds the exact node name passed here. The
	-- harvest item (for example farming:wheat) is a craftitem, so seed planting
	-- must begin at the first registered growth node.
	local plant = modname .. ":" .. plantname .. "_1"
	local worker = native_worker(object)
	if not worker then return callback(stack, object, pointed, plant) end
	return with_native_logging(worker, name, callback, stack, object, pointed, plant)
end

function api.use_default_wheat_hoe(stack, object, pointed, actor)
	local worker = native_worker(object)
	local name = stack and stack:get_name()
	local definition = name and core.registered_items[name]
	if not worker or not worker.travel or worker.travel.job.actor ~= actor or
			not definition or core.get_item_group(name, "hoe") <= 0 or
			type(definition.on_use) ~= "function" then
		return nil
	end
	-- The Default Game hoe callback only reads get_player_name from its user.
	-- Pass the village's recorded protection actor, without borrowing a player's
	-- privileges or identity for the native villager.
	local user = {get_player_name=function() return actor end}
	return definition.on_use(stack, user, pointed)
end
