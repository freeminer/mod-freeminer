-- Rare deep-cave guardian built from the existing cave hunter profile.
return function(core)
	local base = core.registered_native_mobs["freeminer:deep_crawler"]
	if not base then
		core.log("error", "[freeminer_mobs] deep crawler missing; stone guardian disabled")
		return
	end

	local guardian = table.copy(base)
	guardian.initial_properties = table.copy(base.initial_properties)
	guardian.initial_properties.mesh = "fm_mob_stone_guardian.b3d"
	guardian.initial_properties.textures = {"fm_mob_stone_guardian.png"}
	guardian.initial_properties.collisionbox = {-0.3, -1, -0.3, 0.3, 0.7, 0.3}
	guardian.initial_properties.selectionbox = {-0.3, -1, -0.3, 0.3, 0.7, 0.3}
	guardian.initial_properties.visual_size = {x = 1.15, y = 1.15}
	guardian.animation_idle_start = 0
	guardian.animation_idle_end = 14
	guardian.animation_idle_fps = 15
	guardian.animation_walk_start = 15
	guardian.animation_walk_end = 38
	guardian.animation_walk_fps = 15
	guardian.animation_run_start = 15
	guardian.animation_run_end = 38
	guardian.animation_run_fps = 15
	guardian.animation_attack_start = 40
	guardian.animation_attack_end = 63
	guardian.animation_attack_fps = 40
	guardian.animation_attack_duration = 0.6
	guardian.home_radius = 20
	-- Keep the guardian anchored to its saved chamber instead of allowing a
	-- cave prey sighting to pull it into a neighboring cave system.
	guardian.hunt_territory_radius = 20
	guardian.hunt_players = core.settings:get_bool("fm_stone_guardian_hunt_players", false)
	guardian.hunt_groups = {"cave_prey"}
	guardian.hunt_radius = 12
	guardian.hunt_leash = 16
	guardian.hunt_duration = 16
	guardian.hunt_damage = 5
	guardian.hunt_interval = 4
	guardian.hunt_warning_seconds = 2
	guardian.hunt_withdraw_seconds = 2.5
	guardian.hunt_warning_sound = "fm_mob_spider_warning"
	guardian.hunt_warning_sound_gain = 0.7
	guardian.hunt_warning_sound_distance = 24
	guardian.spawn_min_level = 4
	guardian.spawn_max_level = 6
	guardian.spawn_min_temperature = -10
	guardian.spawn_max_temperature = 35
	guardian.spawn_max_population = 3
	guardian.spawn_max_per_block = 1
	guardian.can_hunt_player = nil
	guardian.hunt_player_rule = {
		surface_search = 512,
		depth_min = 256,
		depth_max = 511,
		max_light = 6,
		target_light_only = true,
		cover_distance = 32,
		biomes = {"grassland_under", "deciduous_forest_under"},
	}

	core.register_native_mob("freeminer:stone_guardian", guardian)
end
