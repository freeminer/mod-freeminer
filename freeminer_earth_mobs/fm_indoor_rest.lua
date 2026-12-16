-- Find an existing bed room or rain shelter near an Earth citizen's home.
-- This only reads loaded terrain; the sidewalk approach remains the fallback.
return function(core)
	local bed_names = {}
	local floor_names = {}
	local bed_reservations = {}
	local function bed_key(pos)
		return pos.x .. ":" .. pos.y .. ":" .. pos.z
	end
	local function refresh_bed_names()
		bed_names = {}
		floor_names = {}
		for name in pairs(core.registered_nodes or {}) do
			if core.get_item_group(name, "bed") > 0 then
				bed_names[#bed_names + 1] = name
			end
		end
		table.sort(bed_names)
		while #bed_names > 64 do bed_names[#bed_names] = nil end
		local preferred = {
			"default:stone", "default:cobble", "default:stonebrick",
			"default:dirt", "default:dirt_with_grass", "default:wood",
			"default:pine_wood", "default:acacia_wood", "default:brick",
		}
		local seen = {}
		for _, name in ipairs(preferred) do
			local def = core.registered_nodes[name]
			if def and def.walkable and
					(def.liquidtype == nil or def.liquidtype == "none") and
					(def.damage_per_second or 0) <= 0 and
					core.get_item_group(name, "falling_node") <= 0 then
				floor_names[#floor_names + 1] = name
				seen[name] = true
			end
		end
		local remaining = {}
		for name, def in pairs(core.registered_nodes or {}) do
			if not seen[name] and def.walkable and
					(def.liquidtype == nil or def.liquidtype == "none") and
					(def.damage_per_second or 0) <= 0 and
					core.get_item_group(name, "falling_node") <= 0 then
				remaining[#remaining + 1] = name
			end
		end
		table.sort(remaining)
		for _, name in ipairs(remaining) do
			if #floor_names >= 64 then break end
			floor_names[#floor_names + 1] = name
		end
	end
	refresh_bed_names()
	if core.register_on_mods_loaded then
		core.register_on_mods_loaded(refresh_bed_names)
	end

	local function loaded(pos)
		if type(pos) ~= "table" then return nil end
		for _, axis in ipairs({"x", "y", "z"}) do
			local value = pos[axis]
			if type(value) ~= "number" or value ~= value or value % 1 ~= 0 or
				math.abs(value) == math.huge then
				return nil
			end
		end
		local node = core.get_node_or_nil(pos)
		if not node or node.name == "ignore" then return nil end
		return node, core.registered_nodes[node.name]
	end

	local function stable_floor(pos)
		local node, def = loaded(pos)
		return node and def and def.walkable and
				(def.liquidtype == nil or def.liquidtype == "none") and
				(def.damage_per_second or 0) <= 0 and
				core.get_item_group(node.name, "falling_node") <= 0
	end

	local function clear_body(pos)
		local feet, feet_def = loaded(pos)
		local head, head_def = loaded({x=pos.x,y=pos.y+1,z=pos.z})
		local roof_pos = {x=pos.x,y=pos.y+2,z=pos.z}
		local roof = loaded(roof_pos)
		return feet and feet.name == "air" and feet_def and
			head and head.name == "air" and head_def and
			roof and stable_floor(roof_pos) and stable_floor(
				{x=pos.x,y=pos.y-1,z=pos.z})
	end

	local function occupied(bed_positions, param2)
		local beds = rawget(_G, "beds")
		if type(beds) ~= "table" or type(beds.bed_position) ~= "table" then
			return false
		end
		for _, used in pairs(beds.bed_position) do
			if type(used) == "table" then
				-- Default beds stores the clicked half and places the player
				-- half a node along the bed's facedir from that half.
				local direction = type(core.facedir_to_dir) == "function" and
					core.facedir_to_dir(param2 or 0)
				if type(direction) == "table" then
					for _, bed in ipairs(bed_positions) do
						local expected = {x=bed.x+direction.x/2,
							y=bed.y+0.07,z=bed.z+direction.z/2}
						local dx, dy, dz = used.x-expected.x, used.y-expected.y,
							used.z-expected.z
						if dx*dx + dy*dy + dz*dz <= 0.04 then return true end
					end
				end
			end
		end
		return false
	end

	local function valid_bed(pos, node)
		if core.get_item_group(node.name, "bed") <= 0 or
			node.name:match("_top$") then
			return nil
		end
		local bed_positions = {{x=pos.x,y=pos.y,z=pos.z}}
		if node.name:match("_bottom$") then
			if type(core.facedir_to_dir) ~= "function" then return nil end
			local direction = core.facedir_to_dir(node.param2 or 0)
			if type(direction) ~= "table" then return nil end
			local other = {x=pos.x+direction.x,y=pos.y+direction.y,
				z=pos.z+direction.z}
			local other_node = loaded(other)
			if not other_node or other_node.param2 ~= node.param2 or
				core.get_item_group(other_node.name, "bed") <= 0 then
				return nil
			end
			bed_positions[2] = other
		end
		if occupied(bed_positions, node.param2) then return nil end
		for _, bed_pos in ipairs(bed_positions) do
			local bed_node = loaded(bed_pos)
			if not bed_node or core.get_item_group(bed_node.name, "bed") <= 0 or
					core.is_protected(bed_pos, "") then
				return nil
			end
		end
		local floor = {x=pos.x,y=pos.y-1,z=pos.z}
		if not stable_floor(floor) then return nil end

		local candidates = {}
		for _, offset in ipairs({{1,0},{-1,0},{0,1},{0,-1}}) do
			local stand = {x=pos.x+offset[1],y=pos.y,z=pos.z+offset[2]}
			if clear_body(stand) and
					not core.is_protected(stand, "") then
				local walls = 0
				for _, wall in ipairs({{1,0},{-1,0},{0,1},{0,-1}}) do
					local wall_node = loaded({x=stand.x+wall[1],y=stand.y+1,
						z=stand.z+wall[2]})
					local wall_def = wall_node and core.registered_nodes[wall_node.name]
					if wall_def and wall_def.walkable then walls = walls + 1 end
				end
				if walls >= 2 then candidates[#candidates + 1] = stand end
			end
		end
		return candidates, bed_positions, node.param2
	end

	local function valid_shelter_stand(stand)
		if not clear_body(stand) or not stable_floor(
				{x=stand.x,y=stand.y-1,z=stand.z}) or
			core.is_protected(stand, "") then
			return false
		end
		local walls = 0
		for _, offset in ipairs({{1,0},{-1,0},{0,1},{0,-1}}) do
			local wall_node = loaded({x=stand.x+offset[1],y=stand.y+1,
				z=stand.z+offset[2]})
			local wall_def = wall_node and core.registered_nodes[wall_node.name]
			if wall_def and wall_def.walkable then walls = walls + 1 end
		end
		return walls >= 2
	end

	local function cached_bed_is_valid(cached)
		if type(cached.bed_positions) ~= "table" or
			#cached.bed_positions < 1 or #cached.bed_positions > 2 then
			return false
		end
		for _, pos in ipairs(cached.bed_positions) do
			local node = loaded(pos)
			if not node or core.get_item_group(node.name, "bed") <= 0 or
				core.is_protected(pos, "") or
				(node.param2 or 0) ~= (cached.bed_param2 or 0) then
				return false
			end
		end
		return true
	end

	local function same_position(first, second)
		return first and second and first.x == second.x and first.y == second.y and
			first.z == second.z
	end

	local function make_bed_candidate(bed_pos, stand, key, bed_positions, bed_param2,
			home_key)
		return {kind="bed", stand=stand, key=key, bed_pos=bed_pos,
			bed_positions=bed_positions, bed_param2=bed_param2,
			valid=function()
				local reservation = bed_reservations[key]
				if reservation and reservation.home_key ~= home_key then return false end
				local node = loaded(bed_pos)
				local stands, current_positions, current_param2
				if node then
					stands, current_positions, current_param2 = valid_bed(bed_pos, node)
				end
				if not stands or current_param2 ~= bed_param2 or
						#current_positions ~= #bed_positions then return false end
				for index, pos in ipairs(bed_positions) do
					if not same_position(pos, current_positions[index]) then return false end
				end
				for _, current_stand in ipairs(stands) do
					if same_position(stand, current_stand) then return true end
				end
				return false
			end}
	end

	local function make_shelter_candidate(stand, key, home_key)
		return {kind="shelter", stand=stand, key=key,
			valid=function()
				local reservation = bed_reservations[key]
				return (not reservation or reservation.home_key == home_key) and
					valid_shelter_stand(stand)
			end}
	end

	local function clear_native_route_query(route)
		local state = route.indoor_rest_route_query
		if state and state.native_context and
				type(core.native_mob_route_cache_clear) == "function" then
			pcall(core.native_mob_route_cache_clear, state.native_context)
		end
	end

	local function find_reachable_candidate(route, origin, candidates)
		if #candidates == 0 then
			local state = route.indoor_rest_route_query
			clear_native_route_query(route)
			if state and type(state.request) == "number" and
					type(core.native_mob_cancel_ground_path_costs) == "function" then
				pcall(core.native_mob_cancel_ground_path_costs, state.request)
			end
			route.indoor_rest_route_query = nil
			return nil, false
		end
		if type(core.native_mob_route_cache_context) == "function" and
				type(core.native_mob_route_cache_query) == "function" then
			local valid_candidates = {}
			local targets = {}
			for _, candidate in ipairs(candidates) do
				if candidate.valid() then
					valid_candidates[#valid_candidates + 1] = candidate
					targets[#targets + 1] = candidate.stand
				end
			end
			if #targets == 0 then
				clear_native_route_query(route)
				route.indoor_rest_route_query = nil
				return nil, false
			end
			local signature_parts = {math.floor(origin.x + 0.5),
				math.floor(origin.y + 0.5), math.floor(origin.z + 0.5)}
			for _, target in ipairs(targets) do
				signature_parts[#signature_parts + 1] = target.x
				signature_parts[#signature_parts + 1] = target.y
				signature_parts[#signature_parts + 1] = target.z
			end
			local signature = table.concat(signature_parts, ":")
			local state = route.indoor_rest_route_query
			if not state or state.signature ~= signature or not state.native_context then
				clear_native_route_query(route)
				local ok, context = pcall(core.native_mob_route_cache_context, 1)
				if not ok or not context then
					route.indoor_rest_route_query = nil
					return nil, true
				end
				state = {signature=signature, native_context=context,
					candidates=valid_candidates, origin_key=table.concat({
					signature_parts[1], signature_parts[2], signature_parts[3]}, ":"),
					cursor=1}
				route.indoor_rest_route_query = state
			else
				state.candidates = valid_candidates
			end
			local last = math.min(state.cursor + 511, #targets)
			local batch = {}
			for index = state.cursor, last do
				batch[#batch + 1] = targets[index]
			end
			local ok, selected = pcall(core.native_mob_route_cache_query,
				state.native_context, origin, batch, true)
			if not ok then
				clear_native_route_query(route)
				route.indoor_rest_route_query = nil
				return nil, true
			end
			if selected == nil then return nil, true end
			if selected == false then
				if last < #targets then
					state.cursor = last + 1
					pcall(core.native_mob_route_cache_clear, state.native_context)
					return nil, true
				end
				clear_native_route_query(route)
				route.indoor_rest_route_query = nil
				return nil, false
			end
			local selected_index = state.cursor + selected - 1
			local candidate = valid_candidates[selected_index]
			if candidate and candidate.valid() then
				clear_native_route_query(route)
				route.indoor_rest_route_query = nil
				return candidate, false
			end
			-- A destination may become occupied while its route is being computed.
			-- Drop it and query the remaining candidates in their original order.
			local remaining = {}
			for index, value in ipairs(valid_candidates) do
				if index ~= selected_index and value.valid() then
					remaining[#remaining + 1] = value
				end
			end
			state.signature = ""
			return find_reachable_candidate(route, origin, remaining)
		end
		if type(core.native_mob_ground_path_costs) ~= "function" then
			local can_batch = type(core.native_mob_has_ground_paths) == "function"
			local can_single = type(core.native_mob_has_ground_path) == "function"
			if not can_batch and not can_single then
				return nil, false
			end
			for first = 1, #candidates, 16 do
				local last = math.min(first + 15, #candidates)
				local eligible, targets = {}, {}
				for index = first, last do
					local candidate = candidates[index]
					if candidate.valid() then
						eligible[#eligible + 1] = candidate
						targets[#targets + 1] = candidate.stand
					end
				end
				if #targets > 0 then
					local routes
					if can_batch then
						local ok, result = pcall(core.native_mob_has_ground_paths,
							origin, targets, 1, 2, true)
						local result_count = type(result) == "table" and #result or 0
						local valid = ok and result_count > 0 and
							result_count <= #targets and
							(result_count == #targets or result[result_count] == true)
						if valid then
							for index = 1, result_count do
								if type(result[index]) ~= "boolean" then
									valid = false
									break
								end
							end
						end
						if valid then routes = result end
					end
					if routes then
						for index, reachable in ipairs(routes) do
							if reachable then
								return eligible[index], false
							end
						end
					elseif can_single then
						for index, target in ipairs(targets) do
							local ok, reachable = pcall(core.native_mob_has_ground_path,
								origin, target, 1, 2)
							if ok and reachable == true then
								return eligible[index], false
							end
						end
					end
				end
			end
			return nil, false
		end
		local signature_parts = {math.floor(origin.x + 0.5), math.floor(origin.y + 0.5),
			math.floor(origin.z + 0.5)}
		for _, candidate in ipairs(candidates) do
			signature_parts[#signature_parts + 1] = candidate.stand.x
			signature_parts[#signature_parts + 1] = candidate.stand.y
			signature_parts[#signature_parts + 1] = candidate.stand.z
		end
		local signature = table.concat(signature_parts, ":")
		local origin_key = table.concat({signature_parts[1], signature_parts[2],
			signature_parts[3]}, ":")
		local state = route.indoor_rest_route_query
		if not state or state.signature ~= signature then
			if state and type(state.request) == "number" and
					type(core.native_mob_cancel_ground_path_costs) == "function" then
				pcall(core.native_mob_cancel_ground_path_costs, state.request)
			end
			state = {signature=signature, origin_key=origin_key,
				candidates=candidates, next_index=1}
			route.indoor_rest_route_query = state
		else
			state.candidates = candidates
		end
		if state.request then
			local costs, status = core.native_mob_ground_path_costs(state.request)
			if costs then
				state.costs = costs
				state.request = nil
			elseif status == "pending" then
				return nil, true
			else
				state.request = nil
				if status == "failed" then return nil, true end
				state.costs = nil
				state.next_index = 1
				return nil, true
			end
		end
		if state.costs then
			local last = math.min(state.next_index + 15, #state.candidates)
			for index = state.next_index, last do
				local candidate = state.candidates[index]
				local cost = state.costs[index - state.next_index + 1]
				if type(cost) == "number" and cost >= 0 and candidate.valid() then
					route.indoor_rest_route_query = nil
					return candidate, false
				end
			end
			state.next_index = last + 1
			state.costs = nil
		end
		if state.next_index > #state.candidates then
			route.indoor_rest_route_query = nil
			return nil, false
		end
		local last = math.min(state.next_index + 15, #state.candidates)
		local targets = {}
		for index = state.next_index, last do
			targets[#targets + 1] = state.candidates[index].stand
		end
		local request = core.native_mob_ground_path_costs(origin, targets, 1, 2)
		if type(request) ~= "number" then return nil, true end
		state.request = request
		return nil, true
	end

	local function remember_candidate(route, candidate, now)
		if candidate.kind == "bed" then
			route.indoor_rest = {stand=candidate.stand,
				bed_positions=candidate.bed_positions, key=candidate.key,
				bed_param2=candidate.bed_param2}
		else
			route.indoor_rest = {stand=candidate.stand, bed_positions={},
				key=candidate.key, bed_param2=0, shelter=true}
		end
		bed_reservations[candidate.key] = {home_key=route.home_key,
			expires=now+30}
		return candidate.stand
	end

	return function(route, origin, allow_roofed_room)
		local now = core.get_us_time() / 1000000
		for key, reservation in pairs(bed_reservations) do
			if reservation.expires <= now then bed_reservations[key] = nil end
		end
		local cached = route.indoor_rest
		if cached then
			local reservation = bed_reservations[cached.key]
			local cached_valid = (cached.shelter and allow_roofed_room and
				valid_shelter_stand(cached.stand)) or
				(not cached.shelter and cached_bed_is_valid(cached) and
					clear_body(cached.stand) and stable_floor(
					{x=cached.stand.x,y=cached.stand.y-1,z=cached.stand.z}) and
					not occupied(cached.bed_positions, cached.bed_param2))
			if cached_valid and
				(not reservation or reservation.home_key == route.home_key) then
				bed_reservations[cached.key] = {home_key=route.home_key,
					expires=now+30}
				return cached.stand
			end
			route.indoor_rest = nil
		end
		local find_nodes = core.find_native_nodes_in_area
		local position_limit = type(core.get_native_mob_position_limit) == "function" and
			core.get_native_mob_position_limit() or 32759
		if now < (route.indoor_rest_retry or 0) then return nil end
		if (#bed_names == 0 and (not allow_roofed_room or #floor_names == 0)) or
			type(find_nodes) ~= "function" or
				(type(core.native_mob_route_cache_query) ~= "function" and
					type(core.native_mob_ground_path_costs) ~= "function" and
					type(core.native_mob_has_ground_path) ~= "function") or
				math.abs(route.home.x) > position_limit - 8 or
				math.abs(route.home.y) > position_limit - 3 or
				math.abs(route.home.z) > position_limit - 8 then
			return nil
		end
		local query = route.indoor_rest_route_query
		if query then
			local origin_key = table.concat({math.floor(origin.x + 0.5),
				math.floor(origin.y + 0.5), math.floor(origin.z + 0.5)}, ":")
			if query.origin_key == origin_key and
					query.home_key == route.home_key and
					query.allow_roofed_room == allow_roofed_room then
				local candidate, route_pending = find_reachable_candidate(route, origin,
					query.candidates)
				if route_pending then
					route.indoor_rest_retry = now + 0.5
					return nil
				end
				if candidate then return remember_candidate(route, candidate, now) end
				route.indoor_rest_retry = now + 30
				return nil
			end
			clear_native_route_query(route)
			if type(query.request) == "number" and
					type(core.native_mob_cancel_ground_path_costs) == "function" then
				pcall(core.native_mob_cancel_ground_path_costs, query.request)
			end
			route.indoor_rest_route_query = nil
		end
		route.indoor_rest_retry = now + 30
		local minp = {x=route.home.x-8,y=route.home.y-2,z=route.home.z-8}
		local maxp = {x=route.home.x+8,y=route.home.y+3,z=route.home.z+8}
		local positions = {}
		if #bed_names > 0 then
			local ok, found = pcall(find_nodes, minp, maxp, bed_names)
			if ok and type(found) == "table" then positions = found end
		end
		table.sort(positions, function(a, b)
			local ad = (a.x-route.home.x)^2 + (a.y-route.home.y)^2 +
				(a.z-route.home.z)^2
			local bd = (b.x-route.home.x)^2 + (b.y-route.home.y)^2 +
				(b.z-route.home.z)^2
			if ad ~= bd then return ad < bd end
			if a.x ~= b.x then return a.x < b.x end
			if a.y ~= b.y then return a.y < b.y end
			return a.z < b.z
		end)
		local candidates = {}
		local examined = 0
		for _, bed_pos in ipairs(positions) do
			if examined >= 32 then break end
			examined = examined + 1
			local node = loaded(bed_pos)
			local key = bed_key(bed_pos)
			local reservation = bed_reservations[key]
			if node and (not reservation or reservation.home_key == route.home_key) then
				local stands, bed_positions, bed_param2 = valid_bed(bed_pos, node)
				for _, stand in ipairs(stands or {}) do
					candidates[#candidates + 1] = make_bed_candidate(bed_pos,
						stand, key, bed_positions, bed_param2, route.home_key)
				end
			end
		end
		if allow_roofed_room and #floor_names > 0 then
			local floor_min = {x=route.home.x-8,y=route.home.y-3,z=route.home.z-8}
			local floor_max = {x=route.home.x+8,y=route.home.y+2,z=route.home.z+8}
			local floors_ok, floors = pcall(find_nodes,
				floor_min, floor_max, floor_names)
			if floors_ok and type(floors) == "table" then
				table.sort(floors, function(a, b)
					local ad = (a.x-route.home.x)^2 + (a.y-route.home.y)^2 +
						(a.z-route.home.z)^2
					local bd = (b.x-route.home.x)^2 + (b.y-route.home.y)^2 +
						(b.z-route.home.z)^2
					if ad ~= bd then return ad < bd end
					if a.x ~= b.x then return a.x < b.x end
					if a.y ~= b.y then return a.y < b.y end
					return a.z < b.z
				end)
				local examined = 0
				for _, floor_pos in ipairs(floors) do
					if examined >= 32 then break end
					examined = examined + 1
					local stand = {x=floor_pos.x,y=floor_pos.y+1,z=floor_pos.z}
					local key = "shelter:" .. bed_key(stand)
					local reservation = bed_reservations[key]
					if (not reservation or reservation.home_key == route.home_key) and
						valid_shelter_stand(stand) then
						candidates[#candidates + 1] = make_shelter_candidate(
							stand, key, route.home_key)
					end
				end
			end
		end
		local candidate, route_pending = find_reachable_candidate(route, origin,
			candidates)
		if route.indoor_rest_route_query then
			route.indoor_rest_route_query.home_key = route.home_key
			route.indoor_rest_route_query.allow_roofed_room = allow_roofed_room
		end
		if route_pending then
			route.indoor_rest_retry = now + 0.5
			return nil
		end
		if candidate then return remember_candidate(route, candidate, now) end
		return nil
	end
end
