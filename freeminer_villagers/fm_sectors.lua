-- Gated authorization for an outward village growth sector. Admission does
-- not place nodes; ordinary surveyed building projects still own every edit.
local api = freeminer_villagers
local function village_view(id, fields)
	if type(core) == "table" and
			type(core.native_village_store_fields) == "function" then
		local view = core.native_village_store_fields(id, fields)
		if view then return view end
	end
	return api._load(id)
end
local copy = api._copy
local MAX_SECTORS = 31
local RESIDENTS_PER_SECTOR = 4
local MAX_OTHER_VILLAGES = 16
local MAX_EXPANSION_RANGE = 256
local MEALS = api._meal_values
local AUTO_CANDIDATES = {
	{16,0},{33,0},{50,0},{67,0},{84,0},
	{-16,0},{-33,0},{-50,0},{-67,0},{-84,0},
	{0,16},{0,33},{0,50},{0,67},{0,84},
	{0,-16},{0,-33},{0,-50},{0,-67},{0,-84},
	{16,16},{16,-16},{-16,16},{-16,-16},
	{33,16},{33,-16},{-33,16},{-33,-16},
}
-- Keep extending the same outward grid after the original neighboring plots
-- are occupied. Centers are 18 nodes apart, leaving a 16-node road-link gap
-- between entrances while keeping the 17-node sector footprints separate.
local candidate_offsets = {}
local candidate_seen = {}
for _, offset in ipairs(AUTO_CANDIDATES) do
	local key = offset[1] .. ":" .. offset[2]
	candidate_seen[key] = true
	candidate_offsets[#candidate_offsets + 1] = offset
end
for radius = 102, 246, 18 do
	local aligned_radius = math.floor(radius / 18) * 18
	for offset = -aligned_radius, aligned_radius, 18 do
		for _, point in ipairs({{radius,offset},{-radius,offset},
				{offset,radius},{offset,-radius}}) do
			local key = point[1] .. ":" .. point[2]
			if not candidate_seen[key] then
				candidate_seen[key] = true
				candidate_offsets[#candidate_offsets + 1] = point
			end
		end
	end
end
AUTO_CANDIDATES = candidate_offsets
local world_time

local function raise_stock_targets(village, requested)
	local targets = copy(village.stock_targets or {})
	local population = 0
	for _ in pairs(village.residents or {}) do population = population + 1 end
	local changed = false
	for item, needed in pairs(requested) do
		if core.registered_items[item] then
			local current = type(targets[item]) == "table" and targets[item] or
				{base=0,per_resident=0}
			local base = tonumber(current.base) or 0
			local per_resident = tonumber(current.per_resident) or 0
			if base + per_resident * population < needed then
				current.base = math.max(base, math.ceil(needed - per_resident * population))
				current.per_resident = per_resident
				targets[item] = current
				changed = true
			end
		end
	end
	if not changed then return true, false end
	local ok, err = api.set_stock_targets(village.id, targets)
	if ok then
		local item_count = 0
		for _ in pairs(requested) do item_count = item_count + 1 end
		core.log("action", "[freeminer_villagers] event=expansion_supply_targets village=" ..
			village.id .. " items=" .. item_count)
	end
	return ok, ok and true or err
end

-- Start the next home supply chain before the last bed is occupied. These
-- targets activate the ordinary gather, processing, delivery, and stockpile
-- jobs; sector admission still performs its full live policy checks. Supply
-- work can run while residents finish an existing house or road project.
local function plan_expansion_supplies(village)
	local population = 0
	for _, resident in pairs(village.residents or {}) do
		population = population + 1
		if not resident.bed then return false end
	end
	local capacity = village.population_cap or 4
	if population < math.max(1,capacity-2) or
			village.pending_house_plot then return false end
	for bed_id, bed in pairs(village.beds or {}) do
		if population < capacity and bed.usable and not bed.resident and
				not api.guest_bed_is_reserved(village,bed_id) and
				api.inspect_bed(village,bed,village.setup_actor) then return false end
	end
	local template = api._house_plank_templates and
		api._house_plank_templates[village.building_wood or "default:wood"]
	local bill = template and api.get_template_materials(template)
	if not bill then return false end
	local requested = copy(bill)
	requested["farming:seed_wheat"] = math.max(requested["farming:seed_wheat"] or 0,
			population+1)
	return raise_stock_targets(village,requested)
end

world_time = function()
	if type(core.get_gametime) ~= "function" then return nil end
	local ok, value = pcall(core.get_gametime)
	if not ok or type(value) ~= "number" or value ~= value or
			value == math.huge or value == -math.huge or value < 0 then
		return nil
	end
	return value
end

local function overlap(a, b)
	return a.min.x <= b.max.x and a.max.x >= b.min.x and
		a.min.z <= b.max.z and a.max.z >= b.min.z and
		b.min.y <= a.max.y+1 and b.max.y >= a.min.y-1
end

local function base_boundary(village)
	if village.boundary then return village.boundary end
	local center = village.meeting
	return {min={x=center.x-48,y=center.y-32,z=center.z-48},
		max={x=center.x+48,y=center.y+32,z=center.z+48}}
end

local function every_boundary(village, include_resources)
	local result = {}
	local function add(area) if area and area.min and area.max then result[#result+1]=area end end
	-- The owner's configured administrative extent is not an occupied sector.
	-- Another village's configured boundary is authoritative and must not overlap.
	if not include_resources or not village.boundary then add(base_boundary(village)) end
	if include_resources then
		for _, area in ipairs(village.resource_areas or {}) do add(area) end
	end
	for _, sector in pairs(village.sectors or {}) do add(sector.boundary) end
	for _, project in pairs(village.projects or {}) do
		local bounds = project.origin and api.get_template_bounds(project.template,project.rotation or 0,project.template_definition)
		if bounds then add({min={x=project.origin.x+bounds.min_x,y=project.origin.y+bounds.min_y,
			z=project.origin.z+bounds.min_z},max={x=project.origin.x+bounds.max_x,
			y=project.origin.y+bounds.max_y,z=project.origin.z+bounds.max_z}}) end
	end
	return result
end

local function separated(village, sector, own_village)
	for _, area in ipairs(every_boundary(own_village, own_village.id == village.id)) do
		if overlap(sector,area) then return false end
	end
	return true
end

local function counts(village_id, actor)
	local stacks = api.get_stockpile(village_id,actor)
	local locks = api.get_stockpile_slot_locks(village_id,actor)
	if not stacks or not locks then return nil end
	local result = {}
	for index,value in ipairs(stacks) do
		if not locks[index] then
			local stack = ItemStack(value)
			result[stack:get_name()] = (result[stack:get_name()] or 0)+stack:get_count()
		end
	end
	return result
end

local function policy_ready(village, food, now, stock)
	local population, available = 0,false
	for id,resident in pairs(village.residents) do
		population = population+1
		if not resident.transfer and not api.is_resident_busy(village.id,id) and
				api.get_active_resident(village.id,id) then available = true end
	end
	local capacity = village.population_cap or 4
	-- Keep one sector ready when the village reaches the final bed of its
	-- current capacity; otherwise a full village can never build its next home.
	if population < 1 or population < math.max(1,capacity-1) or not available then
		return false,"no available worker or population capacity"
	end
	if village.pending_house_plot then return false,"a house plot is already pending" end
	for _,project in pairs(village.projects or {}) do
		if not project.complete then return false,"an expansion is already active" end
	end
	for bed_id,bed in pairs(village.beds or {}) do
		if population < capacity and bed.usable and not bed.resident and
				not api.guest_bed_is_reserved(village, bed_id) and api.inspect_bed and
				api.inspect_bed(village,bed,village.setup_actor) then
			return false,"a usable spare bed already exists"
		end
	end
	if not food or not food.reliable or (village.food and village.food.healthy_checks or 0) < 3 or
			food.meals <= (population+1)*3 or
			(village.food_checked_at or 0)+120 < now then return false,"sector food reserve is not healthy" end
	if (stock["farming:seed_wheat"] or 0) < population+1 then return false,"seed reserve is too low" end
	local template = api._house_plank_templates and
		api._house_plank_templates[village.building_wood or "default:wood"]
	local bill = template and api.get_template_materials(template)
	if not bill then return false,"next house template is unavailable" end
	if api.resolve_build_template_materials then
		local supplied, _, _, reason = api.resolve_build_template_materials(template,stock)
		if not supplied then return false,reason or "next house materials are missing" end
	else
		for item,needed in pairs(bill) do
			if (stock[item] or 0) < needed then return false,"next house materials are missing" end
		end
	end
	return true
end

local function sample_sector(anchor, actor, boundary)
	for _, dx in ipairs({-8,0,8}) do for _, dz in ipairs({-8,0,8}) do
		local found = false
		for dy=-3,3 do
			local point = {x=anchor.x+dx,y=anchor.y+dy,z=anchor.z+dz}
			local node = api.is_safe_node_position(point) and core.get_node_or_nil(point)
			local def = node and core.registered_nodes[node.name]
			local above_pos = {x=point.x,y=point.y+1,z=point.z}
			local above = api.is_safe_node_position(above_pos) and core.get_node_or_nil(above_pos)
			local in_candidate = point.x >= boundary.min.x and
				point.x <= boundary.max.x and point.y >= boundary.min.y and
				point.y <= boundary.max.y and point.z >= boundary.min.z and
				point.z <= boundary.max.z
			if def and api.is_stable_build_support and
					api.is_stable_build_support(node,def,point) and above and
					above.name == "air" and (in_candidate or
						api.inside_village(village,point)) and
					not core.is_protected(point,actor) and
					not core.is_protected(point,"") and above and not core.is_protected(above_pos,actor) and
					not core.is_protected(above_pos,"") and
					(not api.inspect_grade_change or api.inspect_grade_change(point,actor,"keep")) then
				found = true
				break
			end
		end
		if not found then return false,"sector terrain is unloaded, flooded or protected" end
	end end
	return true
end

function api.authorize_sector(village_id, sector_id, anchor, actor)
	local village = village_view(village_id, {
		"alarm", "boundary", "building_wood", "entrance", "id", "meeting",
		"perimeter_expansion_blocked", "population_cap", "population_cap_base",
		"projects", "residents", "resource_areas", "sector_approach_bounds",
		"sectors", "service_paths", "setup_actor", "stockpile",
		"stock_targets"})
	actor = actor or (village and village.setup_actor)
	local point = api._position(anchor)
	if not village or village.perimeter_expansion_blocked or not point or
			not api._valid_id(sector_id) or
			not village.setup_actor or actor ~= village.setup_actor or village.alarm then
		return nil,"invalid sector request"
	end
	if village.sectors and village.sectors[sector_id] then return nil,"sector already exists" end
	local count = 0
	for _ in pairs(village.sectors or {}) do count = count + 1 end
	if count >= MAX_SECTORS then return nil,"sector limit reached" end
	local old_capacity = village.population_cap or 4
	if type(old_capacity) ~= "number" or old_capacity % 1 ~= 0 or
			old_capacity < 1 or old_capacity > 128 then
		return nil,"village resident capacity is invalid"
	end
	local base_capacity=village.population_cap_base
	if type(base_capacity)~="number" or base_capacity%1~=0 or
			base_capacity<1 or base_capacity>128 then
		base_capacity=math.max(1,old_capacity-count*RESIDENTS_PER_SECTOR)
	end
	local center = village.meeting
	for _, axis in ipairs({"x","z"}) do
		if math.abs(point[axis]-center[axis]) > MAX_EXPANSION_RANGE then
			return nil,"sector is beyond the village expansion range"
		end
	end
	local boundary = {min={x=point.x-8,y=point.y-4,z=point.z-8},
		max={x=point.x+8,y=point.y+4,z=point.z+8}}
	local resident_count = 0
	for _ in pairs(village.residents or {}) do resident_count = resident_count+1 end
	local candidate = {id=sector_id,anchor=copy(point),boundary=boundary,actor=actor,
		population_base=resident_count,
		population_target=math.min(128,old_capacity+RESIDENTS_PER_SECTOR)}
	for _, axis in ipairs({"x","z"}) do
		for _, edge in ipairs({boundary.min[axis],boundary.max[axis]}) do
			if math.abs(edge-center[axis]) > MAX_EXPANSION_RANGE then
				return nil,"sector land is too far from the village"
			end
		end
	end
	local own = copy(village)
	own.id = village.id
	if not separated(village,boundary,own) then return nil,"sector overlaps a registered village use" end
	local storage = core.get_mod_storage()
	local fields = storage and storage.to_table and (storage:to_table() or {}).fields or {}
	local other_ids = {}
	for key in pairs(fields) do
		local id = key:match("^village:(.+)$")
		if id and id ~= village_id then other_ids[#other_ids + 1] = id end
	end
	table.sort(other_ids)
	if #other_ids > MAX_OTHER_VILLAGES then return nil,"too many villages in bounded sector survey" end
	for _, id in ipairs(other_ids) do
		local other = village_view(id,
			{"boundary", "id", "meeting", "projects", "resource_areas", "sectors"})
		if other then
			own = copy(other)
			own.id = id
			if not separated(village,boundary,own) then
				return nil,"sector overlaps another village"
			end
		end
	end
	-- Reject spatial conflicts before readiness checks. This keeps placement
	-- validation deterministic even when automatic growth has started another
	-- expansion since the caller selected this candidate.
	local now = world_time()
	if not now then return nil, "world clock is unavailable" end
	local food = api.get_food_reserve(village_id,actor,MEALS,3)
	local stock = counts(village_id,actor)
	local ready, reason
	if stock then ready,reason = policy_ready(village,food,now,stock) end
	if ready ~= true then return nil,reason or "sector stockpile is unavailable" end
	if not sample_sector(point,actor,boundary) then
		return nil,"sector terrain is not a loaded safe candidate"
	end
	local entrances = {
		{x=point.x-1,y=point.y+1,z=point.z},
		{x=point.x+1,y=point.y+1,z=point.z},
		{x=point.x,y=point.y+1,z=point.z-1},
		{x=point.x,y=point.y+1,z=point.z+1},
	}
	local source
	for _, destination in ipairs(api.get_village_destinations(village)) do
		if destination.id == "entrance" then source = destination.waypoint break end
	end
	if not source then
		for _, destination in ipairs(api.get_village_destinations(village)) do
			if destination.id == "stockpile" then source = destination.waypoint break end
		end
	end
	local probe = copy(village)
	probe.sectors = copy(probe.sectors or {})
	probe.sectors[sector_id] = candidate
	-- The route is checked by the ordinary road-link planner and capped at
	-- 16 horizontal nodes and 8 nodes of rise. Temporarily authorize only that
	-- bounded neighborhood while it searches; after admission, the exact saved
	-- cells in candidate.path become the durable corridor permission.
	probe.sector_approach_bounds = {
		min={x=point.x-18,y=point.y-12,z=point.z-18},
		max={x=point.x+18,y=point.y+12,z=point.z+18},
	}
	local link, entrance, link_error
	if source and type(core.native_mob_has_ground_path) == "function" then
		local route_candidates = {}
		for _, option in ipairs(entrances) do
			local safe = api._position(option) and api.inside_village(probe,option) and
				not core.is_protected(option,actor) and not core.is_protected(option,"")
			local arrival = safe and api.find_standing and api.find_standing(option,actor)
			if arrival then
				route_candidates[#route_candidates + 1] = {option=option, arrival=arrival}
			end
		end
		local routes
		if #route_candidates > 0 and
				type(core.native_mob_has_ground_paths) == "function" then
			local targets = {}
			for _, route in ipairs(route_candidates) do
				targets[#targets + 1] = route.arrival
			end
			local ok, result = pcall(core.native_mob_has_ground_paths,
				source, targets, 1, 2)
			local valid = ok and type(result) == "table" and
				#result == #route_candidates
			if valid then
				for index = 1, #result do
					if type(result[index]) ~= "boolean" then
						valid = false
						break
					end
				end
			end
			if valid then routes = result end
		end
		if not routes then
			routes = {}
			for index, route in ipairs(route_candidates) do
				routes[index] =
					core.native_mob_has_ground_path(source, route.arrival, 1, 2) == true
			end
		end
		for index, route in ipairs(route_candidates) do
			if routes[index] then
				local candidate_link, candidate_error =
					api.find_service_road_link(probe,route.option,actor)
				if candidate_link and (not link or #candidate_link.cells < #link.cells) then
					link, entrance = candidate_link, route.option
				elseif not link then
					link_error = candidate_error
				end
			end
		end
	end
	if not entrance then
		if link_error then
			return nil,"sector access cannot be serviced: "..tostring(link_error)
		end
		return nil,"sector has no route from the public village road"
	end
	local road_cost = #link.cells
	local stairs_ready = link.stair_template and
		(stock["stairs:stair_cobble"] or 0) >= road_cost
	local gravel_ready = (stock["default:gravel"] or 0) >= road_cost
	if not stairs_ready and not gravel_ready and
			not (api.can_supply_road_materials and api.can_supply_road_materials(road_cost,stock)) then
		local road_item = link.stair_template and "stairs:stair_cobble" or "default:gravel"
		local requested = {[road_item]=road_cost}
		if road_item == "stairs:stair_cobble" then
			local house = api._house_plank_templates and
				api._house_plank_templates[village.building_wood or "default:wood"]
			local bill = house and api.get_template_materials(house)
			requested[road_item] = road_cost +
				(bill and bill[road_item] or 0)
		end
		raise_stock_targets(village,requested)
		return nil,"insufficient material for the sector approach"
	end
	candidate.source_road = copy(link.source_road)
	candidate.path = link
	village.sectors = village.sectors or {}
	if village.sectors[sector_id] then return nil,"sector already exists" end
	village.sectors[sector_id] = candidate
	local new_capacity = math.min(128,math.max(old_capacity,
		base_capacity + (count + 1) * RESIDENTS_PER_SECTOR))
	if type(core.native_village_store_set_village_fields) ~= "function" or
			not core.native_village_store_set_village_fields(village_id, {
				sectors=village.sectors, population_cap=new_capacity,
				population_cap_base=base_capacity}) then
		village.population_cap = old_capacity
		village.sectors[sector_id] = nil
		return nil, "could not save sector admission"
	end
	return true,candidate
end

local function sector_surface(x, z, y, actor)
	for offset = 3, -3, -1 do
		local floor = {x=x,y=y+offset,z=z}
		local above = {x=x,y=floor.y+1,z=z}
		if api.is_safe_node_position(floor) and api.is_safe_node_position(above) then
			local node = core.get_node_or_nil(floor)
			local def = node and core.registered_nodes[node.name]
			local air = core.get_node_or_nil(above)
				if def and api.is_stable_build_support and
						api.is_stable_build_support(node,def,floor) and
					air and air.name == "air" and not core.is_protected(floor,actor) and
					not core.is_protected(floor,"") then
				return floor
			end
		end
	end
	return nil
end
local function sector_id_for(anchor)
	local function token(value)
		return (value < 0 and "m" or "p") .. tostring(math.abs(value))
	end
	return "auto_x" .. token(anchor.x) .. "_z" .. token(anchor.z)
end

-- Search a few deterministic, loaded candidates per village-planner pass. The
-- admission function repeats all safety, ownership, stock and route checks
-- before persisting a sector; this scan only proposes likely floor points.
local function sector_plan_view(id)
	return village_view(id, {
		"alarm", "beds", "bootstrap_clearance", "building_wood", "food",
		"food_checked_at", "id", "meeting", "pending_house_plot",
		"perimeter_expansion_blocked", "population_cap", "projects", "residents",
		"room_extension", "sector_scan_cursor", "sectors", "setup_actor",
		"stockpile", "stock_targets"})
end

function api.plan_sector_expansion(village_id)
	if not core.settings or not core.settings:get_bool("fm_village_auto_sectors",true) then
		return false,"automatic sectors are disabled"
	end
	local village = sector_plan_view(village_id)
	local meeting = village and api._position(village.meeting)
	if not village or type(village.setup_actor) ~= "string" or
			#village.setup_actor > 64 or not meeting or village.alarm or
			village.perimeter_expansion_blocked or
			village.pending_house_plot or village.bootstrap_clearance or
			village.room_extension then
		return false,"village is not ready to expand"
	end
	local count = 0
	for _ in pairs(village.sectors or {}) do count = count + 1 end
	if count >= MAX_SECTORS then return false,"sector limit reached" end
	plan_expansion_supplies(village)
	village=sector_plan_view(village_id)
	if not village then return false,"village unavailable" end
	local now=world_time()
	local food=now and api.get_food_reserve(village_id,village.setup_actor,MEALS,3)
	local stock=counts(village_id,village.setup_actor)
	local ready,reason
	if now and stock then ready,reason=policy_ready(village,food,now,stock) end
	if ready~=true then
		return false,reason or (not stock and "sector stockpile is unavailable" or
			"sector prerequisites are not ready")
	end
	local cursor = village.sector_scan_cursor
	if type(cursor) ~= "number" or cursor % 1 ~= 0 or cursor < 1 or
			cursor > #AUTO_CANDIDATES then cursor = 1 end
	-- Check four deterministic plots per planning pass. A single candidate per
	-- pass could take several minutes to reach a safe neighboring sector when
	-- earlier offsets were occupied or unsuitable.
	local scan_count=math.min(4,#AUTO_CANDIDATES)
	local scan_cursor=(cursor+scan_count-1)%#AUTO_CANDIDATES+1
	for step=0,scan_count-1 do
		local index=(cursor+step-1)%#AUTO_CANDIDATES+1
		local offset=AUTO_CANDIDATES[index]
		local anchor=sector_surface(meeting.x+offset[1],
			meeting.z+offset[2],meeting.y,village.setup_actor)
		if anchor then
			local id=sector_id_for(anchor)
			if not (village.sectors and village.sectors[id]) then
				local admitted,reason=api.authorize_sector(village_id,id,anchor,village.setup_actor)
				if admitted then
					core.native_village_store_set_village_fields(village_id,
						{sector_scan_cursor=index%#AUTO_CANDIDATES+1})
					core.log("action","[freeminer_villagers] automatically admitted sector " ..
						tostring(id) .. " for village " .. tostring(village_id))
					return true,id
				end
				if reason and reason ~= "sector overlaps a registered village use" and
						reason ~= "sector overlaps another village" and
						reason ~= "sector terrain is not a loaded safe candidate" then
					core.log("verbose","[freeminer_villagers] sector candidate " .. id ..
						" for " .. tostring(village_id) .. " rejected: " .. tostring(reason))
				end
				-- Admission raises the exact road-material target when this route
				-- is safe but not yet affordable. Keep surveying this route until
				-- that prerequisite is satisfied; checking farther candidates could
				-- otherwise inflate the target for a more expensive road.
				if reason=="insufficient material for the sector approach" then
					scan_cursor=index
					break
				end
			end
		end
	end
	-- Persist scan progress, so a restart does not keep rescanning the first
	-- unsuitable plots. Failure to checkpoint repeats at most four bounded probes.
	core.native_village_store_set_village_fields(village_id,
		{sector_scan_cursor=scan_cursor})
	return false,"no eligible sector at this candidate"
end

function api.sector_house_offsets(village)
	local ids = {}
	for id in pairs(village.sectors or {}) do ids[#ids + 1] = tostring(id) end
	table.sort(ids)
	local result = {}
	local meeting = village.meeting
	for _, id in ipairs(ids) do
		local anchor = village.sectors[id].anchor
		if anchor then
			result[#result + 1] = {x=anchor.x-meeting.x,z=anchor.z-meeting.z}
		end
	end
	return result
end

function api.sector_housing_offsets(village)
	local ids = {}
	for id in pairs(village.sectors or {}) do ids[#ids + 1] = tostring(id) end
	table.sort(ids)
	local result = {}
	local meeting = village.meeting
	-- Each admitted sector adds capacity for four residents, so reserve four
	-- separate house footprints inside its 17-by-9-by-17 buildable envelope.
	for _, id in ipairs(ids) do
		local sector = village.sectors[id]
		local anchor = sector.anchor
		if anchor then
			local x_near = anchor.x >= meeting.x and {-6,2} or {2,-6}
			local z_near = anchor.z >= meeting.z and {-6,2} or {2,-6}
			local plots = {
				{x_near[1],z_near[1]}, {x_near[1],z_near[2]},
				{x_near[2],z_near[1]}, {x_near[2],z_near[2]},
			}
			for _, plot in ipairs(plots) do
				result[#result + 1] = {x=anchor.x-meeting.x+plot[1],
					z=anchor.z-meeting.z+plot[2]}
			end
		end
	end
	return result
end

function api.sector_for_origin(village, origin, sector_id)
	local point = api._position(origin)
	if not point then return nil end
	for id, sector in pairs(village.sectors or {}) do
		if (not sector_id or id == sector_id) and sector.boundary and
				point.x >= sector.boundary.min.x and point.x <= sector.boundary.max.x and
				point.z >= sector.boundary.min.z and point.z <= sector.boundary.max.z and
				point.y >= sector.boundary.min.y and point.y <= sector.boundary.max.y then
			return id,sector
		end
	end
	return nil
end
