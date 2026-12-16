-- Give an otherwise idle resident a nearby, low-priority forage task.
local api = freeminer_villagers
local retry_after = {}
local log_after = {}
local AREA_ID = "idle_gather"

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
	local next_area = {id=AREA_ID,kind="wild_food",actor=village.setup_actor or "",
		min={x=work.x-2,y=work.y-1,z=work.z-2},
		max={x=work.x+2,y=work.y+2,z=work.z+2}}
	local areas = {}
	for _, current in ipairs(village.resource_areas or {}) do
		if current.id ~= AREA_ID then areas[#areas+1] = api._copy(current) end
	end
	areas[#areas+1] = next_area
	if not api.set_resource_areas(village_id, areas) then
		return nil, "could not register idle forage site"
	end
	return next_area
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
	local village = api._load(village_id)
	local origin = object and object.get_pos and object:get_pos()
	local actor = village and village.setup_actor or ""
	if not village or not origin or actor == "" or village.alarm or
			(api.resident_is_in_quarry and api.resident_is_in_quarry(village_id,object)) or
			not within_work_radius(village,origin) then return nil end
	for _, job in ipairs(village.jobs or {}) do
		if job.area_id == AREA_ID then return nil end
	end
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
		{x=center.x-8,y=center.y-4,z=center.z-8},
		{x=center.x+8,y=center.y+4,z=center.z+8}, names) or {}
	table.sort(matches,function(a,b)
		local ad=(a.x-origin.x)^2+(a.y-origin.y)^2+(a.z-origin.z)^2
		local bd=(b.x-origin.x)^2+(b.y-origin.y)^2+(b.z-origin.z)^2
		if ad~=bd then return ad<bd end
		if a.x~=b.x then return a.x<b.x end
		if a.y~=b.y then return a.y<b.y end
		return a.z<b.z
	end)
	local attempts = 0
	for _, match in ipairs(matches) do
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
			village = api._load(village_id)
			local standing = api.find_reachable_standing(origin,match,actor,1,nil,
				function(candidate)
					local site = api.inspect_resource_site(village_id,AREA_ID,match,
						candidate,{name=name,param2=node.param2 or 0})
					return site ~= nil and site.actor == actor
				end,1,1,4)
			if standing then
				local id = api.queue_gather(village_id,AREA_ID,match,standing,
					name,false,drop)
				if id then
					local updated=api._load(village_id)
					for _, job in ipairs(updated and updated.jobs or {}) do
						if job.id==id then
							job.priority=5
							if not api._save(updated) then return nil end
							core.log("action","[fm_villagers] event=idle_gather_queued village="..
								tostring(village_id).." resident="..tostring(resident_id)..
								" job="..tostring(id).." item="..tostring(drop)..
								" pos="..core.pos_to_string(match))
							return id
						end
					end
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
