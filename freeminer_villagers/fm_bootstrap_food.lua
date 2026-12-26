-- Food infrastructure for settlements that start with only a stockpile.
local api = freeminer_villagers
local function village_view(id, fields)
	if type(core) == "table" and
			type(core.native_village_store_fields) == "function" then
		local view = core.native_village_store_fields(id, fields)
		if view then return view end
	end
	return api._load(id)
end
local function food_village(id)
	return village_view(id, {
		"alarm", "bootstrap_field_anchor", "bootstrap_field_clearance",
		"bootstrap_field_cursor", "boundary", "id", "jobs", "meeting",
		"projects", "resource_areas", "sector_approach_bounds", "sectors",
		"setup_actor", "stockpile"})
end
local FIELD_CLEAR_AREA = "bootstrap_field_clear"
local offsets = {}
local field_water_cursors = {}
for radius = 1, 16 do
	for x = -radius, radius do
		for z = -radius, radius do
			if math.max(math.abs(x), math.abs(z)) == radius then
				offsets[#offsets + 1] = {x=x, z=z}
			end
		end
	end
end

if core.register_on_mods_loaded then core.register_on_mods_loaded(function()
	if core.registered_nodes["default:furnace"] and core.registered_items["default:furnace"] then
		api.register_build_template("bootstrap_furnace", {version=1, title="Village furnace", steps={
			{pos={x=0,y=0,z=0}, support={x=0,y=-1,z=0}, item="default:furnace",
				node={name="default:furnace",param2=0}},
		}})
	end
	if core.registered_items["default:stone"] and core.registered_items["default:water_source"] then
		api.register_build_template("bootstrap_cistern", {version=1, title="Small irrigation cistern", steps={
			{pos={x=-1,y=0,z=0},support={x=-1,y=-1,z=0},item="default:stone",node={name="default:stone"}},
			{pos={x=1,y=0,z=0},support={x=1,y=-1,z=0},item="default:stone",node={name="default:stone"}},
			{pos={x=0,y=0,z=-1},support={x=0,y=-1,z=-1},item="default:stone",node={name="default:stone"}},
			-- Fill the center before closing the final side. Otherwise all four
			-- walls enclose the work cell and the villager's only standing places
			-- are on top of a wall, which native ground pathing cannot reach.
			{pos={x=0,y=0,z=0},support={x=0,y=-1,z=0},item="default:water_source",node={name="default:water_source"}},
			{pos={x=0,y=0,z=1},support={x=0,y=-1,z=1},item="default:stone",node={name="default:stone"}},
		}})
	end
end) end

local function plan_furnace(village)
	local actor = village.setup_actor
	if village.furnace then return end
	for _, project in pairs(village.projects or {}) do
		if project.template == "bootstrap_furnace" then
			if project.complete then api.set_default_furnace(village.id, project.origin, actor) end
			return
		end
	end
	if not api.get_template_materials("bootstrap_furnace") then return end
	local sites = {{3,0},{-3,0},{0,3},{0,-3},{3,3},{-3,3},{3,-3},{-3,-3}}
	for _, offset in ipairs(sites) do
		local pos = {x=village.meeting.x+offset[1], y=village.meeting.y,
			z=village.meeting.z+offset[2]}
		api.add_build_project(village.id, "bootstrap_furnace", pos, actor, 0)
		local projects = core.native_village_store_field(village.id, "projects")
		for _, project in pairs(projects or {}) do
			if not project.complete then return end
		end
	end
end

local function field_has_irrigation(village)
	if type(api.default_wheat_irrigation_near) ~= "function" then return nil end
	for _, area in ipairs(village.resource_areas or {}) do
		if area.kind == "field" then
			local cursor = field_water_cursors[village.id .. ":" .. area.id] or 0
			local survey = api.survey_resource_area(village.id, area.id,
				{"group:soil"}, cursor, 64)
			if not survey then
				field_water_cursors[village.id .. ":" .. area.id] = 0
				return nil
			end
			for _, match in ipairs(survey.matches) do
				if api.default_wheat_irrigation_near(match.pos) then
					field_water_cursors[village.id .. ":" .. area.id] = 0
					return true
				end
			end
			if survey.next_cursor then
				field_water_cursors[village.id .. ":" .. area.id] = survey.next_cursor
				return nil
			end
			field_water_cursors[village.id .. ":" .. area.id] = 0
		end
	end
	return false
end

local function plan_cistern(village)
	local fields = {}
	for _, area in ipairs(village.resource_areas or {}) do
		if area.kind == "field" then fields[#fields + 1] = area end
	end
	local field_irrigated = #fields > 0 and field_has_irrigation(village)
	if #fields > 0 and field_irrigated == true then
		return nil, "registered field has irrigated soil"
	elseif #fields > 0 and field_irrigated == nil then
		return nil, "field irrigation survey is still running"
	end
	for _, project in pairs(village.projects or {}) do
		if project.template == "bootstrap_cistern" and not project.complete then
			return nil, "cistern construction is already queued"
		end
		if #fields == 0 and project.template == "bootstrap_cistern" and project.complete then
			return nil, "cistern is complete; field search can continue"
		end
	end
	if not api.get_template_materials("bootstrap_cistern") then
		return nil, "cistern template is unavailable"
	end
	local candidates = {}
	local last_error
	for _, area in ipairs(fields) do
		local cx = math.floor((area.min.x + area.max.x) / 2)
		local cz = math.floor((area.min.z + area.max.z) / 2)
		local y = area.min.y + 1
		for _, pos in ipairs({
			{x=area.min.x-2,y=y,z=cz}, {x=area.max.x+2,y=y,z=cz},
			{x=cx,y=y,z=area.min.z-2}, {x=cx,y=y,z=area.max.z+2},
		}) do
			candidates[#candidates + 1] = pos
		end
	end
	if #fields == 0 then
		-- Keep irrigation infrastructure clear of the starter furnace and
		-- its work positions. The closer offsets let an idle builder stand in
		-- the cistern's first placement cell and permanently block the project.
		for _, offset in ipairs({{8,0},{-8,0},{0,8},{0,-8},{8,8},{-8,8},{8,-8},{-8,-8}}) do
			candidates[#candidates + 1] = {x=village.meeting.x+offset[1],
				y=village.meeting.y,z=village.meeting.z+offset[2]}
		end
	end
	for _, pos in ipairs(candidates) do
		local already_tried = false
		for _, project in pairs(village.projects or {}) do
			if project.template == "bootstrap_cistern" and project.origin and
					project.origin.x == pos.x and project.origin.y == pos.y and
					project.origin.z == pos.z then
				already_tried = true
				break
			end
		end
		if not already_tried then
			local job_id, add_error = api.add_build_project(village.id, "bootstrap_cistern", pos,
				village.setup_actor, 0)
			if job_id then return job_id end
			last_error = add_error
			local projects = core.native_village_store_field(village.id, "projects")
			local matching_project
			for _, project in pairs(projects or {}) do
				if not project.complete then
					local same_stale_site = project.template == "bootstrap_cistern" and project.origin and
						project.origin.x == pos.x and project.origin.y == pos.y and
						project.origin.z == pos.z and not project.next_step and
						not project.repair_scan
					if same_stale_site then
						matching_project = project
					else
						return nil, "project " .. tostring(project.id) .. " is already under construction"
					end
				end
			end
			if matching_project and add_error ~= "construction site changed or protected" then
				return nil, "project " .. tostring(matching_project.id) .. " is already under construction"
			end
			if updated and api.start_bootstrap_clearance and api.get_template_bounds then
				local bounds = api.get_template_bounds("bootstrap_cistern", 0)
				if bounds and api.start_bootstrap_clearance(village.id, pos,
						"bootstrap_cistern", bounds) then
					return nil, "cistern site clearance queued"
				end
			end
		end
	end
	local reason = #fields > 0 and "no clear cistern site beside the field" or
		"no clear cistern site near the village"
	if last_error then reason = reason .. ": " .. tostring(last_error) end
	return nil, reason
end

local function plan_field(village)
	local areas = village.resource_areas or {}
	local clear_plan = village.bootstrap_field_clearance
	if clear_plan then
		for _, job in ipairs(village.jobs or {}) do
			if job.area_id == FIELD_CLEAR_AREA then return end
		end
		local pos = clear_plan.soil
		local soil = pos and api.is_safe_node_position(pos) and core.get_node_or_nil(pos)
		local above = pos and {x=pos.x,y=pos.y+1,z=pos.z}
		local cover = above and api.is_safe_node_position(above) and core.get_node_or_nil(above)
		local area = api.area_for(village, FIELD_CLEAR_AREA)
		if soil and cover and cover.name == "air" and
				api.inside_village(village, pos) and core.get_item_group(soil.name, "soil") == 1 and
				not core.is_protected(pos, village.setup_actor) and
				not core.is_protected(pos, "") and
				api.default_wheat_irrigation_near(pos) then
			local next_areas = {}
			for _, entry in ipairs(areas) do
				if entry.id ~= FIELD_CLEAR_AREA and entry.id ~= "bootstrap_field" then
					next_areas[#next_areas + 1] = entry
				end
			end
			local minp = {x=pos.x-2,y=pos.y,z=pos.z-2}
			local maxp = {x=pos.x+2,y=pos.y,z=pos.z+2}
			next_areas[#next_areas + 1] = {id="bootstrap_field",kind="field",
				actor=village.setup_actor,min=minp,max=maxp}
			if api.set_resource_areas(village.id, next_areas) then
				core.native_village_store_set_village_fields(village.id,
					{bootstrap_field_clearance=false})
			end
		elseif soil and cover and cover.name == clear_plan.cover and api.is_bootstrap_clearable and
				api.is_bootstrap_clearable(cover) then
			if not area then
				local restored = {}
				for _, entry in ipairs(areas) do restored[#restored + 1] = entry end
				restored[#restored + 1] = {id=FIELD_CLEAR_AREA,kind="field_clearance",
					actor=village.setup_actor,min=api._copy(above),max=api._copy(above)}
				if not api.set_resource_areas(village.id, restored) then return end
				village.resource_areas = restored
			end
			local standing = api.find_standing(above, village.setup_actor)
			local site = standing and api.inspect_resource_site(village.id, FIELD_CLEAR_AREA,
				above, standing)
			if not site or site.name ~= clear_plan.cover or site.actor ~= village.setup_actor then return end
			core.native_village_store_append_job(village.id, {kind="gather",role="builder",priority=50,
				target=api._copy(standing),work_pos=api._copy(above),area_id=FIELD_CLEAR_AREA,
				expected={name=site.name,param2=site.param2},actor=village.setup_actor,
				reach=1.6,planned=true,drop_name=site.name,managed_adapter="field_flora"})
		end
		return
	end
	for _, area in ipairs(areas) do if area.kind == "field" then return end end
	if #areas >= (api.MAX_RESOURCE_AREAS or 32) or not api.default_wheat_irrigation_near then return end
	local cursor = village.bootstrap_field_cursor or 0
	local anchor = village.meeting
	for _, project in pairs(village.projects or {}) do
		if project.template == "bootstrap_cistern" and project.complete and project.origin then
			anchor = project.origin
			if village.bootstrap_field_anchor ~= project.id then
				cursor = 0
				village.bootstrap_field_cursor = 0
				village.bootstrap_field_anchor = project.id
				core.native_village_store_set_village_fields(village.id,
					{bootstrap_field_cursor=0, bootstrap_field_anchor=project.id})
			end
			break
		end
	end
	local total = #offsets * 5
	for _ = 1, 32 do
		local index = cursor % total
		local offset = offsets[math.floor(index / 5) + 1]
		local pos = {x=anchor.x+offset.x, y=anchor.y-1+(index % 5)-2,
			z=anchor.z+offset.z}
		cursor = (cursor + 1) % total
		local above = {x=pos.x,y=pos.y+1,z=pos.z}
		local node = api.is_safe_node_position(pos) and core.get_node_or_nil(pos)
		local air = api.is_safe_node_position(above) and core.get_node_or_nil(above)
		local free = true
		-- The soil adapter rechecks each cell, so a wider bounded area can
		-- include the cistern walls while exposing more irrigated soil.
		local minp = {x=pos.x-2,y=pos.y,z=pos.z-2}
		local maxp = {x=pos.x+2,y=pos.y,z=pos.z+2}
		if not api.is_safe_node_position(minp) or not api.is_safe_node_position(maxp) or
				(village.stockpile.x >= minp.x and village.stockpile.x <= maxp.x and
				village.stockpile.z >= minp.z and village.stockpile.z <= maxp.z) then free = false end
		for _, area in ipairs(areas) do
			if area.max.x >= minp.x and area.min.x <= maxp.x and area.max.z >= minp.z and
					area.min.z <= maxp.z and area.max.y >= pos.y and area.min.y <= pos.y+1 and
					-- A quarry survey can cover the starter's only irrigated dirt.
					-- Its gather planner filters for stone, so do not forbid farming
					-- that soil merely because both authorized regions overlap.
					not (area.kind == "stone" and node and
						core.get_item_group(node.name,"soil") == 1) then
				free = false; break
			end
		end
		for _, project in pairs(village.projects or {}) do
			local bounds = project.origin and api.get_template_bounds(project.template, project.rotation or 0, project.template_definition)
			-- A field may include the cistern's stone cells; the farming
			-- adapter only tills suitable soil and never touches those walls.
			if project.template ~= "bootstrap_cistern" and bounds and project.origin.x+bounds.max_x >= minp.x and
					project.origin.x+bounds.min_x <= maxp.x and project.origin.z+bounds.max_z >= minp.z and
					project.origin.z+bounds.min_z <= maxp.z and project.origin.y+bounds.max_y >= pos.y and
					project.origin.y+bounds.min_y <= pos.y+1 then free = false; break end
		end
		-- Natural turf is a solid dirt node, not buildable-to flora. Treat any
		-- safe, diggable node above suitable soil as clearance work so ordinary
		-- grass-covered ground does not leave bootstrap farming permanently idle.
		local clearable_cover = air and air.name ~= "air" and
			api.is_bootstrap_clearable and api.is_bootstrap_clearable(air)
		if free and node and air and (air.name == "air" or clearable_cover) and
				core.get_item_group(node.name, "soil") == 1 and
				api.inside_village(village, pos) and not core.is_protected(pos, "") and
				not core.is_protected(pos, village.setup_actor) and
				not core.is_protected(above, "") and not core.is_protected(above, village.setup_actor) and
				api.default_wheat_irrigation_near(pos) then
			if clearable_cover then
				local standing = api.find_standing(above, village.setup_actor)
				if not standing then break end
				local area = {id=FIELD_CLEAR_AREA,kind="field_clearance",actor=village.setup_actor,
					min=api._copy(above),max=api._copy(above)}
				local reserved = {}
				for _, entry in ipairs(areas) do reserved[#reserved + 1] = entry end
				reserved[#reserved + 1] = area
				if not api.set_resource_areas(village.id, reserved) then return end
				local clearance={soil=api._copy(pos),cover=air.name,
					area_id=FIELD_CLEAR_AREA}
				if type(core.native_village_store_set_village_fields) ~= "function" or
						not core.native_village_store_set_village_fields(village.id,
							{bootstrap_field_clearance=clearance}) then
					local rollback = {}
					for _, entry in ipairs(reserved) do
						if entry.id ~= FIELD_CLEAR_AREA then rollback[#rollback + 1] = entry end
					end
					api.set_resource_areas(village.id, rollback)
					return
				end
				local site = api.inspect_resource_site(village.id, FIELD_CLEAR_AREA, above, standing)
				if not site or site.name ~= air.name or site.actor ~= village.setup_actor then return end
				core.native_village_store_append_job(village.id, {kind="gather",role="builder",priority=50,
					target=api._copy(standing),work_pos=api._copy(above),area_id=FIELD_CLEAR_AREA,
					expected={name=site.name,param2=site.param2},actor=village.setup_actor,
					reach=1.6,planned=true,drop_name=site.name,managed_adapter="field_flora"})
				return
			end
			areas[#areas + 1] = {id="bootstrap_field",kind="field",actor=village.setup_actor,
				min=minp, max=maxp}
			api.set_resource_areas(village.id, areas)
			return
		end
	end
	village.bootstrap_field_cursor = cursor
	core.native_village_store_set_village_fields(village.id,
		{bootstrap_field_cursor=cursor})
end

function api.plan_bootstrap_food(id)
	local village = food_village(id)
	if not village or village.alarm or
			type(village.setup_actor) ~= "string" then return end
	plan_field(village)
	village = food_village(id)
	plan_furnace(village)
	village = food_village(id)
	return plan_cistern(village)
end
