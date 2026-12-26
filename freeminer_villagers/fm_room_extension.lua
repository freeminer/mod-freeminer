-- Attached room expansion for occupied starter houses. Doorway harvests and
-- their drops finish before the separately journaled construction can begin.
local api = freeminer_villagers
local copy = api._copy
local MEALS = api._meal_values

local function rotate_pos(pos, rotation)
	if rotation == 90 then return {x=-pos.z, y=pos.y, z=pos.x} end
	if rotation == 180 then return {x=-pos.x, y=pos.y, z=-pos.z} end
	if rotation == 270 then return {x=pos.z, y=pos.y, z=-pos.x} end
	return copy(pos)
end

local function world_pos(origin, pos, rotation)
	local offset = rotate_pos(pos, rotation or 0)
	return {x=origin.x+offset.x, y=origin.y+offset.y, z=origin.z+offset.z}
end

api._room_extension_plank_templates = {}

function api.register_room_extension_family(source_template, resolved_template)
	local function bind(template)
		api._room_extension_plank_templates[template] = resolved_template
		local original = template:match("^(.*)_flexible$")
		if original then api._room_extension_plank_templates[original] = resolved_template end
	end
	bind(source_template)
	local family = api.house_layout_alternatives and
		api.house_layout_alternatives(source_template) or {source_template}
	for _, member in ipairs(family) do bind(member) end
end

local function register_extension(source_template, extension_template, wood)
	if not core.registered_nodes[wood] or not core.registered_items[wood] or
			not core.registered_nodes["default:cobble"] or
			not core.registered_items["default:cobble"] or
			not core.registered_items["beds:bed_bottom"] then return end
	local steps = {}
	for x = 4, 7 do
		for z = 0, 3 do
			steps[#steps + 1] = {pos={x=x,y=0,z=z}, support={x=x,y=-1,z=z},
				item=wood, node={name=wood,param2=0}}
		end
	end
	-- Reuse the occupied house's east wall. New walls stand on the other
	-- three sides; the opening at x=3,z=1 is harvested as a separate phase.
	for y = 1, 2 do
		for x = 4, 7 do
			for z = 0, 3 do
				if x == 7 or z == 0 or z == 3 then
					steps[#steps + 1] = {pos={x=x,y=y,z=z},
						support={x=x,y=y-1,z=z}, item="default:cobble",
						node={name="default:cobble",param2=0}}
				end
			end
		end
	end
	steps[#steps + 1] = {pos={x=5,y=1,z=1}, support={x=5,y=0,z=1},
		item="beds:bed_bottom", node={name="beds:bed_bottom",param2=0},
		bed=true, bed_id="extension"}
	for x = 4, 7 do
		for z = 0, 3 do
			local support
			if x > 4 then
				support = {x=x-1,y=3,z=z}
			elseif z > 0 then
				support = {x=4,y=3,z=z-1}
			else
				support = {x=4,y=2,z=0}
			end
			steps[#steps + 1] = {pos={x=x,y=3,z=z}, support=support,
				item="default:cobble", node={name="default:cobble",param2=0}}
		end
	end
	if api.register_build_template(extension_template, {version=1,
			title="Attached one-bed room", steps=steps}) then
		local resolved = extension_template
		if api.register_flexible_build_template then
			resolved = api.register_flexible_build_template(extension_template, {
				[wood]={name="planks",groups={"wood"}},
				["default:cobble"]={name="masonry",groups={"stone"}},
			}) or resolved
		end
		api.register_room_extension_family(source_template,resolved)
	end
end

if core.register_on_mods_loaded then
	core.register_on_mods_loaded(function()
		local default_template = api._house_plank_templates and
			api._house_plank_templates["default:wood"]
		if default_template then
			register_extension(default_template, "starter_room_extension", "default:wood")
		end
		for wood, source in pairs(api._house_plank_templates or {}) do
			if wood ~= "default:wood" and core.registered_nodes[wood] then
				local suffix = source:gsub("^starter_house", "")
				register_extension(source, "starter_room_extension" .. suffix, wood)
			end
		end
	end)
end

local function same_pos(a, b)
	return a and b and a.x == b.x and a.y == b.y and a.z == b.z
end

local function position_key(pos)
	return pos.x .. ":" .. pos.y .. ":" .. pos.z
end

local function occupied_source_bed(village, project, actor)
	if not project or not project.origin then return nil end
	local expected = world_pos(project.origin, {x=1,y=1,z=1}, project.rotation or 0)
	for _, bed in pairs(village.beds or {}) do
		if same_pos(bed.pos, expected) and bed.resident and bed.usable and
				api.inspect_bed(village, bed, actor) then return bed end
	end
	return nil
end

