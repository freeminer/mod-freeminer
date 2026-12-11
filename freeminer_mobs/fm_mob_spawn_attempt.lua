-- Execute one bounded natural-spawn attempt against shared immutable helpers.
return function(core, context)
	local NATIVE_MOB_POSITION_LIMIT = context.position_limit
	local spawn_center = context.spawn_center
	local progression_distance = context.progression_distance
	local region_band = context.region_band
	local matches_node = context.matches_node
	local adjacent_water = context.adjacent_water
	local matches_lava_edge = context.matches_lava_edge
	local matches_biome = context.matches_biome
	local matches_depth = context.matches_depth
	local matches_surface_slope = context.matches_surface_slope
	local matches_natural_stone = context.matches_natural_stone
	local matches_chamber = context.matches_chamber
	local has_required_prey = context.has_required_prey
	local matches_roof = context.matches_roof
	local matches_entrance = context.matches_entrance
	local matches_water_depth = context.matches_water_depth
	local get_spawn_climate = context.get_spawn_climate
	local population_cap_stops_candidate = context.population_cap_stops_candidate
	local finite_climate_value = context.finite_climate_value
	local spawn_rejection_trace = context.spawn_rejection_trace
	local function try_spawn_near(player_pos, player_positions, name, rule, candidate_block,
			climate_cache, probe_budget, before_insert, after_insert)
		local trace_enabled = spawn_rejection_trace.enabled()
		local trace_context = {species = name, gate = "definition"}
		local block_size = core.MAP_BLOCKSIZE or 16
		if candidate_block then
			trace_context.position = {
				x = candidate_block.x * block_size,
				y = candidate_block.y * block_size + math.floor(block_size / 2),
				z = candidate_block.z * block_size,
			}
		else
			trace_context.position = player_pos
		end

		local failures = {}
		local function reject(reason, gate, detail)
			failures[reason] = (failures[reason] or 0) + 1
			if trace_enabled then
				trace_context.reason = reason
				trace_context.gate = gate or trace_context.gate
				trace_context.detail = detail
				spawn_rejection_trace.emit(trace_context)
			end
		end
		if not player_pos then
			reject("player_unavailable")
			return false, "player_unavailable"
		end
		local mob_definition = core.registered_native_mobs[name]
		local is_swimmer = mob_definition and mob_definition.swims == true
		local is_lava_swimmer = mob_definition and mob_definition.swims_in_lava == true
		local properties = mob_definition and mob_definition.initial_properties
		local collisionbox = properties and properties.collisionbox
		if collisionbox ~= nil and type(collisionbox) ~= "table" then
			reject("invalid_collisionbox")
			return false, "invalid_collisionbox"
		end
		local bottom = collisionbox and collisionbox[2] or -0.5
		if type(bottom) ~= "number" or bottom ~= bottom or bottom == math.huge or
				bottom == -math.huge then
			reject("invalid_collisionbox")
			return false, "invalid_collisionbox"
		end
		local permanent_population_detail
		local terrain_surface_cache = {}
		local water_depth_cache = {}
		local natural_stone_cache = {}
		local chamber_cache = {}
		local entrance_path_budget = {used = 0}
		local function native_geometry_checks(pos, ground_pos, rule, swimmer)
			if type(core.native_mob_spawn_geometry) ~= "function" then return nil end
			local radius, height = 0, 0
			if rule.chamber_radius then
				radius = math.max(1, math.min(4, math.floor(rule.chamber_radius or 1)))
				height = math.max(2, math.min(8, math.floor(rule.chamber_height or 3)))
			end
			if not (rule.requires_adjacent_water and not swimmer) and
					not rule.natural_stone_patch and radius == 0 then
				return nil
			end
			local ok, first, second, third = pcall(core.native_mob_spawn_geometry, pos, ground_pos,
				rule.requires_adjacent_water == true and not swimmer,
				rule.natural_stone_patch == true, radius, height)
			if not ok then return nil end
			if type(first) == "table" then return first end
			if type(first) == "boolean" and type(second) == "boolean" and
					type(third) == "boolean" then
				return first, second, third
			end
			return nil
		end
		-- The predicates run in candidate order, so only the latest coordinate
		-- tuple can be reused. Keep scalar keys to avoid per-probe cache tables.
		local geometry_cached = false
		local geometry_pos_x, geometry_pos_y, geometry_pos_z
		local geometry_ground_x, geometry_ground_y, geometry_ground_z
		local geometry_result, geometry_natural_stone, geometry_chamber_clear
		local function get_geometry(pos, ground_pos, rule, swimmer)
			if geometry_cached and geometry_pos_x == pos.x and
					geometry_pos_y == pos.y and geometry_pos_z == pos.z and
					geometry_ground_x == ground_pos.x and
					geometry_ground_y == ground_pos.y and
					geometry_ground_z == ground_pos.z then
				return geometry_result, geometry_natural_stone, geometry_chamber_clear
			end
			geometry_pos_x, geometry_pos_y, geometry_pos_z = pos.x, pos.y, pos.z
			geometry_ground_x, geometry_ground_y, geometry_ground_z =
				ground_pos.x, ground_pos.y, ground_pos.z
			geometry_result, geometry_natural_stone, geometry_chamber_clear =
				native_geometry_checks(pos, ground_pos, rule, swimmer)
			geometry_cached = true
			return geometry_result, geometry_natural_stone, geometry_chamber_clear
		end
		local function geometry_matches(pos, ground_pos, rule, swimmer, field, fallback)
			local adjacent_water, natural_stone, chamber_clear =
				get_geometry(pos, ground_pos, rule, swimmer)
			if type(adjacent_water) == "table" then
				return adjacent_water[field] == true
			end
			if type(adjacent_water) == "boolean" then
				if field == "adjacent_water" then return adjacent_water end
				if field == "natural_stone" then return natural_stone end
				if field == "chamber_clear" then return chamber_clear end
			end
			return fallback()
		end
		local function spawn_volume_failure(pos, ground_pos, rule)
			if core.is_protected and core.is_protected(ground_pos, "") then
				return "protected"
			end
			local box = collisionbox or
			{
				-0.5, -0.5, -0.5, 0.5, 0.5, 0.5
			}
			if type (box) ~= "table" then return "invalid_collisionbox" end
			local extra_headroom = rule.extra_headroom or 0
			local lo, hi, volume = {}, {}, 1
			for i, axis in ipairs({"x", "y", "z"}) do
				local a, b = box[i], box[i + 3]
				if type(a) ~= "number" or type(b) ~= "number" or a ~= a or b ~= b or a > b then return "invalid_collisionbox" end
				lo[i] = math.floor(pos[axis] + a + 0.500001)
				hi[i] = math.floor(pos[axis] + b + 0.499999)
				if lo[i] > hi[i] then hi[i] = lo[i] end
				volume = volume * (hi[i] - lo[i] + 1)
				if lo[i] < -NATIVE_MOB_POSITION_LIMIT or
						hi[i] > NATIVE_MOB_POSITION_LIMIT or volume > 128 then
					return "invalid_collisionbox"
				end
			end
			local native_volume_checked = false
			if type(core.native_mob_spawn_volume) == "function" then
				for x = lo[1], hi[1] do for y = lo[2], hi[2] do for z = lo[3], hi[3] do
					local p = {x=x, y=y, z=z}
					if core.is_protected and core.is_protected(p, "") then
						return "protected"
					end
				end end end
				local ok, failure = pcall(core.native_mob_spawn_volume, pos, box,
					is_swimmer == true, is_lava_swimmer == true, extra_headroom)
				if ok then
					native_volume_checked = true
					if failure then return failure end
				end
			end
			if not native_volume_checked then
			for x = lo[1], hi[1] do for y = lo[2], hi[2] do for z = lo[3], hi[3] do
				local p = {x=x, y=y, z=z}
				if core.is_protected and core.is_protected(p, "") then return "protected" end
				local node = core.get_node_or_nil(p)
				local def = node and core.registered_nodes[node.name]
				if not def or node.name == "ignore" or not core.is_native_mob_spawn_block_active(p) then return "unloaded" end
				local lava = core.get_item_group(node.name, "lava") > 0
				if (def.damage_per_second or 0) > 0 and
						not (is_lava_swimmer and lava) then return "hazard" end
				if is_swimmer then
					if (def.liquidtype or "none") == "none" or
							(is_lava_swimmer and not lava) or
							(not is_lava_swimmer and
								(core.get_item_group(node.name, "water") <= 0 or lava)) then
						return is_lava_swimmer and "lava_habitat" or "water_habitat"
					end
				elseif (def.liquidtype or "none") ~= "none" then
					return "hazard"
				end
				if def.walkable then
					for _, part in ipairs(core.get_node_boxes("collision_box", p, node)) do
						if pos.x + box[1] < x + part[4] and pos.x + box[4] > x + part[1] and
								pos.y + box[2] < y + part[5] - 0.000001 and
								pos.y + box[5] > y + part[2] + 0.000001 and
								pos.z + box[3] < z + part[6] and pos.z + box[6] > z + part[3] then
							return "clearance"
						end
					end
				end
			end end end
			if extra_headroom > 0 then
				local head_bottom = pos.y + box[5]
				local head_top = head_bottom + extra_headroom
				local first_y = math.floor(head_bottom + 0.500001)
				local last_y = math.floor(head_top + 0.499999)
				if first_y < -NATIVE_MOB_POSITION_LIMIT or
						last_y > NATIVE_MOB_POSITION_LIMIT then
					return "headroom_bounds"
				end
				for x = lo[1], hi[1] do for y = first_y, last_y do for z = lo[3], hi[3] do
					local p = {x=x, y=y, z=z}
					local node = core.get_node_or_nil(p)
					local def = node and core.registered_nodes[node.name]
					if not def or node.name == "ignore" or
							not core.is_native_mob_spawn_block_active(p) then
						return "headroom_unloaded"
					end
					if (def.damage_per_second or 0) > 0 or
							(def.liquidtype or "none") ~= "none" then
						return "headroom_hazard"
					end
					if def.walkable then
						for _, part in ipairs(core.get_node_boxes("collision_box", p, node)) do
							if pos.x + box[1] < x + part[4] and pos.x + box[4] > x + part[1] and
									head_bottom < y + part[5] - 0.000001 and
									head_top > y + part[2] + 0.000001 and
									pos.z + box[3] < z + part[6] and
									pos.z + box[6] > z + part[3] then
								return "headroom"
							end
						end
					end
				end end end
			end
			end
			if not is_swimmer and (not properties or properties.physical ~= false) then
				local support_points, native_support = nil, false
				if type(core.native_mob_spawn_support) == "function" then
					local ok, result = pcall(core.native_mob_spawn_support, pos, box)
					if ok and type(result) == "table" and #result == 4 then
						local valid = true
						for index = 1, 4 do
							local point = result[index]
							local p = type(point) == "table" and point.position or nil
							if type(point) ~= "table" or type(p) ~= "table" or
									type(p.x) ~= "number" or type(p.y) ~= "number" or
									type(p.z) ~= "number" or type(point.loaded) ~= "boolean" or
									type(point.walkable) ~= "boolean" or
									type(point.hazard) ~= "boolean" or
									type(point.supported) ~= "boolean" then
								valid = false
								break
							end
						end
						if valid then
							support_points, native_support = result, true
						end
					end
				end
				if native_support then
					for _, point in ipairs(support_points) do
						if not point.loaded or not point.walkable then return "support" end
						if core.is_protected and core.is_protected(point.position, "") then
							return "protected"
						end
						if point.hazard then return "hazard" end
						if not point.supported then return "support" end
					end
				else
				local bottom_y = pos.y + box[2]
				local floor_y = math.floor(bottom_y + 0.5 - 0.02)
				for _, x in ipairs({pos.x + box[1] + 0.02, pos.x + box[4] - 0.02}) do
					for _, z in ipairs({pos.z + box[3] + 0.02, pos.z + box[6] - 0.02}) do
						local floor = {x=math.floor(x+0.5), y=floor_y, z=math.floor(z+0.5)}
						local node = core.get_node_or_nil(floor)
						local def = node and core.registered_nodes[node.name]
						if not def or not def.walkable or node.name == "ignore" or
								not core.is_native_mob_spawn_block_active(floor) then return "support" end
						if core.is_protected and core.is_protected(floor, "") then return "protected" end
						if (def.damage_per_second or 0) > 0 or (def.liquidtype or "none") ~= "none" then return "hazard" end
						local supported = false
						for _, part in ipairs(core.get_node_boxes("collision_box", floor, node)) do
							local local_x, local_z = x - floor.x, z - floor.z
							local top = floor.y + part[5]
							if local_x >= part[1] and local_x <= part[4] and local_z >= part[3] and
									local_z <= part[6] and top >= bottom_y - 0.08 and top <= bottom_y + 0.02 then
								supported = true; break
							end
						end
						if not supported then return "support" end
					end
				end
			end
			end
			if properties and properties.physical ~= false and
					properties.collide_with_objects ~= false then
				local native_collision_checked = false
				if type(core.native_mob_spawn_collision) == "function" then
					local ok, failure = pcall(core.native_mob_spawn_collision, pos, box)
					if ok and (failure == false or failure == "crowded" or
							failure == "occupied") then
						native_collision_checked = true
						if failure then return failure end
					end
				end
				if not native_collision_checked then
					local extent_x = math.max(math.abs(box[1]), math.abs(box[4]))
					local extent_y = math.max(math.abs(box[2]), math.abs(box[5]))
					local extent_z = math.max(math.abs(box[3]), math.abs(box[6]))
					local radius = math.sqrt(extent_x * extent_x + extent_y * extent_y +
						extent_z * extent_z) + 2
					local objects = core.get_objects_inside_radius(pos, radius)
					if #objects > 256 then return "crowded" end
					for _, object in ipairs(objects) do
						local object_pos = object:get_pos()
						local object_properties = object:get_properties()
						local object_box = object_properties and object_properties.collisionbox
						if object_pos and object_properties and object_properties.physical ~= false and
								type(object_box) == "table" and #object_box >= 6 then
							local valid_box = true
							for index = 1, 6 do
								local value = object_box[index]
								if type(value) ~= "number" or value ~= value or
										value == math.huge or value == -math.huge then
									valid_box = false
									break
								end
							end
							if valid_box and pos.x + box[1] < object_pos.x + object_box[4] and
									pos.x + box[4] > object_pos.x + object_box[1] and
									pos.y + box[2] < object_pos.y + object_box[5] and
									pos.y + box[5] > object_pos.y + object_box[2] and
									pos.z + box[3] < object_pos.z + object_box[6] and
									pos.z + box[6] > object_pos.z + object_box[3] then
								return "occupied"
							end
						end
					end
				end
			end
			return nil
		end
		local spawn_context
		if type(core.native_mob_spawn_context) == "function" then
			local ok, context = pcall(core.native_mob_spawn_context, rule.nodes,
				player_positions, rule.min_player_distance, rule.max_player_distance)
			if ok and type(context) == "userdata" then spawn_context = context end
		end
		local function query_spawn_column(x, z, y)
			if spawn_context then
				return pcall(core.native_mob_spawn_column, x, z, y,
					is_swimmer == true, bottom, spawn_context)
			end
			return pcall(core.native_mob_spawn_column, x, z, y,
				is_swimmer == true, bottom, rule.nodes, player_positions,
				rule.min_player_distance, rule.max_player_distance)
		end
		for _ = 1, 3 do
			if probe_budget.used >= probe_budget.limit then
				probe_budget.exhausted = true
				reject("cycle_probe_budget", "budget")
				return false, "cycle_probe_budget", permanent_population_detail
			end
			probe_budget.used = probe_budget.used + 1
			local x, z
			if candidate_block then
				local block_size = core.MAP_BLOCKSIZE or 16
				x = candidate_block.x * block_size + math.random(0, block_size - 1)
				z = candidate_block.z * block_size + math.random(0, block_size - 1)
			else
				local angle = math.random() * math.pi * 2
				local distance = rule.min_player_distance + math.random() *
					(rule.max_player_distance - rule.min_player_distance)
				x = math.floor(player_pos.x + math.cos(angle) * distance)
				z = math.floor(player_pos.z + math.sin(angle) * distance)
			end
			local y_start = candidate_block and
				(candidate_block.y * (core.MAP_BLOCKSIZE or 16) +
					math.floor((core.MAP_BLOCKSIZE or 16) / 2)) or math.floor(player_pos.y)
			local y_offset = math.random(-8, 8)
			for delta = -8, 8 do
				local y = y_start + ((y_offset + delta + 24) % 17) - 8
				-- Several Lua terrain APIs used below still take signed 16-bit positions.
				-- Reject the whole probe before calling them outside the native spawn envelope.
				if trace_enabled then
					trace_context.gate = "bounds"
					trace_context.position = {x = x, y = y + (is_swimmer and 0 or 1), z = z}
					trace_context.ground, trace_context.light = nil, nil
					trace_context.heat, trace_context.humidity = nil, nil
					trace_context.player_distance = nil
					trace_context.min_light, trace_context.max_light = rule.min_light, rule.max_light
					trace_context.min_player_distance = rule.min_player_distance
					trace_context.max_player_distance = rule.max_player_distance
				end
				if x < -NATIVE_MOB_POSITION_LIMIT or x > NATIVE_MOB_POSITION_LIMIT or
						z < -NATIVE_MOB_POSITION_LIMIT or z > NATIVE_MOB_POSITION_LIMIT or
						y < -NATIVE_MOB_POSITION_LIMIT or y + 1 > NATIVE_MOB_POSITION_LIMIT then
					reject("position_bounds")
				else
					local ground_pos = {x = x, y = y, z = z}
					local native_row
					local native_ground, native_mob_y, native_light, native_support_top
					local native_matches_ground, native_ground_walkable, native_ground_liquid
					local native_ground_damaging, native_ground_water, native_ground_lava
					local native_mob_block_active, native_ground_block_active
					local native_player_distance
					if type(core.native_mob_spawn_column) == "function" then
						local ok, available, ground_result, mob_y_result, light_result,
							support_result, matches_result, walkable_result, liquid_result,
							damaging_result, water_result, lava_result, mob_active_result,
							ground_active_result, distance_result =
							query_spawn_column(x, z, y)
						if ok and available == true and type(mob_y_result) == "number" and
								mob_y_result == mob_y_result and mob_y_result ~= math.huge and
								mob_y_result ~= -math.huge and
								(ground_result == nil or (type(ground_result) == "table" and
									type(ground_result.name) == "string")) and
								(light_result == nil or (type(light_result) == "number" and
									light_result == light_result and light_result ~= math.huge and
									light_result ~= -math.huge)) and
								(support_result == nil or (type(support_result) == "number" and
									support_result == support_result and support_result ~= math.huge and
									support_result ~= -math.huge)) and
								type(matches_result) == "boolean" and
								type(walkable_result) == "boolean" and
								type(liquid_result) == "boolean" and
								type(damaging_result) == "boolean" and
								type(water_result) == "boolean" and
								type(lava_result) == "boolean" and
								type(mob_active_result) == "boolean" and
								type(ground_active_result) == "boolean" and
								type(distance_result) == "number" and
								distance_result == distance_result and
								distance_result ~= math.huge and
								distance_result ~= -math.huge then
							native_row = true
							native_ground, native_mob_y = ground_result, mob_y_result
							native_light, native_support_top = light_result, support_result
							native_matches_ground = matches_result
							native_ground_walkable, native_ground_liquid =
								walkable_result, liquid_result
							native_ground_damaging = damaging_result
							native_ground_water, native_ground_lava = water_result, lava_result
							native_mob_block_active = mob_active_result
							native_ground_block_active = ground_active_result
							native_player_distance = distance_result
						end
					end
					local ground, mob_pos, light, support_top
					if native_row then
						ground = native_ground
						mob_pos = {x = x, y = native_mob_y, z = z}
						light = native_light
						support_top = native_support_top
					else
						ground = core.get_node_or_nil(ground_pos)
						mob_pos = is_swimmer and ground_pos or {x = x, y = y + 1, z = z}
					end
					local ground_def = ground and not native_row and
						core.registered_nodes[ground.name]
					local matches_ground = false
					local ground_walkable, ground_liquid, ground_damaging
					local ground_water, ground_lava
					if native_row then
						matches_ground = native_matches_ground
						ground_walkable, ground_liquid = native_ground_walkable,
							native_ground_liquid
						ground_damaging, ground_water, ground_lava =
							native_ground_damaging, native_ground_water, native_ground_lava
					else
						ground_walkable = ground_def and ground_def.walkable or false
						ground_liquid = ground_def and (ground_def.liquidtype or "none") ~= "none" or false
						ground_damaging = ground_def and (ground_def.damage_per_second or 0) > 0 or false
						ground_water = ground and core.get_item_group(ground.name, "water") > 0 or false
						ground_lava = ground and core.get_item_group(ground.name, "lava") > 0 or false
						matches_ground = ground and matches_node(ground.name, rule.nodes) or false
					end
					if not native_row and not is_swimmer and ground_def and ground_def.walkable then
						for _, box in ipairs(core.get_node_boxes(
								"collision_box", ground_pos, ground)) do
							if box[1] <= 0 and box[3] <= 0 and
									box[4] >= 0 and box[6] >= 0 then
								support_top = math.max(support_top or -math.huge,
										box[5])
							end
						end
						if support_top then
							mob_pos = {x = x, y = y + support_top - bottom, z = z}
						end
					end
					if not native_row then light = core.get_node_light(mob_pos) end
					local player_distance
					if native_row then
						player_distance = native_player_distance
					else
						player_distance = math.huge
						for _, nearby_pos in ipairs(player_positions) do
							player_distance = math.min(player_distance,
								vector.distance(nearby_pos, mob_pos))
						end
					end
					local candidate_region_band
					if rule.region_min_band or rule.region_max_band then
						candidate_region_band = region_band(mob_pos)
					end
					if trace_enabled then
						trace_context.gate = "candidate_probe"
						trace_context.position = mob_pos
						trace_context.ground = ground and ground.name
						trace_context.light = light
						trace_context.player_distance = player_distance
					end
					if player_distance < rule.min_player_distance or
							player_distance > rule.max_player_distance then
						reject("player_distance")
					elseif not ground or (not native_row and not ground_def) then
						reject("unloaded")
					elseif is_swimmer and (not matches_ground or not ground_liquid or
							(is_lava_swimmer and not ground_lava) or
							(not is_lava_swimmer and (not ground_water or ground_lava))) then
						reject(is_lava_swimmer and "lava_habitat" or "water_habitat")
					elseif is_swimmer and not is_lava_swimmer and
							not matches_water_depth(mob_pos, rule,
							water_depth_cache) then
						reject("water_depth")
					elseif not is_swimmer and
							(not matches_ground or not ground_walkable) then
						reject("ground")
					elseif not is_swimmer and rule.requires_adjacent_water and
							not geometry_matches(mob_pos, ground_pos, rule, is_swimmer,
								"adjacent_water", function() return adjacent_water(ground_pos) end) then
						reject("water_habitat")
					elseif (ground_damaging and not (is_lava_swimmer and ground_lava)) or
							(ground_lava and not is_lava_swimmer) or
							(not is_swimmer and ground_liquid) then
						reject("hazard")
					elseif (native_row and
							(not native_mob_block_active or not native_ground_block_active)) or
							(not native_row and
								(not core.is_native_mob_spawn_block_active(mob_pos) or
									not core.is_native_mob_spawn_block_active(ground_pos))) then
						reject("inactive_block")
					elseif not light or light < rule.min_light or light > rule.max_light or
							(rule.requires_dark and light > 7) then
						reject("light")
					elseif (rule.height_min and mob_pos.y < rule.height_min) or
							(rule.height_max and mob_pos.y > rule.height_max) then
						reject("height")
					elseif (rule.depth_min ~= nil or rule.depth_max ~= nil) and
							not matches_depth(mob_pos, rule, y_start, terrain_surface_cache) then
						reject("terrain_depth")
					elseif not is_swimmer and
							not matches_surface_slope(mob_pos, rule, terrain_surface_cache) then
						reject("surface_slope")
					elseif rule.natural_stone_patch and
							not geometry_matches(mob_pos, ground_pos, rule, is_swimmer,
								"natural_stone", function() return matches_natural_stone(mob_pos,
									natural_stone_cache) end) then
						reject("natural_stone")
					elseif rule.chamber_radius and
							not geometry_matches(mob_pos, ground_pos, rule, is_swimmer,
								"chamber_clear", function() return matches_chamber(mob_pos,
									rule.chamber_radius, rule.chamber_height, chamber_cache) end) then
						reject("chamber_clearance")
					elseif (not is_swimmer or rule.roof_max_distance ~= nil) and
							not matches_roof(mob_pos, rule) then
						reject("roof")
					elseif not is_swimmer and not matches_entrance(mob_pos, rule, y_start,
							terrain_surface_cache, entrance_path_budget) then
						reject("entrance")
					elseif (rule.progression_min_radius or rule.progression_max_radius) and
							(not spawn_center or
							(rule.progression_min_radius and progression_distance(mob_pos) < rule.progression_min_radius) or
							(rule.progression_max_radius and progression_distance(mob_pos) > rule.progression_max_radius)) then
						reject("progression_radius")
					elseif (rule.region_min_band or rule.region_max_band) and
							(not candidate_region_band or
							(rule.region_min_band and candidate_region_band < rule.region_min_band) or
							(rule.region_max_band and candidate_region_band > rule.region_max_band)) then
						reject("region_band")
					elseif not has_required_prey(mob_pos, rule) then
						reject("prey_unavailable")
					elseif core.is_protected and core.is_protected(mob_pos, "") then
						reject("protected")
					elseif not matches_biome(rule.biome_check_ground and ground_pos or mob_pos, rule) then
						reject("biome")
					elseif rule.lava_edge_radius and
							not matches_lava_edge(mob_pos, rule) then
						reject("lava_edge")
					else
						local min_temperature = mob_definition and
							mob_definition.spawn_min_temperature
						local max_temperature = mob_definition and
							mob_definition.spawn_max_temperature
						local min_humidity = mob_definition and mob_definition.spawn_min_humidity
						local max_humidity = mob_definition and mob_definition.spawn_max_humidity
						local needs_humidity = min_humidity and max_humidity and
								(min_humidity > 0 or max_humidity < 100)
						local temperature, humidity, liquid_heat_adjustment = get_spawn_climate(
							mob_pos, needs_humidity, climate_cache, mob_definition,
							is_swimmer, collisionbox, is_lava_swimmer)
						if trace_enabled then
							trace_context.heat = finite_climate_value(temperature) and
								(liquid_heat_adjustment == nil or
									finite_climate_value(liquid_heat_adjustment)) and
								temperature - (liquid_heat_adjustment or 0) or nil
							trace_context.water_heat_adjustment =
								finite_climate_value(liquid_heat_adjustment) and
								liquid_heat_adjustment or nil
							trace_context.spawn_temperature =
								finite_climate_value(temperature) and temperature or nil
							trace_context.humidity = finite_climate_value(humidity) and humidity or nil
						end
						if not finite_climate_value(temperature) or
								not finite_climate_value(min_temperature) or
								not finite_climate_value(max_temperature) or
								temperature < min_temperature or temperature > max_temperature then
							reject("temperature")
						elseif not finite_climate_value(min_humidity) or
								not finite_climate_value(max_humidity) or
								((min_humidity > 0 or max_humidity < 100) and
										(not finite_climate_value(humidity) or
											humidity < min_humidity or humidity > max_humidity)) then
							reject("humidity")
						else
							local spawn_pos = mob_pos
						if not is_swimmer and not support_top then
							reject("support", "support")
							spawn_pos = nil
							end
							if spawn_pos then
								local volume_failure = spawn_volume_failure(
									spawn_pos, ground_pos, rule)
								if volume_failure then
									reject(volume_failure, "volume")
								else
									local marker_ok, marker_written = true, true
									if before_insert then
										marker_ok, marker_written = pcall(before_insert, spawn_pos)
									end
									if not marker_ok or marker_written ~= true then
										reject("spawn_marker_storage", "marker")
										return false, "spawn_marker_storage"
									end
									local insert_ok, mob, failure = pcall(core.add_native_mob,
										spawn_pos, name, {
										wild = true,
										population_region_limit = rule.max_per_region,
										population_region_radius = rule.region_radius,
									})
									if not insert_ok then
										mob, failure = nil, "insertion_exception"
									end
									if after_insert then
										local callback_ok = pcall(after_insert, spawn_pos,
												mob ~= nil, mob)
										if not callback_ok then
											reject("spawn_marker_callback", "marker")
										end
									end
									if mob then return true end
									if failure == "insertion_exception" then
										reject("insertion_exception", "commit")
									elseif type(failure) == "string" and
											failure:match("^population_limit:") then
										reject("population_limit", "population_cap", failure)
										if population_cap_stops_candidate(failure) then
											permanent_population_detail = failure:sub(18)
											return false, "population_limit", permanent_population_detail
										end
									else
										reject("commit_rejected", "commit", tostring(failure))
									end
								end
							end
						end
					end
				end
			end
		end
		local most_common = "no_candidate"
		local most_common_count = 0
		for reason, count in pairs(failures) do
			-- Empty vertical probes routinely dominate otherwise useful failures.
			if reason ~= "ground" and (count > most_common_count or
					(count == most_common_count and reason < most_common)) then
				most_common = reason
				most_common_count = count
			end
		end
		if most_common_count == 0 and failures.ground then most_common = "ground" end
		return false, most_common, permanent_population_detail
	end

	return try_spawn_near
end
