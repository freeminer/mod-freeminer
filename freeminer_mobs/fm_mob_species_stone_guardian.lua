-- Rare deep-cave guardian built from the existing cave hunter profile.
return function(core, spawn_queries)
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
	guardian.on_hunt_warning = function(self)
		local pos = self.object and self.object:get_pos()
		if pos then
			core.sound_play("fm_mob_spider_warning", {
				pos = pos,
				gain = 0.7,
				max_hear_distance = 24,
			}, true)
		end
	end
	guardian.spawn_min_level = 4
	guardian.spawn_max_level = 6
	guardian.spawn_min_temperature = -10
	guardian.spawn_max_temperature = 35
	guardian.spawn_max_population = 3
	guardian.spawn_max_per_block = 1
	guardian.can_hunt_player = function(self, object)
		local hunter_pos = self.object and self.object:get_pos()
		local target_pos = object and object:get_pos()
		if not hunter_pos or not target_pos or not spawn_queries.depth_below_surface or
				not spawn_queries.matches_biome then
			return false
		end
		local surface_cache = {}
		local hunter_depth = spawn_queries.depth_below_surface(
			hunter_pos, 512, hunter_pos.y, surface_cache)
		local target_depth = spawn_queries.depth_below_surface(
			target_pos, 512, target_pos.y, surface_cache)
		local target_light = core.get_node_light(target_pos)
		return hunter_depth and hunter_depth >= 256 and hunter_depth <= 511 and
			target_depth and target_depth >= 256 and target_depth <= 511 and
			target_light and target_light < 6 and spawn_queries.has_cave_cover and
			spawn_queries.has_cave_cover(hunter_pos, 32) and
			spawn_queries.has_cave_cover(target_pos, 32) and
			spawn_queries.matches_biome(hunter_pos, {
				biomes = {"grassland_under", "deciduous_forest_under"},
			}) and spawn_queries.matches_biome(target_pos, {
				biomes = {"grassland_under", "deciduous_forest_under"},
			}) or false
	end

	core.register_native_mob("freeminer:stone_guardian", guardian)
end
