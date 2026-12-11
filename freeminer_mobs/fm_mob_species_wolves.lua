-- Wolves and their cold-climate variant.
return function(core, mob_texture, common_properties, wolf_food_items,
		wolf_lua_prey, feed_from_player, classify_lua_mob)
-- Wolves hunt and retaliate only at night, return to their home by day, and
-- use a low-density natural rule with a bounded regional population.
core.register_native_mob("freeminer:wolf", {
	initial_properties = common_properties({
		hp_max = 16,
		physical = true,
		collide_with_objects = true,
		collisionbox = {-0.35, -0.45, -0.35, 0.35, 0.45, 0.35},
		selectionbox = {-0.4, -0.5, -0.4, 0.4, 0.5, 0.4},
		visual = "mesh",
		mesh = "fm_mob_wolf.b3d",
		visual_size = {x = 10, y = 10},
		textures = {"fm_mob_wolf.png"},
		automatic_face_movement_dir = 270,
	}),
	behavior = "wander",
	faction = "wolf_pack",
	assist_allies = true,
	assist_radius = 16,
	defend_allies = true,
	defend_radius = 16,
	alarm_radius = 32,
	alarm_strength = 1.5,
	alarm_threshold = 0.4,
	alarm_interval = 4,
	weight = 1.5, fall_damage_speed = 8, fall_damage_per_speed = 0.55,
	hazard_avoid_radius = 4, hazard_avoid_cost = 2,
	home_rest_hot_above = 38,
	home_radius = 24,
	hunt_territory_radius = 24,
	jump_height = 1.25,
	drop_height = 2,
	animation_idle_start = 1,
	animation_idle_end = 60,
	animation_idle_fps = 20,
	animation_walk_start = 70,
	animation_walk_end = 89,
	animation_walk_fps = 30,
	animation_run_start = 100,
	animation_run_end = 119,
	animation_run_fps = 40,
	growth_seconds = 1200,
	growth_initial_scale = 0.5,
	walk_speed = 1.1,
	run_speed = 1.8,
	decision_interval = 0.25,
	sensing_radius = 12,
	food_radius = 10,
	food_items = wolf_food_items,
	hunt_species = {"freeminer:cow", "freeminer:savanna_grazer",
		"freeminer:highland_sheep", "freeminer:rock_hyrax",
		"freeminer:sheep", "freeminer:rabbit",
		"freeminer:snow_hare", "freeminer:dune_hare",
		"freeminer:cliff_goat"},
	hunt_lua_entities = wolf_lua_prey,
	can_hunt_lua = function(self, object, entity)
		local classification = entity and classify_lua_mob(entity.name, entity)
		return classification ~= nil and classification.is_framework_animal and
				entity.tamed ~= true and
				(entity.owner == nil or entity.owner == "") or false
	end,
	hunt_players = core.settings:get_bool("fm_wolf_hunt_players", false),
	can_hunt_player = function(self, object)
		return true
	end,
	hunt_radius = 12,
	hunt_reach = 1.5,
	hunt_damage = 3,
	hunt_interval = 2,
	hunt_duration = 20,
	hunt_warning_seconds = 1.5,
	hunt_requires_line_of_sight = true,
	hunt_recovery_below_hp = 0.5,
	hunt_recovery_seconds = 12,
	hunt_recovery_heal = 0.2,
	hunt_leash = 24,
	hunt_time_min = 0.75,
	hunt_time_max = 0.25,
	return_home_outside_hunt_time = true,
	retaliation_seconds = 8,
	food_hunger = 35,
	food_hp = 2,
	hunger_max = 100,
	hunger_initial = 65,
	hunger_drain = 0.06,
	starvation_damage = 0.2,
	spawn_min_level = 1,
	spawn_max_level = 4,
	spawn_min_temperature = -25,
	spawn_max_temperature = 45,
	spawn_level_spread = 512,
	spawn_level_octaves = 3,
	spawn_level_salt = 71,
	level_hp_multiplier = 0.05,
	level_speed_multiplier = 0.02,
	weight = 4,
	knockback_enabled = true,
	knockback_scale = 1,
	wander = true,
	on_rightclick = function(self, clicker)
		feed_from_player(self, clicker)
	end,
})

-- Reuse wolf behavior while limiting this cold-climate variant to snowy regions.
local snow_wolf = table.copy(core.registered_native_mobs["freeminer:wolf"])
snow_wolf.initial_properties = table.copy(snow_wolf.initial_properties)
snow_wolf.initial_properties.textures = {
	"(fm_mob_wolf.png^[colorize:#d9e4ee:100)"
}
snow_wolf.home_radius = 36
snow_wolf.hunt_territory_radius = 36
snow_wolf.temperature_seek = true
snow_wolf.comfort_min_temperature = 0
snow_wolf.comfort_max_temperature = 22
snow_wolf.comfort_seek_delay = 8
snow_wolf.comfort_dwell_seconds = 12
snow_wolf.comfort_return_margin = 2
snow_wolf.spawn_min_level = 2
snow_wolf.spawn_max_level = 5
snow_wolf.spawn_min_temperature = -25
snow_wolf.spawn_max_temperature = 32
snow_wolf.spawn_max_population = 8
snow_wolf.spawn_max_per_block = 1
core.register_native_mob("freeminer:snow_wolf", snow_wolf)

end