local function source_matches(project)
	local rotation = project.rotation or 0
	if rotation ~= 0 and rotation ~= 90 and rotation ~= 180 and rotation ~= 270 then
		return false
	end
	local cells = api.get_template_cells(project.template, rotation, project.template_definition)
	if not cells then return false end
	-- The extension follows the house's local east-wall socket at every supported
	-- quarter-turn, so the two templates keep the same relative orientation.
	for _, cell in pairs(cells) do
		local pos = {x=project.origin.x+cell.pos.x,y=project.origin.y+cell.pos.y,
			z=project.origin.z+cell.pos.z}
		local node = api.is_safe_node_position(pos) and core.get_node_or_nil(pos)
		if not node or not api._build_cell_matches(cell, node) then return false end
	end
	return true
end

local function active_project(village)
	for _, project in pairs(village.projects or {}) do
		if not project.complete then return true end
	end
	return false
end

local function stock_available(village, actor)
	local stacks = api.get_stockpile(village.id, actor)
	if not stacks then return nil end
	local result = {}
	for _, value in ipairs(stacks) do
		local stack = ItemStack(value)
		result[stack:get_name()] = (result[stack:get_name()] or 0) + stack:get_count()
	end
	return result
end

local function authorized(village, actor)
	if village.alarm or type(actor) ~= "string" or actor == "" then return false end
	local population = 0
	for _, resident in pairs(village.residents) do
		population = population + 1
		if not resident.bed then return false end
	end
	if population >= (village.population_cap or 4) then return false end
	local food = api.get_food_reserve(village.id, actor, MEALS, 3)
	local food_state = village.food or {}
	local now = core.get_gametime and core.get_gametime() or os.time()
	if not food or not food.reliable or (food_state.healthy_checks or 0) < 3 or
			food.meals < (population + 1) * 3 or
			(village.food_checked_at or 0) + 120 < now then return false end
	for bed_id, bed in pairs(village.beds or {}) do
		if bed.usable and not bed.resident and
				not api.guest_bed_is_reserved(village, bed_id) and
				api.inspect_bed(village, bed, actor) then
			return false
		end
	end
	return not active_project(village)
end


local function pending_job(village, plan)
	for _, job in ipairs(village.jobs or {}) do
		if job.room_extension_id == plan.id then return job.id end
	end
	return nil
end

local function existing_room(village, plan)
	for id, project in pairs(village.projects or {}) do
		if (project.template == plan.template or project.base_template == plan.template) and
				same_pos(project.origin, plan.origin) and
				(project.rotation or 0) == (plan.rotation or 0) then
			return tostring(id), project
		end
	end
end

