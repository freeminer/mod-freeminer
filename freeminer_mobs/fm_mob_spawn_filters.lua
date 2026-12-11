-- Terrain, habitat, climate, and rule selection helpers for spawning.
return function(core, NATIVE_MOB_POSITION_LIMIT, spawn_rules)
	local matches_biome, depth_below_surface, has_cave_cover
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

	local function adjacent_water(ground_pos)
		if ground_pos.x <= -NATIVE_MOB_POSITION_LIMIT or
				ground_pos.x >= NATIVE_MOB_POSITION_LIMIT or
				ground_pos.z <= -NATIVE_MOB_POSITION_LIMIT or
				ground_pos.z >= NATIVE_MOB_POSITION_LIMIT or
				ground_pos.y < -NATIVE_MOB_POSITION_LIMIT + 1 or
				ground_pos.y > NATIVE_MOB_POSITION_LIMIT - 2 then
			return false
		end
		for _, offset in ipairs({{-1, 0}, {1, 0}, {0, -1}, {0, 1}}) do
			for _, dy in ipairs({-1, 0, 1, 2}) do
				local pos = {x=ground_pos.x+offset[1], y=ground_pos.y+dy,
					z=ground_pos.z+offset[2]}
				local node = core.get_node_or_nil(pos)
				local def = node and core.registered_nodes[node.name]
				if def and (def.liquidtype or "none") ~= "none" and
						core.get_item_group(node.name, "water") > 0 and
						core.get_item_group(node.name, "lava") <= 0 then
					return true
				end
			end
		end
		return false
	end

	local function matches_lava_edge(pos, rule)
		local radius = rule.lava_edge_radius
		if radius == nil then return true end
		if radius < 1 or radius > 6 or
				pos.x - radius < -NATIVE_MOB_POSITION_LIMIT or
				pos.x + radius > NATIVE_MOB_POSITION_LIMIT or
				pos.y - radius < -NATIVE_MOB_POSITION_LIMIT or
				pos.y + radius > NATIVE_MOB_POSITION_LIMIT or
				pos.z - radius < -NATIVE_MOB_POSITION_LIMIT or
				pos.z + radius > NATIVE_MOB_POSITION_LIMIT then
			return false
		end
		local radius_squared = radius * radius
		local path_targets
		if type(core.native_mob_spawn_lava_edge) == "function" then
			local ok, result = pcall(core.native_mob_spawn_lava_edge, pos, radius)
			local result_count = type(result) == "table" and #result or 0
			local valid = ok and type(result) == "table" and result_count <= 4
			if valid then
				for key in pairs(result) do
					if type(key) ~= "number" or key % 1 ~= 0 or key < 1 or
							key > result_count then
						valid = false
						break
					end
				end
			end
			if valid then
				for index = 1, result_count do
					local target = result[index]
					if type(target) ~= "table" or type(target.x) ~= "number" or
							type(target.y) ~= "number" or type(target.z) ~= "number" or
							target.x % 1 ~= 0 or target.y % 1 ~= 0 or target.z % 1 ~= 0 then
						valid = false
						break
					end
				end
			end
			if valid then path_targets = result end
		end
		if not path_targets then
			path_targets = {}
			for dx = -radius, radius do
				for dy = -radius, radius do
					for dz = -radius, radius do
						if dx * dx + dy * dy + dz * dz <= radius_squared then
							local lava_pos = {x = pos.x + dx, y = pos.y + dy,
								z = pos.z + dz}
							if not core.is_native_mob_spawn_block_active(lava_pos) then
								return false
							end
							local lava = core.get_node_or_nil(lava_pos)
							if not lava or lava.name == "ignore" then return false end
							if core.get_item_group(lava.name, "lava") > 0 then
								for _, offset in ipairs({{-1, 0}, {1, 0}, {0, -1}, {0, 1}}) do
									local bank_ground = {x = lava_pos.x + offset[1],
										y = lava_pos.y, z = lava_pos.z + offset[2]}
									local bank_body = {x = bank_ground.x, y = bank_ground.y + 1,
										z = bank_ground.z}
									if not core.is_native_mob_spawn_block_active(bank_ground) or
											not core.is_native_mob_spawn_block_active(bank_body) then
										return false
									end
									local ground = core.get_node_or_nil(bank_ground)
									local body = core.get_node_or_nil(bank_body)
									local ground_def = ground and core.registered_nodes[ground.name]
									local body_def = body and core.registered_nodes[body.name]
									if ground_def and body_def and ground.name ~= "ignore" and
											body.name ~= "ignore" and ground_def.walkable and
											(ground_def.liquidtype or "none") == "none" and
											core.get_item_group(ground.name, "lava") <= 0 and
											(ground_def.damage_per_second or 0) <= 0 and
											not body_def.walkable and
											(body_def.liquidtype or "none") == "none" and
											core.get_item_group(body.name, "lava") <= 0 and
											#path_targets < 4 then
										path_targets[#path_targets + 1] = {
											x = bank_ground.x,
											y = bank_ground.y + 1,
											z = bank_ground.z,
										}
									end
								end
							end
						end
					end
				end
			end
		end
		if #path_targets > 0 then
			if type(core.native_mob_has_ground_paths) == "function" then
				local ok, routes = pcall(core.native_mob_has_ground_paths, pos,
					path_targets, 1, 1, true)
				if ok and type(routes) == "table" and #routes > 0 and
						#routes <= #path_targets then
					local connected = false
					local valid = true
					for index = 1, #routes do
						if type(routes[index]) ~= "boolean" then
							valid = false
							break
						end
						if routes[index] then
							if index ~= #routes then
								valid = false
							end
							connected = true
						end
					end
					if valid and (connected or #routes == #path_targets) then
						return connected
					end
				end
			end
			-- An unavailable or malformed batch must not turn unknown routes into
			-- misses. Retain the ordered legacy checks as a correctness fallback.
			for _, target in ipairs(path_targets) do
				if core.native_mob_has_ground_path and
						core.native_mob_has_ground_path(pos, target, 1, 1) then
					return true
				end
			end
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

	matches_biome = function(pos, rule)
		if not rule.biomes then
			return true
		end
		if type(core.native_mob_spawn_biome_matches) == "function" then
			local ok, matches = pcall(core.native_mob_spawn_biome_matches,
				pos, rule.biomes)
			if ok and type(matches) == "boolean" then return matches end
		end
		local biome = biome_name(pos)
		if not biome then
			return rule.allow_missing_biome == true
		end
		for _, name in ipairs(rule.biomes) do
			if name == biome then
				return true
			end
		end
		return false
	end

	depth_below_surface = function(pos, search_height, column_base_y, cache)
		if pos.x < -NATIVE_MOB_POSITION_LIMIT or pos.x > NATIVE_MOB_POSITION_LIMIT or
				pos.z < -NATIVE_MOB_POSITION_LIMIT or pos.z > NATIVE_MOB_POSITION_LIMIT or
				column_base_y - 8 < -NATIVE_MOB_POSITION_LIMIT or
				column_base_y + search_height + 10 > NATIVE_MOB_POSITION_LIMIT then
			return nil
		end
		local key = pos.x .. ":" .. pos.z
		local surface_y = cache[key]
		if not surface_y then
			if core.native_mob_spawn_surface_depth then
				local _, native_surface_y = core.native_mob_spawn_surface_depth(
					pos, search_height, column_base_y)
				surface_y = native_surface_y
			else
				for y = pos.y - 1, column_base_y + search_height + 9 do
					local ground_pos = {x = pos.x, y = y, z = pos.z}
					local ground = core.get_node_or_nil(ground_pos)
					local above = core.get_node_or_nil({x = pos.x, y = y + 1, z = pos.z})
					local ground_def = ground and core.registered_nodes[ground.name]
					local above_def = above and core.registered_nodes[above.name]
					if not ground_def or not above_def then return nil end
					if ground_def.walkable and not above_def.walkable then surface_y = y + 1 end
				end
			end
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
		if core.native_mob_spawn_surface_slope then
			return core.native_mob_spawn_surface_slope(pos, minimum, maximum, cache)
		end
		local lowest, highest = pos.y, pos.y
		for dx = -1, 1 do
			for dz = -1, 1 do
				if dx ~= 0 or dz ~= 0 then
					local x, z = pos.x + dx, pos.z + dz
					if x < -NATIVE_MOB_POSITION_LIMIT or x > NATIVE_MOB_POSITION_LIMIT or
							z < -NATIVE_MOB_POSITION_LIMIT or z > NATIVE_MOB_POSITION_LIMIT then
						return false
					end
					local key = x .. ":" .. z
					local surface_y = cache[key]
					if surface_y == nil then
						for y = pos.y + 2, pos.y - 4, -1 do
							local ground = {x = x, y = y - 1, z = z}
							local above = {x = x, y = y, z = z}
							if not core.is_native_mob_spawn_block_active(ground) or
									not core.is_native_mob_spawn_block_active(above) then
								return false
							end
							local ground_node = core.get_node_or_nil(ground)
							local above_node = core.get_node_or_nil(above)
							local ground_def = ground_node and core.registered_nodes[ground_node.name]
							local above_def = above_node and core.registered_nodes[above_node.name]
							if not ground_def or not above_def or ground_node.name == "ignore" or
									above_node.name == "ignore" then
								return false
							end
							if ground_def.walkable and not above_def.walkable and
									(ground_def.liquidtype or "none") == "none" and
									(ground_def.damage_per_second or 0) <= 0 then
								surface_y = y
								cache[key] = y
								break
							end
						end
						if surface_y == nil then cache[key] = false end
					end
					if surface_y == false or surface_y == nil then return false end
					lowest = math.min(lowest, surface_y)
					highest = math.max(highest, surface_y)
				end
			end
		end
		local slope = highest - lowest
		return slope >= minimum and slope <= maximum
	end

	local function is_natural_stone(name)
		if type(name) ~= "string" then return false end
		if core.get_item_group(name, "mob_natural_stone") > 0 then return true end
		if name == "default:stone" or name == "default:desert_stone" or
				name == "default:sandstone" or name == "default:desert_sandstone" or
				name == "default:silver_sandstone" or
				name:match("^default:stone_with_") then
			return true
		end
		return false
	end

	local function matches_natural_stone(pos, cache)
		local x, y, z = math.floor(pos.x + 0.5), math.floor(pos.y - 0.1),
				math.floor(pos.z + 0.5)
		local key = x .. ":" .. y .. ":" .. z
		local cached = cache[key]
		if cached ~= nil then return cached end
		local natural = 0
		for dx = -1, 1 do
			for dz = -1, 1 do
				local p = {x = x + dx, y = y, z = z + dz}
				if not core.is_native_mob_spawn_block_active(p) then
					cache[key] = false
					return false
				end
				local node = core.get_node_or_nil(p)
				local def = node and core.registered_nodes[node.name]
				if not def or node.name == "ignore" then
					cache[key] = false
					return false
				end
				if def.walkable and is_natural_stone(node.name) then
					natural = natural + 1
				end
			end
		end
		local result = natural >= 5
		cache[key] = result
		return result
	end

	local function matches_chamber(pos, radius, height, cache)
		radius = math.max(1, math.min(4, math.floor(radius or 1)))
		height = math.max(2, math.min(8, math.floor(height or 3)))
		local x, y, z = math.floor(pos.x + 0.5), math.floor(pos.y + 0.01),
				math.floor(pos.z + 0.5)
		local key = x .. ":" .. y .. ":" .. z .. ":" .. radius .. ":" .. height
		local cached = cache[key]
		if cached ~= nil then return cached end
		for dx = -radius, radius do
			for dz = -radius, radius do
				for dy = 0, height - 1 do
					local p = {x = x + dx, y = y + dy, z = z + dz}
					if p.x < -NATIVE_MOB_POSITION_LIMIT or
							p.x > NATIVE_MOB_POSITION_LIMIT or
							p.y < -NATIVE_MOB_POSITION_LIMIT or
							p.y > NATIVE_MOB_POSITION_LIMIT or
							p.z < -NATIVE_MOB_POSITION_LIMIT or
							p.z > NATIVE_MOB_POSITION_LIMIT or
							not core.is_native_mob_spawn_block_active(p) then
						cache[key] = false
						return false
					end
					local node = core.get_node_or_nil(p)
					local def = node and core.registered_nodes[node.name]
					if not def or node.name == "ignore" or def.walkable or
							(def.liquidtype or "none") ~= "none" or
							(def.damage_per_second or 0) > 0 then
						cache[key] = false
						return false
					end
				end
			end
		end
		cache[key] = true
		return true
	end

	local function has_required_prey(pos, rule)
		if rule.prey_species then
			if type(core.has_native_mob_species_near) ~= "function" then
				return false
			end
			local ok, found = pcall(core.has_native_mob_species_near, pos,
				rule.prey_species, rule.prey_radius or 16, rule.prey_min_count or 1)
			if not ok or found ~= true then return false end
		end
		if rule.prey_lua_entities then
			if type(core.get_objects_inside_radius) ~= "function" then
				return false
			end
			local ok, objects = pcall(core.get_objects_inside_radius, pos,
				rule.prey_lua_radius or 16)
			if not ok or type(objects) ~= "table" or #objects > 256 then
				return false
			end
			local wanted = {}
			for _, name in ipairs(rule.prey_lua_entities) do
				wanted[name] = true
			end
			local found = 0
			local min_count = rule.prey_lua_min_count or 1
			for _, object in ipairs(objects) do
				local entity_ok, entity = pcall(function()
					return object:get_luaentity()
				end)
				if entity_ok and entity and wanted[entity.name] then
					found = found + 1
					if found >= min_count then return true end
				end
			end
			return false
		end
		return true
	end

	local function matches_roof(pos, rule)
		local max_distance = rule.roof_max_distance
		if max_distance == nil then return true end
		if pos.x < -NATIVE_MOB_POSITION_LIMIT or pos.x > NATIVE_MOB_POSITION_LIMIT or
				pos.z < -NATIVE_MOB_POSITION_LIMIT or pos.z > NATIVE_MOB_POSITION_LIMIT or
				pos.y < -NATIVE_MOB_POSITION_LIMIT or
				pos.y + max_distance > NATIVE_MOB_POSITION_LIMIT then
			return false
		end
		if core.native_mob_spawn_roof then
			return core.native_mob_spawn_roof(pos, max_distance)
		end
		for offset = 1, max_distance do
			local roof_pos = {x = pos.x, y = pos.y + offset, z = pos.z}
			local roof = core.get_node_or_nil(roof_pos)
			local definition = roof and core.registered_nodes[roof.name]
			if not definition or roof.name == "ignore" then return false end
			if definition.walkable then return true end
		end
		return false
	end

	has_cave_cover = function(pos, max_distance)
		if type(pos) ~= "table" or type(pos.x) ~= "number" or
				type(pos.y) ~= "number" or type(pos.z) ~= "number" or
				pos.x < -NATIVE_MOB_POSITION_LIMIT or pos.x > NATIVE_MOB_POSITION_LIMIT or
				pos.z < -NATIVE_MOB_POSITION_LIMIT or pos.z > NATIVE_MOB_POSITION_LIMIT or
				pos.y < -NATIVE_MOB_POSITION_LIMIT or
				pos.y + max_distance > NATIVE_MOB_POSITION_LIMIT then
			return false
		end
		if core.native_mob_spawn_roof then
			return core.native_mob_spawn_roof(pos, max_distance)
		end
		local x, y, z = math.floor(pos.x), math.floor(pos.y), math.floor(pos.z)
		for offset = 1, max_distance do
			local node = core.get_node_or_nil({x=x, y=y + offset, z=z})
			local definition = node and core.registered_nodes[node.name]
			if not definition or node.name == "ignore" then return false end
			if definition.walkable then return true end
		end
		return false
	end

	local function matches_entrance(pos, rule, column_base_y, surface_cache, budget)
		local max_distance = rule.entrance_max_distance
		if max_distance == nil then return true end
		local depth, surface_y = depth_below_surface(pos, rule.surface_search or 128,
			column_base_y, surface_cache)
		if not depth or not surface_y or depth > max_distance or budget.used >= 4 then
			return false
		end
		budget.used = budget.used + 1
		return core.native_mob_has_ground_path(pos,
			{x = pos.x, y = surface_y, z = pos.z}, 1, 1)
	end

	local function matches_water_depth(pos, rule, cache)
		if rule.water_depth_min == nil and rule.water_depth_max == nil then return true end
		local minimum = rule.water_depth_min or 0
		local maximum = rule.water_depth_max or 128
		if pos.y - maximum < -NATIVE_MOB_POSITION_LIMIT or
				pos.y + maximum > NATIVE_MOB_POSITION_LIMIT then return false end
		if core.native_mob_spawn_water_depth then
			return core.native_mob_spawn_water_depth(pos, minimum, maximum, cache)
		end
		local surface_y
		for offset = 0, maximum do
			local probe = {x=pos.x, y=pos.y+offset, z=pos.z}
			if not core.is_native_mob_spawn_block_active(probe) then return false end
			local node = core.get_node_or_nil(probe)
			local def = node and core.registered_nodes[node.name]
			if not def or node.name == "ignore" then return false end
			if (def.liquidtype or "none") == "none" or
					core.get_item_group(node.name, "water") <= 0 or
					core.get_item_group(node.name, "lava") > 0 then
				if not def.walkable and node.name ~= "air" then return false end
				surface_y = probe.y - 1
				break
			end
		end
		if not surface_y then return false end
		local key = pos.x .. ":" .. pos.z .. ":" .. surface_y
		local cached = cache[key]
		if cached ~= nil then return cached ~= false and cached >= minimum and cached <= maximum end
		local function reject()
			cache[key] = false
			return false
		end
		local depth = 0
		for y = surface_y, surface_y - maximum, -1 do
			local probe = {x=pos.x, y=y, z=pos.z}
			if not core.is_native_mob_spawn_block_active(probe) then return reject() end
			local node = core.get_node_or_nil(probe)
			local def = node and core.registered_nodes[node.name]
			if not def or node.name == "ignore" then return reject() end
			if (def.liquidtype or "none") ~= "none" and
					core.get_item_group(node.name, "water") > 0 and
					core.get_item_group(node.name, "lava") <= 0 then
				depth = depth + 1
			elseif def.walkable and (def.liquidtype or "none") == "none" and
					(def.damage_per_second or 0) <= 0 then
				cache[key] = depth
				return depth >= minimum and depth <= maximum
			else
				return reject()
			end
		end
		return reject()
	end

	local function choose_rule()
		local time = core.get_timeofday()
		local function active(rule)
			if rule.enabled == false then return false end
			if rule.time_min < 0.0 and rule.time_max < 0.0 then return true end
			if rule.time_min < 0.0 or rule.time_max < 0.0 then return false end
			return rule.time_min <= rule.time_max
					and time >= rule.time_min and time < rule.time_max
				or rule.time_min > rule.time_max
					and (time >= rule.time_min or time < rule.time_max)
		end
		local total = 0
		for _, name in ipairs(spawn_rules) do
			local rule = core.registered_native_mob_spawns[name]
			if rule and active(rule) then
				total = total + rule.weight
			end
		end
		if total <= 0 then
			return
		end
		local selected = math.random() * total
		for _, name in ipairs(spawn_rules) do
			local rule = core.registered_native_mob_spawns[name]
			if rule and active(rule) then
				selected = selected - rule.weight
				if selected <= 0 then
					return name, rule
				end
			end
		end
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

	local function get_spawn_climate(pos, needs_humidity, climate_cache,
			mob_definition, is_swimmer, collisionbox, is_lava_swimmer)
		local block_size = core.MAP_BLOCKSIZE or 16
		local key = math.floor(pos.x / block_size) .. ":" ..
				math.floor(pos.y / block_size) .. ":" ..
				math.floor(pos.z / block_size)
		local sample = climate_cache[key]
		if not sample then
			sample = {}
			climate_cache[key] = sample
		end
		local need_heat = not sample.heat_sampled
		local need_humidity = needs_humidity and not sample.humidity_sampled
		local request_liquid = is_swimmer and (need_heat or sample.heat ~= nil)
		local native_submerged, native_average_liquid_heat
		if (need_heat or need_humidity or request_liquid) and
				type(core.get_native_mob_climate) == "function" then
			local ok, heat, humidity, liquid_count, liquid_average =
				pcall(core.get_native_mob_climate, pos, need_heat == true,
					need_humidity == true,
					request_liquid and collisionbox or nil, is_lava_swimmer == true)
			local valid_heat = heat == nil or
				(type(heat) == "number" and heat == heat and heat ~= math.huge and
					heat ~= -math.huge)
			local valid_humidity = humidity == nil or
				(type(humidity) == "number" and humidity == humidity and
					humidity ~= math.huge and humidity ~= -math.huge)
			local valid_liquid = (liquid_count == nil and liquid_average == nil) or
				(type(liquid_count) == "number" and liquid_count >= 0 and
					liquid_count == math.floor(liquid_count) and liquid_count <= 4096 and
					type(liquid_average) == "number" and liquid_average == liquid_average and
					liquid_average ~= math.huge and liquid_average ~= -math.huge)
			if ok and valid_heat and valid_humidity and valid_liquid then
				if need_heat then sample.heat, sample.heat_sampled = heat, true end
				if need_humidity then
					sample.humidity, sample.humidity_sampled = humidity, true
				end
				if request_liquid and liquid_count ~= nil then
					native_submerged, native_average_liquid_heat =
						liquid_count, liquid_average
				end
			end
		end
		if not sample.heat_sampled then
			sample.heat = core.get_native_mob_heat(pos)
			sample.heat_sampled = true
		end
		if needs_humidity and not sample.humidity_sampled then
			sample.humidity = core.get_native_mob_humidity(pos)
			sample.humidity_sampled = true
		end
		local temperature = sample.heat
		local liquid_heat_adjustment
		if is_swimmer and temperature then
			local submerged, average_liquid_heat =
				native_submerged, native_average_liquid_heat
			if submerged == nil and type(core.native_mob_spawn_liquid_sample) == "function" then
				local ok, count, average = pcall(core.native_mob_spawn_liquid_sample,
						pos, collisionbox, is_lava_swimmer == true)
				if ok and type(count) == "number" and count >= 0 and
						count == math.floor(count) and count <= 4096 and
						type(average) == "number" and average == average and
						average ~= math.huge and average ~= -math.huge then
					submerged, average_liquid_heat = count, average
				end
			end
			if submerged == nil then
				local box = collisionbox or {0, 0, 0, 0, 0, 0}
				-- Match oposToPos(position + box edge * BS +/- 0.01 * BS).
				local min_x, min_y, min_z = math.floor(pos.x + box[1] + 0.51),
					math.floor(pos.y + box[2] + 0.51), math.floor(pos.z + box[3] + 0.51)
				local max_x, max_y, max_z = math.floor(pos.x + box[4] + 0.49),
					math.floor(pos.y + box[5] + 0.49), math.floor(pos.z + box[6] + 0.49)
				if max_x < min_x or max_y < min_y or max_z < min_z or
						max_x - min_x > 15 or max_y - min_y > 15 or max_z - min_z > 15 then
					return nil, sample.humidity
				end
				submerged, average_liquid_heat = 0, 0
				local liquid_heat = 0
				for x = min_x, max_x do
					for y = min_y, max_y do
						for z = min_z, max_z do
							local node = core.get_node_or_nil({x=x,y=y,z=z})
							local node_def = node and core.registered_nodes[node.name]
							if not node_def or node.name == "ignore" then
								return nil, sample.humidity
							end
							local lava = core.get_item_group(node.name, "lava") > 0
							if (node_def.liquidtype or "none") ~= "none" and
									(is_lava_swimmer and lava or
									(not is_lava_swimmer and
										core.get_item_group(node.name, "water") > 0 and not lava)) then
								submerged = submerged + 1
								liquid_heat = liquid_heat + math.min(math.max(
									core.get_item_group(node.name, "fm_mob_liquid_heat"),
									-1000), 1000)
							end
						end
					end
				end
				if submerged == 0 then return nil, sample.humidity end
				average_liquid_heat = liquid_heat / submerged
			end
			if submerged == 0 then return nil, sample.humidity end
			liquid_heat_adjustment = (mob_definition.water_heat_offset or 0) +
					average_liquid_heat
			temperature = temperature + liquid_heat_adjustment
		end
		return temperature, sample.humidity, liquid_heat_adjustment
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

	local function finite_climate_value(value)
		return type(value) == "number" and value == value and
			value ~= math.huge and value ~= -math.huge
	end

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
	}
end
