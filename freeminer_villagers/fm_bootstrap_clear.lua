-- Residents clear natural obstructions from a surveyed starter plot.
local api = freeminer_villagers
local function village_view(id, fields)
	if type(core) == "table" and
			type(core.native_village_store_fields) == "function" then
		local view = core.native_village_store_fields(id, fields)
		if view then return view end
	end
	return api._load(id)
end
local AREA_ID = "bootstrap_clearance"
local flooded_avoid = {}

local function plot_key(id, origin)
	return id..":"..origin.x..":"..origin.y..":"..origin.z
end

local function clearance_drop_name(name)
	if name == "default:stone" then return "default:cobble" end
	local ore_drop = api.gallery_ore_drops and api.gallery_ore_drops[name]
	if ore_drop then return ore_drop end
	if type(core.get_node_drops) == "function" then
		local ok, drops = pcall(core.get_node_drops, name)
		local first = ok and type(drops) == "table" and drops[1]
		if type(first) == "string" then
			local item = first:match("^([^%s]+)")
			if item and item ~= "" then return item end
		end
	end
	return name
end

function api.is_bootstrap_clearable(node)
	local def=node and core.registered_nodes[node.name]
	local groups=def and def.groups
	local function group(name)
		local value=groups and groups[name]
		if type(value)=="number" then return value end
		return core.get_item_group and core.get_item_group(node.name,name) or 0
	end
	return def and (def.damage_per_second or 0)<=0 and
			(def.liquidtype or "none")=="none" and
			((def.buildable_to and not def.walkable and group("flora")>0) or
				group("tree")>0 or group("leaves")>0 or group("crumbly")>0 or
				group("cracky")>0 or group("choppy")>0) or false
end

local function inspect(village, origin, bounds, allow_water)
	local actor, first, water = village.setup_actor, nil, false
	for x=bounds.min_x,bounds.max_x do for z=bounds.min_z,bounds.max_z do
		local ground = {x=origin.x+x,y=origin.y+bounds.min_y-1,z=origin.z+z}
		local floor = api.is_safe_node_position(ground) and core.get_node_or_nil(ground)
		local def = floor and core.registered_nodes[floor.name]
		if not def or not (api.is_stable_build_support and
				api.is_stable_build_support(floor,def,ground)) or
				not api.inside_village(village,ground) or
				core.is_protected(ground,actor) or core.is_protected(ground,"") then
			return nil, "plot foundation is unsafe or protected"
		end
		for y=bounds.min_y,bounds.max_y do
			local p = {x=origin.x+x,y=origin.y+y,z=origin.z+z}
			local node = api.is_safe_node_position(p) and core.get_node_or_nil(p)
			local node_def = node and core.registered_nodes[node.name]
			if not node_def or node.name=="ignore" or not api.inside_village(village,p) or
				core.is_protected(p,actor) or core.is_protected(p,"") then
				return nil, "plot footprint is unsafe or protected"
			end
			if node.name~="air" then
				if allow_water and (node.name=="default:water_source" or
						node.name=="default:water_flowing" or node.name=="default:river_water_source" or
						node.name=="default:river_water_flowing") then
					water = true
				else
					if not api.is_bootstrap_clearable(node) then
						return nil, "plot contains a non-clearable obstruction: "..node.name..
							" groups="..core.serialize(node_def.groups or {})..
							" dps="..tostring(node_def.damage_per_second)..
							" liquid="..tostring(node_def.liquidtype)
					end
					first = first or {pos=p,node=node}
				end
			end
		end
	end end
	return true, first, water
end

local function matching_project(village, plan, actor)
	for _, project in pairs(village.projects or {}) do
		if project.template == plan.template and project.actor == actor and
				project.origin and project.origin.x == plan.origin.x and
				project.origin.y == plan.origin.y and project.origin.z == plan.origin.z then
			return project
		end
	end
end

local function finish_clearance(id, plan, actor)
	local village = village_view(id, {
		"bootstrap_clearance", "boundary", "id", "meeting",
		"pending_house_plot", "projects", "resource_areas",
		"sector_approach_bounds", "sectors", "setup_actor", "stockpile"})
	if not village then return false end
	if plan.template == "bootstrap_cistern" then
		if type(core.native_village_store_set_village_fields) ~= "function" or
				not core.native_village_store_set_village_fields(id,
					{bootstrap_clearance=false}) then
			return false
		end
		return true
	end
	local previous_pending=village.pending_house_plot
	if plan.sector_id then
		local sector_id, sector = api.sector_for_origin and
			api.sector_for_origin(village,plan.origin,plan.sector_id)
		if not sector_id or not sector or sector.road_ready~=true then return false end
	end
	if previous_pending and (previous_pending.template~=plan.template or
			not api.near(previous_pending.origin,plan.origin,0.01)) then return false end
	local updates={bootstrap_clearance=false}
	if not matching_project(village, plan, actor) then
		updates.pending_house_plot={template=plan.template,origin=api._copy(plan.origin),
			actor=actor,sector_id=plan.sector_id,road_ready=plan.sector_id and true or nil,
			clearance_ready=true,for_existing_residents=plan.for_existing_residents==true}
	end
	if type(core.native_village_store_set_village_fields) ~= "function" or
			not core.native_village_store_set_village_fields(id, updates) then
		return false
	end
	return true
