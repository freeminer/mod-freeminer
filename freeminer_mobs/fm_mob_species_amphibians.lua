-- Amphibious species profiles.
return function(core)
	local salamander = table.copy(core.registered_native_mobs["freeminer:cat"])
	salamander.initial_properties = table.copy(salamander.initial_properties)
	salamander.initial_properties.visual = "mesh"
	salamander.initial_properties.mesh = "fm_mob_cave_salamander.b3d"
	salamander.initial_properties.visual_size = {x = 10, y = 10}
	salamander.initial_properties.collisionbox = {
		-0.28, -0.3, -0.28, 0.28, 0.1, 0.28,
	}
	salamander.initial_properties.selectionbox = {
		-0.32, -0.34, -0.32, 0.32, 0.14, 0.32,
	}
	salamander.initial_properties.textures = {
		"(fm_mob_cave_salamander.png^[colorize:#547c5a:100)",
	}
	salamander.animation_idle_start = 1
	salamander.animation_idle_end = 40
	salamander.animation_idle_fps = 10
	salamander.animation_walk_start = 50
	salamander.animation_walk_end = 80
	salamander.animation_walk_fps = 50
	salamander.animation_run_start = 50
	salamander.animation_run_end = 80
	salamander.animation_run_fps = 60
	salamander.amphibious = true
	salamander.swims = false
	salamander.breathes_in_air = true
	salamander.breathes_in_water = true
	salamander.water_depth_seek_min = 1
	salamander.water_depth_seek_max = 3
	salamander.groups = {"amphibian", "cave_prey"}
	salamander.behavior = "wander"
	salamander.home_radius = 18
	salamander.walk_speed = 0.65
	salamander.run_speed = 1.1
	salamander.jump_height = 0.5
	salamander.drop_height = 1
	salamander.flee_players = false
	salamander.flee_species = {
		"freeminer:crack_spider", "freeminer:deep_cave_spider",
		"freeminer:deep_crawler",
	}
	salamander.flee_to_cover = true
	salamander.flee_radius = 8
	salamander.hunt_species = {"freeminer:cave_beetle"}
	salamander.hunt_groups = {"insect"}
	salamander.hunt_radius = 8
	salamander.hunt_reach = 0.9
	salamander.hunt_damage = 1
	salamander.hunt_interval = 3
	salamander.hunt_duration = 8
	salamander.hunt_leash = 10
	salamander.food_items = {
		"freeminer_mobs:raw_insect", "group:food_meat",
	}
	salamander.food_nodes = nil
	salamander.food_hunger = 25
	salamander.hunger_max = 100
	salamander.hunger_initial = 70
	salamander.hunger_drain = 0.04
	salamander.starvation_damage = 0.1
	salamander.spawn_min_temperature = -5
	salamander.spawn_max_temperature = 24
	salamander.spawn_min_humidity = 65
	salamander.spawn_max_humidity = 100
	salamander.spawn_min_level = 1
	salamander.spawn_max_level = 3
	salamander.spawn_max_population = 10
	salamander.spawn_max_per_block = 1
	core.register_native_mob("freeminer:cave_salamander", salamander)
end
