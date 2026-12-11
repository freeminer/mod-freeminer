-- Chat commands for native mobs. Keep scheduler state behind a small context API.
return function(core, deps)
	local mob_storage = deps.mob_storage
	local NATIVE_MOB_POSITION_LIMIT = deps.position_limit
	local population_cap_stops_candidate = deps.population_cap_stops_candidate
	local spawn_storage = deps.spawn_storage
	local natural_spawning_enabled = deps.natural_spawning_enabled
	local spawn_successes = deps.spawn_successes
	local spawn_attempts = deps.spawn_attempts
	local spawned_mob_count = deps.spawned_mob_count
	local recent_spawn_rejections = deps.recent_spawn_rejections
	local summarize_spawn_probe_budget = deps.summarize_probe_budget
	local summarize_spawn_rejections = deps.summarize_rejections
	local summarize_spawn_markers = deps.summarize_markers
	local progression_distance = deps.progression_distance
	local region_band = deps.region_band
	local spawn_center = deps.spawn_center
	local depth_below_surface = deps.depth_below_surface
	local biome_name = deps.biome_name
local function resolve_mob_name(param)
	local name = param:match("^%s*(.-)%s*$")
	if name == "" then return "freeminer:rat" end
	if not name:find(":", 1, true) then return "freeminer:" .. name end
	return name
end

local function parse_node_position(param)
	local x, y, z = (param or ""):match("^%s*(-?%d+)%s+(-?%d+)%s+(-?%d+)%s*$")
	x, y, z = tonumber(x), tonumber(y), tonumber(z)
	if not x or not y or not z or math.abs(x) > NATIVE_MOB_POSITION_LIMIT or
			math.abs(y) > NATIVE_MOB_POSITION_LIMIT or
			math.abs(z) > NATIVE_MOB_POSITION_LIMIT then
		return nil
	end
	return {x=x, y=y, z=z}
end

