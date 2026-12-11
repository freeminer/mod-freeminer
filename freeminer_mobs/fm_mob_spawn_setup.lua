-- Set up spawn filters, deferred predator queries, and attempt probing.
return function(core, mob_modpath, position_limit, spawn_rules, spawn_center,
		progression_distance, region_band, spawn_queries)
local spawn_filters = dofile(mob_modpath .. "/fm_mob_spawn_filters.lua")(
		core, position_limit, spawn_rules)
local matches_node = spawn_filters.matches_node
local adjacent_water = spawn_filters.adjacent_water
local matches_lava_edge = spawn_filters.matches_lava_edge
local biome_name = spawn_filters.biome_name
local matches_biome = spawn_filters.matches_biome
local depth_below_surface = spawn_filters.depth_below_surface
local matches_depth = spawn_filters.matches_depth
local matches_surface_slope = spawn_filters.matches_surface_slope
local matches_natural_stone = spawn_filters.matches_natural_stone
local matches_chamber = spawn_filters.matches_chamber
local has_required_prey = spawn_filters.has_required_prey
local matches_roof = spawn_filters.matches_roof
local has_cave_cover = spawn_filters.has_cave_cover
spawn_queries.depth_below_surface = depth_below_surface
spawn_queries.matches_biome = matches_biome
spawn_queries.has_cave_cover = has_cave_cover
local matches_entrance = spawn_filters.matches_entrance
local matches_water_depth = spawn_filters.matches_water_depth
local choose_rule = spawn_filters.choose_rule
local get_spawn_climate = spawn_filters.get_spawn_climate
local population_cap_stops_candidate = spawn_filters.population_cap_stops_candidate
local finite_climate_value = spawn_filters.finite_climate_value

local spawn_rejection_trace = dofile(
	core.get_modpath("freeminer_mobs") .. "/fm_spawn_trace.lua")(core)

local try_spawn_near = dofile(mob_modpath .. "/fm_mob_spawn_attempt.lua")(
		core, {
			position_limit = position_limit,
			spawn_center = spawn_center,
			progression_distance = progression_distance,
			region_band = region_band,
			matches_node = matches_node,
			adjacent_water = adjacent_water,
			matches_lava_edge = matches_lava_edge,
			matches_biome = matches_biome,
			matches_depth = matches_depth,
			matches_surface_slope = matches_surface_slope,
			matches_natural_stone = matches_natural_stone,
			matches_chamber = matches_chamber,
			has_required_prey = has_required_prey,
			matches_roof = matches_roof,
			matches_entrance = matches_entrance,
			matches_water_depth = matches_water_depth,
			get_spawn_climate = get_spawn_climate,
			population_cap_stops_candidate = population_cap_stops_candidate,
			finite_climate_value = finite_climate_value,
			spawn_rejection_trace = spawn_rejection_trace,
		})

	return {
		matches_node = matches_node,
		adjacent_water = adjacent_water,
		matches_lava_edge = matches_lava_edge,
		biome_name = biome_name,
		matches_biome = matches_biome,
		depth_below_surface = depth_below_surface,
		matches_depth = matches_depth,
		matches_surface_slope = matches_surface_slope,
		matches_natural_stone = matches_natural_stone,
		matches_chamber = matches_chamber,
		has_required_prey = has_required_prey,
		matches_roof = matches_roof,
		has_cave_cover = has_cave_cover,
		matches_entrance = matches_entrance,
		matches_water_depth = matches_water_depth,
		choose_rule = choose_rule,
		get_spawn_climate = get_spawn_climate,
		population_cap_stops_candidate = population_cap_stops_candidate,
		finite_climate_value = finite_climate_value,
		spawn_rejection_trace = spawn_rejection_trace,
		try_spawn_near = try_spawn_near,
	}
end
