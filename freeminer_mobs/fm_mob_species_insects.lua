-- Small cave invertebrates that support the underground predator food web.
return function(core, common_properties, model_yaw_offsets)
	local cave_beetle = {
		initial_properties = common_properties({
			hp_max = 3,
			physical = true,
			collide_with_objects = false,
			collisionbox = {-0.18, -0.5, -0.18, 0.18, 0.15, 0.18},
			selectionbox = {-0.22, -0.5, -0.22, 0.22, 0.2, 0.22},
			visual = "mesh",
			mesh = "fm_mob_bee.b3d",
			visual_size = {x = 0.55, y = 0.55},
			textures = {"(fm_mob_bee.png^[colorize:#563b24:55)"},
		}),
		behavior = "wander",
		wander = true,
		groups = {"insect", "cave_prey"},
		walk_speed = 0.45,
		jump_height = 0.25,
		drop_height = 1,
		decision_interval = 0.5,
		sensing_radius = 7,
		home_radius = 14,
		animation_idle_start = 0,
		animation_idle_end = 30,
		animation_idle_fps = 10,
		animation_walk_start = 35,
		animation_walk_end = 65,
		animation_walk_fps = 12,
		flee_species = {
			"freeminer:crack_spider",
			"freeminer:deep_cave_spider",
			"freeminer:deep_crawler",
		},
		flee_radius = 7,
		flee_memory = 1.5,
		on_death = function(self)
			local pos = self.object and self.object:get_pos()
			if pos then core.add_item(pos, "freeminer_mobs:raw_insect") end
		end,
		spawn_min_level = 1,
		spawn_max_level = 3,
		spawn_min_temperature = -5,
		spawn_max_temperature = 35,
		spawn_min_humidity = 45,
		spawn_max_humidity = 100,
		spawn_max_population = 36,
		spawn_max_per_block = 3,
	}
	-- common_properties validates that every mesh has an explicit heading.
	assert(model_yaw_offsets[cave_beetle.initial_properties.mesh] == 270)
	core.register_native_mob("freeminer:cave_beetle", cave_beetle)

	-- Extend the cave prey web into the deep chambers where ordinary cave
	-- beetles and rats cannot naturally reach.
	local deep_cave_beetle = table.copy(cave_beetle)
	deep_cave_beetle.initial_properties = table.copy(cave_beetle.initial_properties)
	deep_cave_beetle.initial_properties.textures =
		{"(fm_mob_bee.png^[colorize:#242737:85)"}
	deep_cave_beetle.home_radius = 20
	deep_cave_beetle.flee_species = {
		"freeminer:deep_crawler",
		"freeminer:stone_guardian",
	}
	deep_cave_beetle.spawn_min_level = 3
	deep_cave_beetle.spawn_max_level = 6
	deep_cave_beetle.spawn_min_temperature = -20
	deep_cave_beetle.spawn_max_temperature = 28
	deep_cave_beetle.spawn_max_population = 36
	deep_cave_beetle.spawn_max_per_block = 2
	core.register_native_mob("freeminer:deep_cave_beetle", deep_cave_beetle)

	local ember_beetle = table.copy(cave_beetle)
	ember_beetle.initial_properties = table.copy(cave_beetle.initial_properties)
	ember_beetle.initial_properties.textures =
		{"(fm_mob_bee.png^[colorize:#e47724:100)"}
	ember_beetle.spawn_min_temperature = 24
	ember_beetle.spawn_max_temperature = 100
	ember_beetle.spawn_min_humidity = 0
	ember_beetle.spawn_max_humidity = 65
	ember_beetle.spawn_max_population = 12
	ember_beetle.spawn_max_per_block = 1
	core.register_native_mob("freeminer:ember_beetle", ember_beetle)
end
