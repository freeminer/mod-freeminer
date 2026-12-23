-- Run from the repository root with lua. Exercises the real claim fallback.
local records, serialized, sequence, now = {}, {}, 0, 0
local function copy(value)
	if type(value) ~= "table" then return value end
	local result = {}
	for key, child in pairs(value) do result[key] = copy(child) end
	return result
end
ItemStack = function(value)
	local name, count = tostring(value or ""):match("^(%S+)%s*(%d*)")
	return {get_name=function() return name or "" end,
		get_count=function() return tonumber(count) or (name and 1 or 0) end}
end
DIR_DELIM = "/"
core = {
	settings = {get=function() return nil end, get_bool=function() return false end},
	register_on_mods_loaded = function() end,
	get_mod_storage = function() return {
		get_string = function(_, key) return records[key] or "" end,
		set_string = function(_, key, value) records[key] = value end,
		to_table = function() return {fields=records} end,
	} end,
	serialize = function(value)
		sequence = sequence + 1
		if type(value) ~= "table" then return tostring(sequence) end
		local id = "snapshot:" .. tostring(sequence)
		serialized[id] = copy(value)
		return id
	end,
	deserialize = function(value)
		if type(value) == "string" and value:match("^snapshot:") then
			return copy(serialized[value])
		end
		return value
	end,
	get_us_time = function() return now * 1000000 end,
	get_gametime = function() return now end,
	get_native_mob_info = function() return nil end,
	get_connected_players = function() return {} end,
	pos_to_string = function(pos)
		return tostring(pos.x) .. "," .. tostring(pos.y) .. "," .. tostring(pos.z)
	end,
	register_globalstep = function() end,
	register_native_mob = function() end,
	register_on_native_mob_rightclick = function() end,
	register_on_native_mob_punch = function() end,
	register_on_native_mob_death = function() end,
	register_on_native_mob_deactivate = function() end,
	register_node = function() end,
	register_chatcommand = function() end,
	get_modpath = function() return "mods/freeminer/freeminer_villagers" end,
	log = function() end,
	get_node_or_nil = function() return {name="air"} end,
	get_item_group = function() return 0 end,
	registered_nodes = {air={walkable=false}},
}
dofile("mods/freeminer/freeminer_villagers/tests/test_village_native_stubs.lua").install(core)
dofile("mods/freeminer/freeminer_villagers/tests/native_claim_stub.lua")
dofile("mods/freeminer/freeminer_villagers/init.lua")
local api = assert(freeminer_villagers)
assert(type(core.native_mob_job_cargo_state) ~= "function",
	"this fixture must exercise the Lua cargo fallback")

local case_number = 0
local function check_claim(label, inventory, carried, owner_field, expected)
	case_number = case_number + 1
	local id = "cargo_" .. tostring(case_number)
	assert(api.create(id, {x=0,y=0,z=0}, {x=1,y=0,z=0}))
	assert(api.add_resident(id, "worker", {x=2,y=0,z=0}, "farmer"))
	local village = api._load(id)
	village.residents.worker.carried = carried
	village.residents.worker.inventory = inventory
	local job = {id=1,kind="gather",role="farmer",priority=50,
		target={x=2,y=0,z=2},work_pos={x=2,y=0,z=2},
		expected={name="default:apple",param2=0},drop_name="default:apple",
		harvest_phase="harvested",loose_drop=true,source_guid="guid-" .. label}
	if owner_field then job[owner_field] = "worker" end
	village.jobs = {job}
	village.next_job = 2
	assert(api._save(village))
	local claimed, token_or_reason = api.claim(id, "worker", 30,
		function(candidate) return candidate.id == 1 end,
		{x=0,y=1,z=0}, false, nil)
	if not expected then
		assert(not claimed and tostring(token_or_reason):match("cargo mismatch"),
			label .. ": unrelated carried cargo must reject the ownerless pickup")
		return
	end
	assert(claimed and type(token_or_reason) == "number",
		label .. ": " .. tostring(token_or_reason))
	assert(claimed.id == 1 and (owner_field == "harvest_resident" or
		claimed.resident == "worker"),
		label .. ": the real claim must retain or assign the pickup owner")
	assert(api.release(id, "worker", 1, token_or_reason))
end

local empty = {"", "", "", "", "", "", "", ""}
local with_tool = {"default:axe_wood", "", "", "", "", "", "", ""}
local full = {}
for index = 1, 8 do full[index] = "default:stone 1" end
check_claim("eight_empty_slots", empty, "", nil, true)
check_claim("tool_and_seven_empty_slots", with_tool, "", nil, true)
check_claim("eight_occupied_slots", full, "", nil, true)
check_claim("unrelated_carried", full, "default:apple 1", nil, false)
check_claim("resident_owner", full, "default:apple 1", "resident", true)
check_claim("harvest_owner", full, "default:apple 1", "harvest_resident", true)
print("harvested loose-drop Lua cargo fallback checks passed")
