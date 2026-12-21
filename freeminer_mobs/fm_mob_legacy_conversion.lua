-- Best-effort conversion of saved entities whose original definitions are absent.
return function(core, modpath)
	if not core.settings:get_bool("fm_mob_convert_legacy", true) then return end
	local mappings = {}
	for _, pack in ipairs({"animal", "animalia", "repixture", "mobs_mc", "mobs", "monster",
			"npc", "bat", "birds",
			"fish", "sharks", "crocs", "horse", "butterfly", "jellyfish",
			"turtles"}) do
		for old_name, species in pairs(dofile(modpath .. "/fm_mob_legacy_" .. pack .. ".lua")) do
			mappings[old_name] = species
		end
	end
	local queue = core.native_mob_legacy_conversion_queue()
	local native_step = type(core.register_native_mob_legacy_conversion_step) == "function" and
		core.register_native_mob_legacy_conversion_step(queue) == true
	if not native_step then
		local function conversion_step(dtime)
			core.native_mob_legacy_conversion_step(queue, dtime)
		end
		local periodic = type(core.register_native_periodic_step) == "function" and
			core.register_native_periodic_step(0.25, conversion_step) == true
		if not periodic then core.register_globalstep(conversion_step) end
	end
	core.register_on_mods_loaded(function()
		core.native_mob_legacy_conversion_register_entities(queue, mappings)
	end)
end
