-- Cave, desert, forest, and cold-climate predators plus the ambient NPC.
-- Spawn query callbacks are filled by fm_mobs after spawn-filter setup.
return function(core, common_properties, spawn_queries, biome_sets)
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
		can_hunt_player = function(self, object)
			local hunter_pos = self.object and self.object:get_pos()
			local target_pos = object and object:get_pos()
			if not spawn_queries.depth_below_surface or
					not spawn_queries.matches_biome or not hunter_pos or not target_pos then
				return false
			end
			local surface_cache = {}
			local hunter_depth = spawn_queries.depth_below_surface(
				hunter_pos, 96, hunter_pos.y, surface_cache)
			local target_depth = spawn_queries.depth_below_surface(
				target_pos, 96, target_pos.y, surface_cache)
			return hunter_depth ~= nil and hunter_depth > 0 and
				target_depth ~= nil and target_depth > 0 and
				spawn_queries.has_cave_cover and
				spawn_queries.has_cave_cover(hunter_pos,
					self.hunt_cover_distance or 16) and
				spawn_queries.has_cave_cover(target_pos,
					self.hunt_cover_distance or 16) and
				spawn_queries.matches_biome(hunter_pos, spider_cave_biomes) and
				spawn_queries.matches_biome(target_pos, spider_cave_biomes)
		end,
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
		on_hunt_warning = function(self)
			local pos = self.object and self.object:get_pos()
			if pos then
				core.sound_play("fm_mob_spider_warning", {
					pos = pos,
					gain = 0.5,
					max_hear_distance = 16,
				}, true)
			end
		end,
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
	sand_scorpion.can_hunt_player = function(self, object)
		local hunter_pos = self.object and self.object:get_pos()
		local target_pos = object and object:get_pos()
		if not hunter_pos or not target_pos or not spawn_queries.matches_biome then
			return false
		end
		local surface_cache = {}
		local hunter_depth = spawn_queries.depth_below_surface and
				spawn_queries.depth_below_surface(hunter_pos, 96, hunter_pos.y, surface_cache)
		local target_depth = spawn_queries.depth_below_surface and
				spawn_queries.depth_below_surface(target_pos, 96, target_pos.y, surface_cache)
		if hunter_depth == nil or hunter_depth > 2 or
			target_depth == nil or target_depth > 2 or
			not spawn_queries.matches_biome(hunter_pos, sand_scorpion_biomes) or
			not spawn_queries.matches_biome(target_pos, sand_scorpion_biomes) then
			return false
		end
		local function on_loose_sand(pos)
			local ground = {
				x = math.floor(pos.x + 0.5),
				y = math.floor(pos.y - 0.1),
				z = math.floor(pos.z + 0.5),
			}
			local node = core.get_node_or_nil(ground)
			return node and node.name ~= "ignore" and
					(core.get_item_group(node.name, "sand") > 0 or
						node.name == "default:desert_sand")
		end
		return on_loose_sand(hunter_pos) and on_loose_sand(target_pos)
	end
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
	deep_cave_spider.can_hunt_player = function(self, object)
		local hunter_pos = self.object and self.object:get_pos()
		local target_pos = object and object:get_pos()
		if not spawn_queries.depth_below_surface or
				not spawn_queries.matches_biome or not hunter_pos or not target_pos then
			return false
		end
		local surface_cache = {}
		local hunter_depth = spawn_queries.depth_below_surface(
			hunter_pos, 128, hunter_pos.y, surface_cache)
		local target_depth = spawn_queries.depth_below_surface(
			target_pos, 128, target_pos.y, surface_cache)
		local target_light = core.get_node_light(target_pos)
		return hunter_depth ~= nil and hunter_depth >= 24 and hunter_depth <= 95 and
			target_depth ~= nil and target_depth >= 24 and target_depth <= 95 and
			target_light ~= nil and target_light < 8 and
			spawn_queries.has_cave_cover and
			spawn_queries.has_cave_cover(hunter_pos,
				self.hunt_cover_distance or 16) and
			spawn_queries.has_cave_cover(target_pos,
				self.hunt_cover_distance or 16) and
			spawn_queries.matches_biome(hunter_pos, spider_cave_biomes) and
			spawn_queries.matches_biome(target_pos, spider_cave_biomes)
	end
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
	deep_crawler.can_hunt_player = function(self, object)
		local hunter_pos = self.object and self.object:get_pos()
		local target_pos = object and object:get_pos()
		if not spawn_queries.depth_below_surface or
				not spawn_queries.matches_biome or not hunter_pos or not target_pos then
			return false
		end
		local surface_cache = {}
		local hunter_depth = spawn_queries.depth_below_surface(
			hunter_pos, 256, hunter_pos.y, surface_cache)
		local target_depth = spawn_queries.depth_below_surface(
			target_pos, 256, target_pos.y, surface_cache)
		local hunter_light = core.get_node_light(hunter_pos)
		local target_light = core.get_node_light(target_pos)
		return hunter_depth ~= nil and hunter_depth >= 96 and hunter_depth <= 255 and
			target_depth ~= nil and target_depth >= 96 and target_depth <= 255 and
			hunter_light ~= nil and hunter_light < 6 and
			target_light ~= nil and target_light < 6 and
			spawn_queries.has_cave_cover and
			spawn_queries.has_cave_cover(hunter_pos,
				self.hunt_cover_distance or 24) and
			spawn_queries.has_cave_cover(target_pos,
				self.hunt_cover_distance or 24) and
			spawn_queries.matches_biome(hunter_pos, spider_cave_biomes) and
			spawn_queries.matches_biome(target_pos, spider_cave_biomes)
	end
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
		can_hunt_player = function(self, object)
			local hunter_pos = self.object and self.object:get_pos()
			local target_pos = object and object:get_pos()
			if not spawn_queries.depth_below_surface or
					not spawn_queries.matches_biome or not hunter_pos or not target_pos then
				return false
			end
			local surface_cache = {}
			local hunter_depth = spawn_queries.depth_below_surface(
				hunter_pos, 96, hunter_pos.y, surface_cache)
			local target_depth = spawn_queries.depth_below_surface(
				target_pos, 96, target_pos.y, surface_cache)
			local target_light = core.get_node_light(target_pos)
			return hunter_depth ~= nil and hunter_depth <= 2 and
				target_depth ~= nil and target_depth <= 2 and
				target_light ~= nil and target_light < 8 and
				spawn_queries.matches_biome(hunter_pos, bramble_prowler_biomes) and
				spawn_queries.matches_biome(target_pos, bramble_prowler_biomes)
		end,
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
		on_hunt_warning = function(self)
			local pos = self.object and self.object:get_pos()
			if pos then
				core.sound_play("fm_mob_bramble_roar", {
					pos = pos,
					gain = 0.45,
					max_hear_distance = 18,
				}, true)
			end
		end,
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
	frost_stalker.can_hunt_player = function(self, object)
		local hunter_pos = self.object and self.object:get_pos()
		local target_pos = object and object:get_pos()
		if not spawn_queries.depth_below_surface or
				not spawn_queries.matches_biome or not hunter_pos or not target_pos then
			return false
		end
		local surface_cache = {}
		local hunter_depth = spawn_queries.depth_below_surface(
			hunter_pos, 96, hunter_pos.y, surface_cache)
		local target_depth = spawn_queries.depth_below_surface(
			target_pos, 96, target_pos.y, surface_cache)
		local target_light = core.get_node_light(target_pos)
		return hunter_depth ~= nil and hunter_depth <= 2 and
			target_depth ~= nil and target_depth <= 2 and
			target_light ~= nil and target_light < 8 and
			spawn_queries.matches_biome(hunter_pos, frost_stalker_biomes) and
			spawn_queries.matches_biome(target_pos, frost_stalker_biomes)
	end
	frost_stalker.on_hunt_warning = function(self)
		local pos = self.object and self.object:get_pos()
		if pos then
			core.sound_play("fm_mob_spider_warning", {
				pos = pos,
				gain = 0.45,
				max_hear_distance = 16,
			}, true)
		end
	end
	core.register_native_mob("freeminer:frost_stalker", frost_stalker)

	local npc_names = {"Mira", "Tomas", "Ada", "Rin"}
	core.register_native_mob("freeminer:npc", {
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
		on_activate = function(self, staticdata)
			if staticdata and staticdata ~= "" then
				local ok, saved = pcall(core.deserialize, staticdata, true)
				if ok and type(saved) == "table" then
					if type(saved.display_name) == "string" and #saved.display_name <= 64 then
						self.display_name = saved.display_name
					end
					if saved.earth_citizen == true and
							type(saved.earth_home_key) == "string" and
						#saved.earth_home_key <= 192 then
						self.earth_citizen = true
						self.earth_home_key = saved.earth_home_key
					end
					if type(saved.familiar) == "table" then
						self.familiar = {}
						for _, familiar in ipairs(saved.familiar) do
							if type(familiar) == "string" and #familiar <= 64 and
								#self.familiar < 16 then
								self.familiar[#self.familiar + 1] = familiar
							end
						end
					end
				end
			end
			self.display_name = self.display_name or npc_names[math.random(#npc_names)]
			self.familiar = self.familiar or {}
			self.object:set_properties({nametag = self.display_name})
		end,
		get_staticdata = function(self)
			return core.serialize({
				display_name = self.display_name,
				familiar = self.familiar,
				earth_citizen = self.earth_citizen == true,
				earth_home_key = self.earth_home_key,
			})
		end,
		on_rightclick = function(self, clicker)
			if not clicker or not clicker:is_player() then
				return
			end
			if self.earth_citizen and freeminer_earth_mobs and
					type(freeminer_earth_mobs.on_citizen_interact) == "function" and
					freeminer_earth_mobs.on_citizen_interact(self, clicker) then
				return
			end
			local name = clicker:get_player_name()
			local known = false
			for _, familiar in ipairs(self.familiar) do
				if familiar == name then
					known = true
					break
				end
			end
			if not known and #self.familiar < 16 then
				self.familiar[#self.familiar + 1] = name
			end
			core.chat_send_player(name, self.display_name .. ": " ..
				(known and "Welcome back, " or "Hello, ") .. name .. ".")
		end,
	})


end
