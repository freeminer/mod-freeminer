-- Warm-rock predators that stay on safe, dry terrain beside lava.
return function(core, common_properties)
	local salamander = {
		initial_properties = common_properties({
			hp_max = 10,
			physical = true,
			collide_with_objects = true,
			collisionbox = {-0.3, -0.5, -0.3, 0.3, 0.2, 0.3},
			selectionbox = {-0.32, -0.5, -0.32, 0.32, 0.22, 0.32},
			visual = "mesh",
			mesh = "fm_mob_bramble_prowler.b3d",
			visual_size = {x = 0.62, y = 0.62},
			textures = {"(fm_mob_bramble_prowler.png^[colorize:#514b43:100)"},
		}),
		behavior = "wander",
		wander = true,
		groups = {"lava_edge_predator"},
		walk_speed = 0.8,
		jump_height = 0.75,
		drop_height = 1,
		decision_interval = 0.4,
		sensing_radius = 10,
		home_radius = 18,
		hunt_groups = {"insect"},
		hunt_radius = 8,
		hunt_reach = 1.2,
		hunt_damage = 2,
		hunt_interval = 2.5,
		hunt_duration = 8,
		hunt_warning_seconds = 0.8,
		hunt_withdraw_seconds = 2.5,
		hunt_leash = 10,
		hunt_when_satiated = false,
		food_items = {"freeminer_mobs:raw_insect"},
		food_hunger = 30,
		hunger_max = 100,
		hunger_initial = 70,
		hunger_drain = 0.05,
		starvation_damage = 0.1,
		spawn_min_level = 2,
		spawn_max_level = 4,
		spawn_min_temperature = 35,
		spawn_max_temperature = 100,
		spawn_min_humidity = 0,
		spawn_max_humidity = 70,
		cold_below = -30,
		cold_damage_rate = 0.1,
		hot_above = 110,
		hot_damage_rate = 0.1,
		lava_heat_floor = 1000,
		lava_contact_grace = 1.5,
		lava_habitat_radius = 6,
		temperature_seek = true,
		comfort_min_temperature = 35,
		comfort_max_temperature = 90,
		-- Start leaving heated contact during the separate 1.5-second lava grace.
		comfort_seek_delay = 0,
		comfort_dwell_seconds = 5,
		comfort_return_margin = 3,
	}
	core.register_native_mob("freeminer:basalt_salamander", salamander)

	local magma_elemental = {
		initial_properties = common_properties({
			hp_max = 18,
			physical = true,
			collide_with_objects = true,
			collisionbox = {-0.5, -0.5, -0.5, 0.5, 1.5, 0.5},
			selectionbox = {-0.5, -0.5, -0.5, 0.5, 1.5, 0.5},
			visual = "mesh",
			mesh = "fm_mob_magma_elemental.b3d",
			visual_size = {x = 1, y = 1},
			textures = {"fm_mob_magma_elemental.png"},
		}),
		behavior = "wander",
		wander = true,
		swims = true,
		swims_in_lava = true,
		contact_damage_immune = true,
		breathes_in_air = false,
		breathes_in_water = false,
		breath_max = 0,
		groups = {"lava_elemental"},
		walk_speed = 0.55,
		decision_interval = 0.7,
		sensing_radius = 8,
		home_radius = 16,
		hunt_players = true,
		hunt_when_satiated = true,
		hunt_requires_line_of_sight = true,
		hunt_radius = 8,
		hunt_reach = 1,
		hunt_damage = 3,
		hunt_interval = 2.5,
		hunt_duration = 8,
		hunt_warning_seconds = 1.2,
		hunt_withdraw_seconds = 2.5,
		hunt_leash = 12,
		-- The native movement controller routes through lava to a checked nearby
		-- bank before switching to ground navigation for a dry player target.
		hunt_shore_pursuit = true,
		can_hunt_player = function(self, object)
			local pos = object and object:get_pos()
			if not pos then return false end
			local node = core.get_node_or_nil(pos)
			local def = node and core.registered_nodes[node.name]
			if not def or node.name == "ignore" then return false end
			if (def.liquidtype or "none") ~= "none" and
					core.get_item_group(node.name, "lava") > 0 then
				return true
			end
			return core.find_node_near(pos, 6, "group:lava", true) ~= nil
		end,
		spawn_min_level = 3,
		spawn_max_level = 5,
		spawn_min_temperature = 0,
		spawn_max_temperature = 100,
		spawn_min_humidity = 0,
		spawn_max_humidity = 100,
		-- Survive the 900 lava heat floor; take damage only above 1000.
		hot_above = 1000,
		hot_damage_rate = 0.1,
		lava_heat_floor = 900,
		spawn_max_population = 6,
		spawn_max_per_block = 1,
		animation_idle_start = 0,
		animation_idle_end = 8,
		animation_idle_fps = 15,
		animation_walk_start = 10,
		animation_walk_end = 18,
		animation_walk_fps = 15,
		animation_run_start = 10,
		animation_run_end = 18,
		animation_run_fps = 15,
	}
	core.register_native_mob("freeminer:magma_elemental", magma_elemental)
end
