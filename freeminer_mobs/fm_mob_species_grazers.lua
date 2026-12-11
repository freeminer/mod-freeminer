-- Mob species registration module.
return function(core, feed_from_player, common_properties, grazer_food_items, cow_food_nodes, cow_food_top_only, cow_food_regrowth)
	-- A rocky-gully grazer reuses the rat's bounded den search and short-range
	-- foraging, but responds only to configured predators and human approach.
	local rock_hyrax = table.copy(core.registered_native_mobs["freeminer:rat"])
	rock_hyrax.initial_properties = table.copy(rock_hyrax.initial_properties)
	rock_hyrax.initial_properties.visual = "mesh"
	rock_hyrax.initial_properties.mesh = "fm_mob_rock_hyrax.b3d"
	rock_hyrax.initial_properties.visual_size = {x = 10, y = 10}
	rock_hyrax.initial_properties.collisionbox = {
		-0.3, -0.25, -0.3, 0.3, 0.2, 0.3,
	}
	rock_hyrax.initial_properties.selectionbox = {
		-0.34, -0.3, -0.34, 0.34, 0.25, 0.34,
	}
	rock_hyrax.initial_properties.textures = {
		"(fm_mob_rock_hyrax.png^[colorize:#987c5e:55)",
	}
	rock_hyrax.animation_idle_start = 1
	rock_hyrax.animation_idle_end = 59
	rock_hyrax.animation_idle_fps = 10
	rock_hyrax.animation_walk_start = 70
	rock_hyrax.animation_walk_end = 89
	rock_hyrax.animation_walk_fps = 30
	rock_hyrax.animation_run_start = 100
	rock_hyrax.animation_run_end = 119
	rock_hyrax.animation_run_fps = 45
	rock_hyrax.home_radius = 20
	rock_hyrax.den_search_radius = 16
	rock_hyrax.den_roof_distance = 2
	rock_hyrax.den_required_group = "stone"
	rock_hyrax.flee_to_den = true
	rock_hyrax.den_cache_radius = 2
	rock_hyrax.food_radius = 6
	rock_hyrax.food_items = grazer_food_items
	rock_hyrax.food_nodes = cow_food_nodes
	rock_hyrax.food_nodes_top_only = cow_food_top_only
	rock_hyrax.food_node_regrowth = cow_food_regrowth
	rock_hyrax.walk_speed = 0.7
	rock_hyrax.flee_all_native_mobs = false
	rock_hyrax.flee_species = {
		"freeminer:wolf", "freeminer:snow_wolf", "freeminer:bramble_prowler",
	}
	rock_hyrax.spawn_min_temperature = -5
	rock_hyrax.spawn_max_temperature = 35
	rock_hyrax.spawn_min_humidity = 15
	rock_hyrax.spawn_level_salt = 89
	rock_hyrax.spawn_max_population = 20
	rock_hyrax.spawn_max_per_block = 2
	rock_hyrax.brain_mode = "rules"
	rock_hyrax.brain_model = ""
	rock_hyrax.brain_inherit = false
	rock_hyrax.brain_mutation_chance = 0
	rock_hyrax.on_rightclick = function(self, clicker)
		if feed_from_player(self, clicker) then
			return
		end
		if clicker and clicker:is_player() then
			core.chat_send_player(clicker:get_player_name(),
					"The rock hyrax retreats toward its shelter.")
		end
	end
	core.register_native_mob("freeminer:rock_hyrax", rock_hyrax)

	core.register_native_mob("freeminer:cow", {
		initial_properties = common_properties({
				hp_max = 20,
				physical = true,
				collide_with_objects = true,
				collisionbox = {-0.4, -0.01, -0.4, 0.4, 1.2, 0.4},
				selectionbox = {-0.45, -0.01, -0.45, 0.45, 1.25, 0.45},
				visual = "mesh",
				mesh = "fm_mob_cow.b3d",
				textures = {"fm_mob_cow.png"},
		}),
		behavior = "cow", home_radius = 48, hazard_avoid_radius = 4, hazard_avoid_cost = 2,
		groups = {"grazing_herd"}, herd_groups = {"grazing_herd"},
		water_max = 100, water_initial = 0, water_drain = 0.1,
		water_drink_amount = 35, water_damage = 0.05, water_damage_start_fraction = 0.9,
		water_seek_fraction = 0.4, water_seek_radius = 12,
		weight = 2.5, fall_damage_speed = 8, fall_damage_per_speed = 0.65,
		attacker_memory_flee = true, herd_strength = 0.35, juvenile_herd_strength = 0.55,
		herd_radius = 12, herd_spacing = 2, parent_follow_distance = 4,
		temperature_seek = true, comfort_min_temperature = 12, comfort_max_temperature = 30,
		comfort_seek_delay = 5, comfort_dwell_seconds = 10, comfort_return_margin = 1,
		home_rest_hot_above = 38,
		jump_height = 1.25, drop_height = 2, growth_seconds = 1200,
		growth_initial_scale = 0.5, animation_idle_start = 35, animation_idle_end = 75,
		animation_idle_fps = 20, animation_walk_start = 85, animation_walk_end = 114,
		animation_walk_fps = 20, walk_speed = 0.8, decision_interval = 0.25,
		sensing_radius = 12, food_radius = 5, food_nodes = cow_food_nodes,
		food_nodes_top_only = cow_food_top_only, food_node_regrowth = cow_food_regrowth,
		food_items = grazer_food_items, food_hunger = 30, food_interval = 8,
		food_seek_fraction = 1, hunger_max = 100, hunger_initial = 85, hunger_drain = 0.04,
		starvation_damage = 0.15, spawn_min_level = 1, hearing_radius = 24,
		hearing_species = {"freeminer:cow", "freeminer:sheep"}, alarm_radius = 24,
		alarm_strength = 1.2, alarm_threshold = 0.35, alarm_interval = 2,
		alarm_on_impact = true, alarm_impact_speed = 6, spawn_max_level = 4,
		spawn_min_temperature = 8, spawn_max_temperature = 48, spawn_min_humidity = 20,
		spawn_max_humidity = 85, spawn_max_population = 64, spawn_max_per_block = 3,
		spawn_level_spread = 768, spawn_level_octaves = 3, spawn_level_persistence = 0.5,
		spawn_level_salt = 37, level_hp_multiplier = 0.08, level_speed_multiplier = 0.02,
		reproduction =
				{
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
		genome =
				{
						size = {minimum = -100, maximum = 100, founder_minimum = -40,
								founder_maximum = 40, mutation_chance = 20,
								mutation_step_minimum = 2, mutation_step_maximum = 8},
						speed = {minimum = -100, maximum = 100, founder_minimum = -30,
								founder_maximum = 30, mutation_chance = 10,
								mutation_step_minimum = 1, mutation_step_maximum = 5},
						metabolism = {minimum = -100, maximum = 100, founder_minimum = -20,
								founder_maximum = 20, mutation_chance = 10,
								mutation_step_minimum = 1, mutation_step_maximum = 3},
						thermal_tolerance = {minimum = -200, maximum = 200,
								founder_minimum = -50, founder_maximum = 50,
								mutation_chance = 10, mutation_step_minimum = 1,
								mutation_step_maximum = 5},
						caution = {minimum = -500, maximum = 500, founder_minimum = -200,
								founder_maximum = 200, mutation_chance = 10,
								mutation_step_minimum = 5, mutation_step_maximum = 20},
						herd_range = {minimum = -300, maximum = 300, founder_minimum = -150,
								founder_maximum = 150, mutation_chance = 10,
								mutation_step_minimum = 5, mutation_step_maximum = 20},
				},
		knockback_enabled = true, knockback_scale = 1.2, flee_players = true,
		flee_species = {"freeminer:wolf", "freeminer:snow_wolf"}, flee_radius = 4,
		on_alarm = function(self) local pos = self.object and self.object
				: get_pos() if pos then core.sound_play("fm_mob_cow_alarm",
						  {
								  pos = pos,
								  gain = 0.35,
								  max_hear_distance = 20,
						  },
						  true) end end,
		weight = 8, wander = true, growth_seconds = 1200, growth_initial_scale = 0.5,
		parent_follow_distance = 4,
		on_rightclick = function(self, clicker) feed_from_player(self, clicker) end,
		on_death = function(self) local pos = self.object
				: get_pos() if pos then core.add_item(pos, "freeminer_mobs:raw_beef") end end,
	})

	-- Savanna grazers share cow behavior while using dry-country forage and habitat.
	local savanna_grazer = table.copy(core.registered_native_mobs["freeminer:cow"])
	savanna_grazer.initial_properties = table.copy(savanna_grazer.initial_properties)
	local savanna_food_nodes = {
		"group:dry_grass", "group:mob_cactus", "group:flower", "group:leaves",
	}
	local savanna_food_top_only = {"group:mob_cactus"}
	local savanna_food_regrowth = {}
	for i = 1, 5 do
		local dry_grass = "default:dry_grass_" .. i
		if core.registered_nodes[dry_grass] then
			savanna_food_nodes[#savanna_food_nodes + 1] = dry_grass
			if i > 1 and core.registered_nodes["default:dry_grass_1"] then
				savanna_food_regrowth[dry_grass] = "default:dry_grass_1"
			end
		end
	end
	if core.registered_nodes["default:cactus"] then
		savanna_food_nodes[#savanna_food_nodes + 1] = "default:cactus"
		savanna_food_top_only[#savanna_food_top_only + 1] = "default:cactus"
	end
	for _, entry in ipairs({
		{"default:dirt_with_dry_grass", "default:dirt"},
		{"default:dry_dirt_with_dry_grass", "default:dry_dirt"},
	}) do
		if core.registered_nodes[entry[1]] and core.registered_nodes[entry[2]] then
			savanna_food_nodes[#savanna_food_nodes + 1] = entry[1]
			savanna_food_regrowth[entry[1]] = entry[2]
		end
	end
	savanna_grazer.food_nodes = savanna_food_nodes
	savanna_grazer.food_nodes_top_only = savanna_food_top_only
	savanna_grazer.food_node_regrowth = savanna_food_regrowth
	savanna_grazer.spawn_min_temperature = 25
	savanna_grazer.spawn_max_temperature = 80
	savanna_grazer.spawn_min_humidity = 0
	savanna_grazer.spawn_max_humidity = 65
	savanna_grazer.spawn_max_population = 24
	savanna_grazer.spawn_max_per_block = 2
	savanna_grazer.spawn_level_salt = 113
	savanna_grazer.comfort_min_temperature = 18
	savanna_grazer.comfort_max_temperature = 40
	savanna_grazer.comfort_seek_delay = 8
	savanna_grazer.comfort_dwell_seconds = 15
	savanna_grazer.comfort_return_margin = 2
	savanna_grazer.home_rest_hot_above = 44
	core.register_native_mob("freeminer:savanna_grazer", savanna_grazer)

end
