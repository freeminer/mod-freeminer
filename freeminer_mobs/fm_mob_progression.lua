-- World-level mob spawning settings, progression bounds, and spawn rules.
return function(core, mob_modpath, has_default_game)
local spawn_rules = {} local mob_storage =
																						   core.get_mod_storage()
																								   local NATIVE_MOB_POSITION_LIMIT =
																								   core.get_native_mob_position_limit() assert(
																										   type(NATIVE_MOB_POSITION_LIMIT) ==
																														   "number" and
																												   NATIVE_MOB_POSITION_LIMIT >
																														   0,
																										   "native mob position limit API is unavailable")
																										   local
																								   NATIVE_MOB_MAPBLOCK_LIMIT =
																										   math.ceil(
																												   NATIVE_MOB_POSITION_LIMIT /
																												   (core.MAP_BLOCKSIZE or
																														   16))
																												   local
																										   function
																										   natural_spawning_enabled() if mob_storage
			: get_string("natural_spawning_override") ~= "" then return mob_storage
			: get_int("natural_spawning") ==
			  1 end
	-- Preserve explicit choices made by versions before the setting existed.
	local stored =
																  mob_storage
			: get_string("natural_spawning") if stored ~= "" then mob_storage
			: set_string("natural_spawning_override", "1") return mob_storage
			: get_int("natural_spawning") ==
			  1 end
			  return core.settings
			: get_bool("fm_mob_natural_spawning", true) end
			  core.native_mob_natural_spawning_enabled = natural_spawning_enabled local
			  function progression_center() local stored = mob_storage
			: get_string("progression_center_v1") local center if stored
			  ~= "" then local ok,
		  value = pcall(core.deserialize, stored, true) if ok then center = value end
		  else local function setting(name)
	local raw =
			core.settings : get(name) if raw == nil or
			raw == "" then return 0 end return tonumber(raw)
							end center = {x = setting("fm_mob_progression_center_x"),
					z = setting("fm_mob_progression_center_z")} end if type (center) ~=
					"table" or type(center.x) ~=
							"number" or type(center.z) ~=
									"number" or center.x ~=
											center.x or center.z ~=
													center.z or center.x % 1 ~=
															0 or center.z % 1 ~=
																	0 or
																	math.abs(center.x) >
																			NATIVE_MOB_POSITION_LIMIT or
																	math.abs(center.z) >
																					NATIVE_MOB_POSITION_LIMIT
																					then
																					core.log(
																							"error",
																							"[fm_mob] invalid saved or configured progression center") return nil
																					end
																					if stored
																			== "" then
																			mob_storage
			: set_string("progression_center_v1", core.serialize(center)) end
			  return center end local spawn_center = progression_center() local function
			progression_band_width() local stored = mob_storage
			: get_string(
					  "progression_band_width_v1") local raw = stored ~= "" and stored
																		  or core.settings
			: get("fm_mob_progression_band_width") local
			  width = (raw == nil or raw == "") and 2048 or tonumber(raw) if not width or
					  width
					  ~= width or width % 1 ~=
								  0 or width < 1 or
								  width > 2 * NATIVE_MOB_POSITION_LIMIT then core.log(
													  "error",
													  "[fm_mob] invalid saved or configured progression band width") return nil
														  end if stored
										  == "" then mob_storage
			: set_string("progression_band_width_v1", tostring(width)) end
			  return width end local band_width = progression_band_width() local function
			  progression_distance(pos) if not spawn_center then return nil end local dx,
		  dz = pos.x - spawn_center.x,
		  pos.z - spawn_center.z return math.sqrt(dx * dx + dz * dz) end local function
				  region_band(pos)
	local distance = progression_distance(pos)
	if not distance or not band_width then return nil end
	return math.min(15, math.floor(distance / band_width))
end
spawn_rules = dofile(mob_modpath .. "/fm_mob_spawn_rules.lua")(
		core, has_default_game)

	return {
		spawn_rules = spawn_rules,
		mob_storage = mob_storage,
		NATIVE_MOB_POSITION_LIMIT = NATIVE_MOB_POSITION_LIMIT,
		NATIVE_MOB_MAPBLOCK_LIMIT = NATIVE_MOB_MAPBLOCK_LIMIT,
		natural_spawning_enabled = natural_spawning_enabled,
		spawn_center = spawn_center,
		progression_distance = progression_distance,
		region_band = region_band,
		progression_band_width = band_width,
	}
end