local function finish_start(village_id, plan)
	local village = room_view(village_id)
	local house = village and village.projects[plan.house]
	if not village or not house then return nil, "source house disappeared" end
	house.openings = house.openings or {}
	for _, cut in ipairs(plan.cuts) do house.openings[position_key(cut.pos)] = true end
	house.repair_suspended, house.room_extended = nil, true
	village.room_extension = nil
	local areas = {}
	for _, area in ipairs(village.resource_areas or {}) do
		if area.id ~= plan.area.id then areas[#areas + 1] = area end
	end
	village.resource_areas = areas
	if type(core.native_village_store_set_village_fields) ~= "function" or
			not core.native_village_store_set_village_fields(village_id, {
				projects=village.projects, resource_areas=areas}) then
		return nil, "could not save completed room extension"
	end
	core.native_village_store_clear_fields(village_id, {"room_extension"})
	local room_id = existing_room(village, plan)
	for _, job in ipairs(village.jobs or {}) do
		if job.project == room_id then return job.id, plan.origin end
	end
	return room_id, plan.origin
end

local function start_construction(village_id, plan)
	local village = room_view(village_id)
	local house = village and village.projects[plan.house]
	if not village or not house or village.alarm then return nil, "extension unavailable" end
	if not occupied_source_bed(village, house, plan.actor) then
		return nil, "occupied house bed must remain usable"
	end
	local id, project = existing_room(village, plan)
	if not project then
		if active_project(village) then return nil, "another building project is active" end
		local clear, reason = api.check_build_site(village, plan.template, plan.origin,
			plan.actor, plan.rotation or 0)
		if not clear then return nil, reason end
		local job = api.add_build_project(village_id, plan.template, plan.origin,
			plan.actor, plan.rotation or 0)
		village = room_view(village_id)
		id, project = existing_room(village, plan)
		if not project then return job, plan.origin end
	end
	return finish_start(village_id, plan)
end

local function advance(village_id, plan)
	local village = room_view(village_id)
	if not village or not village.room_extension or village.alarm then
		return nil, "room extension is unavailable"
	end
	local house = village.projects and village.projects[plan.house]
	if not house or not occupied_source_bed(village, house, plan.actor) then
		return nil, "source house or occupied bed changed"
	end
	local queued = pending_job(village, plan)
	if queued then return queued, plan.origin end
	local cut = plan.cuts[plan.cut_index]
	if not cut then return start_construction(village_id, plan) end
	local node = api.is_safe_node_position(cut.pos) and core.get_node_or_nil(cut.pos)
	if node and node.name == "air" then
		if not (plan.completed_cuts and plan.completed_cuts[position_key(cut.pos)]) then
			return nil, "doorway changed without a harvest record"
		end
		plan.cut_index = plan.cut_index + 1
		if not core.native_village_store_set_village_fields(village_id,
					{room_extension=plan}) then
			return nil, "could not save doorway progress"
		end
		return "doorway cut complete", plan.origin
	end
	if not node or node.name ~= cut.expected.name or
			(node.param2 or 0) ~= (cut.expected.param2 or 0) or
			core.is_protected(cut.pos, plan.actor) then
		return nil, "doorway changed or is protected"
	end
	local job_id, queue_error = api.queue_gather(village_id, plan.area.id, cut.pos, cut.standing,
		node.name, false, node.name,
		{adapter="room_extension", role="builder", priority=80, plan_id=plan.id})
	if not job_id then return nil, queue_error or "doorway is not currently reachable" end
	return job_id, plan.origin
end

function api.room_extension_material_template(house)
	if type(house) ~= "table" then return nil end
	local template = api._room_extension_plank_templates[house.template]
	if not template and house.base_template then
		template = api._room_extension_plank_templates[house.base_template]
	end
	if not template then
		local family = house.template and house.template:match("^(.*_flexible)_%d+$")
		template = family and api._room_extension_plank_templates[family]
	end
	return template
end

local function begin(village_id, village)
	local actor = village.setup_actor
	if not authorized(village, actor) then return nil, "room extension is not authorized" end
	local ids = {}
	for id in pairs(village.projects or {}) do ids[#ids + 1] = tostring(id) end
	table.sort(ids)
	for _, id in ipairs(ids) do
		local house = village.projects[id]
		local template = api.room_extension_material_template(house)
		if house and house.complete and not house.room_extended and template and
				occupied_source_bed(village, house, actor) and source_matches(house) then
			local stock = stock_available(village, actor)
			local bill = api.get_template_materials(template)
			local supplied = stock ~= nil
			if api.resolve_build_template_materials then
				supplied = stock ~= nil and
					(api.resolve_build_template_materials(template,stock)) or false
			else
				for item, count in pairs(bill or {}) do
					if (stock[item] or 0) < count then supplied = false end
				end
			end
			if supplied then
				local rotation = house.rotation or 0
				local house_cells = api.get_template_cells(house.template,rotation,house.template_definition)
				local clear = api.check_build_site(village, template, house.origin, actor, rotation)
				if clear then
					local cuts = {}
					for y = 1, 2 do
						local pos = world_pos(house.origin, {x=3,y=y,z=1}, rotation)
						local cell = house_cells and house_cells["3:"..y..":1"]
						local node = api.is_safe_node_position(pos) and core.get_node_or_nil(pos)
						local standing = node and api.find_standing(pos, actor)
						if not cell or not node or not standing or
								node.name ~= cell.node.name or
								(node.param2 or 0) ~= (cell.node.param2 or 0) or
								core.is_protected(pos, actor) or core.is_protected(pos, "") then
							cuts = nil
							break
						end
						cuts[#cuts + 1] = {pos=pos, standing=standing,
							expected={name=node.name,param2=node.param2 or 0}}
					end
					if cuts and #(village.resource_areas or {}) < (api.MAX_RESOURCE_AREAS or 32) then
						local sequence = village.next_job or 1
						local area_min, area_max = copy(cuts[1].pos), copy(cuts[1].pos)
						for _, cut in ipairs(cuts) do
							for _, point in ipairs({cut.pos, cut.standing}) do
								for _, axis in ipairs({"x", "y", "z"}) do
									area_min[axis] = math.min(area_min[axis], point[axis])
									area_max[axis] = math.max(area_max[axis], point[axis])
								end
							end
						end
						local plan = {id="room_"..sequence, house=id, template=template,
							origin=copy(house.origin), rotation=rotation, actor=actor,
							cuts=cuts, cut_index=1,
							completed_cuts={}, area={id="room_door_"..sequence,kind="grade",
								actor=actor,min=area_min,max=area_max}}
						village.room_extension = plan
						house.repair_suspended = true
						local areas = copy(village.resource_areas or {})
						areas[#areas + 1] = plan.area
						if type(core.native_village_store_set_village_fields) ~= "function" or
								not core.native_village_store_set_village_fields(village_id, {
									projects=village.projects,
									resource_areas=areas, room_extension=plan}) then
							return nil, "could not save the shared-wall doorway plan"
						end
						return advance(village_id, plan)
					end
				end
			end
		end
	end
	return nil, "no eligible occupied house socket"
end

function api.plan_room_extension(village_id)
	local village = room_view(village_id)
	if not village then return nil, "unknown village" end
	if village.room_extension then return advance(village_id, village.room_extension) end
	return begin(village_id, village)
end
