-- Execute one bounded natural-spawn attempt against shared immutable helpers.
return function(core, context)
	local native_spawn_contexts = {}
	local function get_rule(name)
		local registry = core.registered_native_mob_spawns
		local registered = type(registry) == "table" and registry[name]
		return type(registered) == "table" and registered or nil
	end
	local NATIVE_MOB_POSITION_LIMIT = context.position_limit
	local spawn_center = context.spawn_center
	local finite_climate_value = context.finite_climate_value
	local spawn_rejection_trace = context.spawn_rejection_trace
	local function try_spawn_near(player_pos, player_positions, name, candidate_block,
			climate_cache, probe_budget, before_insert, after_insert, rule_context)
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
		local is_swimmer = false
		local permanent_population_detail
		local spawn_context = native_spawn_contexts[name]
		local native_attempt_available = not trace_enabled and
			type(core.native_mob_spawn_attempt) == "function" and
			((type(before_insert) == "table" and after_insert == nil) or
				(type(before_insert) == "function" and type(after_insert) == "function"))
		local rule = (trace_enabled or not native_attempt_available) and get_rule(name) or nil
		if spawn_context then
			if type(core.native_mob_spawn_context_refresh) ~= "function" then
				spawn_context = nil
			else
				local ok, refreshed, swims = pcall(core.native_mob_spawn_context_refresh,
					spawn_context, player_positions)
				if not ok or refreshed ~= true then
					native_spawn_contexts[name] = nil
					spawn_context = nil
				else
					is_swimmer = swims == true
				end
			end
		end
		if not spawn_context and
				type(core.native_mob_spawn_context_from_rule_context) == "function" then
			local ok, compiled, swims = pcall(
				core.native_mob_spawn_context_from_rule_context, rule_context, name,
				player_positions, spawn_center, context.progression_band_width)
			if ok and type(compiled) == "userdata" then
				spawn_context = compiled
				native_spawn_contexts[name] = spawn_context
				is_swimmer = swims == true
			end
		end
		if not spawn_context or
				(trace_enabled and
					type(core.native_mob_spawn_context_dominant_rejection) ~= "function") or
				(trace_enabled and (type(core.native_mob_spawn_column_batch) ~= "function" or
					type(core.native_mob_spawn_validate_candidate_at) ~= "function")) then
			reject("native_spawn_context_unavailable", "native_column")
			return false, "native_spawn_context_unavailable"
		end
		if native_attempt_available then
			local call_ok, success, reason, population_detail, stop_scheduler, failures =
				pcall(core.native_mob_spawn_attempt, player_pos, candidate_block, name,
					nil, spawn_context, climate_cache, probe_budget, before_insert, after_insert)
			if not call_ok or type(success) ~= "boolean" or
					(type(failures) ~= "string" and failures ~= nil) then
				reject("native_spawn_attempt_unavailable", "native_column")
				return false, "native_spawn_attempt_unavailable"
			end
			if success then return true end
			if reason == "cycle_probe_budget" or reason == "spawn_marker_storage" or
					reason == "native_column_unavailable" or
					reason == "native_spawn_attempt_unavailable" then
				return false, reason, population_detail, stop_scheduler == true
			end
			if stop_scheduler == true then
				return false, "population_limit", population_detail, true
			end
			return false, type(failures) == "string" and failures or "no_candidate"
		end
		if trace_enabled and rule and
				type(core.native_mob_spawn_trace_attempt) == "function" then
			local call_ok, success, reason, detail, stop_scheduler = pcall(
				core.native_mob_spawn_trace_attempt, player_pos, name,
				candidate_block, climate_cache, probe_budget, before_insert,
				after_insert, spawn_context, is_swimmer, rule,
				spawn_rejection_trace)
			if call_ok and type(success) == "boolean" then
				return success, reason, detail, stop_scheduler == true
			end
		end
		if type(core.native_mob_spawn_column_batch) ~= "function" or
				type(core.native_mob_spawn_validate_candidate_at) ~= "function" then
			reject("native_spawn_context_unavailable", "native_column")
			return false, "native_spawn_context_unavailable"
		end
		for _ = 1, 3 do
			if not core.native_mob_spawn_scheduler_take_probe(probe_budget) then
				reject("cycle_probe_budget", "budget")
				return false, "cycle_probe_budget", permanent_population_detail
			end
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
			local block_size = core.MAP_BLOCKSIZE or 16
			local y_start = candidate_block and
				(candidate_block.y * block_size + math.floor(block_size / 2)) or
				math.floor(player_pos.y)
			local y_offset = math.random(-8, 8)
			local next_row = 0
			repeat
			local query_ok, native_result, native_next_row =
				pcall(core.native_mob_spawn_column_batch,
				x, z, y_start, spawn_context, y_start, climate_cache, y_offset,
				trace_enabled, next_row)
			if not query_ok or (trace_enabled and type(native_result) ~= "table") then
				reject("native_column_unavailable", "native_column")
				return false, "native_column_unavailable"
			end
			local native_rows, candidate_y, next_native_row
			if trace_enabled then
				native_rows = native_result
			else
				candidate_y = native_result
				next_native_row = native_next_row
			end
			if not trace_enabled then
				if (type(candidate_y) ~= "number" and candidate_y ~= nil) or
						not finite_climate_value(next_native_row) or
						next_native_row % 1 ~= 0 or next_native_row <= next_row or
						next_native_row > 17 then
					reject("native_column_unavailable", "native_column")
					return false, "native_column_unavailable"
				end
			end
			local row_count = trace_enabled and 17 or (candidate_y and 1 or 0)
			for row = 1, row_count do
				local delta = row - 9
				local first = trace_enabled and (row - 1) * 13 or nil
				local y = y_start + ((y_offset + delta + 24) % 17) - 8
				if trace_enabled then
					trace_context.gate = "candidate_probe"
					trace_context.position = {x = x, y = y + (is_swimmer and 0 or 1), z = z}
					trace_context.ground, trace_context.light = nil, nil
					trace_context.heat, trace_context.humidity = nil, nil
					trace_context.player_distance = nil
					trace_context.min_light, trace_context.max_light = rule.min_light, rule.max_light
					trace_context.min_player_distance = rule.min_player_distance
					trace_context.max_player_distance = rule.max_player_distance
				end

				local in_native_bounds = trace_enabled and native_rows[first + 13] == true or
					(not trace_enabled)
				local available, ground, mob_y, light, support_top, player_distance
				local candidate_rejection, temperature, humidity, liquid_heat_adjustment
				local temperature_allowed, humidity_allowed
				if not trace_enabled then
				mob_y = candidate_y
				if not finite_climate_value(mob_y) then
					reject("native_column_unavailable", "native_column")
					return false, "native_column_unavailable"
				end
				available = true
				temperature_allowed, humidity_allowed = true, true
				else
				available, ground, mob_y, light, support_top, player_distance =
					native_rows[first + 1], native_rows[first + 2],
					native_rows[first + 3], native_rows[first + 4],
					native_rows[first + 5], native_rows[first + 6]
				candidate_rejection, temperature, humidity, liquid_heat_adjustment =
					native_rows[first + 7], native_rows[first + 8],
					native_rows[first + 9], native_rows[first + 10]
				temperature_allowed, humidity_allowed =
					native_rows[first + 11], native_rows[first + 12]
				end
				-- The native compact result is generated in this binding and contains
				-- only valid values for candidates that pass its rejection gates.
				if trace_enabled and in_native_bounds and
					(available ~= true or
					type(mob_y) ~= "number" or
						not finite_climate_value(mob_y) or
					(type(ground) ~= "string" and ground ~= nil) or
					(type(light) ~= "number" and light ~= nil) or
					(type(light) == "number" and not finite_climate_value(light)) or
					(type(support_top) ~= "number" and support_top ~= nil) or
					(type(support_top) == "number" and
						not finite_climate_value(support_top)) or
					type(player_distance) ~= "number" or
					not finite_climate_value(player_distance) or
					(type(candidate_rejection) ~= "string" and
						candidate_rejection ~= nil) or
					(type(temperature) ~= "number" and temperature ~= nil) or
					(type(temperature) == "number" and not finite_climate_value(temperature)) or
					(type(humidity) ~= "number" and humidity ~= nil) or
					(type(humidity) == "number" and not finite_climate_value(humidity)) or
					(type(liquid_heat_adjustment) ~= "number" and
						liquid_heat_adjustment ~= nil) or
					(type(liquid_heat_adjustment) == "number" and
						not finite_climate_value(liquid_heat_adjustment)) or
					type(temperature_allowed) ~= "boolean" or
					type(humidity_allowed) ~= "boolean") then
					reject("native_column_unavailable", "native_column")
					return false, "native_column_unavailable"
				end
				local rejection = candidate_rejection
				local mob_pos
				if trace_enabled or not rejection then
					mob_pos = {x = x, y = mob_y, z = z}
				end
				if trace_enabled then
					trace_context.position = mob_pos
					trace_context.ground = ground
					trace_context.light = light
					trace_context.player_distance = player_distance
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

				if rejection then
					reject(rejection, rejection == "support" and "support" or nil)
				elseif temperature_allowed ~= true then
					reject("temperature")
				elseif humidity_allowed ~= true then
					reject("humidity")
				else
					local volume_failure
					if trace_enabled then
						volume_failure = core.native_mob_spawn_validate_candidate_at(
							x, mob_y, z, y, spawn_context)
					end
					if volume_failure then
						reject(volume_failure, "volume")
					else
						local marker_ok, marker_written = true, true
						if before_insert then
							marker_ok, marker_written = pcall(before_insert, mob_pos)
						end
						if not marker_ok or marker_written ~= true then
							reject("spawn_marker_storage", "marker")
							return false, "spawn_marker_storage"
						end
						local insert_ok, mob, failure, population_limited, stops_cycle,
							population_detail, stops_scheduler, spawn_guid =
							pcall(core.add_native_mob,
							mob_pos, name, {
							wild = true,
							population_region_limit = rule.max_per_region,
							population_region_radius = rule.region_radius,
						})
						if not insert_ok then
							mob, failure = nil, "insertion_exception"
							population_limited, stops_cycle, population_detail = false, false, nil
							stops_scheduler = false
							spawn_guid = nil
						end
						if after_insert then
							local callback_ok = pcall(after_insert, mob_pos,
								mob ~= nil, mob, spawn_guid)
							if not callback_ok then reject("spawn_marker_callback", "marker") end
						end
						if mob then return true end
						if failure == "insertion_exception" then
							reject("insertion_exception", "commit")
						elseif population_limited == true then
							reject("population_limit", "population_cap", failure)
							if stops_cycle == true then
								permanent_population_detail = population_detail or failure
								return false, "population_limit", permanent_population_detail,
									stops_scheduler == true
							end
						else
							reject("commit_rejected", "commit", tostring(failure))
						end
					end
				end
			end
			if not trace_enabled then
			next_row = next_native_row
			end
			until trace_enabled or next_row >= 17
		end
		local summary_ok, most_common = pcall(
			core.native_mob_spawn_context_dominant_rejection,
			spawn_context, failures)
		if not summary_ok or type(most_common) ~= "string" then
			return false, "native_rejection_summary_unavailable",
				permanent_population_detail
		end
		return false, most_common, permanent_population_detail
	end

	local function try_spawn_group(player_pos, player_positions, name,
			candidate_block, climate_cache, probe_budget, group_size,
			before_insert, after_insert, rule_context, spawn_storage,
			recent_spawn_context, marker_key, spawn_cycle, reservation_block,
			cooldown, now)
		local trace_enabled = spawn_rejection_trace.enabled()
		local function try_lua_group()
			local spawned = 0
			for _ = 1, group_size do
				local continue_group = true
				local function after_member(...)
					local result
					if after_insert then result = after_insert(...) end
					if result == false then continue_group = false end
					return result
				end
				local success, reason, detail, stop_scheduler = try_spawn_near(
					player_pos, player_positions, name, candidate_block,
					climate_cache, probe_budget, before_insert, after_member, rule_context)
				if not success then
					return spawned, reason, detail, stop_scheduler, group_size
				end
				spawned = spawned + 1
				if not continue_group then break end
			end
			return spawned, nil, nil, false, group_size
		end
		if trace_enabled then
			return try_lua_group()
		end
		local marker_transaction = type(before_insert) == "table" and after_insert == nil
		if type(core.native_mob_spawn_attempt_group) ~= "function" or
				(not marker_transaction and
					(type(before_insert) ~= "function" or type(after_insert) ~= "function")) then
			return 0, "native_spawn_attempt_unavailable", nil, false, group_size
		end

		local spawn_context = native_spawn_contexts[name]
		if not spawn_context and
				type(core.native_mob_spawn_context_from_rule_context) == "function" then
			local ok, compiled = pcall(core.native_mob_spawn_context_from_rule_context,
				rule_context, name, player_positions, spawn_center,
				context.progression_band_width)
			if ok and type(compiled) == "userdata" then
				spawn_context = compiled
				native_spawn_contexts[name] = spawn_context
			end
		end
		if not spawn_context then
			return 0, "native_spawn_context_unavailable", nil, false, group_size
		end
		local ok, spawned, reason, detail, stop_scheduler, selected_group_size,
			transaction_handled, marker_finished = pcall(
			core.native_mob_spawn_attempt_group, player_pos, candidate_block, name,
			nil, spawn_context, climate_cache, probe_budget, group_size or 0,
			before_insert, after_insert, player_positions, rule_context, spawn_storage,
			recent_spawn_context, marker_key, spawn_cycle, reservation_block,
			cooldown or 0, now)
		if not ok or type(spawned) ~= "number" or spawned < 0 or
				type(selected_group_size) ~= "number" or selected_group_size < 1 or
				selected_group_size > 16 or
				selected_group_size ~= math.floor(selected_group_size) or
				spawned > selected_group_size or spawned ~= math.floor(spawned) or
				(reason ~= nil and type(reason) ~= "string") or
				(detail ~= nil and type(detail) ~= "string") or
				type(stop_scheduler) ~= "boolean" or
				(transaction_handled ~= nil and type(transaction_handled) ~= "boolean") or
				(marker_finished ~= nil and type(marker_finished) ~= "boolean") then
			return 0, "native_spawn_attempt_unavailable", nil, false, group_size
		end
		return spawned, reason, detail, stop_scheduler, selected_group_size,
			transaction_handled == true, marker_finished == true
	end

	return try_spawn_near, try_spawn_group
end
