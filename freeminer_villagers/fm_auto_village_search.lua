-- Site selection, natural terrain checks, and resource-area surveys for village spawning.
return function(api, actor, MIN_SPACING, centers)
	local function near_village(pos)
		for _, center in pairs(centers) do
			local dx, dz = center.x-pos.x, center.z-pos.z
			if dx*dx + dz*dz < MIN_SPACING*MIN_SPACING then return true end
		end
		return false
	end

	local function cell_id(x, z)
		local function part(v) return v < 0 and "n" .. -v or "p" .. v end
		return "auto_" .. part(x) .. "_" .. part(z)
	end

	-- Stable across restarts and independent of Lua's random number generator.
	local function spawn_chance()
		local chance = tonumber(core.settings:get("fm_village_auto_spawn_chance")) or 32
		if chance ~= math.floor(chance) then chance = 32 end
		return math.max(1, math.min(4096, chance))
	end

	local function eligible(x, z, chance)
		return (x * 73856093 + z * 19349663) % chance == 0
	end

	local function node_at(x, y, z)
		return core.get_node_or_nil({x=x, y=y, z=z})
	end

	local function find_site(x, z, near_y, accept)
		for y = math.floor(near_y) + 16, math.floor(near_y) - 16, -1 do
			local floor = node_at(x, y-1, z)
			local def = floor and core.registered_nodes[floor.name]
			local floor_pos = {x=x, y=y-1, z=z}
			if def and ((api.is_stable_build_support and
					api.is_stable_build_support(floor, def, floor_pos)) or
					(not api.is_stable_build_support and def.walkable and
						(def.damage_per_second or 0) <= 0 and
						(def.liquidtype or "none") == "none")) then
				local candidate = {x=x, y=y, z=z}
				if not accept or accept(candidate) then return candidate end
			end
		end
	end
	api._find_site = find_site

	local function removable_flora(node)
		local def = node and core.registered_nodes[node.name]
		return def and def.buildable_to and not def.walkable and (def.damage_per_second or 0) <= 0 and
				(def.liquidtype or "none") == "none" and def.groups and (def.groups.flora or 0) > 0
	end

	local function site_clear(pos)
		-- Refuse existing nodes, unloaded blocks, objects and protected areas. The
		-- clear apron leaves room for residents, the path, and entrance lighting.
		for x = -4, 4 do
			for z = -6, 4 do
				local below = {x=pos.x+x, y=pos.y-2, z=pos.z+z}
				local base = api.is_safe_node_position(below) and core.get_node_or_nil(below)
				local base_def = base and core.registered_nodes[base.name]
				if not base_def or not base_def.walkable or
						(base_def.damage_per_second or 0) > 0 or core.is_protected(below, "") then
					return false
				end
				for y = -1, 4 do
					local p = {x=pos.x+x, y=pos.y+y, z=pos.z+z}
					if not api.is_safe_node_position(p) or core.is_protected(p, "") or
							core.is_protected(p, actor) then return false end
					local n = core.get_node_or_nil(p)
					if not n or (y == -1 and n.name ~= "default:dirt_with_grass") or
							(y >= 0 and n.name ~= "air" and not removable_flora(n)) then return false end
				end
			end
		end
		return #core.get_objects_inside_radius(pos, 9) == 0
	end

	local tree_saplings = {
		["default:tree"]="default:sapling",
		["default:jungletree"]="default:junglesapling",
		["default:pine_tree"]="default:pine_sapling",
		["default:acacia_tree"]="default:acacia_sapling",
		["default:aspen_tree"]="default:aspen_sapling",
	}
	local sapling_trees = {}
	for tree, sapling in pairs(tree_saplings) do sapling_trees[sapling] = tree end
	local tree_planks = {
		["default:tree"]="default:wood",
		["default:jungletree"]="default:junglewood",
		["default:pine_tree"]="default:pine_wood",
		["default:acacia_tree"]="default:acacia_wood",
		["default:aspen_tree"]="default:aspen_wood",
	}

	local woodlot_cursors = {}
	local function find_woodlot(center, actor, preferred_tree, incremental, accept_plant_site)
		local cursor_key = table.concat({actor, center.x, center.y, center.z, preferred_tree or ""}, ":")
		local start_probe = incremental and (woodlot_cursors[cursor_key] or 0) or 0
		local vertical_offsets = {0, 2, -2, 4, -4, 8, -8}
		local probes = 0
		local path_checks = 0
		local batch_path_check = type(core.native_mob_has_ground_paths) == "function"
		local use_path_check = batch_path_check or
			type(core.native_mob_has_ground_path) == "function"
		local origin = use_path_check and api.find_standing(center, actor, 2) or nil
		if use_path_check and not origin then return nil end
		local path_candidates = {}
		local batch_start_probe = nil
		local function make_woodlot(candidate)
			local area = {id="woodlot",kind="wood",actor=actor,
				min={x=candidate.base.x,y=candidate.base.y,z=candidate.base.z},
				max={x=candidate.base.x,y=candidate.base.y+candidate.length-1,z=candidate.base.z},
				item=candidate.node_name,sapling=candidate.sapling}
			if candidate.plant_pos then area.plant_pos = candidate.plant_pos end
			return area
		end
		local function resolve_path_candidates()
			if #path_candidates == 0 then return nil end
			local targets = {}
			for i, candidate in ipairs(path_candidates) do
				targets[i] = candidate.standing
			end
			local ok, routes = pcall(core.native_mob_has_ground_paths,
				origin, targets, 1, 2, true)
			local routes_valid = ok and type(routes) == "table"
			local route_count = routes_valid and #routes or 0
			if routes_valid and (route_count == 0 or route_count > #path_candidates or
					(route_count < #path_candidates and routes[route_count] ~= true)) then
				routes_valid = false
			end
			if routes_valid then
				for i = 1, route_count do
					if type(routes[i]) ~= "boolean" then
						routes_valid = false
						break
					end
				end
			end
			if not routes_valid then
				routes = {}
				for i, candidate in ipairs(path_candidates) do
					routes[i] = type(core.native_mob_has_ground_path) == "function" and
						core.native_mob_has_ground_path(origin, candidate.standing, 1, 2) == true
				end
				route_count = #path_candidates
			end
			for i = 1, route_count do
				if routes[i] then
					local candidate = path_candidates[i]
					if candidate.planted_tree then
						woodlot_cursors[cursor_key] = nil
					end
					return make_woodlot(candidate.woodlot)
				end
			end
			return nil
		end
		local function find_starter_plant_site()
			local sapling = preferred_tree and tree_saplings[preferred_tree]
			if not sapling or not core.registered_items[sapling] then return nil end
			for radius = 2, 16 do
				for x = -radius, radius do
					for z = -radius, radius do
						if math.max(math.abs(x), math.abs(z)) == radius then
							for _, dy in ipairs(vertical_offsets) do
								local base = {x=center.x+x,y=center.y+dy,z=center.z+z}
								local support = core.get_node_or_nil(
									{x=base.x,y=base.y-1,z=base.z})
								local support_def = support and core.registered_nodes[support.name]
								local clear = support_def and support_def.walkable and
									(support_def.damage_per_second or 0) <= 0 and
									(support_def.liquidtype or "none") == "none"
								for y = 0, 3 do
									local p = {x=base.x,y=base.y+y,z=base.z}
									local node = core.get_node_or_nil(p)
									local def = node and core.registered_nodes[node.name]
									if not def or node.name == "ignore" or
										(not def.buildable_to and node.name ~= "air") or
										core.is_protected(p, actor) or core.is_protected(p, "") then
										clear = false
										break
									end
								end
								if clear and (not accept_plant_site or
									accept_plant_site(base,
										{x=base.x,y=base.y+3,z=base.z})) then
									local standing = api.find_standing(base, actor, 2)
									local reachable = standing ~= nil
									if reachable and use_path_check then
										reachable = core.native_mob_has_ground_path(origin,
										standing, 1, 2) == true
									end
									if reachable then
										return make_woodlot({base=base,length=4,
											node_name=preferred_tree,sapling=sapling,
											plant_pos=base})
									end
								end
							end
						end
					end
				end
			end
			return nil
		end
		-- The lumber planner accepts work within 48 nodes of the village. Scan
		-- that full radius here as well; the bounded probe cursor spreads the
		-- larger survey across successive planner passes.
		for radius = 2, 48 do
			for x = -radius, radius do
				for z = -radius, radius do
					if math.max(math.abs(x), math.abs(z)) == radius then
						for _, dy in ipairs(vertical_offsets) do
							probes = probes + 1
							if probes > start_probe + 8192 then
								if incremental then woodlot_cursors[cursor_key] = probes - 1 end
								if batch_path_check then
									local existing = resolve_path_candidates()
									if existing then return existing end
								end
								if probes >= 32768 then
									local planted = find_starter_plant_site()
									if planted then
										woodlot_cursors[cursor_key] = nil
										return planted
									end
								end
								return nil
							end
							if probes > start_probe then
								local candidate = {x=center.x+x,y=center.y+dy,z=center.z+z}
								local node = core.get_node_or_nil(candidate)
								local planted_tree = node and sapling_trees[node.name]
								local tree_name = planted_tree or (node and node.name)
								local sapling = planted_tree and node.name or
									(node and tree_saplings[node.name])
								if preferred_tree and tree_name ~= preferred_tree then sapling = nil end
								if sapling and core.registered_items[sapling] then
									local base_y = candidate.y
									if not planted_tree then
										for _ = 1, 3 do
											local below = core.get_node_or_nil({x=candidate.x,y=base_y-1,z=candidate.z})
											if not below or below.name ~= node.name then break end
											base_y = base_y-1
										end
									end
									local base = {x=candidate.x,y=base_y,z=candidate.z}
									local below = core.get_node_or_nil({x=base.x,y=base.y-1,z=base.z})
									local length, too_tall = planted_tree and 4 or 0,
										below and below.name == node.name or false
									if not planted_tree then
										for y = 0, 3 do
											local trunk = core.get_node_or_nil({x=base.x,y=base.y+y,z=base.z})
											if not trunk or trunk.name == "ignore" then
												too_tall = true
												break
											end
											if trunk.name ~= node.name then break end
											length = length + 1
											if length > 3 then too_tall = true; break end
										end
									end
									local support = core.get_node_or_nil({x=base.x,y=base.y-1,z=base.z})
									local support_def = support and core.registered_nodes[support.name]
									local clear = support_def and support_def.walkable and
										(support_def.damage_per_second or 0) == 0 and
										not core.is_protected(base, actor) and not core.is_protected(base, "")
									if clear and planted_tree then
										for y = 1, 3 do
											local p = {x=base.x,y=base.y+y,z=base.z}
											local above = core.get_node_or_nil(p)
											local above_def = above and core.registered_nodes[above.name]
											if not above_def or
												(above.name ~= "air" and not above_def.buildable_to) or
												core.is_protected(p, actor) or core.is_protected(p, "") then
												clear = false
												break
											end
										end
									end
									if clear and not too_tall then
										for y = 0, length-1 do
											local trunk = {x=base.x,y=base.y+y,z=base.z}
											if core.is_protected(trunk, actor) or core.is_protected(trunk, "") then
												clear = false
												break
											end
										end
									end
									local cut = {x=base.x,y=base.y+length-1,z=base.z}
									local standing
									if clear and not too_tall then
										-- A replanted sapling has no trunk at its future top yet;
										-- find reachable ground beside its current cell.
										standing = api.find_standing(planted_tree and base or cut, actor, 2)
									end
									local reachable = standing ~= nil
									local woodlot = {base=base,length=length,node_name=tree_name,sapling=sapling}
									if reachable and batch_path_check then
										if path_checks >= 16 then
											if incremental then woodlot_cursors[cursor_key] = probes - 1 end
											return resolve_path_candidates()
										end
										if path_checks == 0 then batch_start_probe = probes end
										path_checks = path_checks + 1
										path_candidates[#path_candidates + 1] = {
											standing=standing,woodlot=woodlot,
											planted_tree=planted_tree ~= nil}
									elseif reachable and use_path_check then
										if path_checks >= 16 then
											if incremental then woodlot_cursors[cursor_key] = probes - 1 end
											return nil
										end
										path_checks = path_checks + 1
										reachable = core.native_mob_has_ground_path(origin, standing, 1, 2)
									end
									if reachable and not batch_path_check then
										if incremental then
											if planted_tree then
											woodlot_cursors[cursor_key] = nil
										else
											woodlot_cursors[cursor_key] = probes
										end
										end
										return make_woodlot(woodlot)
								end
							end
							if batch_path_check and path_checks > 0 and
								probes - batch_start_probe >= 64 then
								if incremental then woodlot_cursors[cursor_key] = probes end
								return resolve_path_candidates()
							end
							end
						end
					end
				end
			end
		end
		if incremental then woodlot_cursors[cursor_key] = nil end
		if batch_path_check then
			local existing = resolve_path_candidates()
			if existing then return existing end
		end
		-- After a bounded survey batch, establish a sustainable wood source
		-- locally instead of waiting for the full distant-tree survey to finish.
		local starter_sapling = preferred_tree and tree_saplings[preferred_tree]
		if starter_sapling and core.registered_items[starter_sapling] then
			for radius = 2, 16 do
				for x = -radius, radius do
					for z = -radius, radius do
						if math.max(math.abs(x), math.abs(z)) == radius then
							for _, dy in ipairs(vertical_offsets) do
								local base = {x=center.x+x,y=center.y+dy,z=center.z+z}
								local floor = {x=base.x,y=base.y-1,z=base.z}
								local support = core.get_node_or_nil(floor)
								local support_def = support and core.registered_nodes[support.name]
								local clear = support_def and support_def.walkable and
									(support_def.damage_per_second or 0) <= 0 and
									(support_def.liquidtype or "none") == "none"
								for y = 0, 3 do
									local p = {x=base.x,y=base.y+y,z=base.z}
									local node = core.get_node_or_nil(p)
									local def = node and core.registered_nodes[node.name]
									if not def or node.name == "ignore" or
										(not def.buildable_to and node.name ~= "air") or
										core.is_protected(p, actor) or core.is_protected(p, "") then
										clear = false
										break
									end
								end
								if clear and (not accept_plant_site or
									accept_plant_site(base,
										{x=base.x,y=base.y+3,z=base.z})) then
									local standing = api.find_standing(base, actor, 2)
									local reachable = standing ~= nil
									if reachable and use_path_check then
										reachable = core.native_mob_has_ground_path(origin,
											standing, 1, 2) == true
									end
									if reachable then
										return make_woodlot({base=base,length=4,
											node_name=preferred_tree,sapling=starter_sapling,
											plant_pos=base})
									end
								end
							end
						end
					end
				end
			end
		end
	end

	-- Existing starter villages may have been created before their terrain was
	-- loaded enough to admit a reachable woodlot. Let the normal lumber planner
	-- retry the same bounded survey later when timber is actually needed.
	api.find_auto_woodlot = find_woodlot

	local quarry_scan_cursor = {}
	local quarry_scan_retry_after = {}
	local quarry_soil = {
		["default:dirt"] = true,
		["default:dirt_with_grass"] = true,
		["default:dirt_with_dry_grass"] = true,
		["default:dirt_with_snow"] = true,
	}
	local function find_quarry(center, actor, excluded_areas)
		if not core.registered_nodes["default:stone"] then return nil end
		local vertical_offsets = {0, -1, -2, -3, -4, -5, -6, -8, -10, -12, -16, 1, 2, 4, 8}
		local probes, path_checks = 0, 0
		local cursor_key = table.concat({actor,center.x,center.y,center.z}, ":")
		local now_us = core.get_us_time() / 1000000
		if (quarry_scan_retry_after[cursor_key] or 0) > now_us then return nil end
		local start_probe = quarry_scan_cursor[cursor_key] or 0
		local origin = api.find_standing(center, actor, 2)
		for radius = 2, 24 do
			for x = -radius, radius do
				for z = -radius, radius do
					if math.max(math.abs(x), math.abs(z)) == radius then
						for _, dy in ipairs(vertical_offsets) do
							probes = probes + 1
							if probes > start_probe + 8192 then
								quarry_scan_cursor[cursor_key] = probes - 1
								return nil
							end
							if probes > start_probe then
								local pos = {x=center.x+x,y=center.y+dy,z=center.z+z}
								local already_covered = false
								for _, area in ipairs(excluded_areas or {}) do
									if area.kind == "stone" and area.min and area.max and
											pos.x + 2 >= area.min.x and pos.x - 2 <= area.max.x and
											pos.y + 9 >= area.min.y and pos.y - 3 <= area.max.y and
											pos.z + 2 >= area.min.z and pos.z - 2 <= area.max.z then
										already_covered = true
										break
										end
								end
								local node = core.get_node_or_nil(pos)
								local above = core.get_node_or_nil({x=pos.x,y=pos.y+1,z=pos.z})
								local above_def = above and core.registered_nodes[above.name]
								local safe_cap = above and above.name == "air" or above_def and
									above_def.walkable and (above_def.damage_per_second or 0) <= 0 and
									(above_def.liquidtype == nil or above_def.liquidtype == "none") and
									core.get_item_group(above.name, "falling_node") <= 0 and
									core.get_item_group(above.name, "water") <= 0 and
									core.get_item_group(above.name, "lava") <= 0
								if not already_covered and node and node.name == "default:stone" and safe_cap and
									not core.is_protected(pos, actor) and not core.is_protected(pos, "") then
									local standing = api.find_standing(pos, actor)
									local route_target = standing and pos or nil
									local cap_pos = pos
								local cap = above
								local depth = 0
								while cap and quarry_soil[cap.name] and depth < 8 do
									cap_pos = {x=pos.x,y=pos.y+depth+1,z=pos.z}
									depth = depth + 1
									cap = core.get_node_or_nil({x=pos.x,y=pos.y+depth+1,z=pos.z})
								end
								local overburden = depth > 0 and cap_pos or nil
								if not standing and overburden and cap and cap.name == "air" then
									standing = api.find_standing(overburden, actor)
									if standing then route_target = overburden end
								end
									if standing and origin and route_target and
											type(core.native_mob_has_ground_path) == "function" then
										path_checks = path_checks + 1
										if path_checks > 32 then
										quarry_scan_cursor[cursor_key] = probes - 1
											return nil
										end
										local approach = standing
										if api.find_reachable_standing then
											approach = api.find_reachable_standing(origin, route_target, actor,
												1, nil, nil, 1, 2)
										end
										local route_valid = approach and
											core.native_mob_has_ground_path(origin, approach, 1, 2) == true and
											core.native_mob_has_ground_path(approach, origin, 1, 2) == true
										standing = route_valid and approach or nil
									end
									if standing then
										quarry_scan_cursor[cursor_key] = nil
										quarry_scan_retry_after[cursor_key] = nil
										local id = "quarry"
										if excluded_areas and #excluded_areas > 0 then
											id = string.format("quarry_%d_%d_%d", pos.x, pos.y, pos.z)
										end
										return {id=id,kind="stone",actor=actor,entrance=standing,
												-- Include the surveyed natural cap so the miner can remove
												-- it top-down before the ordinary stone gather planner runs.
											min={x=pos.x-2,y=pos.y-3,z=pos.z-2},
											max={x=pos.x+2,y=math.max(pos.y,cap_pos.y,standing.y),z=pos.z+2}}
									end
								end
							end
						end
					end
				end
			end
		end
		quarry_scan_cursor[cursor_key] = nil
		-- The scan is bounded per call; retry a completed scan soon enough to
		-- notice terrain becoming available without leaving stone shortages idle
		-- for five game minutes.
		quarry_scan_retry_after[cursor_key] = now_us + 30
	end

	-- Recheck existing settlements as loaded terrain becomes available.
	api.find_auto_quarry = find_quarry

	return {
		near_village = near_village,
		cell_id = cell_id,
		spawn_chance = spawn_chance,
		eligible = eligible,
		node_at = node_at,
		find_site = find_site,
		removable_flora = removable_flora,
		site_clear = site_clear,
		find_woodlot = find_woodlot,
		tree_planks = tree_planks,
		find_quarry = find_quarry,
	}
end