end

function api.start_bootstrap_clearance(id, origin, template, bounds, sector_id,
		for_existing_residents)
	local village = village_view(id, {
		"bootstrap_clearance", "boundary", "jobs", "meeting",
		"pending_house_plot", "resource_areas", "sector_approach_bounds",
		"sectors", "setup_actor", "stockpile", "stockpile_start"})
	if not village or not village.stockpile_start or village.bootstrap_clearance or
			village.pending_house_plot or
			type(bounds)~="table" or (bounds.max_x-bounds.min_x)>8 or
			(bounds.max_z-bounds.min_z)>8 or (bounds.max_y-bounds.min_y)>8 then
		return false, "invalid or unavailable starter clearance request"
	end
	if sector_id then
		local found,sector=api.sector_for_origin and
			api.sector_for_origin(village,origin,sector_id)
		if not found or not sector or sector.road_ready~=true then
			return false,"sector house plot has no verified road"
		end
	end
	local key=plot_key(id,origin)
	local avoid=flooded_avoid[key]
	if avoid then
		if avoid>core.get_us_time()/1000000 then return false, "plot is temporarily avoided" end
		flooded_avoid[key]=nil
	end
	local clear, flora, water = inspect(village, origin, bounds, true)
	if not clear then return false, flora end
	if not flora and not water then return false, "plot has no clearable obstruction" end
	local areas = {}
	for _, area in ipairs(village.resource_areas or {}) do
		if area.id==AREA_ID then
			-- A crash may have saved the area before the plan. Never remove
			-- an area while a harvest or drop pickup still refers to it.
			for _, job in ipairs(village.jobs or {}) do
				if job.area_id==AREA_ID then return false, "previous plot cleanup still has jobs" end
			end
		else
			areas[#areas+1]=area
		end
	end
	if #areas>=(api.MAX_RESOURCE_AREAS or 32) then return false, "village resource area limit reached" end
	areas[#areas+1] = {id=AREA_ID,kind="bootstrap_clearance",actor=village.setup_actor,
		min={x=origin.x+bounds.min_x-2,y=origin.y+bounds.min_y-1,z=origin.z+bounds.min_z-2},
		max={x=origin.x+bounds.max_x+2,y=origin.y+bounds.max_y+2,z=origin.z+bounds.max_z+2}}
	if not api.set_resource_areas(id, areas) then return false, "could not reserve plot clearance area" end
	local plan={area_id=AREA_ID,origin=api._copy(origin),template=template,
		bounds=api._copy(bounds),sector_id=sector_id,
		for_existing_residents=for_existing_residents==true}
	if type(core.native_village_store_set_village_fields) ~= "function" or
			not core.native_village_store_set_village_fields(id,
				{bootstrap_clearance=plan}) then
		return false, "could not save plot clearance plan"
	end
	return true
end

function api.refresh_bootstrap_standing(travel, object)
	if not travel or travel.job.managed_adapter~="bootstrap_flora" then return false end
	local job=core.native_village_store_job_fields(travel.village, travel.job.id,
		{"managed_adapter", "harvest_phase", "work_pos", "expected", "resident",
			"target", "actor", "area_id"})
	if not job or job.managed_adapter~="bootstrap_flora" or job.harvest_phase or
			not job.work_pos or not job.expected or
			(job.resident and job.resident~=travel.resident) or
			not api.has_job_lease(travel.village,travel.resident,job.id,travel.token) then return false end
	local origin=object:get_pos()
	if not origin then return false end
	local old=job.target
	local target=api.find_reachable_standing(origin,job.work_pos,job.actor,nil,
		function(_,feet) return feet.name=="air" end,function(p)
			if old and p.x==old.x and p.y==old.y and p.z==old.z or
					not api.line_to_node_clear(p,job.work_pos) then return false end
			local site=api.inspect_resource_site(travel.village,job.area_id,job.work_pos,p,
				job.expected)
			return site and site.actor==job.actor
		end,1,1)
	if not target then return false end
	if not core.native_village_store_set_job_fields(travel.village, job.id,
			{target=api._copy(target)}) then return false end
	if api.retarget_work(object,target,travel.village,travel.resident) then return true end
	core.native_village_store_set_job_fields(travel.village, job.id, {target=old})
	return false
end

function api.advance_bootstrap_clearance(id)
	local village = village_view(id, {
		"bootstrap_clearance", "boundary", "initial_house_cursor", "jobs",
		"meeting", "pending_house_plot", "projects", "residents",
		"resource_areas", "sector_approach_bounds", "sectors", "setup_actor",
		"stockpile"})
	local plan = village and village.bootstrap_clearance
	if not plan then return false end
	local area = api.area_for(village, plan.area_id)
	-- Keep the resource area until all drop pickup jobs have finished.
	for _, job in ipairs(village.jobs or {}) do
		if job.area_id == plan.area_id then
			-- Older saved clearance jobs used the node name as their expected
			-- drop. That makes stone impossible to claim: player digging turns it
			-- into cobble, and the normal tool/drop validation rejects the mismatch.
			if job.kind == "gather" and job.managed_adapter == "bootstrap_flora" and
					not job.harvest_phase and job.expected and
					type(job.expected.name) == "string" then
				local drop_name = clearance_drop_name(job.expected.name)
				if job.drop_name ~= drop_name then
					core.native_village_store_set_job_fields(id, job.id,
						{drop_name=drop_name})
				end
			end
			return true
		end
	end
	if not area then
		-- The area may have been released before project creation or before the
		-- plan cleanup reached storage. Resume by finding or creating the exact
		-- project, then clear the plan only after that project is durable.
		finish_clearance(id, plan, village.setup_actor)
		return true
	end
	if area.kind~="bootstrap_clearance" or area.actor~=village.setup_actor then return true end
	local clear, flora = inspect(village, plan.origin, plan.bounds)
	if not clear then
		local flooded=false
		for x=plan.bounds.min_x,plan.bounds.max_x do for y=plan.bounds.min_y,plan.bounds.max_y do
			for z=plan.bounds.min_z,plan.bounds.max_z do
				local p={x=plan.origin.x+x,y=plan.origin.y+y,z=plan.origin.z+z}
				local node=api.is_safe_node_position(p) and core.get_node_or_nil(p)
				if node and (node.name=="default:water_source" or node.name=="default:water_flowing" or
						node.name=="default:river_water_source" or node.name=="default:river_water_flowing") then
					flooded=true; break
				end
			end
			if flooded then break end
		end if flooded then break end end
		if flooded then
			local now=core.get_us_time()/1000000
			if not plan.water_blocked_since or now<plan.water_blocked_since then
				plan.water_blocked_since=now
				core.native_village_store_set_village_fields(id,
					{bootstrap_clearance=plan})
				return true
			end
			if now-plan.water_blocked_since<60 then return true end
			for _,job in ipairs(village.jobs or {}) do
				if job.kind=="clear_water" or (job.kind=="process" and
						(job.output=="freeminer_villagers:absorbent_pad" or job.output=="bucket:bucket_empty")) or
						(job.kind=="cook" and job.output=="freeminer_villagers:absorbent_pad") then return true end
			end
			for _,resident in pairs(village.residents or {}) do
				local item=ItemStack(resident.carried or ""):get_name()
				if item=="freeminer_villagers:absorbent_pad" or item=="freeminer_villagers:wet_absorbent_pad" or
						item=="bucket:bucket_empty" or item=="bucket:bucket_water" then return true end
			end
			local previous_cursor=village.initial_house_cursor
			if type(core.native_village_store_set_village_fields) ~= "function" or
					not core.native_village_store_set_village_fields(id, {
						bootstrap_clearance=false,
						initial_house_cursor=(previous_cursor or 0)+2}) then
				return true
			end
			flooded_avoid[plot_key(id,plan.origin)]=now+300
			local areas={}
			for _,entry in ipairs(village.resource_areas or {}) do
				if entry.id~=plan.area_id then areas[#areas+1]=entry end
			end
			api.set_resource_areas(id,areas)
		end
		return true
	end
	if plan.water_blocked_since then
		plan.water_blocked_since=nil
		core.native_village_store_set_village_fields(id,
			{bootstrap_clearance=plan})
	end
	if flora then
		local standing = api.find_standing(flora.pos, area.actor)
		if not standing then return true end
		if api.is_gather_site_avoided and api.is_gather_site_avoided(id, flora.pos) then return true end
		local site = api.inspect_resource_site(id, area.id, flora.pos, standing)
		if not site or site.name~=flora.node.name or site.actor~=area.actor then return true end
		-- Save the adapter and its gather intent together; an interruption
		-- must not leave an ordinary wood/stone gather job at this site.
		for _, job in ipairs(village.jobs or {}) do
			if job.work_pos and api.near(job.work_pos, flora.pos, 0.01) then return true end
		end
		core.native_village_store_append_job(id, {kind="gather",role="builder",priority=50,
			target=api._copy(standing),work_pos=api._copy(flora.pos),area_id=area.id,
			expected={name=site.name,param2=site.param2},actor=area.actor,reach=1.6,
			planned=true,drop_name=clearance_drop_name(site.name),
			managed_adapter="bootstrap_flora"})
		return true
	end
	local areas = {}
	for _, entry in ipairs(village.resource_areas or {}) do
		if entry.id~=plan.area_id then areas[#areas+1]=entry end
	end
	if not api.set_resource_areas(id, areas) then return true end
	finish_clearance(id, plan, area.actor)
	return true
end
