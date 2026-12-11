-- Native Freeminer mob samples and their server-side population scheduler.

local mob_modpath = assert(core.get_modpath("freeminer_mobs"))

local function has_node(name)
	return core.registered_nodes[name] ~= nil
end

local function has_default_game()
	return has_node("default:dirt_with_grass") and has_node("default:stone")
end

local function mob_texture(default_texture)
	return has_node("default:stone") and default_texture or "unknown_object.png"
end

local depth_below_surface
local matches_biome
local has_cave_cover
local spider_cave_biomes = {biomes={"grassland_under", "deciduous_forest_under"}}
local sand_scorpion_biomes = {biomes={"desert", "sandstone_desert"}}
local bramble_prowler_biomes = {biomes={"grassland", "deciduous_forest"}}
local frost_stalker_biomes = {biomes={"icesheet", "tundra", "tundra_highland"}}
local mob_shared = dofile(mob_modpath .. "/fm_mob_shared.lua")(
	core, has_node, mob_texture)
local rat_food_items = mob_shared.rat_food_items
local bird_food_items = mob_shared.bird_food_items
local wolf_food_items = mob_shared.wolf_food_items
local wolf_lua_prey = mob_shared.wolf_lua_prey
local rat_lua_threats = mob_shared.rat_lua_threats
local cow_food_nodes = mob_shared.cow_food_nodes
local grazer_food_items = mob_shared.grazer_food_items
local fish_food_nodes = mob_shared.fish_food_nodes
local fish_food_regrowth = mob_shared.fish_food_regrowth
local cow_food_top_only = mob_shared.cow_food_top_only
local cow_food_regrowth = mob_shared.cow_food_regrowth
local model_yaw_offsets = mob_shared.model_yaw_offsets
local common_properties = mob_shared.common_properties
local feed_from_player = mob_shared.feed_from_player
local refresh_lua_mob_adapters = mob_shared.refresh_lua_mob_adapters
dofile(mob_modpath .. "/fm_mob_species_rodents.lua")(
	core, feed_from_player, common_properties, rat_food_items, rat_lua_threats)

dofile(mob_modpath .. "/fm_mob_species_grazers.lua")(
		core, feed_from_player, common_properties, grazer_food_items, cow_food_nodes,
		cow_food_top_only, cow_food_regrowth)

dofile(mob_modpath .. "/fm_mob_species_equines.lua")(
		core, feed_from_player, common_properties, grazer_food_items, cow_food_nodes,
		cow_food_top_only, cow_food_regrowth)

dofile(mob_modpath .. "/fm_mob_species_birds.lua")(
		core, feed_from_player, common_properties, bird_food_items, model_yaw_offsets)

dofile(mob_modpath .. "/fm_mob_species_small_mammals.lua")(
		core, feed_from_player, common_properties, grazer_food_items, cow_food_nodes,
		cow_food_top_only, cow_food_regrowth, wolf_food_items)

dofile(mob_modpath .. "/fm_mob_species_raptor.lua")(
	core, wolf_food_items)

dofile(mob_modpath .. "/fm_mob_species_aquatic.lua")(
		core, common_properties, fish_food_nodes, fish_food_regrowth, wolf_food_items)

dofile(mob_modpath .. "/fm_mob_species_insects.lua")(
	core, common_properties, model_yaw_offsets)

dofile(mob_modpath .. "/fm_mob_species_lava.lua")(
	core, common_properties)

dofile(mob_modpath .. "/fm_mob_species_wolves.lua")(
	core, mob_texture, common_properties, wolf_food_items, wolf_lua_prey,
	feed_from_player, mob_shared.classify_lua_mob)

local spawn_queries = {}
dofile(mob_modpath .. "/fm_mob_species_predators.lua")(
	core, common_properties, spawn_queries, {
		spider_cave = spider_cave_biomes,
		sand_scorpion = sand_scorpion_biomes,
		bramble_prowler = bramble_prowler_biomes,
		frost_stalker = frost_stalker_biomes,
	})

dofile(mob_modpath .. "/fm_mob_species_stone_guardian.lua")(
	core, spawn_queries)

dofile(mob_modpath .. "/fm_mob_species_amphibians.lua")(core)

dofile(mob_modpath .. "/fm_mob_species_legacy_creatures.lua")(
		core, feed_from_player, common_properties, bird_food_items,
		grazer_food_items, cow_food_nodes, cow_food_top_only, cow_food_regrowth)

dofile(mob_modpath .. "/fm_mob_legacy_conversion.lua")(core, mob_modpath)

local mob_config = dofile(mob_modpath .. "/fm_mob_progression.lua")(
	core, mob_modpath, has_default_game)
local spawn_rules = mob_config.spawn_rules
local mob_storage = mob_config.mob_storage
local NATIVE_MOB_POSITION_LIMIT = mob_config.NATIVE_MOB_POSITION_LIMIT
local NATIVE_MOB_MAPBLOCK_LIMIT = mob_config.NATIVE_MOB_MAPBLOCK_LIMIT
local natural_spawning_enabled = mob_config.natural_spawning_enabled
local spawn_center = mob_config.spawn_center
local progression_distance = mob_config.progression_distance
local region_band = mob_config.region_band

core.register_on_mods_loaded(function()
	refresh_lua_mob_adapters()
	core.validate_native_mob_definitions()
end)

local spawn_setup = dofile(mob_modpath .. "/fm_mob_spawn_setup.lua")(
	core, mob_modpath, NATIVE_MOB_POSITION_LIMIT, spawn_rules, spawn_center,
	progression_distance, region_band, spawn_queries)
