-- Mob species registration module.
return function(core, feed_from_player, common_properties, bird_food_items, model_yaw_offsets)
	core.register_native_mob("freeminer:bird", {
		initial_properties = common_properties({
			hp_max = 6,
			physical = true,
			collide_with_objects = false,
			collisionbox = {-0.3, -0.75, -0.3, 0.3, 0.1, 0.3},
			selectionbox = {-0.35, -0.8, -0.35, 0.35, 0.15, 0.35},
			visual = "mesh",
			mesh = "fm_mob_bird.b3d",
			textures = {"fm_mob_bird.png"},
		}),
		behavior = "bird",
		attacker_memory_flee = true,
		hazard_avoid_radius = 4, hazard_avoid_cost = 2,
		roost_at_home = true,
		roost_time_start = 18000,
		roost_time_end = 6000,
		roost_time_variation = 1200,
		home_radius = 24,
		jump_height = 1.25,
		drop_height = -1,
		flight_distance = 10,
		flight_duration = 4.5,
		flight_cooldown = 8,
		growth_seconds = 900,
		growth_initial_scale = 0.5,
		animation_idle_start = 1, animation_idle_end = 30, animation_idle_fps = 28,
		animation_walk_start = 71, animation_walk_end = 90, animation_walk_fps = 24,
		walk_speed = 1.2,
		run_speed = 1.8,
		decision_interval = 0.25,
		sensing_radius = 10,
		food_radius = 6,
		food_items = bird_food_items,
		food_nodes = {"group:flower"},
		food_hunger = 20,
		hunger_max = 100,
		hunger_initial = 70,
		hunger_drain = 0.06,
		starvation_damage = 0.2,
		spawn_min_level = 1,
		spawn_max_level = 5,
		spawn_min_temperature = -5,
		spawn_max_temperature = 70,
		spawn_level_spread = 384,
		spawn_level_octaves = 4,
		spawn_level_persistence = 0.5,
		spawn_level_salt = 53,
		level_hp_multiplier = 0.04,
		level_speed_multiplier = 0.04,
		flee_players = true,
		flee_radius = 8,
		wander = true,
		on_rightclick = function(self, clicker)
			feed_from_player(self, clicker)
		end,
	})

	-- Cave bats reuse bounded bird flight and hang from checked ceilings to roost.
	local cave_bat = table.copy(core.registered_native_mobs["freeminer:bird"])
	cave_bat.initial_properties = table.copy(cave_bat.initial_properties)
	cave_bat.initial_properties.collisionbox = {-0.4, -0.4, -0.4, 0.4, 0.4, 0.4}
	cave_bat.initial_properties.selectionbox = {-0.45, -0.45, -0.45, 0.45, 0.45, 0.45}
	cave_bat.initial_properties.mesh = "fm_mob_bat.b3d"
	cave_bat.initial_properties.textures = {"fm_mob_bat.png"}
	cave_bat.initial_properties.automatic_face_movement_dir =
			model_yaw_offsets[cave_bat.initial_properties.mesh]
	cave_bat.animation_idle_start = 30
	cave_bat.animation_idle_end = 59
	cave_bat.animation_idle_fps = 24
	cave_bat.animation_walk_start = 30
	cave_bat.animation_walk_end = 59
	cave_bat.animation_walk_fps = 24
	cave_bat.animation_flight_start = 30
	cave_bat.animation_flight_end = 59
	cave_bat.animation_flight_fps = 24
	cave_bat.roost_animation_start = 30
	cave_bat.roost_animation_end = 30
	cave_bat.roost_animation_fps = 1
	cave_bat.roost_at_home = true
	cave_bat.roost_hanging = true
	cave_bat.roost_time_start = 6000
	cave_bat.roost_time_end = 18000
	cave_bat.roost_time_variation = 900
	cave_bat.home_radius = 32
	cave_bat.flight_distance = 12
	cave_bat.flight_duration = 5
	cave_bat.flight_cooldown = 10
	cave_bat.food_items = {}
	cave_bat.food_nodes = {}
	cave_bat.hunger_max = 0
	cave_bat.hunger_initial = 0
	cave_bat.hunger_drain = 0
	cave_bat.starvation_damage = 0
	cave_bat.on_rightclick = nil
	-- Cave bats can use the native insect food web even when optional animal
	-- mods are absent. The native prey need not be eaten to keep the bat alive.
	cave_bat.hunt_groups = {"insect"}
	cave_bat.hunt_when_satiated = true
	cave_bat.hunt_radius = 8
	cave_bat.hunt_reach = 1.2
	cave_bat.hunt_damage = 1
	cave_bat.hunt_interval = 2.5
	cave_bat.hunt_duration = 8
	cave_bat.hunt_leash = 10
	cave_bat.hunt_time_min = 0.75
	cave_bat.hunt_time_max = 0.25
	cave_bat.spawn_min_temperature = -10
	cave_bat.spawn_max_temperature = 35
	cave_bat.spawn_max_population = 24
	cave_bat.spawn_max_per_block = 2
	if core.get_modpath("mobs_animal") and
			core.registered_entities["mobs_animal:bee"] and
			core.registered_items["mobs:honey"] then
		-- Optional Mobs Animal integration: bats can also hunt bees and eat their
		-- honey drops when hungry.
		cave_bat.hunt_lua_entities = {"mobs_animal:bee"}
		cave_bat.can_hunt_lua = function(self, object, entity)
			return true
		end
		cave_bat.hunt_when_satiated = true
		cave_bat.hunt_radius = 8
		cave_bat.hunt_reach = 1.2
		cave_bat.hunt_damage = 1
		cave_bat.hunt_interval = 2.5
		cave_bat.hunt_duration = 8
		cave_bat.hunt_leash = 10
		cave_bat.hunt_time_min = 0.75
		cave_bat.hunt_time_max = 0.25
		cave_bat.food_items = {"mobs:honey"}
		cave_bat.food_hunger = 25
		cave_bat.hunger_max = 100
		cave_bat.hunger_initial = 65
		cave_bat.hunger_drain = 0.04
	end
	core.register_native_mob("freeminer:cave_bat", cave_bat)

	local cinder_bat = table.copy(cave_bat)
	cinder_bat.initial_properties = table.copy(cave_bat.initial_properties)
	cinder_bat.initial_properties.textures =
		{"(fm_mob_bat.png^[colorize:#b7421d:70)"}
	cinder_bat.spawn_min_temperature = 28
	cinder_bat.spawn_max_temperature = 100
	cinder_bat.spawn_min_humidity = 0
	cinder_bat.spawn_max_humidity = 80
	cinder_bat.spawn_max_population = 8
	cinder_bat.spawn_max_per_block = 1
	cinder_bat.hunt_groups = {"insect"}
	cinder_bat.hunt_radius = 8
	cinder_bat.hunt_reach = 1.2
	cinder_bat.hunt_damage = 1
	cinder_bat.hunt_when_satiated = false
	cinder_bat.hunt_interval = 2.5
	cinder_bat.hunt_duration = 8
	cinder_bat.hunt_leash = 10
	cinder_bat.hunt_time_min = 0.75
	cinder_bat.hunt_time_max = 0.25
	cinder_bat.food_items = {"freeminer_mobs:raw_insect"}
	if core.registered_items["mobs:honey"] then
		cinder_bat.food_items[#cinder_bat.food_items + 1] = "mobs:honey"
	end
	cinder_bat.food_hunger = 25
	cinder_bat.hunger_max = 100
	cinder_bat.hunger_initial = 65
	cinder_bat.hunger_drain = 0.04
	cinder_bat.starvation_damage = 0.1
	core.register_native_mob("freeminer:cinder_bat", cinder_bat)

	local reed_bird = table.copy(core.registered_native_mobs["freeminer:bird"])
	reed_bird.spawn_min_temperature = 5
	reed_bird.spawn_max_temperature = 70
	reed_bird.spawn_min_humidity = 50
	reed_bird.spawn_max_humidity = 100
	reed_bird.home_radius = 24
	reed_bird.spawn_max_population = 32
	reed_bird.spawn_max_per_block = 2
	core.register_native_mob("freeminer:reed_bird", reed_bird)

	core.register_native_mob("freeminer:gull", {
		initial_properties = common_properties({
			hp_max = 6, physical = true, collide_with_objects = false,
			collisionbox = {-0.5, -0.3, -0.5, 0.5, 0.3, 0.5},
			selectionbox = {-0.5, -0.3, -0.5, 0.5, 0.3, 0.5},
			visual = "mesh", mesh = "fm_mob_gull.b3d",
			visual_size = {x = 0.5, y = 0.5},
			textures = {"fm_mob_gull.png"},
		}),
		behavior = "bird", attacker_memory_flee = true,
		roost_at_home = true, roost_time_start = 18000,
		hazard_avoid_radius = 4, hazard_avoid_cost = 2,
		roost_time_end = 6000, roost_time_variation = 1800, home_radius = 24,
		walk_speed = 1.2, jump_height = 1.25, drop_height = -1,
		flight_distance = 14, flight_duration = 5.5, flight_cooldown = 8,
		decision_interval = 0.25,
		animation_idle_start = 1, animation_idle_end = 95, animation_idle_fps = 24,
		animation_walk_start = 1, animation_walk_end = 95, animation_walk_fps = 24,
		growth_seconds = 900, growth_initial_scale = 0.5,
		food_items = bird_food_items, food_nodes = {"group:flower"}, food_hunger = 20,
		hunger_max = 100, hunger_initial = 70, hunger_drain = 0.06,
		starvation_damage = 0.2, flee_players = true, flee_radius = 8, wander = true,
		spawn_min_temperature = -5, spawn_max_temperature = 70,
		spawn_max_population = 32, spawn_max_per_block = 2,
		on_rightclick = function(self, clicker) feed_from_player(self, clicker) end,
	})

end
