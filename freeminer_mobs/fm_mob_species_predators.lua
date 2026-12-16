-- Cave, desert, forest, and cold-climate predators plus the ambient NPC.
-- Spawn query callbacks are filled by fm_mobs after spawn-filter setup.
return function(core, common_properties, biome_sets)
	local spider_cave_biomes = biome_sets.spider_cave
	local sand_scorpion_biomes = biome_sets.sand_scorpion
	local bramble_prowler_biomes = biome_sets.bramble_prowler
	local frost_stalker_biomes = biome_sets.frost_stalker
	core.register_native_mob("freeminer:crack_spider", {
		initial_properties = common_properties({
			hp_max = 8,
			physical = true,
			collide_with_objects = true,
			collisionbox = {-0.7, -0.5, -0.7, 0.7, 0, 0.7},
			selectionbox = {-0.7, -0.5, -0.7, 0.7, 0, 0.7},
			visual = "mesh",
			mesh = "fm_mob_spider.b3d",
			textures = {"fm_mob_spider.png"},
		}),
		behavior = "wander",
		wander = true,
		walk_speed = 0.9,
		jump_height = 0.75,
		drop_height = 1,
		decision_interval = 0.3,
		sensing_radius = 12,
		animation_idle_start = 0,
		animation_idle_end = 0,
		animation_idle_fps = 15,
		animation_walk_start = 1,
		animation_walk_end = 21,
		animation_walk_fps = 15,
		hunt_players = core.settings:get_bool("fm_spider_hunt_players", false),
		hunt_player_rule = {
			surface_search = 96, depth_min = 0.01, depth_max = 96,
			cover_distance = 16, biomes = spider_cave_biomes,
		},
		hunt_when_satiated = true,
		hunt_radius = 10,
		hunt_cover_distance = 16,
		hunt_groups = {"cave_prey"},
		hunt_reach = 1.4,
		hunt_damage = 2,
		hunt_interval = 2.5,
		hunt_duration = 12,
		hunt_warning_seconds = 0.9,
		hunt_withdraw_seconds = 3,
		hunt_leash = 12,
		hunt_warning_sound = "fm_mob_spider_warning",
		hunger_max = 0,
		spawn_min_level = 1,
		spawn_max_level = 2,
		spawn_min_temperature = -20,
		spawn_max_temperature = 45,
		weight = 2,
	})

	local sand_scorpion = table.copy(
		core.registered_native_mobs["freeminer:crack_spider"])
	sand_scorpion.initial_properties = table.copy(sand_scorpion.initial_properties)
	sand_scorpion.initial_properties.textures = {
		"(fm_mob_spider.png^[colorize:#bd783b:100)"
	}
	sand_scorpion.initial_properties.visual_size = {x = 0.8, y = 0.8}
	sand_scorpion.home_radius = 20
	sand_scorpion.hunt_players = core.settings:get_bool(
		"fm_sand_scorpion_hunt_players", false)
	sand_scorpion.hunt_species = {"freeminer:dune_hare", "freeminer:rabbit"}
	sand_scorpion.hunt_groups = {}
	sand_scorpion.hunt_radius = 8
	sand_scorpion.hunt_cover_distance = 0
	sand_scorpion.hunt_reach = 1.2
	sand_scorpion.hunt_damage = 3
	sand_scorpion.hunt_interval = 3
	sand_scorpion.hunt_duration = 8
	sand_scorpion.hunt_warning_seconds = 1
	sand_scorpion.hunt_leash = 8
	sand_scorpion.hunt_territory_radius = 20
	sand_scorpion.hunt_time_min = 0.75
	sand_scorpion.hunt_time_max = 0.25
	sand_scorpion.spawn_min_level = 2
	sand_scorpion.spawn_max_level = 4
	sand_scorpion.spawn_min_temperature = 25
	sand_scorpion.spawn_max_temperature = 100
	sand_scorpion.spawn_min_humidity = 0
	sand_scorpion.spawn_max_humidity = 35
	sand_scorpion.spawn_max_population = 6
	sand_scorpion.spawn_max_per_block = 1
	sand_scorpion.can_hunt_player = nil
	sand_scorpion.hunt_player_rule = {
		surface_search = 96, depth_min = 0, depth_max = 2,
		biomes = sand_scorpion_biomes, ground_groups = {"sand"},
		ground_nodes = {"default:desert_sand"},
	}
	core.register_native_mob("freeminer:sand_scorpion", sand_scorpion)

	local deep_cave_spider = table.copy(
		core.registered_native_mobs["freeminer:crack_spider"])
	deep_cave_spider.initial_properties = table.copy(deep_cave_spider.initial_properties)
	deep_cave_spider.initial_properties.textures = {
		"(fm_mob_spider.png^[colorize:#38323e:70)"
	}
	deep_cave_spider.home_radius = 28
	deep_cave_spider.hunt_players = core.settings:get_bool(
		"fm_deep_cave_spider_hunt_players", false)
	deep_cave_spider.hunt_radius = 12
	deep_cave_spider.hunt_cover_distance = 16
	deep_cave_spider.hunt_reach = 1.4
	deep_cave_spider.hunt_damage = 3
	deep_cave_spider.hunt_interval = 2.5
	deep_cave_spider.hunt_duration = 16
	deep_cave_spider.hunt_warning_seconds = 1.2
	deep_cave_spider.hunt_leash = 18
	deep_cave_spider.spawn_min_level = 2
	deep_cave_spider.spawn_max_level = 4
	deep_cave_spider.spawn_min_temperature = -10
	deep_cave_spider.spawn_max_temperature = 35
	deep_cave_spider.spawn_max_population = 8
	deep_cave_spider.spawn_max_per_block = 1
	deep_cave_spider.can_hunt_player = nil
	deep_cave_spider.hunt_player_rule = {
		surface_search = 128, depth_min = 24, depth_max = 95,
		cover_distance = 16, max_light = 8, target_light_only = true,
		biomes = spider_cave_biomes,
	}
	core.register_native_mob("freeminer:deep_cave_spider", deep_cave_spider)

	local deep_crawler = table.copy(deep_cave_spider)
	deep_crawler.initial_properties = table.copy(deep_crawler.initial_properties)
	deep_crawler.initial_properties.textures = {
		"(fm_mob_spider.png^[colorize:#17151c:85)"
	}
	deep_crawler.initial_properties.visual_size = {x = 0.9, y = 0.9}
	deep_crawler.home_radius = 36
	deep_crawler.hunt_players = core.settings:get_bool(
		"fm_deep_crawler_hunt_players", false)
	deep_crawler.hunt_radius = 14
	deep_crawler.hunt_reach = 1.5
	deep_crawler.hunt_damage = 4
	deep_crawler.hunt_interval = 3
	deep_crawler.hunt_duration = 20
	deep_crawler.hunt_warning_seconds = 1.5
	deep_crawler.hunt_leash = 24
	deep_crawler.spawn_min_level = 3
	deep_crawler.spawn_max_level = 5
	deep_crawler.spawn_min_temperature = -15
	deep_crawler.spawn_max_temperature = 30
	deep_crawler.spawn_max_population = 6
	deep_crawler.spawn_max_per_block = 1
	deep_crawler.can_hunt_player = nil
	deep_crawler.hunt_player_rule = {
		surface_search = 256, depth_min = 96, depth_max = 255,
		cover_distance = 16, max_light = 6, biomes = spider_cave_biomes,
	}
	core.register_native_mob("freeminer:deep_crawler", deep_crawler)

	core.register_native_mob("freeminer:bramble_prowler", {
		initial_properties = common_properties({
			hp_max = 18,
			physical = true,
			collide_with_objects = true,
			collisionbox = {-0.35, -0.9, -0.35, 0.35, 0.9, 0.35},
			selectionbox = {-0.4, -0.95, -0.4, 0.4, 0.95, 0.4},
			visual = "mesh",
			mesh = "fm_mob_bramble_prowler.b3d",
			textures = {"fm_mob_bramble_prowler.png"},
		}),
		behavior = "wander",
		wander = true,
		home_radius = 32,
		return_home_outside_hunt_time = true,
		walk_speed = 0.9,
		jump_height = 1.0,
		drop_height = 2,
		decision_interval = 0.3,
		sensing_radius = 12,
		animation_idle_start = 0,
		animation_idle_end = 23,
		animation_idle_fps = 15,
		animation_walk_start = 24,
		animation_walk_end = 36,
		animation_walk_fps = 15,
		animation_attack_start = 37,
		animation_attack_end = 49,
		animation_attack_fps = 15,
		animation_attack_duration = 0.9,
		hunt_players = core.settings:get_bool(
			"fm_bramble_prowler_hunt_players", true),
		hunt_player_rule = {
			surface_search = 96, depth_min = 0, depth_max = 2,
			max_light = 8, target_light_only = true,
			biomes = bramble_prowler_biomes,
		},
		hunt_when_satiated = true,
		hunt_radius = 10,
		hunt_reach = 1.5,
		hunt_damage = 3,
		hunt_interval = 2.5,
		hunt_duration = 12,
		hunt_warning_seconds = 1.2,
		hunt_leash = 12,
		hunt_time_min = 0.75,
		hunt_time_max = 0.25,
		return_home_at_hunt_end = true,
		hunger_max = 0,
		spawn_min_level = 1,
		spawn_max_level = 3,
		spawn_min_temperature = -5,
		spawn_max_temperature = 45,
		weight = 3,
		hunt_warning_sound = "fm_mob_bramble_roar",
		hunt_warning_sound_gain = 0.45,
		hunt_warning_sound_distance = 18,
	})

	-- The ice stalker reuses the licensed prowler mesh with a cold coat and the
	-- same bounded warning/chase behavior, but stays inside icy surface biomes.
	local frost_stalker = table.copy(
		core.registered_native_mobs["freeminer:bramble_prowler"])
	frost_stalker.initial_properties = table.copy(frost_stalker.initial_properties)
	frost_stalker.initial_properties.textures = {
		"(fm_mob_bramble_prowler.png^[colorize:#ccecff:90)"
	}
	frost_stalker.home_radius = 20
	frost_stalker.hunt_leash = 16
	frost_stalker.hunt_duration = 16
	frost_stalker.hunt_players = core.settings:get_bool(
		"fm_frost_stalker_hunt_players", true)
	frost_stalker.spawn_min_level = 2
	frost_stalker.spawn_max_level = 4
	frost_stalker.spawn_min_temperature = -25
	frost_stalker.spawn_max_temperature = 12
	frost_stalker.comfort_min_temperature = -20
	frost_stalker.comfort_max_temperature = 8
	frost_stalker.temperature_seek = true
	frost_stalker.comfort_seek_delay = 10
	frost_stalker.comfort_dwell_seconds = 15
	frost_stalker.comfort_return_margin = 2
	frost_stalker.spawn_max_population = 4
	frost_stalker.spawn_max_per_block = 1
	frost_stalker.can_hunt_player = nil
	frost_stalker.hunt_player_rule = {
		surface_search = 96, depth_min = 0, depth_max = 2,
		max_light = 8, target_light_only = true,
		biomes = frost_stalker_biomes,
	}
	frost_stalker.hunt_warning_sound = "fm_mob_spider_warning"
	frost_stalker.hunt_warning_sound_gain = 0.45
	core.register_native_mob("freeminer:frost_stalker", frost_stalker)

	local npc_names = {"Mira", "Tomas", "Ada", "Rin"}
	core.register_native_mob("freeminer:npc", {
		npc_name_choices = npc_names,
		managed_category = "ambient_citizen",
		managed_max_category_population = 128,
		initial_properties = common_properties({
			hp_max = 20,
			physical = true,
			collide_with_objects = true,
			collisionbox = {-0.3, -0.9, -0.3, 0.3, 0.9, 0.3},
			selectionbox = {-0.35, -1.0, -0.35, 0.35, 1.0, 0.35},
			visual_size = {x = 0.9, y = 1.0},
			visual = "mesh",
			mesh = "fm_mob_npc.b3d",
			textures = {"fm_mob_npc.png"},
		}),
		behavior = "npc",
		food_items = {
			"group:food", "group:food_apple", "group:food_berry",
			"group:food_blueberries", "group:food_bread", "group:food_meat",
			"group:food_mushroom", "group:fm_ambient_meal",
		},
		food_hunger = 25,
		hunger_max = 100,
		hunger_initial = 75,
		hunger_drain = 0.01,
		starvation_damage = 0,
		jump_height = 1.25,
		attacker_memory_flee = true,
		drop_height = 2,
		animation_idle_start = 0,
		animation_idle_end = 79,
		animation_idle_fps = 30,
		animation_walk_start = 168,
		animation_walk_end = 187,
		animation_walk_fps = 30,
		animation_sleep_start = 162,
		animation_sleep_end = 166,
		animation_sleep_fps = 10,
		walk_speed = 0.55,
		decision_interval = 0.25,
		home_radius = 10,
		flee_radius = 8,
		attacker_memory_radius = 12,
		spawn_min_temperature = -32768,
		spawn_max_temperature = 32767,
		wander = true,
	})


end
