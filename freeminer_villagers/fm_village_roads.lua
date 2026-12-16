-- Bounded, journaled gravel and stair links for surveyed house plots.
local api = freeminer_villagers
local MAX_LINK = 16
local MAX_LINK_RISE = 8
local ROAD_ITEM = "default:gravel"
local STAIR_ITEM = "stairs:stair_cobble"
local DIRECTIONS = {
	{key = "east", x = 1, z = 0}, {key = "west", x = -1, z = 0},
	{key = "south", x = 0, z = 1}, {key = "north", x = 0, z = -1},
}

local function same_area(a, b)
	if type(a) ~= "table" or type(b) ~= "table" or a.id ~= b.id or
			a.kind ~= b.kind or a.actor ~= b.actor or type(a.min) ~= "table" or
			type(a.max) ~= "table" or type(b.min) ~= "table" or
			type(b.max) ~= "table" then
		return false
	end
	for _, axis in ipairs({"x", "y", "z"}) do
		if a.min[axis] ~= b.min[axis] or a.max[axis] ~= b.max[axis] then
			return false
		end
	end
	return true
end

local function request_road_stock(village, item, needed)
	if not core.registered_items[item] then return false end
	-- Several road materials can be requested together; retain earlier updates
	-- instead of rebuilding the targets from the caller's stale snapshot.
	village = api._load(village.id) or village
	local targets = api._copy(village.stock_targets or {})
	local current = type(targets[item]) == "table" and targets[item] or
		{base=0,per_resident=0}
	local base = tonumber(current.base) or 0
	local per_resident = tonumber(current.per_resident) or 0
	local population = 0
	for _ in pairs(village.residents or {}) do population = population + 1 end
	if base + per_resident * population >= needed then return true end
	current.base = math.max(base, math.ceil(needed - per_resident * population))
	current.per_resident = per_resident
	targets[item] = current
	return api.set_stock_targets(village.id, targets)
end

local function release_pending_house_plot(village, reason)
	local pending = village.pending_house_plot
	village.pending_house_plot = nil
	if not api._save(village) then
		village.pending_house_plot = pending
		return nil, "could not save pending house plot release"
	end
	return nil, reason
end

local function safe_standing(pos, actor)
	local feet = core.get_node_or_nil(pos)
	local floor_pos = {x = pos.x, y = pos.y - 1, z = pos.z}
	local head_pos = {x = pos.x, y = pos.y + 1, z = pos.z}
	local floor = core.get_node_or_nil(floor_pos)
	local head = core.get_node_or_nil(head_pos)
	local feet_def = feet and core.registered_nodes[feet.name]
	local floor_def = floor and core.registered_nodes[floor.name]
	local head_def = head and core.registered_nodes[head.name]
	return feet_def and floor_def and head_def and not feet_def.walkable and
		floor_def.walkable and not head_def.walkable and feet.name ~= "ignore" and
		floor.name ~= "ignore" and head.name ~= "ignore" and
		(feet_def.liquidtype or "none") == "none" and
		(head_def.liquidtype or "none") == "none" and
		(feet_def.damage_per_second or 0) == 0 and
		(floor_def.damage_per_second or 0) == 0 and
		(head_def.damage_per_second or 0) == 0 and
		not core.is_protected(pos, actor) and not core.is_protected(floor_pos, actor)
end

local function inside_other_area(village, pos)
	local grade = village.grade_plan
	local completed_grade_area = grade and grade.phase == "finish" and grade.area and
		grade.area.id
	if completed_grade_area then
		for _, job in ipairs(village.jobs or {}) do
			if job.grade_plan_id == grade.id then
				completed_grade_area = nil
				break
			end
		end
	end
	for _, area in ipairs(village.resource_areas or {}) do
		if area.kind ~= "road" and area.id ~= completed_grade_area and
				pos.x >= area.min.x and pos.x <= area.max.x and
				pos.y >= area.min.y and pos.y <= area.max.y and
				pos.z >= area.min.z and pos.z <= area.max.z then
			return true
		end
	end
	return false
