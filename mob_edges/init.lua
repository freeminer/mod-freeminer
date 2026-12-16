-- PBJ Pup reads this setting while loading; remove the temporary default again
-- once mods have loaded, without changing an explicitly configured value.
local pbj_setting = "pbj_pup_ymin"
local pbj_original, pbj_temporary
if core.get_modpath("pbj_pup") then
	pbj_original = core.settings:get(pbj_setting)
	if pbj_original == nil or pbj_original == "" then
		pbj_temporary = tostring(core.get_mapgen_edges().y)
		core.settings:set(pbj_setting, pbj_temporary)
	end
end

-- VoxeLibre has its own dimension-bounded spawning system. The Mobs Redo
-- interception is only needed when its mod is actually enabled.
if not core.get_modpath("mobs") then
	core.register_on_mods_loaded(function()
		if pbj_temporary and core.settings:get(pbj_setting) == pbj_temporary then
			if pbj_original == nil then core.settings:remove(pbj_setting)
			else core.settings:set(pbj_setting, pbj_original) end
		end
	end)
	return
end

local original_dofile = dofile
local wrapped_dofile
local installed = false
local pending_spawn_registrations = {}
local spawn_registrations_flushed = false

-- Native Freeminer species replace only their matching Mobs Redo natural
-- spawn registrations. Eggs, explicit spawns, and unrelated Lua species stay
-- available. Names match direct native replacements from the Mobs Redo animal,
-- sky, and water packs.
local native_replacements = {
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

local function has_native_replacement(name)
	local native_name = native_replacements[name]
	if not native_name or type(core.registered_native_mobs) ~= "table" or
			type(core.registered_native_mob_spawns) ~= "table" or
			core.registered_native_mobs[native_name] == nil then
		return false
	end
	local rule = core.registered_native_mob_spawns[native_name]
	return rule ~= nil
end

local function register_spawn(spawn_specific, args)
	local name = args[2]
	if has_native_replacement(name) then
		core.log("action", "[mob_edges] native spawn replaces Mobs Redo " .. name)
		return
	end
	local min_height, max_height = args[10], args[11]
	if min_height == -31000 or max_height == 31000 then
		local edge_min, edge_max = core.get_mapgen_edges()
		if min_height == -31000 then args[10] = edge_min.y end
		if max_height == 31000 then args[11] = edge_max.y end
	end
	spawn_specific(unpack(args, 1, 15))
end

-- Mobs Redo and the older Mobs API create their global table in api.lua.
-- Install the wrapper before mob files register their spawn callbacks.
local function install(...)
	if mobs and type(mobs.spawn_specific) == "function" then
		installed = true
		local spawn_specific = mobs.spawn_specific
		function mobs:spawn_specific(name, nodes, neighbors, min_light, max_light,
				interval, chance, active_object_count, min_height, max_height,
				day_toggle, on_spawn, map_load, def)
			local args = {
				self, name, nodes, neighbors, min_light, max_light, interval, chance,
				active_object_count, min_height, max_height, day_toggle, on_spawn,
				map_load, def
			}
			if spawn_registrations_flushed then
				register_spawn(spawn_specific, args)
			else
				pending_spawn_registrations[#pending_spawn_registrations + 1] = args
			end
		end
		core.register_on_mods_loaded(function()
			spawn_registrations_flushed = true
			for _, args in ipairs(pending_spawn_registrations) do
				register_spawn(spawn_specific, args)
			end
			pending_spawn_registrations = {}
		end)
	end
	if dofile == wrapped_dofile then
		dofile = original_dofile
	end
	return ...
end

wrapped_dofile = function(path, ...)
	if not installed and core.get_current_modname() == "mobs" and
			path == core.get_modpath("mobs") .. "/api.lua" then
		return install(original_dofile(path, ...))
	end
	return original_dofile(path, ...)
end
dofile = wrapped_dofile

core.register_on_mods_loaded(function()
	if pbj_temporary and core.settings:get(pbj_setting) == pbj_temporary then
		if pbj_original == nil then
			core.settings:remove(pbj_setting)
		else
			core.settings:set(pbj_setting, pbj_original)
		end
	end
	if dofile == wrapped_dofile then
		dofile = original_dofile
	end
end)
