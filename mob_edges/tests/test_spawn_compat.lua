local callbacks = {}
local registered_spawns = {}
local registered_native_mobs = {}
local registered_native_spawns = {}
local current_mod = "mob_edges"
local real_dofile = dofile
local replacements = {
	["mobs_animal:rat"] = "freeminer:rat",
	["mobs_animal:cow"] = "freeminer:cow",
	["mobs_animal:sheep_white"] = "freeminer:sheep",
	["mobs_animal:bunny"] = "freeminer:rabbit",
	["mobs_bat:bat"] = "freeminer:cave_bat",
	["mobs_birds:gull"] = "freeminer:gull",
	["mobs_birds:bird_lg"] = "freeminer:bird",
	["mobs_birds:bird_sm"] = "freeminer:bird",
	["mobs_fish:clownfish"] = "freeminer:clownfish",
	["mobs_fish:tropical"] = "freeminer:fish",
	["mobs_sharks:shark_lg"] = "freeminer:shark",
	["mobs_sharks:shark_md"] = "freeminer:shark",
	["mobs_sharks:shark_sm"] = "freeminer:shark",
}
unpack = unpack or table.unpack

core = {
	get_modpath = function(name)
		if name == "mobs" then return "/mobs" end
	end,
	settings = {
		get = function() return nil end,
		set = function() end,
		remove = function() end,
	},
	get_mapgen_edges = function() return {y = -1000}, {y = 1000} end,
	get_current_modname = function() return current_mod end,
	register_on_mods_loaded = function(callback)
		callbacks[#callbacks + 1] = callback
	end,
	registered_native_mobs = registered_native_mobs,
	registered_native_mob_spawns = registered_native_spawns,
	log = function() end,
}

-- The adapter wraps dofile while the Mobs Redo API is being loaded.
dofile = function(path, ...)
	if path == "/mobs/api.lua" then
		mobs = {
			spawn_specific = function(self, name, ...)
				registered_spawns[#registered_spawns + 1] = name
			end,
		}
		function mobs:spawn(def)
			return self:spawn_specific(def.name)
		end
		return "loaded mobs api"
	end
	return nil
end
real_dofile("mods/freeminer/mob_edges/init.lua")
local adapter_dofile = dofile
current_mod = "mobs"

-- Loading Mobs Redo's API installs the adapter before species register.
local result = adapter_dofile("/mobs/api.lua")
assert(result == "loaded mobs api")
local args = {}
for name in pairs(replacements) do args[#args + 1] = name end
table.sort(args)
args[#args + 1] = "mobs_animal:bee"
args[#args + 1] = "mobs_animal:chicken"
for _, name in ipairs(args) do
	if name == "mobs_fish:clownfish" then mobs:spawn({name = name})
	else mobs:spawn_specific(name) end
end
assert(#registered_spawns == 0, "spawn registrations must wait for mod loading")

-- Native replacements suppress only their matching Lua natural spawns.
for _, native_name in pairs(replacements) do
	registered_native_mobs[native_name] = {}
	registered_native_spawns[native_name] = {}
end
for _, callback in ipairs(callbacks) do callback() end
assert(#registered_spawns == 2)
assert(registered_spawns[1] == "mobs_animal:bee")
assert(registered_spawns[2] == "mobs_animal:chicken")

-- If a matching native spawn rule is absent, keep the Lua fallback.
for lua_name, native_name in pairs(replacements) do
	registered_spawns = {}
	registered_native_spawns[native_name] = nil
	mobs:spawn_specific(lua_name)
	assert(#registered_spawns == 1 and registered_spawns[1] == lua_name,
		"missing native rule must preserve fallback for " .. lua_name)
	registered_native_spawns[native_name] = {}
end

print("Mobs Redo spawn compatibility checks passed")