end

local function path_cell_clear(village, work, actor)
	local support = {x = work.x, y = work.y - 1, z = work.z}
	local feet = {x = work.x, y = work.y + 1, z = work.z}
	local head = {x = work.x, y = work.y + 2, z = work.z}
	if not api.object_intersects_box or api.object_intersects_box({
			min = {x = work.x - 0.5, y = work.y - 0.5, z = work.z - 0.5},
			max = {x = work.x + 0.5, y = work.y + 2.5, z = work.z + 0.5},
		}) then
		return false
	end
	for _, pos in ipairs({work, support, feet, head}) do
		if not api.is_safe_node_position(pos) or not api.inside_village(village, pos) or
				core.is_protected(pos, actor) or inside_other_area(village, pos) then
			return false
		end
	end
	local node = core.get_node_or_nil(work)
	local support_node = core.get_node_or_nil(support)
	local feet_node = core.get_node_or_nil(feet)
	local head_node = core.get_node_or_nil(head)
	local support_def = support_node and core.registered_nodes[support_node.name]
	local feet_def = feet_node and core.registered_nodes[feet_node.name]
	local head_def = head_node and core.registered_nodes[head_node.name]
	return node and node.name == "air" and support_def and support_def.walkable and
		(support_def.damage_per_second or 0) == 0 and
		(support_def.liquidtype or "none") == "none" and feet_def and
		not feet_def.walkable and head_def and not head_def.walkable and
		(feet_def.damage_per_second or 0) == 0 and (head_def.damage_per_second or 0) == 0 and
		(feet_def.liquidtype or "none") == "none" and
		(head_def.liquidtype or "none") == "none"
end

