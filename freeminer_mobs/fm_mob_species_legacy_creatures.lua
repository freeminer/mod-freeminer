-- Native role replacements for optional legacy butterfly, jellyfish and turtle mods.
return function(core, feed_from_player, common_properties, bird_food_items,
		grazer_food_items, cow_food_nodes, cow_food_top_only,
		cow_food_regrowth)
	local butterfly = table.copy(core.registered_native_mobs["freeminer:bird"])
	butterfly.initial_properties = table.copy(butterfly.initial_properties)
	butterfly.initial_properties.mesh = "fm_mob_butterfly.x"
	butterfly.initial_properties.textures = {"fm_mob_butterfly.png"}
	butterfly.initial_properties.visual_size = {x = 0.9, y = 0.9}
	butterfly.initial_properties.collisionbox = {
		-0.18, -0.15, -0.18, 0.18, 0.15, 0.18,
	}
	butterfly.initial_properties.selectionbox = {
		-0.22, -0.18, -0.22, 0.22, 0.18, 0.22,
	}
	butterfly.initial_properties = common_properties(butterfly.initial_properties)
	butterfly.groups = {"insect", "flying_insect"}
	butterfly.food_items = bird_food_items
	butterfly.food_nodes = {"group:flower"}
	butterfly.growth_seconds = 0
	butterfly.growth_initial_scale = 1
	butterfly.home_radius = 16
	butterfly.flight_distance = 8
	butterfly.flight_duration = 3
	butterfly.drop_height = -1
	butterfly.animation_idle_start = 0
	butterfly.animation_idle_end = 90
	butterfly.animation_idle_fps = 15
	butterfly.animation_walk_start = 0
	butterfly.animation_walk_end = 90
	butterfly.animation_walk_fps = 24
	butterfly.animation_flight_start = 0
	butterfly.animation_flight_end = 90
	butterfly.animation_flight_fps = 30
	butterfly.spawn_min_temperature = 5
	butterfly.spawn_max_temperature = 45
	butterfly.spawn_min_humidity = 20
	butterfly.spawn_max_humidity = 100
	butterfly.on_rightclick = function(self, clicker)
		feed_from_player(self, clicker)
	end
	core.register_native_mob("freeminer:butterfly", butterfly)

	local jellyfish = table.copy(core.registered_native_mobs["freeminer:fish"])
	jellyfish.initial_properties = table.copy(jellyfish.initial_properties)
	jellyfish.initial_properties.mesh = "fm_mob_jellyfish.b3d"
	jellyfish.initial_properties.textures = {"fm_mob_jellyfish.png"}
	jellyfish.initial_properties.visual_size = {x = 1, y = 1}
	jellyfish.initial_properties.hp_max = 10
	jellyfish.initial_properties.collisionbox = {
		-0.18, -0.3, -0.18, 0.18, 0.3, 0.18,
	}
	jellyfish.initial_properties.selectionbox = {
		-0.22, -0.34, -0.22, 0.22, 0.34, 0.22,
	}
	jellyfish.initial_properties = common_properties(jellyfish.initial_properties)
	jellyfish.groups = {"aquatic_prey"}
	jellyfish.food_items = {}
	jellyfish.food_nodes = nil
	jellyfish.hunger_max = 0
	jellyfish.hunger_initial = 0
	jellyfish.hunger_drain = 0
	jellyfish.starvation_damage = 0
	jellyfish.growth_seconds = 0
	jellyfish.growth_initial_scale = 1
	jellyfish.animation_idle_fps = 0
	jellyfish.animation_walk_fps = 0
	jellyfish.spawn_min_temperature = 5
	jellyfish.spawn_max_temperature = 40
	jellyfish.on_death = nil
	core.register_native_mob("freeminer:jellyfish", jellyfish)

	local turtle_texture = table.concat({
		"fm_mob_turtle_1.png", "fm_mob_turtle_2.png",
		"fm_mob_turtle_3.png", "fm_mob_turtle_4.png",
		"fm_mob_turtle_5.png", "fm_mob_turtle_6.png",
		"fm_mob_turtle_7.png",
	}, "^")
	local turtle = {
		initial_properties = common_properties({
			hp_max = 20,
			physical = true,
			collide_with_objects = true,
			collisionbox = {-0.4, 0, -0.4, 0.4, 0.35, 0.4},
			selectionbox = {-0.45, -0.05, -0.45, 0.45, 0.4, 0.45},
			visual = "mesh",
			mesh = "fm_mob_turtle.x",
			textures = {turtle_texture},
		}),
		behavior = "cow",
		amphibious = true,
		breathes_in_air = true,
		breathes_in_water = true,
		groups = {"reptile"},
		weight = 1.5,
		walk_speed = 0.35,
		jump_height = 0,
		drop_height = 1,
		wander = true,
		home_radius = 24,
		food_nodes = cow_food_nodes,
		food_nodes_top_only = cow_food_top_only,
		food_node_regrowth = cow_food_regrowth,
		food_items = grazer_food_items,
		food_hunger = 25,
		food_interval = 10,
		hunger_max = 100,
		hunger_initial = 80,
		hunger_drain = 0.02,
		starvation_damage = 0.05,
		spawn_min_temperature = 8,
		spawn_max_temperature = 38,
		animation_idle_start = 1,
		animation_idle_end = 50,
		animation_idle_fps = 24,
		animation_walk_start = 60,
		animation_walk_end = 90,
		animation_walk_fps = 24,
		animation_run_start = 60,
		animation_run_end = 90,
		animation_run_fps = 24,
		flee_species = {"freeminer:wolf", "freeminer:snow_wolf",
			"freeminer:swamp_ambush_predator"},
		flee_radius = 8,
		attacker_memory_flee = true,
		on_rightclick = function(self, clicker)
			feed_from_player(self, clicker)
		end,
	}
	core.register_native_mob("freeminer:turtle", turtle)

	local sea_turtle = table.copy(turtle)
	sea_turtle.initial_properties = table.copy(turtle.initial_properties)
	sea_turtle.initial_properties.visual_size = {x = 2, y = 2}
	sea_turtle.initial_properties.collisionbox = {
		-0.8, 0, -0.8, 0.8, 0.7, 0.8,
	}
	sea_turtle.initial_properties.selectionbox = {
		-0.85, -0.05, -0.85, 0.85, 0.75, 0.85,
	}
	sea_turtle.walk_speed = 1
	sea_turtle.home_radius = 48
	sea_turtle.weight = 2.5
	sea_turtle.spawn_min_temperature = 10
	sea_turtle.spawn_max_temperature = 40
	core.register_native_mob("freeminer:sea_turtle", sea_turtle)
end
