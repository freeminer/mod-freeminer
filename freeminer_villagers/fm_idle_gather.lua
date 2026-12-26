-- Give an otherwise idle resident a nearby, low-priority forage task.
local api = freeminer_villagers
local function idle_view(id)
	if type(core) == "table" and
			type(core.native_village_store_fields) == "function" then
		local view = core.native_village_store_fields(id, {
			"alarm", "boundary", "jobs", "meeting", "residents",
			"resource_areas", "sector_approach_bounds", "sectors",
			"setup_actor", "stockpile"})
		if view then return view end
	end
	return api._load(id)
end
local retry_after = {}
local log_after = {}
local AREA_ID = "idle_gather"
local cursors = {}

local function within_work_radius(village, pos)
	if api.inside_village(village, pos) then return true end
	for _, anchor in ipairs({village.meeting, village.stockpile}) do
		if anchor then
			local dx, dy, dz = pos.x-anchor.x, pos.y-anchor.y, pos.z-anchor.z
			if dx*dx+dz*dz <= 48*48 and math.abs(dy) <= 12 then return true end
		end
	end
	return false
end

local function find_area(village)
	for _, area in ipairs(village.resource_areas or {}) do
		if area.id == AREA_ID then return area end
	end
	if #(village.resource_areas or {}) >= (api.MAX_RESOURCE_AREAS or 32) then
		return nil, "resource area limit reached"
	end
	return nil
end