local function road_candidates(village, actor)
	local candidates, visited = {}, 0
	for _, area in ipairs(village.resource_areas or {}) do
		if area.kind == "road" then
			for y = area.min.y, area.max.y do
				for x = area.min.x, area.max.x do
					for z = area.min.z, area.max.z do
						visited = visited + 1
						if visited > 128 then return nil, "road survey exceeded its node budget" end
						local pos = {x = x, y = y, z = z}
						if api.inside_village(village, pos) and safe_standing(pos, actor) then
							candidates[#candidates + 1] = pos
						end
					end
				end
			end
		end
	end
	return candidates
end

local function rise_at_step(step, length, rise)
	return math.floor(rise * step / length + 0.5)
end

local function build_template(length, rise, item, direction, param2)
	local steps = {}
	local first_height = rise_at_step(1, length, rise)
	for x = 0, length - 1 do
		local height = rise_at_step(x + 1, length, rise) - first_height
		steps[#steps + 1] = {
			pos = {x = direction and x * direction.x or x, y = height,
				z = direction and x * direction.z or 0},
			support = {x = direction and x * direction.x or x, y = height - 1,
				z = direction and x * direction.z or 0},
			item = item, node = {name = item, param2 = param2 or 0},
		}
	end
	local terrain_below_nodes = {}
	for _, name in ipairs({"default:dirt", "default:dirt_with_grass",
			"default:dirt_with_snow", "default:stone", "default:sand", "default:gravel"}) do
		if core.registered_nodes[name] then
			terrain_below_nodes[#terrain_below_nodes + 1] = name
		end
	end
	return {version = 1, title = rise == 0 and "Gravel road link" or
		"Graded road link", steps = steps,
		terrain_below_nodes = terrain_below_nodes, sparse_footprint = true}
end

local function build_bend_template(first_length, second_length, rise, second_sign)
	local steps = {}
	local length = first_length + second_length
	local first_height = rise_at_step(1, length, rise)
	for index = 1, length do
		local x, z
		if index <= first_length then
			x, z = index - 1, 0
		else
			x, z = first_length - 1, (index - first_length) * second_sign
		end
		local height = rise_at_step(index, length, rise) - first_height
		steps[#steps + 1] = {
			pos = {x = x, y = height, z = z},
			support = {x = x, y = height - 1, z = z},
			item = ROAD_ITEM, node = {name = ROAD_ITEM},
		}
	end
	local terrain_below_nodes = {}
	for _, name in ipairs({"default:dirt", "default:dirt_with_grass",
			"default:dirt_with_snow", "default:stone", "default:sand", "default:gravel"}) do
		if core.registered_nodes[name] then
			terrain_below_nodes[#terrain_below_nodes + 1] = name
		end
	end
	return {version = 1, title = "Bend road link", steps = steps,
		terrain_below_nodes = terrain_below_nodes, sparse_footprint = true}
end

local function build_two_turn_template(first_length, second_length, third_length,
		rise, second_sign, third_sign)
	local steps = {}
	local length = first_length + second_length + third_length
	local first_height = rise_at_step(1, length, rise)
	for index = 1, length do
		local x, z
		if index <= first_length then
			x, z = index - 1, 0
		elseif index <= first_length + second_length then
			x, z = first_length - 1,
				second_sign * (index - first_length)
		else
			x = first_length - 1 + third_sign *
				(index - first_length - second_length)
			z = second_sign * second_length
		end
		local height = rise_at_step(index, length, rise) - first_height
		steps[#steps + 1] = {
			pos = {x = x, y = height, z = z},
			support = {x = x, y = height - 1, z = z},
			item = ROAD_ITEM, node = {name = ROAD_ITEM},
		}
	end
	local terrain_below_nodes = {}
	for _, name in ipairs({"default:dirt", "default:dirt_with_grass",
			"default:dirt_with_snow", "default:stone", "default:sand", "default:gravel"}) do
		if core.registered_nodes[name] then
			terrain_below_nodes[#terrain_below_nodes + 1] = name
		end
	end
	return {version = 1, title = "Two-turn road link", steps = steps,
		terrain_below_nodes = terrain_below_nodes, sparse_footprint = true}
end

local function build_switchback_template(first_length, second_length, third_length,
		fourth_length, rise, second_sign, third_sign)
	local steps = {}
	local length = first_length + second_length + third_length + fourth_length
	local first_height = rise_at_step(1, length, rise)
	for index = 1, length do
		local x, z
		if index <= first_length then
			x, z = index - 1, 0
		elseif index <= first_length + second_length then
			x, z = first_length - 1, second_sign * (index - first_length)
		elseif index <= first_length + second_length + third_length then
			x = first_length - 1 + third_sign *
				(index - first_length - second_length)
			z = second_sign * second_length
		else
			x = first_length - 1 + third_sign * third_length
			z = second_sign * second_length - second_sign *
				(index - first_length - second_length - third_length)
		end
		local height = rise_at_step(index, length, rise) - first_height
		steps[#steps + 1] = {
			pos = {x = x, y = height, z = z},
			support = {x = x, y = height - 1, z = z},
			item = ROAD_ITEM, node = {name = ROAD_ITEM},
		}
	end
	local terrain_below_nodes = {}
	for _, name in ipairs({"default:dirt", "default:dirt_with_grass",
			"default:dirt_with_snow", "default:stone", "default:sand", "default:gravel"}) do
		if core.registered_nodes[name] then
			terrain_below_nodes[#terrain_below_nodes + 1] = name
		end
	end
	return {version = 1, title = "Switchback road link", steps = steps,
		terrain_below_nodes = terrain_below_nodes, sparse_footprint = true}
end

local function switchback_template_id(first_length, second_length, third_length,
		fourth_length, rise, second_sign, third_sign)
	return "road3_" .. first_length .. "_" .. second_length .. "_" ..
		third_length .. "_" .. fourth_length .. "_" ..
		(rise < 0 and "m" .. -rise or "p" .. rise) .. "_" ..
		(second_sign < 0 and "m" or "p") .. (third_sign < 0 and "m" or "p")
end

local function make_switchback_link(village, road, entrance, actor, rotation,
		first_length, second_length, third_length, fourth_length, rise,
		second_sign, third_sign)
	local length = first_length + second_length + third_length + fourth_length
	local cells, columns = {}, {}
	for index = 1, length do
		local x, z
		if index <= first_length then
			x, z = index, 0
		elseif index <= first_length + second_length then
			x, z = first_length, second_sign * (index - first_length)
		elseif index <= first_length + second_length + third_length then
			x = first_length + third_sign * (index - first_length - second_length)
			z = second_sign * second_length
		else
			x = first_length + third_sign * third_length
			z = second_sign * (second_length -
				(index - first_length - second_length - third_length))
		end
		local offset_x, offset_z
		if rotation == 0 then offset_x, offset_z = x, z
		elseif rotation == 90 then offset_x, offset_z = -z, x
		elseif rotation == 180 then offset_x, offset_z = -x, -z
		else offset_x, offset_z = z, -x end
		local work = {x = road.x + offset_x,
			y = road.y - 1 + rise_at_step(index, length, rise),
			z = road.z + offset_z}
		local column = work.x .. ":" .. work.z
		if columns[column] or not path_cell_clear(village, work, actor) then return nil end
		columns[column] = true
		cells[#cells + 1] = work
	end
	local endpoint = cells[#cells]
	if not endpoint or endpoint.x ~= entrance.x or endpoint.y ~= entrance.y - 1 or
			endpoint.z ~= entrance.z then
		return nil
	end
	local template_definition = build_switchback_template(first_length, second_length,
		third_length, fourth_length, rise, second_sign, third_sign)
	for index, step in ipairs(template_definition.steps) do
		local offset_x, offset_z
		if rotation == 0 then offset_x, offset_z = step.pos.x, step.pos.z
		elseif rotation == 90 then offset_x, offset_z = -step.pos.z, step.pos.x
		elseif rotation == 180 then offset_x, offset_z = -step.pos.x, -step.pos.z
		else offset_x, offset_z = step.pos.z, -step.pos.x end
		local cell = cells[index]
		if not cell or cell.x ~= cells[1].x + offset_x or
				cell.y ~= cells[1].y + step.pos.y or
				cell.z ~= cells[1].z + offset_z then
			return nil
		end
	end
	local minp, maxp = api._copy(cells[1]), api._copy(cells[1])
	for _, cell in ipairs(cells) do
		minp.x, maxp.x = math.min(minp.x, cell.x), math.max(maxp.x, cell.x)
		minp.y, maxp.y = math.min(minp.y, cell.y), math.max(maxp.y, cell.y)
		minp.z, maxp.z = math.min(minp.z, cell.z), math.max(maxp.z, cell.z)
	end
	maxp.y = maxp.y + 1
	return {
		template = switchback_template_id(first_length, second_length,
			third_length, fourth_length, rise, second_sign, third_sign),
		template_definition = template_definition,
		origin = cells[1], rotation = rotation, cells = cells,
		entrance = entrance, source_road = road,
		area = {id = "house_road_" .. tostring(village.next_project or 1),
			kind = "road", actor = actor, min = minp, max = maxp},
	}
end

local function two_turn_template_id(first_length, second_length, third_length,
		rise, second_sign, third_sign)
	return "road2_" .. first_length .. "_" .. second_length .. "_" ..
		third_length .. "_" .. (rise < 0 and "m" .. -rise or "p" .. rise) .. "_" ..
		(second_sign < 0 and "m" or "p") .. (third_sign < 0 and "m" or "p")
end

local function make_two_turn_link(village, road, entrance, actor, rotation,
		first_length, second_length, third_length, rise, second_sign, third_sign)
	local length = first_length + second_length + third_length
	local cells = {}
	for index = 1, length do
		local x, z
		if index <= first_length then
			x, z = index, 0
		elseif index <= first_length + second_length then
			x, z = first_length, second_sign * (index - first_length)
		else
			x = first_length + third_sign *
				(index - first_length - second_length)
			z = second_sign * second_length
		end
		local offset_x, offset_z
		if rotation == 0 then offset_x, offset_z = x, z
		elseif rotation == 90 then offset_x, offset_z = -z, x
		elseif rotation == 180 then offset_x, offset_z = -x, -z
		else offset_x, offset_z = z, -x end
		local work = {x = road.x + offset_x,
			y = road.y - 1 + rise_at_step(index, length, rise),
			z = road.z + offset_z}
		if not path_cell_clear(village, work, actor) then return nil end
		cells[#cells + 1] = work
	end
	local endpoint = cells[#cells]
	if not endpoint or endpoint.x ~= entrance.x or endpoint.y ~= entrance.y - 1 or
			endpoint.z ~= entrance.z then
		return nil
	end
	local template_definition = build_two_turn_template(first_length, second_length,
		third_length, rise, second_sign, third_sign)
	for index, step in ipairs(template_definition.steps) do
		local offset_x, offset_z
		if rotation == 0 then offset_x, offset_z = step.pos.x, step.pos.z
		elseif rotation == 90 then offset_x, offset_z = -step.pos.z, step.pos.x
		elseif rotation == 180 then offset_x, offset_z = -step.pos.x, -step.pos.z
		else offset_x, offset_z = step.pos.z, -step.pos.x end
		local cell = cells[index]
		if not cell or cell.x ~= cells[1].x + offset_x or
				cell.y ~= cells[1].y + step.pos.y or
				cell.z ~= cells[1].z + offset_z then
			return nil
		end
	end
	local minp, maxp = api._copy(cells[1]), api._copy(cells[1])
	for _, cell in ipairs(cells) do
		minp.x, maxp.x = math.min(minp.x, cell.x), math.max(maxp.x, cell.x)
		minp.y, maxp.y = math.min(minp.y, cell.y), math.max(maxp.y, cell.y)
		minp.z, maxp.z = math.min(minp.z, cell.z), math.max(maxp.z, cell.z)
	end
	maxp.y = maxp.y + 1
	local template_id = two_turn_template_id(first_length, second_length,
		third_length, rise, second_sign, third_sign)
	return {
		template = template_id,
		template_definition = template_definition,
		origin = cells[1], rotation = rotation, cells = cells,
		entrance = entrance, source_road = road,
		area = {id = "house_road_" .. tostring(village.next_project or 1),
			kind = "road", actor = actor, min = minp, max = maxp},
	}
end

local link_templates, stair_templates, bend_templates = {}, {}, {}
if core.registered_nodes[ROAD_ITEM] and core.registered_items[ROAD_ITEM] then
	for length = 1, MAX_LINK do
		for rise = -math.min(MAX_LINK_RISE, length), math.min(MAX_LINK_RISE, length) do
			local id = "house_road_link_" .. length .. "_" .. tostring(rise)
			if api.register_build_template(id, build_template(length, rise, ROAD_ITEM)) then
				link_templates[length .. ":" .. rise] = id
			end
			if rise ~= 0 and core.registered_nodes[STAIR_ITEM] and
					core.registered_items[STAIR_ITEM] and type(core.dir_to_facedir) == "function" then
				for _, direction in ipairs(DIRECTIONS) do
					local param2 = core.dir_to_facedir({x = direction.x, y = 0, z = direction.z})
					if type(param2) == "number" and param2 % 1 == 0 and param2 >= 0 and param2 <= 3 then
						local stair_id = "house_road_stairs_" .. length .. "_" ..
							tostring(rise) .. "_" .. direction.key
						if api.register_build_template(stair_id,
								build_template(length, rise, STAIR_ITEM, direction, param2)) then
							stair_templates[length .. ":" .. rise .. ":" .. direction.key] = {
								template = stair_id, param2 = param2,
							}
						end
					end
				end
			end
		end
	end
	for first_length = 1, MAX_LINK - 1 do
		for second_length = 1, MAX_LINK - first_length do
			local length = first_length + second_length
			for rise = -math.min(MAX_LINK_RISE, length), math.min(MAX_LINK_RISE, length) do
				for _, second_sign in ipairs({-1, 1}) do
					local id = "house_road_bend_" .. first_length .. "_" ..
						second_length .. "_" .. tostring(rise) .. "_" ..
						tostring(second_sign)
					if api.register_build_template(id,
							build_bend_template(first_length, second_length, rise, second_sign)) then
						bend_templates[first_length .. ":" .. second_length .. ":" ..
							rise .. ":" .. second_sign] = id
					end
				end
			end
		end
	end
end

local function link_site_clear(village, link, actor)
	if link.template_definition then
		api.register_build_template(link.template, link.template_definition)
	end
	return api.check_build_site(village, link.template, link.origin, actor,
		link.rotation)
end

local function find_road_link(village, entrance, actor)
	if type(village) ~= "table" or type(village.meeting) ~= "table" then
		return nil, "invalid village"
	end
	if type(core.native_mob_has_ground_path) ~= "function" then
		return nil, "ground path query is unavailable"
	end
	entrance = api._position(entrance)
	if not entrance or type(actor) ~= "string" or actor == "" or
			not api.inside_village(village, entrance) or core.is_protected(entrance, actor) then
		return nil, "road destination is outside the village or protected"
	end
	local roads, err = road_candidates(village, actor)
	if not roads then return nil, err end
	local choices, site_error = {}, nil
	for _, road in ipairs(roads) do
		local dx, dz = entrance.x - road.x, entrance.z - road.z
		local distance = math.abs(dx) + math.abs(dz)
		local rise = entrance.y - road.y
		if distance >= 1 and distance <= MAX_LINK and
				math.abs(rise) <= MAX_LINK_RISE and math.abs(rise) <= distance then
			if dx == 0 or dz == 0 then
				choices[#choices + 1] = {road = road, dx = dx, dz = dz,
					distance = distance, rise = rise}
			else
				choices[#choices + 1] = {road = road, dx = dx, dz = dz,
					distance = distance, rise = rise,
					first_axis = "x"}
				choices[#choices + 1] = {road = road, dx = dx, dz = dz,
					distance = distance, rise = rise,
					first_axis = "z"}
			end
		end
	end
	table.sort(choices, function(a, b)
		if a.distance ~= b.distance then return a.distance < b.distance end
		if math.abs(a.rise) ~= math.abs(b.rise) then
			return math.abs(a.rise) < math.abs(b.rise)
		end
		if a.road.x ~= b.road.x then return a.road.x < b.road.x end
		if a.road.z ~= b.road.z then return a.road.z < b.road.z end
		return (a.first_axis or "") < (b.first_axis or "")
	end)
	local checked = 0
	for _, choice in ipairs(choices) do
		checked = checked + 1
		if checked > 32 then break end
		local sx = choice.dx == 0 and 0 or (choice.dx > 0 and 1 or -1)
		local sz = choice.dz == 0 and 0 or (choice.dz > 0 and 1 or -1)
		local direction_key = sx == 1 and "east" or sx == -1 and "west" or
			sz == 1 and "south" or "north"
		local first_x, first_z = sx, sz
		local second_x, second_z = 0, 0
		local first_length, second_length = choice.distance, 0
		if choice.first_axis == "x" then
			first_x, first_z = sx, 0
			second_x, second_z = 0, sz
			first_length, second_length = math.abs(choice.dx), math.abs(choice.dz)
		elseif choice.first_axis == "z" then
			first_x, first_z = 0, sz
			second_x, second_z = sx, 0
			first_length, second_length = math.abs(choice.dz), math.abs(choice.dx)
		end
		local cells, clear = {}, true
		local first_direction_cross = first_x * second_z - first_z * second_x
		local canonical_second_sign = first_direction_cross >= 0 and 1 or -1
		local rotation = first_x == 1 and 0 or first_x == -1 and 180 or
			first_z == 1 and 90 or 270
		for i = 1, choice.distance do
			local offset_x, offset_z
			if second_length == 0 then
				offset_x, offset_z = sx * i, sz * i
			elseif i <= first_length then
				offset_x, offset_z = first_x * i, first_z * i
			else
				offset_x = first_x * first_length + second_x * (i - first_length)
				offset_z = first_z * first_length + second_z * (i - first_length)
			end
			local work = {x = choice.road.x + offset_x,
				y = choice.road.y - 1 + rise_at_step(i, choice.distance, choice.rise),
				z = choice.road.z + offset_z}
			cells[#cells + 1] = work
			if not path_cell_clear(village, work, actor) then clear = false; break end
		end
		if clear then
			local template, stair
			if second_length == 0 then
				template = link_templates[choice.distance .. ":" .. choice.rise]
				stair = stair_templates[choice.distance .. ":" .. choice.rise .. ":" .. direction_key]
			else
				template = bend_templates[first_length .. ":" .. second_length .. ":" ..
					choice.rise .. ":" .. canonical_second_sign]
			end
			local minp, maxp = {x = cells[1].x, y = cells[1].y, z = cells[1].z},
				{x = cells[1].x, y = cells[1].y, z = cells[1].z}
			for _, cell in ipairs(cells) do
				minp.x, maxp.x = math.min(minp.x, cell.x), math.max(maxp.x, cell.x)
				minp.y, maxp.y = math.min(minp.y, cell.y), math.max(maxp.y, cell.y)
				minp.z, maxp.z = math.min(minp.z, cell.z), math.max(maxp.z, cell.z)
			end
			-- Road areas are surveyed at standing height, while maintenance
			-- also needs the road surface itself inside the registered bounds.
			maxp.y = maxp.y + 1
			local link = {
				template = template, stair_template = stair and stair.template,
				stair_param2 = stair and stair.param2,
				origin = cells[1], rotation = rotation, cells = cells,
				entrance = entrance, source_road = choice.road,
				area = {id = "house_road_" .. tostring(village.next_project or 1),
					kind = "road", actor = actor, min = minp, max = maxp},
			}
			local site_clear, reason = link_site_clear(village, link, actor)
			if site_clear then return link end
			site_error = site_error or reason
		end
	end
	-- Search a bounded family of two-turn detours after all shorter straight
	-- and one-turn corridors have failed. Canonical routes start east, turn
	-- north/south, then turn east/west; rotation covers all start directions.
	local detour_roads = {}
	for _, road in ipairs(roads) do detour_roads[#detour_roads + 1] = road end
	table.sort(detour_roads, function(a, b)
		local da = math.abs(entrance.x - a.x) + math.abs(entrance.z - a.z)
		local db = math.abs(entrance.x - b.x) + math.abs(entrance.z - b.z)
		if da ~= db then return da < db end
		if a.x ~= b.x then return a.x < b.x end
		if a.y ~= b.y then return a.y < b.y end
		return a.z < b.z
	end)
	local examined, search_steps = 0, 0
	for _, road in ipairs(detour_roads) do
		local rise = entrance.y - road.y
		if math.abs(rise) <= MAX_LINK_RISE and examined < 64 and search_steps < 4096 then
			local world_dx, world_dz = entrance.x - road.x, entrance.z - road.z
			for _, rotation in ipairs({0, 90, 180, 270}) do
				local dx, dz
				if rotation == 0 then dx, dz = world_dx, world_dz
				elseif rotation == 90 then dx, dz = world_dz, -world_dx
				elseif rotation == 180 then dx, dz = -world_dx, -world_dz
				else dx, dz = -world_dz, world_dx end
				local minimum = math.abs(dx) + math.abs(dz) + 2
				for length = minimum, MAX_LINK do
					if math.abs(rise) <= length and examined < 64 and search_steps < 4096 then
						for first_length = 1, length - 2 do
							if search_steps >= 4096 then break end
							for second_length = 1, length - first_length - 1 do
								if search_steps >= 4096 then break end
								local third_length = length - first_length - second_length
								for _, second_sign in ipairs({-1, 1}) do
									if search_steps >= 4096 then break end
									for _, third_sign in ipairs({-1, 1}) do
										if search_steps >= 4096 then break end
										search_steps = search_steps + 1
										if examined < 64 and
												first_length + third_sign * third_length == dx and
												second_sign * second_length == dz then
											examined = examined + 1
											local link = make_two_turn_link(village, road, entrance,
													actor, rotation, first_length, second_length,
													third_length, rise, second_sign, third_sign)
											if link then
												local site_clear, reason = link_site_clear(village, link, actor)
												if site_clear then return link end
												site_error = site_error or reason
											end
										end
									end
								end
							end
						end
					end
				end
			end
		end
	end
	-- A three-turn switchback can return to the same horizontal axis after
	-- gaining elevation. This bounded family is considered after shorter routes.
	local switchback_examined, switchback_search_steps = 0, 0
	for _, road in ipairs(detour_roads) do
		local rise = entrance.y - road.y
		if math.abs(rise) <= MAX_LINK_RISE and switchback_examined < 32 and
				switchback_search_steps < 8192 then
			local world_dx, world_dz = entrance.x - road.x, entrance.z - road.z
			for _, rotation in ipairs({0, 90, 180, 270}) do
				local dx, dz
				if rotation == 0 then dx, dz = world_dx, world_dz
				elseif rotation == 90 then dx, dz = world_dz, -world_dx
				elseif rotation == 180 then dx, dz = -world_dx, -world_dz
				else dx, dz = -world_dz, world_dx end
				local minimum = math.abs(dx) + math.abs(dz) + 2
				for length = minimum, MAX_LINK do
					if math.abs(rise) <= length and switchback_examined < 32 and
							switchback_search_steps < 8192 then
						for first_length = 1, length - 3 do
							if switchback_search_steps >= 8192 then break end
							for second_length = 1, length - first_length - 2 do
								if switchback_search_steps >= 8192 then break end
								for third_length = 1,
										length - first_length - second_length - 1 do
									if switchback_search_steps >= 8192 then break end
									local fourth_length = length - first_length - second_length - third_length
									for _, second_sign in ipairs({-1, 1}) do
										if switchback_search_steps >= 8192 then break end
										for _, third_sign in ipairs({-1, 1}) do
											if switchback_search_steps >= 8192 then break end
											switchback_search_steps = switchback_search_steps + 1
											if switchback_examined < 32 and
												first_length + third_sign * third_length == dx and
												second_sign * (second_length - fourth_length) == dz then
												switchback_examined = switchback_examined + 1
												local link = make_switchback_link(village, road, entrance,
													actor, rotation, first_length, second_length,
													third_length, fourth_length, rise,
													second_sign, third_sign)
												if link then
													local site_clear, reason = link_site_clear(village, link, actor)
													if site_clear then return link end
														site_error = site_error or reason
													end
											end
										end
									end
								end
							end
						end
					end
				end
			end
		end
	end
	return nil, site_error or
		"no clear straight, one-turn, two-turn, or bounded switchback corridor within road-link limits"
end

api.find_service_road_link = find_road_link

dofile(core.get_modpath("freeminer_villagers") ..
	"/fm_village_roads_house.lua")(api, {
	same_area = same_area,
	request_road_stock = request_road_stock,
	release_pending_house_plot = release_pending_house_plot,
	find_road_link = find_road_link,
	ROAD_ITEM = ROAD_ITEM,
	STAIR_ITEM = STAIR_ITEM,
})
