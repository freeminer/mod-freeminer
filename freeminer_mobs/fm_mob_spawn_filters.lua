-- Terrain, habitat, climate, and rule selection helpers for spawning.
return function(core, NATIVE_MOB_POSITION_LIMIT, spawn_rules)
	local matches_biome, depth_below_surface, has_cave_cover
	local native_spawn_rule_context
	local function get_native_spawn_rule_context()
		if native_spawn_rule_context then return native_spawn_rule_context end
		if type(core.native_mob_spawn_rule_context) ~= "function" then return nil end
		local ok, context = pcall(core.native_mob_spawn_rule_context,
			spawn_rules, core.registered_native_mob_spawns)
		if ok and type(context) == "userdata" then
			native_spawn_rule_context = context
		end
		return native_spawn_rule_context
	end
	local function matches_node(name, selectors)
		for _, selector in ipairs(selectors) do
			if selector == name then
				return true
			end
			if selector:sub(1, 6) == "group:" and
					core.get_item_group(name, selector:sub(7)) > 0 then
				return true
			end
		end
		return false
	end

	local function matches_lava_edge(pos, rule, spawn_context)
		local radius = rule.lava_edge_radius
		if radius == nil then return true end
		if spawn_context and type(core.native_mob_spawn_context_lava_edge) == "function" then
			local ok, result = pcall(core.native_mob_spawn_context_lava_edge,
					pos, spawn_context)
			if ok and type(result) == "boolean" then return result end
			return false
		end
		if type(core.native_mob_spawn_lava_edge) == "function" then
			local ok, result = pcall(core.native_mob_spawn_lava_edge, pos, radius)
			if ok and type(result) == "boolean" then return result end
		end
		return false
	end

	local function biome_name(pos)
		-- get_biome_data currently reads signed 16-bit positions.
		if pos.x >= -32768 and pos.x <= 32767 and
				pos.y >= -32768 and pos.y <= 32767 and
				pos.z >= -32768 and pos.z <= 32767 then
			local data = core.get_biome_data(pos)
			local biome = data and data.biome and core.get_biome_name(data.biome)
			if biome and biome ~= "" then return biome end
		end
	end

	matches_biome = function(pos, rule, spawn_context)
		if not rule.biomes then
			return true
		end
		if spawn_context and
				type(core.native_mob_spawn_context_biome_matches) == "function" then
			local ok, matches = pcall(core.native_mob_spawn_context_biome_matches,
				pos, spawn_context)
			if ok and type(matches) == "boolean" then return matches end
		end
		if type(core.native_mob_spawn_biome_matches) == "function" then
			local ok, matches = pcall(core.native_mob_spawn_biome_matches,
				pos, rule.biomes)
			if ok and type(matches) == "boolean" then return matches end
		end
		return false
	end

	depth_below_surface = function(pos, search_height, column_base_y, cache)
		if type(core.native_mob_spawn_surface_depth) ~= "function" then return nil end
		local key = pos.x .. ":" .. pos.z .. ":" .. search_height .. ":" .. column_base_y
		local surface_y = cache[key]
		if not surface_y then
			local ok, _, native_surface_y = pcall(core.native_mob_spawn_surface_depth,
				pos, search_height, column_base_y)
			if not ok then return nil end
			surface_y = native_surface_y
			if surface_y then cache[key] = surface_y end
		end
		if not surface_y then return nil end
		local depth = surface_y - pos.y
		if depth < 0 or depth > search_height then return nil end
		return depth, surface_y
	end

	local function matches_depth(pos, rule, column_base_y, cache)
		if rule.depth_min == nil and rule.depth_max == nil then return true end
		local depth = depth_below_surface(pos, rule.surface_search or 128,
			column_base_y, cache)
		return depth ~= nil and depth >= (rule.depth_min or 0) and
				depth <= (rule.depth_max or 512)
	end

	local function matches_surface_slope(pos, rule, cache)
		if rule.surface_slope_min == nil and rule.surface_slope_max == nil then return true end
		local minimum = rule.surface_slope_min or 0
		local maximum = rule.surface_slope_max or 8
		if type(core.native_mob_spawn_surface_slope) ~= "function" then return false end
		return core.native_mob_spawn_surface_slope(pos, minimum, maximum, cache)
	end

	local function has_required_prey(pos, rule, spawn_context)
		if spawn_context and
				type(core.native_mob_spawn_prey_context) == "function" then
			local ok, found = pcall(core.native_mob_spawn_prey_context,
				spawn_context, pos)
			if ok and type(found) == "boolean" then return found end
			return false
		end
		if rule.prey_species then
			if type(core.has_native_mob_species_near) ~= "function" then
				return false
			end
			local ok, found = pcall(core.has_native_mob_species_near, pos,
				rule.prey_species, rule.prey_radius or 16, rule.prey_min_count or 1)
			if not ok or found ~= true then return false end
		end
		if rule.prey_lua_entities then
			if type(core.native_mob_spawn_lua_prey) == "function" then
				local ok, found = pcall(core.native_mob_spawn_lua_prey, pos,
					rule.prey_lua_entities, rule.prey_lua_radius or 16,
					rule.prey_lua_min_count or 1)
				if ok and type(found) == "boolean" then return found end
			end
			return false
		end
		return true
	end

	local function matches_roof(pos, rule)
		local max_distance = rule.roof_max_distance
		if max_distance == nil then return true end
		if type(core.native_mob_spawn_roof) ~= "function" then return false end
		return core.native_mob_spawn_roof(pos, max_distance)
	end

	has_cave_cover = function(pos, max_distance)
		if type(pos) ~= "table" or type(core.native_mob_spawn_roof) ~= "function" then
			return false
		end
		return core.native_mob_spawn_roof(pos, max_distance)
	end

	local function matches_entrance(
			pos, rule, column_base_y, surface_cache, budget, spawn_context)
		local max_distance = rule.entrance_max_distance
		if max_distance == nil then return true end
		if spawn_context and
				type(core.native_mob_spawn_context_entrance) == "function" then
			local ok, matches = pcall(core.native_mob_spawn_context_entrance,
				pos, spawn_context, column_base_y)
			if ok and type(matches) == "boolean" then return matches end
			return false
		end
		if type(core.native_mob_spawn_entrance) == "function" then
			local cache_key = pos.x .. ":" .. pos.z
			local ok, matches, depth_valid, path_checked, surface_y = pcall(
				core.native_mob_spawn_entrance, pos, rule.surface_search or 128,
				column_base_y, math.max(0, 4 - budget.used), max_distance,
				surface_cache[cache_key])
			if ok and type(matches) == "boolean" and
					type(depth_valid) == "boolean" and type(path_checked) == "boolean" then
				if type(surface_y) == "number" then surface_cache[cache_key] = surface_y end
				if path_checked then budget.used = budget.used + 1 end
				return depth_valid and path_checked and matches
			end
		end
		return false
	end

	local function matches_water_depth(pos, rule, cache)
		if rule.water_depth_min == nil and rule.water_depth_max == nil then return true end
		local minimum = rule.water_depth_min or 0
		local maximum = rule.water_depth_max or 128
		if type(core.native_mob_spawn_water_depth) ~= "function" then return false end
		return core.native_mob_spawn_water_depth(pos, minimum, maximum, cache)
	end

	local function choose_rule()
		local time = core.get_timeofday()
		local context = get_native_spawn_rule_context()
		if not context then return nil, nil end
		local ok, name, rule = pcall(core.native_mob_choose_spawn_rule,
			context, core.registered_native_mob_spawns, time)
		if ok and ((name == nil and rule == nil) or
				(type(name) == "string" and type(rule) == "table")) then
			return name, rule
		end
		return nil, nil
	end

	-- Game mods can disable a generic rule when a specialized scheduler owns the
	-- species population (for example Earth habitat anchors).
	function core.set_native_mob_spawn_rule_enabled(name, enabled)
		if type(name) ~= "string" or type(enabled) ~= "boolean" then
			return false, "expected a species name and boolean enabled state"
		end
		local rule = core.registered_native_mob_spawns[name]
		if not rule then return false, "no natural spawn rule for '" .. name .. "'" end
		rule.enabled = enabled
		return true
	end

	local function finite_climate_value(value)
		return type(value) == "number" and value == value and
			value ~= math.huge and value ~= -math.huge
	end

	local function population_cap_stops_candidate(reason)
		if type(reason) ~= "string" or not reason:match("^population_limit:") then
			return false
		end
		local detail = reason:sub(18)
		for _, cap in ipairs({"world_active=", "wild_category=", "managed_category=", "species="}) do
			if detail:find(cap, 1, true) then return true end
		end
		return false
	end

	return {
		matches_node = matches_node,
		matches_lava_edge = matches_lava_edge,
		biome_name = biome_name,
		matches_biome = matches_biome,
		depth_below_surface = depth_below_surface,
		matches_depth = matches_depth,
		matches_surface_slope = matches_surface_slope,
		has_required_prey = has_required_prey,
		matches_roof = matches_roof,
		has_cave_cover = has_cave_cover,
		matches_entrance = matches_entrance,
		matches_water_depth = matches_water_depth,
		choose_rule = choose_rule,
		population_cap_stops_candidate = population_cap_stops_candidate,
		finite_climate_value = finite_climate_value,
	}
end