local matches_node = spawn_setup.matches_node
local adjacent_water = spawn_setup.adjacent_water
local biome_name = spawn_setup.biome_name
matches_biome = spawn_setup.matches_biome
depth_below_surface = spawn_setup.depth_below_surface
local matches_depth = spawn_setup.matches_depth
local matches_surface_slope = spawn_setup.matches_surface_slope
local matches_roof = spawn_setup.matches_roof
has_cave_cover = spawn_setup.has_cave_cover
local matches_entrance = spawn_setup.matches_entrance
local matches_water_depth = spawn_setup.matches_water_depth
local choose_rule = spawn_setup.choose_rule
local get_spawn_climate = spawn_setup.get_spawn_climate
local population_cap_stops_candidate = spawn_setup.population_cap_stops_candidate
local finite_climate_value = spawn_setup.finite_climate_value
local spawn_rejection_trace = spawn_setup.spawn_rejection_trace
local try_spawn_near = spawn_setup.try_spawn_near

local spawn_block_size = core.MAP_BLOCKSIZE or 16
local spawn_storage = dofile(mob_modpath .. "/fm_mob_spawn_storage.lua")(
	core, mob_storage, NATIVE_MOB_POSITION_LIMIT, NATIVE_MOB_MAPBLOCK_LIMIT)

for _, species in ipairs(spawn_rules) do
	local rule = core.registered_native_mob_spawns and
		core.registered_native_mob_spawns[species]
	local definition = core.registered_native_mobs and
		core.registered_native_mobs[species]
	if definition and rule and (rule.landmark_cell_size or 0) > 0 then
		local species_name = species
		local previous_deactivate = definition.on_deactivate
		local removal_warning_logged = false
		definition.on_deactivate = function(self, removal)
			if removal and self.object and type(self.object.get_guid) == "function" then
				local ok, guid = pcall(self.object.get_guid, self.object)
				local time_ok, now = pcall(core.get_gametime)
				if ok and time_ok and type(guid) == "string" and
						spawn_storage.valid_gametime(now) then
					local retired_ok, retired = pcall(spawn_storage.retire_guid,
							species_name, guid, now)
					if not retired_ok and not removal_warning_logged then
						core.log("warning", "[freeminer_mobs] could not retire landmark " ..
								species_name .. " spawn marker: " .. tostring(retired))
						removal_warning_logged = true
					end
				end
			end
			if previous_deactivate then previous_deactivate(self, removal) end
		end
	end
end
local spawn_runtime = dofile(mob_modpath .. "/fm_mob_spawn_state.lua")(
	spawn_storage)
local spawn_state = spawn_runtime.state
local recent_spawn_state = spawn_runtime.recent_state
local remember_recent_spawn_block = spawn_runtime.remember_recent_spawn_block
local SUCCESS_SPAWN_BLOCK_HOLDOFF_CYCLES = spawn_runtime.success_holdoff_cycles
local FAILED_SPAWN_BLOCK_HOLDOFF_CYCLES = spawn_runtime.failure_holdoff_cycles

dofile(mob_modpath .. "/fm_mob_tracks.lua")(core, mob_texture)

local next_spawn_block = dofile(mob_modpath .. "/fm_mob_spawn_blocks.lua")(
	core, spawn_rules, spawn_storage, spawn_block_size, recent_spawn_state,
	remember_recent_spawn_block)
local summarize_spawn_rejections = spawn_runtime.summarize_spawn_rejections
local summarize_spawn_markers = spawn_runtime.summarize_spawn_markers
local summarize_spawn_probe_budget = spawn_runtime.summarize_spawn_probe_budget

local spawn_scheduler = dofile(mob_modpath .. "/fm_mob_spawn_scheduler.lua")(
	core, {
		state = spawn_state,
		recent_state = recent_spawn_state,
		spawn_rules = spawn_rules,
		natural_spawning_enabled = natural_spawning_enabled,
		spawn_storage = spawn_storage,
		choose_rule = choose_rule,
		try_spawn_near = try_spawn_near,
		spawn_rejection_trace = spawn_rejection_trace,
		next_spawn_block = next_spawn_block,
		remember_recent_spawn_block = remember_recent_spawn_block,
		success_holdoff_cycles = SUCCESS_SPAWN_BLOCK_HOLDOFF_CYCLES,
		failure_holdoff_cycles = FAILED_SPAWN_BLOCK_HOLDOFF_CYCLES,
	})

dofile(mob_modpath .. "/fm_mob_commands.lua")(core, {
	mob_storage = mob_storage,
	position_limit = NATIVE_MOB_POSITION_LIMIT,
	population_cap_stops_candidate = population_cap_stops_candidate,
	spawn_storage = spawn_storage,
	natural_spawning_enabled = natural_spawning_enabled,
	spawn_successes = spawn_scheduler.get_successes,
	spawn_attempts = spawn_scheduler.get_attempts,
	spawned_mob_count = spawn_scheduler.get_mob_count,
	recent_spawn_rejections = spawn_scheduler.recent_rejections,
	summarize_probe_budget = summarize_spawn_probe_budget,
	summarize_rejections = summarize_spawn_rejections,
	summarize_markers = summarize_spawn_markers,
	progression_distance = progression_distance,
	region_band = region_band,
	spawn_center = spawn_center,
	depth_below_surface = depth_below_surface,
	biome_name = biome_name,
})
