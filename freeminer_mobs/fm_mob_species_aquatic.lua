-- Aquatic native species registrations.
return function(core, common_properties, fish_food_nodes, fish_food_regrowth,
			wolf_food_items)
		local function register_fish(name, mesh, texture, spawn_min_temperature,
				spawn_max_temperature)
			local water_cold_below = (spawn_min_temperature or 5) - 10
			local water_hot_above = (spawn_max_temperature or 45) + 10
			core.register_native_mob(name, {
				initial_properties = common_properties({
					hp_max = 5,
					physical = true,
					collide_with_objects = false,
					collisionbox = {-0.25, -0.25, -0.25, 0.25, 0.25, 0.25},
					selectionbox = {-0.3, -0.3, -0.3, 0.3, 0.3, 0.3},
					visual = "mesh",
					mesh = mesh,
					textures = {texture},
					visual_size = {x = 0.75, y = 0.75},
				}),
				behavior = "wander", swims = true, breathes_in_air = false,
				breathes_in_water = true,
				fall_damage_enabled = true, fall_damage_speed = 10,
				fall_damage_per_speed = 0.2, fall_damage_weight_scaling = false,
				wander = true, walk_speed = 1,
				flee_species = {"freeminer:shark", "freeminer:deep_water_shark",
					"freeminer:swamp_ambush_predator"},
				flee_radius = 8,
				flee_to_cover = true,
				groups = {"aquatic_prey"},
				animation_idle_start = 1, animation_idle_end = 80, animation_idle_fps = 15,
				animation_walk_start = 81, animation_walk_end = 155, animation_walk_fps = 20,
				growth_seconds = 900, growth_initial_scale = 0.5,
				food_items = {"group:seed", "group:plant", "group:flower"}, food_hunger = 20,
				food_nodes = fish_food_nodes, food_node_regrowth = fish_food_regrowth,
				food_node_level_step = 16, food_interval = 8, hunger_max = 100,
				hunger_initial = 75, hunger_drain = 0.04, starvation_damage = 0.15,
				out_of_water_grace = 10, out_of_water_damage = 1,
				spawn_min_temperature = spawn_min_temperature or 5,
				spawn_max_temperature = spawn_max_temperature or 45,
				water_cold_below = water_cold_below, water_cold_damage_rate = 0.1,
				water_hot_above = water_hot_above, water_hot_damage_rate = 0.1,
				on_death = function(self)
					local pos = self.object:get_pos()
					if pos then core.add_item(pos, "freeminer_mobs:raw_fish") end
				end,
			})
		end

		register_fish("freeminer:fish", "fm_mob_fish.b3d", "fm_mob_fish.png")
		register_fish("freeminer:clownfish", "fm_mob_clownfish.b3d",
				"fm_mob_clownfish.png", 50, 100)
		local blind_cavefish = table.copy(core.registered_native_mobs["freeminer:fish"])
		blind_cavefish.initial_properties = table.copy(blind_cavefish.initial_properties)
		blind_cavefish.initial_properties.textures = {
			"(fm_mob_fish.png^[colorize:#384b59:150)",
		}
		blind_cavefish.flee_species = {
			"freeminer:cave_shark", "freeminer:deep_water_shark",
			"freeminer:shark", "freeminer:swamp_ambush_predator",
		}
		blind_cavefish.spawn_min_level = 2
		blind_cavefish.spawn_max_level = 4
		blind_cavefish.spawn_min_temperature = -20
		blind_cavefish.spawn_max_temperature = 24
		blind_cavefish.spawn_min_humidity = 75
		blind_cavefish.spawn_max_humidity = 100
		blind_cavefish.water_cold_below = -30
		blind_cavefish.water_hot_above = 34
		blind_cavefish.water_depth_seek_min = 8
		blind_cavefish.water_depth_seek_max = 32
		blind_cavefish.flee_players = true
		blind_cavefish.flee_ignore_visibility = true
		blind_cavefish.flee_radius = 10
		blind_cavefish.spawn_max_population = 12
		blind_cavefish.spawn_max_per_block = 2
		core.register_native_mob("freeminer:blind_cavefish", blind_cavefish)

		local reed_fish = table.copy(core.registered_native_mobs["freeminer:fish"])
		reed_fish.spawn_min_temperature = 8
		reed_fish.spawn_max_temperature = 36
		reed_fish.spawn_min_humidity = 55
		reed_fish.spawn_max_humidity = 100
		reed_fish.water_cold_below = -2
		reed_fish.water_hot_above = 46
		reed_fish.water_depth_seek_min = 1
		reed_fish.water_depth_seek_max = 5
		reed_fish.spawn_max_population = 20
		reed_fish.spawn_max_per_block = 2
		core.register_native_mob("freeminer:reed_fish", reed_fish)

		core.register_native_mob("freeminer:shark", {
			initial_properties = common_properties({
				hp_max = 24,
				physical = true,
				collide_with_objects = true,
				collisionbox = {-0.75, -0.5, -0.75, 0.75, 0.5, 0.75},
				selectionbox = {-0.75, -0.5, -0.75, 0.75, 0.5, 0.75},
				visual = "mesh",
				mesh = "fm_mob_shark.b3d",
				textures = {"(fm_mob_shark_first.png^[colorize:#404040:150)^(fm_mob_shark_second.png^[colorize:#a0a0a0:150)^fm_mob_shark_third.png"},
			}),
			behavior = "wander", swims = true, hazard_avoid_radius = 4,
			hazard_avoid_cost = 2,
			fall_damage_enabled = true, fall_damage_speed = 10,
			fall_damage_per_speed = 0.25,
			water_cold_below = -20, water_cold_damage_rate = 0.15,
			water_hot_above = 110, water_hot_damage_rate = 0.15,
			breathes_in_air = false, breathes_in_water = true, wander = true,
			walk_speed = 1.2,
			animation_idle_start = 1, animation_idle_end = 80, animation_idle_fps = 15,
			animation_walk_start = 80, animation_walk_end = 160, animation_walk_fps = 20,
			growth_seconds = 1800, growth_initial_scale = 0.5,
			food_items = wolf_food_items, food_hunger = 35, hunger_max = 100,
			hunger_initial = 65, hunger_drain = 0.05, starvation_damage = 0.2,
			out_of_water_grace = 5, out_of_water_damage = 2,
			water_depth_seek_min = 8, water_depth_seek_max = 24,
			hunt_species = {"freeminer:fish", "freeminer:clownfish"}, hunt_radius = 12,
			hunt_reach = 1.5, hunt_damage = 3, hunt_interval = 2, hunt_duration = 20,
			hunt_leash = 24,
			hunt_players = core.settings:get_bool("fm_shark_hunt_players", false),
			can_hunt_player = function(self, object)
				local pos = object and object:get_pos()
				if not pos then return false end
				local node = core.get_node_or_nil(pos)
				local def = node and core.registered_nodes[node.name]
				return def ~= nil and node.name ~= "ignore" and not def.walkable and
						(def.liquidtype or "none") ~= "none" and
						(def.groups and (def.groups.water or 0) > 0)
			end,
			spawn_min_temperature = 0, spawn_max_temperature = 100,
		})

		-- A small wetland hunter that patrols shallow water and makes short strikes.
		local swamp_ambush_predator =
				table.copy(core.registered_native_mobs["freeminer:shark"])
		swamp_ambush_predator.initial_properties =
				table.copy(swamp_ambush_predator.initial_properties)
		swamp_ambush_predator.initial_properties.textures = {
			"(fm_mob_shark_first.png^[colorize:#425b37:130)^(fm_mob_shark_second.png^[colorize:#263b24:130)^fm_mob_shark_third.png",
		}
		swamp_ambush_predator.water_depth_seek_min = 1
		swamp_ambush_predator.water_depth_seek_max = 3
		swamp_ambush_predator.hunt_species = {
			"freeminer:fish", "freeminer:reed_fish", "freeminer:clownfish",
		}
		swamp_ambush_predator.hunt_radius = 8
		swamp_ambush_predator.hunt_duration = 8
		swamp_ambush_predator.hunt_leash = 12
		swamp_ambush_predator.hunt_withdraw_seconds = 3
		swamp_ambush_predator.hunt_warning_seconds = 0.6
		swamp_ambush_predator.spawn_min_temperature = 24
		swamp_ambush_predator.spawn_max_temperature = 75
		swamp_ambush_predator.spawn_min_humidity = 60
		swamp_ambush_predator.spawn_max_humidity = 100
		swamp_ambush_predator.spawn_max_population = 6
		swamp_ambush_predator.spawn_max_per_block = 1
		core.register_native_mob("freeminer:swamp_ambush_predator", swamp_ambush_predator)

		-- A cold-water shark variant that stays in the deeper part of its habitat.
		local deep_water_shark = table.copy(core.registered_native_mobs["freeminer:shark"])
		deep_water_shark.initial_properties = table.copy(deep_water_shark.initial_properties)
		deep_water_shark.initial_properties.textures = {
			"(fm_mob_shark_first.png^[colorize:#9bb6c7:70)^(fm_mob_shark_second.png^[colorize:#344c61:100)^fm_mob_shark_third.png",
		}
		deep_water_shark.water_depth_seek_min = 24
		deep_water_shark.water_depth_seek_max = 48
		deep_water_shark.water_depth_heat_per_node = -0.3
		deep_water_shark.water_hot_above = 34
		deep_water_shark.spawn_min_temperature = -10
		deep_water_shark.spawn_max_temperature = 24
		deep_water_shark.temperature_seek = true
		deep_water_shark.comfort_min_temperature = -2
		deep_water_shark.comfort_max_temperature = 14
		deep_water_shark.comfort_seek_delay = 10
		deep_water_shark.comfort_dwell_seconds = 15
		deep_water_shark.comfort_return_margin = 2
		deep_water_shark.spawn_max_population = 8
		deep_water_shark.spawn_max_per_block = 1
		deep_water_shark.hunt_species = {
			"freeminer:blind_cavefish", "freeminer:clownfish", "freeminer:fish",
		}
		core.register_native_mob("freeminer:deep_water_shark", deep_water_shark)

		local cave_shark = table.copy(deep_water_shark)
		cave_shark.initial_properties = table.copy(deep_water_shark.initial_properties)
		cave_shark.initial_properties.collisionbox = {
			-0.55, -0.35, -0.55, 0.55, 0.35, 0.55,
		}
		cave_shark.initial_properties.selectionbox = {
			-0.6, -0.4, -0.6, 0.6, 0.4, 0.6,
		}
		cave_shark.initial_properties.visual_size = {x = 0.65, y = 0.65}
		cave_shark.initial_properties.textures = {
			"(fm_mob_shark_first.png^[colorize:#39434a:150)^(fm_mob_shark_second.png^[colorize:#17252b:150)^fm_mob_shark_third.png",
		}
		cave_shark.spawn_min_level = 3
		cave_shark.spawn_max_level = 4
		cave_shark.spawn_min_temperature = -10
		cave_shark.spawn_max_temperature = 20
		cave_shark.spawn_min_humidity = 75
		cave_shark.spawn_max_humidity = 100
		cave_shark.water_depth_seek_min = 8
		cave_shark.water_depth_seek_max = 32
		cave_shark.water_cold_below = -20
		cave_shark.water_hot_above = 28
		cave_shark.hunt_players = false
		cave_shark.hunt_species = {"freeminer:blind_cavefish"}
		cave_shark.hunt_radius = 7
		cave_shark.hunt_reach = 1.1
		cave_shark.hunt_damage = 1
		cave_shark.hunt_interval = 2.8
		cave_shark.hunt_duration = 8
		cave_shark.hunt_warning_seconds = 1.2
		cave_shark.hunt_withdraw_seconds = 3.5
		cave_shark.hunt_leash = 10
		cave_shark.food_items = wolf_food_items
		cave_shark.food_hunger = 25
		cave_shark.hunger_max = 100
		cave_shark.hunger_initial = 75
		cave_shark.hunger_drain = 0.04
		cave_shark.starvation_damage = 0.1
		cave_shark.spawn_max_population = 3
		cave_shark.spawn_max_per_block = 1
		core.register_native_mob("freeminer:cave_shark", cave_shark)
end
