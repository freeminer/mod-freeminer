-- Shared read-only sector witnesses and stable plot selection.
local api = freeminer_villagers
api._sector_goal_data = {}
local data = api._sector_goal_data

function data.key(sector_id)
	return "sector:" .. sector_id
end

function data.population(village)
	local count = 0
	for _ in pairs(village.residents or {}) do count = count+1 end
	return count
end

function data.plots(village,sector_id)
	local all = api.sector_housing_offsets(village)
	local before = 0
	local ids = {}
	for id in pairs(village.sectors or {}) do ids[#ids+1] = tostring(id) end
	table.sort(ids)
	for _,id in ipairs(ids) do
		if id ~= sector_id then before = before+1 end
	end
	local result = {}
	local meeting = village.meeting
	for slot = 1,4 do
		local offset = all[before*4+slot]
		if not offset then return nil end
		result[slot] = {slot=slot,origin={x=meeting.x+offset.x,y=meeting.y,z=meeting.z+offset.z}}
	end
	return result
end

local function sector_view(id)
	if type(core) == "table" and
			type(core.native_village_store_fields) == "function" then
		local view = core.native_village_store_fields(id, {
			"population_cap", "residents", "sectors", "setup_actor"})
		if view then return view end
	end
	return api._load(id)
end

function data.ensure(village_id,sector_id)
	local village = sector_view(village_id)
	local sector = village and village.sectors and village.sectors[sector_id]
	if not sector or not api.upsert_goal then return nil,"sector is unavailable" end
	local population = type(sector.population_base) == "number" and
		sector.population_base or data.population(village)
	local capacity = village.population_cap or 4
	local target = type(sector.population_target) == "number" and
		sector.population_target or math.min(capacity,population+4)
	return api.upsert_goal(village_id,data.key(sector_id),{
		kind="sector",revision=1,priority=75,owner=village.setup_actor,
		desired={sector=sector_id,population_base=population,population_target=target},
	})
end

function data.ensure_all(village_id)
	local village = sector_view(village_id)
	local ids = {}
	for id in pairs(village and village.sectors or {}) do ids[#ids+1] = tostring(id) end
	table.sort(ids)
	for _,id in ipairs(ids) do
		local goal, error = data.ensure(village_id,id)
		if not goal then return nil,error end
	end
	return #ids
end

local function surface(table,pos)
	if not table or not pos then return nil end
	return table[pos.x..":"..pos.y..":"..pos.z]
end

-- Verify the durable road receipt against live map and movement state. Losing a
-- road after goal completion must reopen that result instead of using old flags.
function data.road_receipt(village,sector)
	local id,project = sector.road_project_id
	if sector.road_ready ~= true or not id then return nil,"road has not been committed" end
	project = village.projects and village.projects[tostring(id)]
	if not project or not project.complete then return nil,"road project is incomplete" end
	local pending = village.pending_house_plot
	local cells = sector.road_cells or sector.path and sector.path.cells
	if not cells or #cells > 64 then return nil,"road receipt is missing its cells" end
	local template = api.get_build_template_definition(project.template,project.template_definition)
	local expected_by_position = {}
	for _,step in ipairs(template and template.steps or {}) do
		local x,y,z = project.origin.x+step.pos.x,project.origin.y+step.pos.y,
			project.origin.z+step.pos.z
		expected_by_position[x..":"..y..":"..z] = step.node
	end
	for _,pos in ipairs(cells) do
		local expected = surface(sector.road_surfaces,pos) or
			(pending and surface(pending.road_surfaces,pos)) or expected_by_position[
			pos.x..":"..pos.y..":"..pos.z]
		local node = api.is_safe_node_position(pos) and core.get_node_or_nil(pos)
		if not expected or not node or node.name ~= expected.name or
				(node.param2 or 0) ~= (expected.param2 or 0) or
				core.is_protected(pos,sector.actor or village.setup_actor) or
				core.is_protected(pos,"") then
			return nil,"road cell changed or is protected"
		end
	end
	local source = (sector.path and sector.path.source_road) or sector.source_road
	local entrance = sector.road_entrance or
		(pending and pending.entrance) or (sector.path and sector.path.entrance)
	if not source or not entrance or type(core.native_mob_has_ground_path) ~= "function" or
			not core.native_mob_has_ground_path(source,entrance,1,2) or
			not core.native_mob_has_ground_path(entrance,source,1,2) then
		return nil,"road no longer has a two-way village route"
	end
	return {verified=true,kind="verified_road",project=tostring(id),
		source=api._copy(source),entrance=api._copy(entrance),cells=#cells}
end

local function bed_witness(village,project,bed_id)
	local cells = api.get_template_cells(project.template,project.rotation or 0,
		project.template_definition)
	local bed_ids = {}
	for id,bed in pairs(village.beds or {}) do bed_ids[#bed_ids+1] = tostring(id) end
	table.sort(bed_ids)
	for _,cell in pairs(cells or {}) do
		if cell.bed then
			local pos = {x=project.origin.x+cell.pos.x,y=project.origin.y+cell.pos.y,
				z=project.origin.z+cell.pos.z}
			for _,id in ipairs(bed_ids) do
				local bed = (not bed_id or id == bed_id) and village.beds[id]
				if bed and bed.pos and api.near(bed.pos,pos,0.01) and
						api.inspect_bed(village,bed,village.setup_actor) then
					return {verified=true,kind="habitable_house",project=tostring(project.id),
						bed=id,pos=api._copy(pos)}
				end
			end
		end
	end
	return nil
end

function data.house_witness(village,sector,slot)
	for _,project in pairs(village.projects or {}) do
		if project.complete and project.sector_id == sector.id and project.sector_slot == slot then
			local bed = bed_witness(village,project)
			if bed then
				bed.sector,bed.slot = sector.id,slot
				return bed
			end
		end
	end
	return nil
end

function data.houses_receipt(village,sector)
	local houses, pending = {}, {}
	for slot = 1,4 do
		local bed = data.house_witness(village,sector,slot)
		if bed then houses[slot] = bed else pending[#pending+1] = slot end
	end
	if #pending > 0 then return nil,"habitable houses missing at slots "..table.concat(pending,",") end
	return {verified=true,kind="sector_houses",sector=sector.id,houses=houses,count=4}
end
