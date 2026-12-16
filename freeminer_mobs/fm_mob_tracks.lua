-- Drive native snow-track and rat-den effects at a bounded cadence.
return function(core, mob_texture)
	if type(core.native_mob_track_context) ~= "function" or
			type(core.get_native_mobs_for_tracks) ~= "function" then
		core.log("error", "[freeminer_mobs] native mob track APIs are unavailable")
		return
	end

	local ok, context = pcall(core.native_mob_track_context)
	if not ok or type(context) ~= "userdata" then
		core.log("error", "[freeminer_mobs] could not create native mob track context")
		return
	end

	local snow_texture = mob_texture("default_snow.png")
	local den_texture = mob_texture("default_dry_grass_1.png")
	local periodic = type(core.register_native_periodic_step) == "function"
	local function update_tracks()
		local call_ok, result = pcall(core.get_native_mobs_for_tracks, nil,
			context, core.get_gametime(), snow_texture, den_texture)
		if not call_ok or result ~= true then
			core.log("error", "[freeminer_mobs] native mob track update failed: " ..
				tostring(result))
		end
	end
	if periodic then
		periodic = core.register_native_periodic_step(1, update_tracks, 1) == true
	end
	if not periodic then
		local elapsed = 0
		core.register_globalstep(function(dtime)
			elapsed = elapsed + math.min(dtime, 1)
			if elapsed < 1 then return end
			elapsed = elapsed % 1
			update_tracks()
		end)
	end
end
