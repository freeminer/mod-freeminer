-- Mob species registration module.
return function(core, feed_from_player, common_properties, grazer_food_items, cow_food_nodes, cow_food_top_only, cow_food_regrowth, wolf_food_items)
	core.register_native_mob("freeminer:rabbit", {
		initial_properties = common_properties({
			hp_max = 5, physical = true, collide_with_objects = false,
			collisionbox = {-0.268, -0.5, -0.268, 0.268, 0.167, 0.268},
			selectionbox = {-0.30, -0.5, -0.30, 0.30, 0.2, 0.30},
			visual = "mesh", mesh = "fm_mob_rabbit.b3d", textures = {"fm_mob_rabbit.png"},
		}),
		behavior = "wander", walk_speed = 0.8, jump_height = 1.5, drop_height = 2, decision_interval = 0.25,
		attacker_memory_flee = true,
		weight = 0.5, fall_damage_speed = 8, fall_damage_per_speed = 0.35,
		animation_idle_start = 1, animation_idle_end = 15, animation_idle_fps = 15,
		animation_walk_start = 16, animation_walk_end = 24, animation_walk_fps = 15,
		growth_seconds = 900, growth_initial_scale = 0.5,
		food_items = grazer_food_items, food_nodes = cow_food_nodes, food_nodes_top_only = cow_food_top_only,
		food_node_regrowth = cow_food_regrowth, food_hunger = 25,
		hunger_max = 100, hunger_initial = 75, hunger_drain = 0.05,
		starvation_damage = 0.15, flee_players = true, flee_radius = 5,
		flee_species = {"freeminer:wolf", "freeminer:snow_wolf"}, wander = true,
		spawn_min_level = 1, spawn_max_level = 3,
		spawn_min_temperature = -10, spawn_max_temperature = 45,
		home_radius = 48,
		spawn_max_population = 48, spawn_max_per_block = 3,
		spawn_level_spread = 512, spawn_level_octaves = 3, spawn_level_salt = 97,
		on_rightclick = function(self, clicker) feed_from_player(self, clicker) end,
	})

	-- Explicitly spawned reproduction fixture for the one-parent birth path.
	-- It has no natural spawn rule and remains available to administrators only.
	local asexual_test = table.copy(core.registered_native_mobs["freeminer:rabbit"])
	asexual_test.initial_properties = table.copy(asexual_test.initial_properties)
	asexual_test.initial_properties.textures = {
		"(fm_mob_rabbit.png^[colorize:#65a844:100)",
	}
	asexual_test.reproduction = {
		enabled = true,
		asexual = true,
		allow_wild = false,
		radius = 4,
		reach = 1,
		satiety = 85,
		cost = 20,
		cooldown = 300,
		child_level = 1,
	}
	asexual_test.genome = core.registered_native_mobs["freeminer:cow"].genome
	asexual_test.spawn_max_population = 8
	asexual_test.spawn_max_per_block = 8
	core.register_native_mob("freeminer:asexual_test", asexual_test)

	local snow_hare = table.copy(core.registered_native_mobs["freeminer:rabbit"])
	snow_hare.initial_properties = table.copy(snow_hare.initial_properties)
	snow_hare.initial_properties.textures = {
		"(fm_mob_rabbit.png^[colorize:#f2f5fa:100)"
	}
	snow_hare.flee_species = {"freeminer:wolf", "freeminer:snow_wolf"}
	snow_hare.home_radius = 48
	snow_hare.temperature_seek = true
	snow_hare.comfort_min_temperature = -10
	snow_hare.comfort_max_temperature = 20
	snow_hare.comfort_seek_delay = 8
	snow_hare.comfort_dwell_seconds = 12
	snow_hare.comfort_return_margin = 2
	snow_hare.spawn_min_level = 1
	snow_hare.spawn_max_level = 3
	snow_hare.spawn_min_temperature = -25
	snow_hare.spawn_max_temperature = 30
	snow_hare.spawn_level_salt = 131
	snow_hare.spawn_max_population = 20
	snow_hare.spawn_max_per_block = 2
	core.register_native_mob("freeminer:snow_hare", snow_hare)

	local dune_hare = table.copy(core.registered_native_mobs["freeminer:rabbit"])
	dune_hare.initial_properties = table.copy(dune_hare.initial_properties)
	dune_hare.initial_properties.textures = {
		"(fm_mob_rabbit.png^[colorize:#c69b62:85)"
	}
	dune_hare.flee_species = {"freeminer:wolf", "freeminer:snow_wolf"}
	dune_hare.home_radius = 40
	dune_hare.temperature_seek = true
	dune_hare.comfort_min_temperature = 18
	dune_hare.comfort_max_temperature = 42
	dune_hare.comfort_seek_delay = 8
	dune_hare.comfort_dwell_seconds = 12
	dune_hare.comfort_return_margin = 2
	dune_hare.spawn_min_level = 1
	dune_hare.spawn_max_level = 3
	dune_hare.spawn_min_temperature = 20
	dune_hare.spawn_max_temperature = 100
	dune_hare.spawn_min_humidity = 0
	dune_hare.spawn_max_humidity = 45
	dune_hare.spawn_level_salt = 157
	dune_hare.spawn_max_population = 16
	dune_hare.spawn_max_per_block = 2
	core.register_native_mob("freeminer:dune_hare", dune_hare)

	-- Use the locally available Animalia fox model for the desert fox; it hunts
	-- dune hares and rabbits but keeps the shared small-predator population cap.
	local desert_fox = table.copy(core.registered_native_mobs["freeminer:cat"])
	desert_fox.initial_properties = table.copy(desert_fox.initial_properties)
	desert_fox.initial_properties.visual = "mesh"
	desert_fox.initial_properties.mesh = "fm_mob_fox.b3d"
	desert_fox.initial_properties.textures = {"fm_mob_fox.png"}
	desert_fox.initial_properties.visual_size = {x = 10, y = 10}
	desert_fox.animation_idle_start = 1
	desert_fox.animation_idle_end = 39
	desert_fox.animation_idle_fps = 10
	desert_fox.animation_walk_start = 41
	desert_fox.animation_walk_end = 59
	desert_fox.animation_walk_fps = 30
	desert_fox.animation_run_start = 41
	desert_fox.animation_run_end = 59
	desert_fox.animation_run_fps = 45
	desert_fox.initial_properties.collisionbox = {-0.35, -0.35, -0.35, 0.35, 0.15, 0.35}
	desert_fox.initial_properties.selectionbox = {-0.4, -0.4, -0.4, 0.4, 0.2, 0.4}
	desert_fox.behavior = "rat" -- Reuse the validated den and carried-food routines.
	desert_fox.home_radius = 32
	desert_fox.den_search_radius = 16
	desert_fox.den_search_interval = 30
	desert_fox.den_roof_distance = 3
	-- Reuse den routing for a shaded daytime rest site, requiring natural stone
	-- for the floor, roof and one adjacent wall.
	desert_fox.den_required_group = "stone"
	desert_fox.den_require_dark = false
	desert_fox.den_cache_radius = 2
	desert_fox.den_collect_fraction = 0.95
	desert_fox.den_cache_capacity = 4
	desert_fox.walk_speed = 0.9
	desert_fox.jump_height = 1.25
	desert_fox.drop_height = 2
	desert_fox.food_items = wolf_food_items
	desert_fox.food_nodes = {}
	desert_fox.food_hunger = 30
	desert_fox.hunt_species = {"freeminer:dune_hare", "freeminer:rabbit"}
	desert_fox.hunt_radius = 12
	desert_fox.hunt_reach = 1.1
	desert_fox.hunt_damage = 2
	desert_fox.hunt_interval = 2.5
	desert_fox.hunt_duration = 12
	desert_fox.hunt_leash = 24
	desert_fox.hunt_territory_radius = 32
	desert_fox.spawn_min_level = 2
	desert_fox.spawn_max_level = 4
	desert_fox.spawn_min_temperature = 20
	desert_fox.spawn_max_temperature = 75
	desert_fox.spawn_min_humidity = 0
	desert_fox.spawn_max_humidity = 45
	desert_fox.comfort_min_temperature = 18
	desert_fox.comfort_max_temperature = 42
	desert_fox.temperature_seek = true
	desert_fox.comfort_seek_delay = 10
	desert_fox.comfort_dwell_seconds = 15
	desert_fox.comfort_return_margin = 2
	desert_fox.home_rest_hot_above = 38
	desert_fox.hunt_recovery_below_hp = 0.7
	desert_fox.hunt_recovery_seconds = 8
	desert_fox.spawn_max_population = 8
	desert_fox.spawn_max_per_block = 1
	core.register_native_mob("freeminer:desert_fox", desert_fox)

	core.register_native_mob("freeminer:sheep", {
		initial_properties = common_properties({
				hp_max = 12,
				physical = true,
				collide_with_objects = true,
				collisionbox = {-0.5, -1, -0.5, 0.5, 0.3, 0.5},
				selectionbox = {-0.5, -1, -0.5, 0.5, 0.3, 0.5},
				visual = "mesh",
				mesh = "fm_mob_sheep.b3d",
				textures = {"fm_mob_sheep_base.png^fm_mob_sheep_wool.png"},
		}),
		behavior = "cow", attacker_memory_flee = true, home_radius = 48,
		groups = {"grazing_herd"}, herd_groups = {"grazing_herd"},
		water_max = 100, water_initial = 0, water_drain = 0.1,
		water_drink_amount = 35, water_damage = 0.05, water_damage_start_fraction = 0.9,
		water_seek_fraction = 0.4, water_seek_radius = 12,
		weight = 1.1, fall_damage_speed = 8.5, fall_damage_per_speed = 0.5,
		hazard_avoid_radius = 4, hazard_avoid_cost = 2, herd_strength = 0.65,
		reproduction = {
			enabled = true,
			allow_wild = true,
			radius = 8,
			reach = 1.5,
			satiety = 85,
			cost = 20,
			cooldown = 3600,
			gestation_seconds = 300,
			child_level = 1,
		},
		genome = {
			caution = {minimum = -500, maximum = 500, founder_minimum = -200,
				founder_maximum = 200, mutation_chance = 10,
				mutation_step_minimum = 5, mutation_step_maximum = 20},
			herd_range = {minimum = -300, maximum = 300,
				founder_minimum = -150, founder_maximum = 150,
				mutation_chance = 10, mutation_step_minimum = 5, mutation_step_maximum = 20},
		},
		juvenile_herd_strength = 0.85, herd_radius = 10, herd_spacing = 1.5,
		parent_follow_distance = 5, walk_speed = 0.8, jump_height = 1.25, drop_height = 2,
		decision_interval = 0.25, animation_idle_start = 0, animation_idle_end = 80,
		animation_idle_fps = 15, animation_walk_start = 81, animation_walk_end = 100,
		animation_walk_fps = 15, growth_seconds = 1200, growth_initial_scale = 0.5,
		food_items = grazer_food_items, food_nodes = cow_food_nodes,
		food_nodes_top_only = cow_food_top_only, food_node_regrowth = cow_food_regrowth,
		food_hunger = 30, hunger_max = 100, hunger_initial = 85, hunger_drain = 0.04,
		starvation_damage = 0.15, flee_players = true,
		flee_species = {"freeminer:wolf", "freeminer:snow_wolf"}, flee_radius = 4,
		hearing_radius = 24, hearing_species = {"freeminer:cow", "freeminer:sheep"},
		alarm_radius = 24, alarm_strength = 1.2, alarm_threshold = 0.35,
		alarm_interval = 2, alarm_on_impact = true, alarm_impact_speed = 6,
		on_alarm = function(self) local pos = self.object and self.object
				: get_pos() if pos then core.sound_play("fm_mob_sheep_alarm",
						  {
								  pos = pos,
								  gain = 0.35,
								  max_hear_distance = 20,
						  },
						  true) end end,
		wander = true, spawn_min_temperature = -10, spawn_max_temperature = 45,
		on_rightclick = function(self, clicker) feed_from_player(self, clicker) end,
		on_death = function(self) local pos = self.object
				: get_pos() if pos then core.add_item(pos, "freeminer_mobs:raw_mutton")
						  end end,
	})

	local highland_sheep = table.copy(core.registered_native_mobs["freeminer:sheep"])
	highland_sheep.spawn_min_temperature = -25
	highland_sheep.spawn_max_temperature = 20
	highland_sheep.home_radius = 64
	highland_sheep.temperature_seek = true
	highland_sheep.comfort_min_temperature = 0
	highland_sheep.comfort_max_temperature = 14
	highland_sheep.comfort_seek_delay = 8
	highland_sheep.comfort_dwell_seconds = 12
	highland_sheep.comfort_return_margin = 2
	highland_sheep.spawn_max_population = 24
	highland_sheep.spawn_max_per_block = 2
	core.register_native_mob("freeminer:highland_sheep", highland_sheep)

	-- Reuse the available livestock mesh for the cliff-goat profile until a
	-- dedicated goat model is available.
	local cliff_goat = table.copy(core.registered_native_mobs["freeminer:sheep"])
	cliff_goat.initial_properties = table.copy(cliff_goat.initial_properties)
	cliff_goat.initial_properties.textures = {
		"(fm_mob_sheep_base.png^[colorize:#8d7862:80)^(fm_mob_sheep_wool.png^[colorize:#a88c6c:60)",
	}
	cliff_goat.home_radius = 48
	cliff_goat.jump_height = 1.5
	cliff_goat.drop_height = 1
	cliff_goat.spawn_min_temperature = -15
	cliff_goat.spawn_max_temperature = 25
	cliff_goat.temperature_seek = true
	cliff_goat.comfort_min_temperature = 0
	cliff_goat.comfort_max_temperature = 18
	cliff_goat.comfort_seek_delay = 8
	cliff_goat.comfort_dwell_seconds = 12
	cliff_goat.comfort_return_margin = 2
	cliff_goat.spawn_max_population = 16
	cliff_goat.spawn_max_per_block = 2
	core.register_native_mob("freeminer:cliff_goat", cliff_goat)

end
