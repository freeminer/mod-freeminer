-- Rats and cats registered before the other species groups.
return function(core, feed_from_player, common_properties, rat_food_items,
		rat_lua_threats)
local function rat_definition(level_salt, min_level, max_level, min_temperature,
				  max_temperature, min_humidity) return
{
	initial_properties = common_properties({
			hp_max = 4,
			physical = true,
			collide_with_objects = false,
			collisionbox = {-0.12, 0, -0.12, 0.12, 0.1, 0.12},
			selectionbox = {-0.16, 0, -0.16, 0.16, 0.15, 0.16},
			visual = "mesh",
			mesh = "fm_mob_rat.b3d",
			textures = {"fm_mob_rat.png"},
	}),
	behavior = "rat", attacker_memory_flee = true,
	hazard_avoid_radius = 4, hazard_avoid_cost = 2, jump_height = 1.25,
	weight = 0.35, fall_damage_speed = 8, fall_damage_per_speed = 0.45,
	activity_time_enabled = true, activity_time_start = 18000,
	activity_time_end = 6000, activity_time_variation = 900,
	drop_height = 2, growth_seconds = 600, growth_initial_scale = 0.5, walk_speed = 0.65,
	decision_interval = 0.25, sensing_radius = 12, home_radius = 12,
	den_search_radius = 24, den_search_interval = 15, den_roof_distance = 4,
	den_cache_radius = 3, den_collect_fraction = 0.95, den_cache_capacity = 8,
	food_radius = 8, food_items = rat_food_items, food_hunger = 25, hunger_max = 100,
	hunger_initial = 75, hunger_drain = 0.08, starvation_damage = 0.25,
	spawn_min_level = min_level, spawn_max_level = max_level,
	spawn_min_temperature = min_temperature, spawn_max_temperature = max_temperature,
	spawn_min_humidity = min_humidity or 0, spawn_max_humidity = 100,
	spawn_level_spread = 512, spawn_level_octaves = 3, spawn_level_persistence = 0.55,
	spawn_level_salt = level_salt, level_hp_multiplier = 0.05,
	level_speed_multiplier = 0.03, knockback_enabled = true, knockback_scale = 0.6,
	flee_players = true, flee_radius = 5, flee_exit_radius = 7,
	flee_all_native_mobs = true, flee_to_cover = true,
	flee_ignore_visibility = true, flee_lua_entities = rat_lua_threats,
	flee_lua_groups = {"animal", "mob", "monster", "npc"},
	flee_memory = 2, footstep_hearing_radius = 18, footstep_threshold = 0.35,
	wander = true,
	on_rightclick = function(self, clicker) if feed_from_player (self, clicker)
							then return end if clicker and
					clicker
			: is_player() then core.chat_send_player(
					  clicker
					  : get_player_name(), "The rat darts away when approached.") end end,
}
end

		local function
		configure_rat_brain(definition, prefix)
	local mode = core.settings:get(prefix .. "_brain_mode") or "rules"
	local model = core.settings:get(prefix .. "_brain_model") or ""
	local inherit = core.settings:get_bool(prefix .. "_brain_inherit", false)
	local mutation_chance = tonumber(core.settings:get(prefix .. "_brain_mutation_chance")) or 0
	if mutation_chance ~= math.floor(mutation_chance) or
			mutation_chance < 0 or mutation_chance > 1000 then
		core.log("warning", "[freeminer_mobs] invalid " .. prefix .. "_brain_mutation_chance; using 0")
		mutation_chance = 0
	end
	if mode ~= "rules" and mode ~= "shadow" and mode ~= "active" then
		core.log("warning", "[freeminer_mobs] invalid " .. prefix .. "_brain_mode; using rules")
		mode = "rules"
	end
	if (mode ~= "rules" or inherit) and
			(model == "" or #model > 128 or model:find("\0", 1, true) or
				model:find("/", 1, true) or model:find("\\", 1, true) or
				model == "." or model == "..") then
		core.log("warning", "[freeminer_mobs] missing or invalid " .. prefix .. "_brain_model; using rules")
		mode = "rules"
		inherit = false
		mutation_chance = 0
	end
	if not inherit and mutation_chance > 0 then
		core.log("warning", "[freeminer_mobs] " .. prefix .. " brain mutation needs inheritance; using 0")
		mutation_chance = 0
	end
	definition.brain_mode = mode
	definition.brain_model = (mode ~= "rules" or inherit) and model or ""
	definition.brain_inherit = inherit
	definition.brain_mutation_chance = mutation_chance
	return definition
end

core.register_native_mob("freeminer:rat", configure_rat_brain(
	rat_definition(19, 1, 3, -10, 55), "fm_mob_rat"))
local cave_rat = configure_rat_brain(
	rat_definition(83, 1, 4, -5, 45, 25), "fm_mob_cave_rat")
cave_rat.groups = {"cave_prey"}
core.register_native_mob("freeminer:cave_rat", cave_rat)

core.register_native_mob("freeminer:cat", {
	initial_properties = common_properties({
		hp_max = 8, physical = true, collide_with_objects = true,
		collisionbox = {-0.3, -0.3, -0.3, 0.3, 0.1, 0.3},
		selectionbox = {-0.35, -0.35, -0.35, 0.35, 0.15, 0.35},
		visual = "mesh", mesh = "fm_mob_cat.b3d",
		visual_size = {x = 0.5, y = 0.5},
		textures = {"fm_mob_cat_striped.png", "fm_mob_cat_splotchy.png",
			"fm_mob_cat_ginger.png", "fm_mob_cat_sandy.png"},
	}),
	behavior = "wander", home_radius = 32, walk_speed = 0.75, run_speed = 1.25,
	weight = 0.8, fall_damage_speed = 9, fall_damage_per_speed = 0.4,
	jump_height = 1.5, drop_height = 2, decision_interval = 0.3,
	wander = true, hunt_species = {"freeminer:rat", "freeminer:cave_rat"},
	hunt_radius = 10, hunt_reach = 1, hunt_damage = 1, hunt_interval = 2,
	hunt_duration = 8, hunt_leash = 24,
	food_items = {"group:food_meat_raw", "group:food_meat", "group:food_fish_raw"},
	food_hunger = 25, hunger_max = 100, hunger_initial = 80,
	hunger_drain = 0.025, starvation_damage = 0.1,
	spawn_min_temperature = -10, spawn_max_temperature = 45,
	spawn_max_population = 32, spawn_max_per_block = 2,
})

end
