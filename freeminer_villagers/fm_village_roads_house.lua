-- House access road project lifecycle, separated from route discovery.
return function(api, helpers)
local same_area = helpers.same_area
local request_road_stock = helpers.request_road_stock
local release_pending_house_plot = helpers.release_pending_house_plot
local find_road_link = helpers.find_road_link
local ROAD_ITEM = helpers.ROAD_ITEM
local STAIR_ITEM = helpers.STAIR_ITEM
local COBBLE_ITEM = "default:cobble"

function api.find_house_road_link(village, house_origin, actor, rotation)
	if not api._position(house_origin) then return nil, "invalid house link" end
	local entrance = api.house_entrance_position and
		api.house_entrance_position(house_origin,rotation or 0) or
		{x=house_origin.x-1,y=house_origin.y+1,z=house_origin.z+1}
	return find_road_link(village, entrance, actor)
end

function api.start_house_road_link(village_id, house_template, house_origin, actor,
		sector_id, house_rotation)
	local village = api._load(village_id)
	local pending = village and village.pending_house_plot
	local replace_clearance = pending and pending.clearance_ready and
		pending.template == house_template and pending.actor == actor and
		api.near(pending.origin, house_origin, 0.01) and
		(pending.rotation or 0) == (house_rotation or 0)
	if not village or pending and not replace_clearance then
		return nil, "house road link already pending"
	end
	if type(actor) ~= "string" or actor == "" or village.setup_actor ~= actor then
		return nil, "only the village setup actor can expand housing"
	end
	local sector, matched_sector_id
	if sector_id then
		matched_sector_id,sector = api.sector_for_origin(village, house_origin, sector_id)
	end
	if sector_id and (not sector or matched_sector_id ~= sector_id) then
		return nil,"house origin does not match the authorized sector"
	end
	local link, err = api.find_house_road_link(village, house_origin, actor, house_rotation)
	if not link then return nil, err end
	if not link.template then return nil, "road link template unavailable" end
	if #(village.resource_areas or {}) >= (api.MAX_RESOURCE_AREAS or 32) then return nil, "resource area limit reached" end
	local stacks = api.get_stockpile(village_id, actor)
	local stock = {[ROAD_ITEM] = 0, [STAIR_ITEM] = 0, [COBBLE_ITEM] = 0}
	for _, value in ipairs(stacks or {}) do
		local stack = ItemStack(value)
		local name = stack:get_name()
		if stock[name] ~= nil then stock[name] = stock[name] + stack:get_count() end
	end
	local template, item, road_rotation, road_param2 = link.template, ROAD_ITEM, link.rotation, 0
	local template_definition = link.template_definition
	if link.stair_template and stock[STAIR_ITEM] >= #link.cells then
		template, item, road_rotation, road_param2 = link.stair_template, STAIR_ITEM, 0,
			link.stair_param2
	elseif stock[ROAD_ITEM] < #link.cells and api.create_flexible_road_template then
		local template_error, road_item
		template, template_definition, road_item, template_error =
			api.create_flexible_road_template(link, stock)
		if template then
			item, road_rotation, road_param2 = road_item, 0, 0
		else
			if template_error and not template_error:find("insufficient", 1, true) then
				return nil, template_error
			end
			request_road_stock(village, link.stair_template and STAIR_ITEM or ROAD_ITEM,
				#link.cells)
			request_road_stock(village, COBBLE_ITEM, #link.cells)
			return nil, "insufficient gravel or matching stairs for road link"
		end
	elseif stock[ROAD_ITEM] < #link.cells then
		request_road_stock(village, link.stair_template and STAIR_ITEM or ROAD_ITEM,
			#link.cells)
		request_road_stock(village, COBBLE_ITEM, #link.cells)
		return nil, "insufficient gravel or matching stairs for road link"
	end
	local project_id = tostring(village.next_project or 1)
	local road_surfaces
	if type(template) == "string" and template:match("^road_flexible_") and template_definition then
		road_surfaces = {}
		for index, cell in ipairs(link.cells) do
			local expected = template_definition.steps[index].node
			road_surfaces[cell.x..":"..cell.y..":"..cell.z] = {
				name=expected.name,param2=expected.param2 or 0}
		end
	end
	local job_id, project_error = api.add_build_project(village_id, template,
		link.origin, actor, road_rotation, function(record, created_project_id)
			local current = record.pending_house_plot
			local still_clearance = replace_clearance and current and
				current.clearance_ready and current.template == house_template and
				current.actor == actor and api.near(current.origin, house_origin, 0.01) and
				(current.rotation or 0) == (house_rotation or 0)
			if created_project_id ~= project_id or current and not still_clearance or
					replace_clearance and not still_clearance then
				return false
			end
		record.pending_house_plot = {
			template = house_template, origin = api._copy(house_origin), actor = actor,
			rotation = house_rotation or 0, project_id = created_project_id, cells = api._copy(link.cells),
			entrance = api._copy(link.entrance), source_road = api._copy(link.source_road),
			area = api._copy(link.area), road_item = item, road_param2 = road_param2,
			road_surfaces = road_surfaces,
			sector_id = sector and sector.id,
			for_existing_residents = replace_clearance and
				current.for_existing_residents or nil,
		}
		return true
	end, nil, template_definition)
	if not job_id then return nil, project_error or "road link project could not start" end
	return job_id
end

function api.advance_house_road_link(village_id)
	local village = api._load(village_id)
	local pending = village and village.pending_house_plot
	if not pending then return nil, "no pending house road link" end
	local project = village.projects and village.projects[pending.project_id]
	if not project then return nil, "house access road project is missing" end
	if not project.complete then
		local queued = false
		for _, job in ipairs(village.jobs or {}) do
			if job.kind == "build" and job.project == pending.project_id then
				queued = true
				break
			end
		end
		if not queued then
			local job_id, reason = api.queue_build(village_id, pending.project_id, pending.actor)
			if not job_id then return nil, reason or "house access road could not resume" end
		end
		return nil, "house access road is under construction"
	end
	for _, cell in ipairs(pending.cells or {}) do
		local node = api.is_safe_node_position(cell) and core.get_node_or_nil(cell)
		local expected = pending.road_surfaces and
			pending.road_surfaces[cell.x..":"..cell.y..":"..cell.z] or
			{name=pending.road_item or ROAD_ITEM,param2=pending.road_param2 or 0}
		if not node or node.name ~= expected.name or
				(node.param2 or 0) ~= (expected.param2 or 0) or
				core.is_protected(cell, pending.actor) or core.is_protected(cell, "") then
			return release_pending_house_plot(village,
					"completed road link changed; plot reservation released")
		end
	end
	if not core.native_mob_has_ground_path(pending.source_road,
			pending.entrance, 1, 2) then
		return release_pending_house_plot(village,
				"completed road link is not reachable; plot reservation released")
	end
	local areas, area_found, area_mismatch = {}, false, false
	for _, area in ipairs(village.resource_areas or {}) do
		if area.id == pending.area.id then
			area_found = true
			area_mismatch = not same_area(area, pending.area)
			areas[#areas + 1] = area_mismatch and api._copy(pending.area) or area
		else
			areas[#areas + 1] = area
		end
	end
	if not area_found then
		if #areas >= (api.MAX_RESOURCE_AREAS or 32) then return nil, "resource area limit reached" end
		areas[#areas + 1] = api._copy(pending.area)
	end
	if not area_found or area_mismatch then
		if not api.set_resource_areas(village_id, areas) then
			return nil, "completed road could not be registered for maintenance"
		end
	end
	village = api._load(village_id)
	local current = village and village.pending_house_plot
	local current_project = village and village.projects and
			village.projects[pending.project_id]
	local registered_area
	for _, area in ipairs(village and village.resource_areas or {}) do
		if area.id == pending.area.id then registered_area = area; break end
	end
	if not current or current.project_id ~= pending.project_id or
			 not current_project or not current_project.complete or
			 not same_area(registered_area, pending.area) then
		return nil, "pending house road changed before readiness commit"
	end
	local sector
	if current.sector_id then
		sector = village.sectors and village.sectors[current.sector_id]
		if not sector then return nil, "authorized housing sector disappeared" end
	end
	local readiness_changed = current.road_ready ~= true or
		current.sector_id and (sector.road_ready ~= true or
			sector.road_project_id ~= pending.project_id)
	if not readiness_changed then return true end
	current.road_ready = true
	if sector then
		sector.road_ready = true
		sector.road_project_id = pending.project_id
		sector.road_cells = api._copy(pending.cells)
		sector.road_surfaces = api._copy(pending.road_surfaces)
		sector.road_entrance = api._copy(pending.entrance)
		sector.actor = api._copy(pending.actor)
	end
	if not api._save(village) then
		return nil, "completed road readiness could not be saved"
	end
	local committed = api._load(village_id)
	local committed_pending = committed and committed.pending_house_plot
	local committed_project = committed and committed.projects and
			committed.projects[pending.project_id]
	local committed_sector = current.sector_id and committed and committed.sectors and
		committed.sectors[current.sector_id]
	local committed_area
	for _, area in ipairs(committed and committed.resource_areas or {}) do
		if area.id == pending.area.id then committed_area = area; break end
	end
	if not committed_pending or committed_pending.project_id ~= pending.project_id or
			committed_pending.road_ready ~= true or not committed_project or
			not committed_project.complete or not same_area(committed_area, pending.area) or
			current.sector_id and (not committed_sector or
				committed_sector.road_ready ~= true or
				committed_sector.road_project_id ~= pending.project_id) then
		return nil, "completed road readiness could not be verified"
	end
	return true
end
end
