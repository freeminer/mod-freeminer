-- Site footprint, support, clearance, and overlap validation for build projects.
return function(api, templates, template_bounds, rotated, project_template,
		safe_build_support)
	local function template_site_clear(village, template, origin, actor, rotation)
		local bounds, planned = template_bounds(template, rotation)
		local terrain_columns = {}
		for _, step in ipairs(template.steps) do
			local offset = rotated(step.pos, rotation)
			local key = offset.x .. ":" .. offset.z
			terrain_columns[key] = math.max(terrain_columns[key] or offset.y, offset.y)
		end
		local volume = (bounds.max_x - bounds.min_x + 1) *
			(bounds.max_y - bounds.min_y + 1) * (bounds.max_z - bounds.min_z + 1)
		if volume > 4096 then return false, "construction footprint exceeds the inspection budget" end
		local world = {
			min={x=origin.x+bounds.min_x,y=origin.y+bounds.min_y,z=origin.z+bounds.min_z},
			max={x=origin.x+bounds.max_x,y=origin.y+bounds.max_y,z=origin.z+bounds.max_z},
		}
		local function key(x, y, z)
			return x .. ":" .. y .. ":" .. z
		end
		for x = bounds.min_x, bounds.max_x do
			for y = bounds.min_y, bounds.max_y do
				for z = bounds.min_z, bounds.max_z do
					local p = {x=origin.x+x,y=origin.y+y,z=origin.z+z}
					local step_index = planned[key(x, y, z)]
					if not template.sparse_footprint or step_index then
						if not api.is_safe_node_position(p) or not api.inside_village(village, p) or
							core.is_protected(p, actor) or core.is_protected(p, "") then
							return false, "construction footprint is out of bounds or protected"
						end
						local node = core.get_node_or_nil(p)
						local def = node and core.registered_nodes[node.name]
						if not node or node.name == "ignore" or not def or
								(def.damage_per_second or 0) > 0 or
								(def.liquidtype and def.liquidtype ~= "none") then
							return false, "construction footprint is unloaded or unsafe"
						end
						if step_index then
							local step = template.steps[step_index]
							local expected = step.expected or {name="air",param2=0}
							if node.name ~= expected.name or (node.param2 or 0) ~= (expected.param2 or 0) then
								return false, "construction cell changed at " ..
									p.x .. "," .. p.y .. "," .. p.z .. " from " ..
									node.name .. " to " .. expected.name
							end
						elseif not template.sparse_footprint then
							local column_top = terrain_columns[x .. ":" .. z]
							local natural_support = column_top and y < column_top and
								template.terrain_below_nodes[node.name]
							local natural_clearance = column_top and y > column_top and
								template.terrain_above_nodes[node.name]
							if not def.buildable_to and not natural_support and not natural_clearance then
								return false, "construction clearance is occupied at " ..
									p.x .. "," .. p.y .. "," .. p.z .. " by " .. node.name
							end
						end
					end
				end
			end
		end
		for index, step in ipairs(template.steps) do
			if step.pos.y == bounds.min_y then
				local floor_offset = rotated(step.foundation or
					{x=step.pos.x, y=step.pos.y-1, z=step.pos.z}, rotation)
				local ground = {x=origin.x+floor_offset.x,y=origin.y+floor_offset.y,
					z=origin.z+floor_offset.z}
				local ground_key = key(floor_offset.x, floor_offset.y, floor_offset.z)
				local foundation_step = planned[ground_key]
				if not api.is_safe_node_position(ground) or
						(not foundation_step and (not api.inside_village(village, ground) or
							core.is_protected(ground, actor) or core.is_protected(ground, ""))) then
					return false, "construction foundation is out of bounds or protected"
				end
				if foundation_step then
					local foundation = template.steps[foundation_step]
					local foundation_def = foundation and core.registered_nodes[foundation.node.name]
					if foundation_step >= index or not foundation_def or not foundation_def.walkable or
							(foundation_def.damage_per_second or 0) > 0 or
							(foundation_def.liquidtype and foundation_def.liquidtype ~= "none") then
						return false, "construction foundation is missing or unsafe"
					end
				else
					local ground_node = core.get_node_or_nil(ground)
					local ground_def = ground_node and core.registered_nodes[ground_node.name]
					if not safe_build_support(ground_node,ground_def,ground) then
						return false, "construction foundation is missing or unsafe"
					end
				end
			end
			local support_offset = rotated(step.support, rotation)
			local support = {x=origin.x+support_offset.x,y=origin.y+support_offset.y,
				z=origin.z+support_offset.z}
			if not api.is_safe_node_position(support) or not api.inside_village(village, support) or
					core.is_protected(support, actor) or core.is_protected(support, "") then
				return false, "construction support is out of bounds or protected"
			end
			local support_node = core.get_node_or_nil(support)
			local support_def = support_node and core.registered_nodes[support_node.name]
			local prior_step = planned[key(support_offset.x, support_offset.y, support_offset.z)]
			if not support_node or support_node.name == "ignore" or not support_def or
					(prior_step and prior_step >= index) or
					(not prior_step and not safe_build_support(support_node,support_def,support)) then
				return false, "construction support is missing or unsafe"
			end
			local work_offset = rotated(step.pos, rotation)
			local work = {x=origin.x+work_offset.x,y=origin.y+work_offset.y,
				z=origin.z+work_offset.z}
			if index == 1 and not api.find_standing(work, actor, step.max_down) then
				return false, "construction step has no safe approach"
			end
		end
		local center = {x=(world.min.x+world.max.x)/2,y=(world.min.y+world.max.y)/2,
			z=(world.min.z+world.max.z)/2}
		local radius = math.sqrt((world.max.x-world.min.x)^2 +
			(world.max.y-world.min.y)^2 + (world.max.z-world.min.z)^2) / 2 + 1
		for _, object in ipairs(core.get_objects_inside_radius(center, radius)) do
			local pos = object:get_pos()
			if pos and pos.x >= world.min.x and pos.x <= world.max.x+1 and
					pos.y >= world.min.y and pos.y <= world.max.y+1 and
					pos.z >= world.min.z and pos.z <= world.max.z+1 then
				return false, "construction footprint is occupied by an object"
			end
		end
		for _, project in pairs(village.projects or {}) do
			if not project.complete and project.origin then
				local other = project_template(project)
				if other then
					local other_bounds = template_bounds(other, project.rotation or 0)
					local other_min = {x=project.origin.x+other_bounds.min_x,
						y=project.origin.y+other_bounds.min_y,z=project.origin.z+other_bounds.min_z}
					local other_max = {x=project.origin.x+other_bounds.max_x,
						y=project.origin.y+other_bounds.max_y,z=project.origin.z+other_bounds.max_z}
					if world.min.x <= other_max.x and world.max.x >= other_min.x and
							world.min.y <= other_max.y and world.max.y >= other_min.y and
							world.min.z <= other_max.z and world.max.z >= other_min.z then
						return false, "construction footprint overlaps another active project"
					end
				end
			end
		end
		return true
	end

	function api.check_build_site(village, template_id, origin, actor, rotation)
		local template = type(village) == "table" and templates[template_id]
		origin, rotation = api._position(origin), rotation or 0
		if not template or not origin or type(actor) ~= "string" or
				type(rotation) ~= "number" or rotation % 90 ~= 0 or
				rotation < 0 or rotation > 270 then
			return false, "invalid construction site"
		end
		return template_site_clear(village, template, origin, actor, rotation)
	end
end