local function reserve_idle_area(village_id, village, work)
	local minp = {x=work.x-2,y=work.y-1,z=work.z-2}
	local maxp = {x=work.x+2,y=work.y+2,z=work.z+2}
	for _, job in ipairs(village.jobs or {}) do
		if job.kind == "gather" and job.area_id == AREA_ID and job.work_pos then
			for _, axis in ipairs({"x", "y", "z"}) do
				minp[axis] = math.min(minp[axis], job.work_pos[axis] - 2)
				maxp[axis] = math.max(maxp[axis], job.work_pos[axis] + 2)
			end
		end
	end
	for _, axis in ipairs({"x", "y", "z"}) do
		if maxp[axis] - minp[axis] + 1 > 32 then
			return nil, "idle forage sites are too far apart"
		end
	end
	local next_area = {id=AREA_ID,kind="wild_food",actor=village.setup_actor or "",
		min=minp,max=maxp}
	local areas = {}
	for _, current in ipairs(village.resource_areas or {}) do
		if current.id ~= AREA_ID then areas[#areas+1] = api._copy(current) end
	end
	areas[#areas+1] = next_area
	if #areas > (api.MAX_RESOURCE_AREAS or 32) then return nil, "resource area limit reached" end
	if not api.set_resource_areas(village_id, areas) then
		return nil, "could not register idle forage site"
	end
	return next_area
end

local function plan_dropped_food(village_id, resident_id, village, origin, actor)
	if type(core.get_objects_inside_radius) ~= "function" or
			type(api.is_food_resource) ~= "function" then return nil end
	local objects = core.get_objects_inside_radius(origin, 24) or {}
	if #objects > 128 then return nil end
	table.sort(objects, function(a, b)
		local ap, bp = a:get_pos(), b:get_pos()
		if not ap then return false end
		if not bp then return true end
		local ad = (ap.x-origin.x)^2+(ap.y-origin.y)^2+(ap.z-origin.z)^2
		local bd = (bp.x-origin.x)^2+(bp.y-origin.y)^2+(bp.z-origin.z)^2
		return ad < bd
	end)
	local checked = 0
	for _, item in ipairs(objects) do
		if checked >= 32 then break end
		local pos = item:get_pos()
		local entity = item:get_luaentity()
		local guid = item.get_guid and item:get_guid()
		local stack = entity and entity.name == "__builtin:item" and
			type(entity.itemstring) == "string" and ItemStack(entity.itemstring)
		local name = stack and stack:get_name()
		if pos and type(guid) == "string" and #guid > 0 and #guid <= 128 and
				stack and not stack:is_empty() and
				api.is_food_resource(name) and core.registered_items[name] and
				within_work_radius(village, pos) then
			checked = checked + 1
			local duplicate = false
			for _, job in ipairs(village.jobs or {}) do
				if job.kind == "gather" and job.source_guid == guid then
					duplicate = true
					break
				end
			end
			local work = {x=math.floor(pos.x+0.5),y=math.floor(pos.y+0.5),
				z=math.floor(pos.z+0.5)}
			local node = api.is_safe_node_position(work) and core.get_node_or_nil(work)
			if not duplicate and node and node.name ~= "ignore" and
					not core.is_protected(work, actor) and not core.is_protected(work, "") and
					not api.is_gather_site_avoided(village_id, work) and
					(not api.resident_inventory_can_store or
						api.resident_inventory_can_store(village.residents[resident_id],
							name, stack:get_count())) then
				local _, area_error = find_area(village)
				if area_error then return nil end
				local area, area_error = reserve_idle_area(village_id, village, work)
				if not area then return nil, area_error end
				local standing = api.find_reachable_standing(origin, work, actor, 1, nil,
					function(candidate)
						local site = api.inspect_resource_site(village_id, AREA_ID, work,
							candidate, {name=node.name,param2=node.param2 or 0})
						return site ~= nil and site.actor == actor
					end, 1, 1, 4)
				if standing then
					local job = {kind="gather",role="farmer",priority=6,
						target=standing,work_pos=work,area_id=AREA_ID,
						expected={name=node.name,param2=node.param2 or 0},actor=actor,
						reach=1,planned=false,drop_name=name,harvest_phase="harvested",
						source_guid=guid,loose_drop=true}
					local id = core.native_village_store_append_job(village_id, job)
					if id then
						core.log("action", "[fm_villagers] event=idle_food_drop_queued village=" ..
							tostring(village_id) .. " resident=" .. tostring(resident_id) ..
							" job=" .. tostring(id) .. " item=" .. tostring(name) ..
							" pos=" .. core.pos_to_string(work))
						return id
					end
				end
			end
		end
	end
	return nil
end

function api.plan_idle_gather(village_id, resident_id, object)
	if type(village_id) ~= "string" or type(resident_id) ~= "string" or
			type(core.find_nodes_in_area) ~= "function" or
			type(api.get_wild_food_nodes) ~= "function" or
			type(api.find_reachable_standing) ~= "function" then return nil end
	local now = core.get_us_time()/1000000
	local key = village_id .. ":" .. resident_id
	if now < (retry_after[key] or 0) then return nil end
	retry_after[key] = now + 20
	local village = idle_view(village_id)
	local origin = object and object.get_pos and object:get_pos()
	local actor = village and village.setup_actor or ""
	if not village or not origin or actor == "" or village.alarm or
			(api.resident_is_in_quarry and api.resident_is_in_quarry(village_id,object)) or
			not within_work_radius(village,origin) then return nil end
	local dropped_food = plan_dropped_food(village_id, resident_id, village, origin, actor)
	if dropped_food then return dropped_food end
	local drops = {}
	for _, entry in ipairs(api.get_wild_food_nodes()) do drops[entry.node] = entry.drop end
	for _, entry in ipairs(api.get_wild_resource_nodes and
			api.get_wild_resource_nodes() or {}) do
		if not drops[entry.node] then drops[entry.node] = entry.drop end
	end
	local names = {}
	for name in pairs(drops) do
		if core.registered_nodes[name] and core.registered_items[drops[name]] then
			names[#names+1] = name
		end
	end
	if #names == 0 then return nil end
	table.sort(names)
	local center = {x=math.floor(origin.x+0.5),y=math.floor(origin.y+0.5),
		z=math.floor(origin.z+0.5)}
	local matches = core.find_nodes_in_area(
		{x=center.x-24,y=center.y-8,z=center.z-24},
		{x=center.x+24,y=center.y+8,z=center.z+24}, names) or {}
	table.sort(matches,function(a,b)
		local ad=(a.x-origin.x)^2+(a.y-origin.y)^2+(a.z-origin.z)^2
		local bd=(b.x-origin.x)^2+(b.y-origin.y)^2+(b.z-origin.z)^2
		if ad~=bd then return ad<bd end
		if a.x~=b.x then return a.x<b.x end
		if a.y~=b.y then return a.y<b.y end
		return a.z<b.z
	end)
	local attempts = 0
	local cursor = cursors[key] or 1
	if cursor > #matches then cursor = 1 end
	for offset = 0, math.min(#matches-1,31) do
		local match = matches[(cursor + offset - 1) % math.max(1,#matches) + 1]
		if attempts >= 12 then break end
		local node = core.get_node_or_nil(match)
		local name = node and node.name
		local drop = drops[name]
		local def = name and core.registered_nodes[name]
		if drop and def and type(def.on_dig)=="function" and
				within_work_radius(village,match) and
				not core.is_protected(match,actor) and not core.is_protected(match,"") and
				not api.is_gather_site_avoided(village_id,match) then
			attempts = attempts + 1
			local _, area_error = find_area(village)
			if area_error then return nil end
			local area, register_error = reserve_idle_area(village_id,village,match)
			if not area then return nil,register_error end
			local standing = api.find_reachable_standing(origin,match,actor,1,nil,
				function(candidate)
					local site = api.inspect_resource_site(village_id,AREA_ID,match,
						candidate,{name=name,param2=node.param2 or 0})
					return site ~= nil and site.actor == actor
				end,1,1,4)
			if standing then
				local id = api.queue_gather(village_id,AREA_ID,match,standing,
					name,true,drop)
				if id then
					cursors[key] = (cursor + offset) % #matches + 1
					if not core.native_village_store_set_job_fields(village_id, id,
								{priority=5}) then return nil end
					core.log("action","[fm_villagers] event=idle_gather_queued village="..
						tostring(village_id).." resident="..tostring(resident_id)..
						" job="..tostring(id).." item="..tostring(drop)..
						" pos="..core.pos_to_string(match))
					return id
				end
			end
		end
	end
	if now >= (log_after[village_id] or 0) then
		log_after[village_id]=now+60
		core.log("action","[fm_villagers] event=idle_gather_empty village="..
			tostring(village_id).." resident="..tostring(resident_id)..
			" candidates="..tostring(#matches).." checked="..tostring(attempts))
	end
	return nil
end