core.register_chatcommand("mob_spawn",
							  {
	params = "[species] [count]",
	description = "Spawn native mobs in front of you (count defaults to 1, maximum 100)",
	privs = {server = true},
	func = function(player_name, param)
		local player = core.get_player_by_name(player_name)
		if not player then
			return false, "Player is not online"
		end
		local args = {}
		for arg in param:gmatch("%S+") do
			args[#args + 1] = arg
		end
		if #args > 2 then
			return false, "Usage: /mob_spawn [species] [count]"
		end
		local species, count_arg = args[1], args[2]
		if species and species:match("^%d+$") and not count_arg then
			count_arg, species = species, nil
		end
		local count = 1
		if count_arg then
			if not count_arg:match("^%d+$") then
				return false, "Count must be an integer from 1 to 100"
			end
			count = tonumber(count_arg)
			if not count or count < 1 or count > 100 then
				return false, "Count must be an integer from 1 to 100"
			end
		end
		local mob_name = resolve_mob_name(species or "")
		local definition = core.registered_native_mobs[mob_name]
		if not definition then
			return false, "Unknown native mob '" .. mob_name .. "'"
		end
		local pos = player:get_pos()
		local direction = player:get_look_dir()
		local horizontal = math.sqrt(direction.x * direction.x + direction.z * direction.z)
		local dx = horizontal > 0.001 and direction.x / horizontal or 1
		local dz = horizontal > 0.001 and direction.z / horizontal or 0
		local center_x = math.floor(pos.x + dx * 2 + 0.5)
		local center_z = math.floor(pos.z + dz * 2 + 0.5)
		local y = math.floor(pos.y + 0.5)
		local properties = definition.initial_properties or
	{
	}
		local box = properties.collisionbox or {-0.5, -0.5, -0.5, 0.5, 0.5, 0.5}
		local found_ground = false
		local spawned = 0
		local attempts = 0
		local in_range = false
		local population_failure
		local insertion_failure
		local permanent_population_block
		local max_attempts = math.min(count * 8, 800)
		local spacing = math.max(1, math.ceil(math.max(box[4] - box[1], box[6] - box[3]) + 0.25))
		if count > 1 then
			spacing = math.max(spacing, 4)
		end
		local function safe_water_volume(pos)
			local lo, hi, volume = {}, {}, 1
			for i, axis in ipairs({"x", "y", "z"}) do
				local a, b = box[i], box[i + 3]
				if type(a) ~= "number" or type(b) ~= "number" or a ~= a or b ~= b or a > b then
					return false
				end
				lo[i] = math.floor(pos[axis] + a + 0.500001)
				hi[i] = math.floor(pos[axis] + b + 0.499999)
				if lo[i] > hi[i] then hi[i] = lo[i] end
				volume = volume * (hi[i] - lo[i] + 1)
				if lo[i] < -NATIVE_MOB_POSITION_LIMIT or
						hi[i] > NATIVE_MOB_POSITION_LIMIT or volume > 128 then
					return false
				end
			end
			for x = lo[1], hi[1] do for y = lo[2], hi[2] do for z = lo[3], hi[3] do
				local p = {x=x, y=y, z=z}
				if not core.is_native_mob_spawn_block_active(p) then return false end
				local node = core.get_node_or_nil(p)
				local def = node and core.registered_nodes[node.name]
				if not def or node.name == "ignore" or def.walkable or
						(def.damage_per_second or 0) > 0 or
						(def.liquidtype or "none") == "none" or
						core.get_item_group(node.name, "water") <= 0 or
						core.get_item_group(node.name, "lava") > 0 then
					return false
				end
			end end end
			return true
		end
		local function record_spawn_failure(reason)
			if type(reason) ~= "string" then return end
			if not reason:match("^population_limit:") then
				insertion_failure = reason
				return
			end
			population_failure = reason:sub(18)
			permanent_population_block = population_cap_stops_candidate(reason)
		end
		local function try_column(x, z)
			if permanent_population_block then return end
			attempts = attempts + 1
			if x < -NATIVE_MOB_POSITION_LIMIT or x > NATIVE_MOB_POSITION_LIMIT or
					z < -NATIVE_MOB_POSITION_LIMIT or z > NATIVE_MOB_POSITION_LIMIT then
				return
			end
			if definition.swims then
				for _, offset in ipairs({0, -1, 1, -2, 2, -3, 3, -4}) do
					local water_pos = {x = x, y = y + offset, z = z}
					local valid_y = water_pos.y >= -NATIVE_MOB_POSITION_LIMIT and
							water_pos.y <= NATIVE_MOB_POSITION_LIMIT
					if valid_y then in_range = true end
					local water = valid_y and core.get_node_or_nil(water_pos)
					local water_def = water and core.registered_nodes[water.name]
					if water_def and (water_def.damage_per_second or 0) <= 0 and
							core.get_item_group(water.name, "water") > 0 and
							core.get_item_group(water.name, "lava") <= 0 and
							safe_water_volume(water_pos) then
						found_ground = true
						local object, failure = core.add_native_mob(water_pos, mob_name)
						if object then
							spawned = spawned + 1
							return
						else
							record_spawn_failure(failure)
							if permanent_population_block then return end
						end
					end
				end
				return
			end
			for _, offset in ipairs({-1, 0, -2, 1, -3, 2, -4, 3}) do
				local ground_pos = {x = x, y = y + offset, z = z}
				local valid_y = ground_pos.y >= -NATIVE_MOB_POSITION_LIMIT and
						ground_pos.y < NATIVE_MOB_POSITION_LIMIT
				if valid_y then in_range = true end
				local ground = valid_y and core.get_node_or_nil(ground_pos)
				local ground_def = ground and core.registered_nodes[ground.name]
				local feet = valid_y and core.get_node_or_nil({x=x,y=ground_pos.y+1,z=z})
				local feet_def = feet and core.registered_nodes[feet.name]
				if ground_def and ground_def.walkable and (ground_def.damage_per_second or 0) <= 0 and
						(ground_def.liquidtype or "none") == "none" and feet_def and
						feet.name ~= "ignore" and
						(feet_def.damage_per_second or 0) <= 0 and (feet_def.liquidtype or "none") == "none" then
					local top
					for _, node_box in ipairs(core.get_node_boxes("collision_box", ground_pos, ground)) do
						if node_box[1] <= 0 and node_box[3] <= 0 and
								node_box[4] >= 0 and node_box[6] >= 0 then
							top = math.max(top or -math.huge, node_box[5])
						end
					end
					if top then
						found_ground = true
						local spawn_pos = {x = x, y = ground_pos.y + top - box[2], z = z}
						local ceiling = math.floor(spawn_pos.y + box[5] + 0.499999)
						local clear = ceiling <= NATIVE_MOB_POSITION_LIMIT and
							ceiling - ground_pos.y <= 16
						for node_y = ground_pos.y + 1, clear and ceiling or ground_pos.y do
							local node = core.get_node_or_nil({x=x,y=node_y,z=z})
							local def = node and core.registered_nodes[node.name]
							if not def or node.name == "ignore" or
									(def.damage_per_second or 0) > 0 or (def.liquidtype or "none") ~= "none" then
								clear = false; break
							end
							if def.walkable then
								for _, part in ipairs(core.get_node_boxes("collision_box", {x=x,y=node_y,z=z}, node)) do
									if box[1] < part[4] and box[4] > part[1] and
											box[3] < part[6] and box[6] > part[3] and
											spawn_pos.y + box[2] < node_y + part[5] and
											spawn_pos.y + box[5] > node_y + part[2] then
										clear = false; break
									end
								end
								if not clear then break end
							end
						end
						if clear then
							local object, failure = core.add_native_mob(spawn_pos, mob_name)
							if object then
								spawned = spawned + 1
								return
							else
								record_spawn_failure(failure)
								if permanent_population_block then return end
							end
						end
					end
				end
			end
		end
		local max_radius = math.ceil(math.sqrt(max_attempts))
		for radius = 0, max_radius do
			for x = -radius, radius do
				for z = -radius, radius do
					if math.max(math.abs(x), math.abs(z)) == radius then
						try_column(center_x + x * spacing, center_z + z * spacing)
						if spawned == count or attempts >= max_attempts or permanent_population_block then
							break
						end
					end
				end
				if spawned == count or attempts >= max_attempts or permanent_population_block then break end
			end
			if spawned == count or attempts >= max_attempts or permanent_population_block then break end
		end
		if spawned == count then
			return true, "Spawned " .. spawned .. " native mob(s) '" .. mob_name .. "'"
		elseif spawned > 0 then
			local reason = population_failure and
				("; remaining spawns blocked by population limit (" .. population_failure .. ")") or
				(insertion_failure and ("; another position failed: " .. insertion_failure) or
				"; remaining positions were obstructed or unavailable")
			return true, "Spawned " .. spawned .. " of " .. count .. " native mobs '" ..
				mob_name .. "'" .. reason
		end
		if not found_ground then
			if not in_range then return false, "No candidate is within the native mob position range" end
			if definition.swims then
				return false, "No loaded water found in front of you for '" .. mob_name .. "'"
			end
			return false, "No loaded, safe ground found in front of you for '" .. mob_name .. "'"
		end
		local medium = definition.swims and "safe water" or "ground"
		if population_failure then
			return false, "Could not spawn native mob '" .. mob_name ..
				"': population limit reached (" .. population_failure .. ")"
		end
		if insertion_failure then
			return false, "Could not spawn native mob '" .. mob_name ..
				"': " .. insertion_failure
		end
		return false, "Could not spawn native mob '" .. mob_name ..
			"': " .. medium .. " is obstructed or a population limit was reached"
	end,
							  })

							  core
					  .register_chatcommand("mob_info",
							  {
params = "[species] [radius]",
description = "Inspect nearby native mobs, optionally filtered by species and radius",
	privs = {server = true},
	func = function(player_name, param)
		local player = core.get_player_by_name(player_name)
		if not player then
			return false, "Player is not online"
		end
		local args = {}
		for word in (param or ""):gmatch("%S+") do
			args[#args + 1] = word
		end
		if #args > 2 then
			return false, "Usage: /mob_info [species] [radius] (radius 1..128)"
		end
		local species_filter
		local radius = 64
		if #args > 0 then
			local numeric_radius = tonumber(args[1])
			if numeric_radius then
				radius = numeric_radius
			else
				species_filter = resolve_mob_name(args[1])
				if not core.registered_native_mobs[species_filter] then
					return false, "Unknown native mob species '" .. args[1] .. "'"
				end
			end
		end
		if #args == 2 then
			if species_filter then
				radius = tonumber(args[2])
			else
				return false, "Usage: /mob_info [species] [radius] (radius 1..128)"
			end
		end
		if not radius or radius < 1 or radius > 128 then
			return false, "Radius must be between 1 and 128 nodes"
		end
		local mobs = {}
		local mob_count = 0
		local matched_count = 0
		for _, object in ipairs(core.get_objects_inside_radius(player:get_pos(), radius)) do
			local info = core.get_native_mob_info(object)
			if info and (not species_filter or info.name == species_filter) then
				matched_count = matched_count + 1
				if mob_count < 8 then
				mob_count = mob_count + 1
				local guid = object:get_guid() or "unavailable"
				local population_state = info.wild and string.format(
					"wild age=%ds despawn=%ds", info.wild_age,
					info.wild_despawn_timer) or "resident"
				local lineage = info.birth_identity ~= "0" and string.format(
					"birth=%s parents=%s", info.birth_identity,
					table.concat(info.parent_guids, ",")) or "founder"
				local gestation = info.gestation_started and string.format(
					"active %.1fs", info.gestation_remaining) or
					(info.gestation_remaining > 0 and string.format(
						"waiting %.1fs", info.gestation_remaining) or "none")
				mobs[#mobs + 1] = string.format(
					"%s guid=%s hp=%d/%d hunger=%.1f water=%.1f level=%d size=%.2f growth=%.0f/%.0fs adult=%s tier=%d %s %s births=%d goal=%s target=%s failure=%s heat=%.1f speed=%.2f/%.2f brain=%s model=%d inherited=%s",
					info.name, guid, info.hp, info.hp_max, info.hunger, info.water_need, info.level,
					info.growth_scale, info.growth_age, info.growth_duration,
					info.adult and "yes" or "no", info.distance_tier, population_state, lineage,
					info.birth_count, info.goal, info.target, info.last_failure, info.heat,
					info.walk_speed, info.run_speed,
					info.brain_mode, info.brain_model_id,
					info.brain_inherited and "yes" or "no")
				if info.legacy_source_guid then
					mobs[#mobs + 1] = "  legacy_source_guid=" .. info.legacy_source_guid
				end
				mobs[#mobs + 1] = string.format("  home=%s pos=%s",
					info.home_is_den and "den" or "anchor",
					core.pos_to_string(info.home))
				if info.wander_target then
					mobs[#mobs + 1] = string.format(
						"  wander_target=(%.2f,%.2f,%.2f)",
						info.wander_target.x, info.wander_target.y,
						info.wander_target.z)
				end
				mobs[#mobs + 1] = string.format(
					"  reproduction cooldown=%.1fs gestation=%s birth_pending=%s",
					info.breed_cooldown, gestation,
					info.birth_pending and "yes" or "no")
				mobs[#mobs + 1] = string.format(
					"  goal hints flee=%.0f food=%.0f home=%.0f wander=%.0f",
					info.scores.flee, info.scores.food, info.scores.return_home,
					info.scores.wander)
				if info.goal_candidates then
					local candidates = {}
					for _, goal in ipairs({"flee", "food", "return_home", "wander"}) do
						local candidate = info.goal_candidates[goal]
						if candidate then
							local state = not candidate.evaluated and "pending" or
								(candidate.eligible and "eligible" or "rejected")
							candidates[#candidates + 1] = string.format(
								"%s=%s:%.0f(%s)", goal, state,
								candidate.score, candidate.reason)
						end
					end
					mobs[#mobs + 1] = "  rule candidates " .. table.concat(candidates, " ")
				end
				mobs[#mobs + 1] = string.format(
					"  exposure heat=%.1f thermal=%.3f contact=%.3f lava=%.1fs breath=%.1f seeking_air=%s water_immersion=%s%.2f seeking_water=%s",
					info.heat, info.thermal_exposure, info.node_contact_exposure,
					info.lava_contact_elapsed,
					info.breath_remaining, info.seeking_air and "yes" or "no",
					info.water_immersion_available and "" or "unavailable/",
					info.water_immersion or 0, info.seeking_water and "yes" or "no")
				if info.genome then
					local genes = {}
					for _, trait in ipairs({"size", "speed", "metabolism", "thermal_tolerance", "caution", "herd_range"}) do
						local value = info.genome[trait]
						if value then
							genes[#genes + 1] = string.format("%s=%+d/%+d:%+d", trait,
								value.alleles[1], value.alleles[2], value.expression)
						end
					end
					if #genes > 0 then
						mobs[#mobs + 1] = "  genes " .. table.concat(genes, " ")
					end
				end
				end
			end
		end
		if #mobs == 0 then
			return true, "No matching native mobs within " .. radius .. " nodes" ..
				(species_filter and " for " .. species_filter or "") .. "; spawn cycle " ..
				spawn_successes() .. "/" .. spawn_attempts() .. " groups successful; mobs=" ..
				spawned_mob_count() .. "; " .. summarize_spawn_probe_budget() .. "; rejects=" ..
				summarize_spawn_rejections() .. " " .. summarize_spawn_markers() ..
				" recent=" ..
				table.concat(recent_spawn_rejections, ", ")
		end
		return true, table.concat(mobs, "\n") ..
			(matched_count > mob_count and string.format("\n... %d more matched mobs omitted", matched_count - mob_count) or "") ..
			"\nspawn cycle " ..
			spawn_successes() .. "/" .. spawn_attempts() .. " groups successful; mobs=" ..
			spawned_mob_count() .. "; " .. summarize_spawn_probe_budget() .. "; rejects=" ..
			summarize_spawn_rejections() .. " " .. summarize_spawn_markers() ..
			" recent=" ..
			table.concat(recent_spawn_rejections, ", ")
	end,
							  })

core.register_chatcommand("mob_birth_journal", {
	params = "<node_x> <node_y> <node_z>",
	description = "Inspect a loaded block's native mob birth journal",
	privs = {server = true},
	func = function(_, param)
		local pos = parse_node_position(param)
		if not pos then
			return false, "Usage: /mob_birth_journal <node_x> <node_y> <node_z>"
		end
		local status = core.get_native_mob_birth_journal_status(pos)
		if not status then
			return false, "The target mapblock is not loaded"
		end
		if not status.valid then
			return false, string.format(
				"Birth journal is unreadable and preserved (block %d,%d,%d; %d bytes); inspect server log",
				status.block_x, status.block_y, status.block_z, status.bytes)
		end
		if not status.recognized or #status.births == 0 then
			return true, string.format("No pending native mob births in block %d,%d,%d",
				status.block_x, status.block_y, status.block_z)
		end
		local entries = {}
		for _, birth in ipairs(status.births) do
			entries[#entries + 1] = string.format("%s %s phase=%s parents=%d",
				birth.birth_id, birth.species, birth.phase, birth.parent_count)
		end
		return true, string.format("Birth journal block %d,%d,%d (%d bytes): %s",
			status.block_x, status.block_y, status.block_z, status.bytes,
			table.concat(entries, "; "))
	end,
})

core.register_chatcommand("mob_birth_replay", {
	params = "<node_x> <node_y> <node_z>",
	description = "Queue recovery of valid native mob births in a loaded block",
	privs = {server = true},
	func = function(_, param)
		local pos = parse_node_position(param)
		if not pos then
			return false, "Usage: /mob_birth_replay <node_x> <node_y> <node_z>"
		end
		if core.retry_native_mob_birth_journal(pos) then
			return true, "Native mob birth replay queued; journal data is retained until commits finish"
		end
		return false, "No valid pending native mob birth journal in an active block"
	end,
})

core.register_chatcommand("mob_level", {
	params = "[species]",
	description = "Inspect native mob habitat and spawn progression here",
	privs = {server = true},
	func = function(player_name, param)
		local player = core.get_player_by_name(player_name)
		if not player then return false, "Player is not online" end
		local name = resolve_mob_name(param)
		local sample = core.get_native_mob_level_sample(player:get_pos(), name)
		if not sample then return false, "Unknown native mob '" .. name .. "'" end

		local definition = core.registered_native_mobs[name]
		local rule = core.registered_native_mob_spawns[name]
		local rule_state = not rule and "none" or
			(rule.enabled == false and "disabled" or "enabled")
		local distance = progression_distance(sample.position)
		local band = region_band(sample.position)
		local heat = core.get_native_mob_heat(sample.position)
		local humidity = core.get_native_mob_humidity(sample.position)
		local center = spawn_center and
			string.format("%d,%d", spawn_center.x, spawn_center.z) or "unavailable"
		local radius_gate = rule and string.format("%s:%s",
			rule.progression_min_radius and tostring(rule.progression_min_radius) or "-",
			rule.progression_max_radius and tostring(rule.progression_max_radius) or "+") or "none"
		local band_gate = rule and string.format("%s:%s",
			rule.region_min_band and tostring(rule.region_min_band) or "-",
			rule.region_max_band and tostring(rule.region_max_band) or "15") or "none"
		local level_gate = definition and string.format("%d:%d",
			definition.spawn_min_level or 0, definition.spawn_max_level or 15) or "unknown"
		local temperature_gate = definition and string.format("%.1f:%.1f",
			definition.spawn_min_temperature or -32768,
			definition.spawn_max_temperature or 32767) or "unknown"
		local humidity_gate = definition and string.format("%.1f:%.1f",
			definition.spawn_min_humidity or 0,
			definition.spawn_max_humidity or 100) or "unknown"
		local pos = {x=math.floor(sample.position.x), y=math.floor(sample.position.y),
			z=math.floor(sample.position.z)}
		local depth = depth_below_surface(pos, 128, pos.y, {})
		return true, string.format(
			"%s at %d,%d,%d level=%d/%s progression=%s center=%s " ..
			"band=%s/%s radius_gate=%s rule=%s biome=%s heat=%s/%s " ..
			"humidity=%s/%s depth=%s",
			name, pos.x, pos.y, pos.z, sample.level, level_gate,
			distance and string.format("%.1f", distance) or "unavailable", center,
			band and tostring(band) or "unavailable", band_gate, radius_gate, rule_state,
			biome_name(sample.position) or "unavailable",
			heat and string.format("%.1f", heat) or "unavailable", temperature_gate,
			humidity and string.format("%.1f", humidity) or "unavailable", humidity_gate,
			depth and tostring(depth) or "unavailable")
	end,
})

core.register_chatcommand("mob_natural_spawning", {
	params = "enable|disable|status|default",
	description = "Control natural native mob spawning for this world",
	privs = {server = true},
	func = function(_, param)
		if param == "enable" then
			mob_storage:set_int("natural_spawning", 1)
			mob_storage:set_string("natural_spawning_override", "1")
			return true, "Natural native mob spawning enabled for this world"
		elseif param == "disable" then
			mob_storage:set_int("natural_spawning", 0)
			mob_storage:set_string("natural_spawning_override", "1")
			return true, "Natural native mob spawning disabled for this world"
		elseif param == "default" then
			mob_storage:set_string("natural_spawning", "")
			mob_storage:set_string("natural_spawning_override", "")
			local status = natural_spawning_enabled() and "enabled" or "disabled"
			return true, "Natural native mob spawning follows the setting and is " .. status
		elseif param == "status" or param == "" then
			local status = natural_spawning_enabled() and "enabled" or "disabled"
			return true, "Natural native mob spawning is " .. status
		end
		return false, "Usage: /mob_natural_spawning enable|disable|status|default"
	end,
})

core.register_chatcommand("mob_spawn_markers_recover", {
	params = "quarantine",
	description = "Archive malformed native mob spawn markers and resume spawning",
	privs = {server = true},
	func = function(_, param)
		return spawn_storage.recover_markers(param)
	end,
})

core.register_chatcommand("mob_spawn_cooldowns_recover", {
	params = "quarantine",
	description = "Archive corrupt legacy native mob spawn cooldowns and resume spawning",
	privs = {server = true},
	func = function(_, param)
		return spawn_storage.recover_cooldowns(param)
	end,
})

end
