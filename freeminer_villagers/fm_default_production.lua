-- Default Game managed timber and wheat; original mods own drops and growth.
local api = freeminer_villagers
local function is_farming_replant(job)
	return job.kind == "replant" and (type(job.sapling) ~= "string" or
			job.sapling:match("^[%w_-]+:seed_") ~= nil)
end
local copy = api._copy
if not core.get_modpath("default") then return end
local trunks = {["default:tree"]="default:sapling",["default:jungletree"]="default:junglesapling",
	["default:pine_tree"]="default:pine_sapling",["default:acacia_tree"]="default:acacia_sapling",
	["default:aspen_tree"]="default:aspen_sapling"}
local trees_for_planks = {
	["default:wood"]="default:tree", ["default:junglewood"]="default:jungletree",
	["default:pine_wood"]="default:pine_tree", ["default:acacia_wood"]="default:acacia_tree",
	["default:aspen_wood"]="default:aspen_tree",
}
local started, cursors = {}, {}
local next_woodlot_search = {}
local function unmet_stock(shortage)
	return api.unmet_stock_count(shortage)
end
local production_tools = dofile(core.get_modpath("freeminer_villagers") ..
		"/fm_default_tools.lua")(api, trunks, trees_for_planks, copy)

local function clear_field_feet(_, node)
	return node.name == "air"
end

local function area_cursor(kind, village_id, area)
	local key=kind..":"..village_id..":"..area.id
	local signature=table.concat({area.actor,area.min.x,area.min.y,area.min.z,
		area.max.x,area.max.y,area.max.z},":")
	local state=cursors[key]
	if not state or state.signature~=signature then
		state={signature=signature,cursor=0}
		cursors[key]=state
	end
	return state
end

local function village_view(id, fields)
	if type(core) == "table" and
			type(core.native_village_store_fields) == "function" then
		local view = core.native_village_store_fields(id, fields)
		if view then return view end
	end
	return api._load(id)
end

local function queue_managed(village_id,area_id,work,standing,node,adapter,role,seed,planned,fields)
	local managed={adapter=adapter,role=role,seed=seed,fields=copy(fields)}
	local id=api.queue_gather(village_id,area_id,work,standing,node.name,planned,node.name,managed)
	if not id then return nil end
	local job=core.native_village_store_job(village_id,id)
	if job then return job,id end
	return nil,id
end

function api.queue_tree(village_id,area_id,base,planned)
	local village=village_view(village_id,{"jobs","resource_areas"})
	local area=village and api.area_for(village,area_id)
	if not village or not area or not base or not api.is_safe_node_position(base) then
		return nil,"invalid tree site"
	end
	local observed=core.get_node_or_nil(base)
	if not observed or not trunks[observed.name] then return nil,"tree unavailable" end
	base=copy(base)
	-- Surveys can return any trunk cell. Find the bottom before reserving a
	-- tree or creating its replant job, and never cross the approved area.
	for _=1,3 do
		local below={x=base.x,y=base.y-1,z=base.z}
		if not api.is_safe_node_position(below) then return nil,"tree base unavailable" end
		local lower=core.get_node_or_nil(below)
		if not lower or lower.name=="ignore" then return nil,"tree base unavailable" end
		if lower.name~=observed.name then break end
		if not api.in_approved_area(village,below,area_id) then
			return nil,"tree base outside resource area"
		end
		base=below
	end
	local below=core.get_node_or_nil({x=base.x,y=base.y-1,z=base.z})
	if not below or below.name=="ignore" or below.name==observed.name then
		return nil,"tree exceeds supported height"
	end
	local tree_key=base and area_id..":"..base.x..":"..base.y..":"..base.z
	for _,job in ipairs(village.jobs) do if job.tree_key==tree_key then return nil,"tree already reserved" end end
	local node=area and base and core.get_node_or_nil(base)
	local seed= node and trunks[node.name]
	local seed_index
	if seed then seed_index=api.find_unreserved_stockpile_slot(village_id,area.actor,seed) end
	if not node or not seed or not seed_index then
		return nil,"not a harvestable tree or no reserved sapling"
	end
	local cells={copy(base)}
	for y=1,3 do
		local pos={x=base.x,y=base.y+y,z=base.z}
		local above=core.get_node_or_nil(pos)
		if above and above.name==node.name then
			if #cells>=4 then return nil,"tree exceeds supported height" end
			cells[#cells+1]=pos
		end
	end
	-- Start at the lowest accessible trunk cell. Cutting top-down asks a
	-- ground-level worker to ray through the lower logs, so line-of-sight stays
	-- blocked and the lumber job can retry forever.
	local cut=cells[1]
	if planned and api.is_gather_site_avoided(village_id,cut) then return nil,"tree temporarily avoided" end
	local standing=api.find_standing(cut,area.actor,2)
	if not standing then return nil end
	local fields={tree_cells=cells,tree_key=tree_key,tree_base=copy(base),
		sapling_reservation={index=seed_index,name=seed,count=1}}
	local _,id=queue_managed(village_id,area_id,cut,standing,node,"lumber","lumberjack",seed,planned,fields)
	if not id then return nil end
	return id
end

function api.queue_wheat_harvest(village_id,area_id,soil,planned)
	local village=village_view(village_id,{"resource_areas"})
	local area=village and api.area_for(village,area_id)
	if not area or area.kind~="field" or not api.is_safe_node_position(soil) or
			not api.in_approved_area(village,soil,area_id) then
		return nil,"crop is outside its approved field"
	end
	local seed_index=api.find_unreserved_stockpile_slot(
		village_id,area.actor,"farming:seed_wheat")
	if not seed_index then
		return nil,"no reserved seed or field"
	end
	local work={x=soil.x,y=soil.y+1,z=soil.z}
	if planned and api.is_gather_site_avoided(village_id,work) then return nil,"crop temporarily avoided" end
	local node=core.get_node_or_nil(work)
	local under=core.get_node_or_nil(soil)
	local standing=api.find_standing(work,area.actor,nil,clear_field_feet)
	if not node or node.name~="farming:wheat_8" then return nil,"crop not mature or unloaded" end
	if not under or under.name~="farming:soil_wet" then return nil,"crop soil is not wet or loaded" end
	if not standing then return nil,"no safe harvest position" end
	if not api.line_to_node_clear(standing,work) then return nil,"crop approach obstructed" end
	return queue_managed(village_id,area_id,work,standing,node,"wheat","farmer",
		"farming:seed_wheat",planned,{sapling_reservation={index=seed_index,
			name="farming:seed_wheat",count=1}})
end

-- Allow other mods to opt their registered, mature Farming API crops into
-- managed field harvests without changing Default Game files.
function api.queue_registered_crop_harvest(village_id, area_id, soil, crop_name, planned)
	local farming_mod = rawget(_G, "farming")
	local modname, plantname, stage
	if type(crop_name) == "string" then
		modname, plantname, stage = crop_name:match("^([%w_-]+):([%w_-]+)_(%d+)$")
	end
	local plant = farming_mod and
		farming_mod.registered_plants and farming_mod.registered_plants[plantname]
	if not plant or tonumber(stage) ~= plant.steps or
			not api.is_safe_node_position(soil) then
		return nil, "crop is not a registered mature Farming plant"
	end
	local seed = modname .. ":seed_" .. plantname
	local village = village_view(village_id,{"resource_areas"})
	local area = village and api.area_for(village, area_id)
	if not area or area.kind ~= "field" or not api.in_approved_area(village, soil, area_id) then
		return nil, "crop is outside its approved field"
	end
	local work = {x=soil.x, y=soil.y+1, z=soil.z}
	if planned and api.is_gather_site_avoided(village_id, work) then
		return nil, "crop temporarily avoided"
	end
	local node = core.get_node_or_nil(work)
	local under = core.get_node_or_nil(soil)
	local standing = api.find_standing(work, area.actor, nil, clear_field_feet)
	if not node or node.name ~= crop_name then return nil, "crop changed or unloaded" end
	local registered_node = core.registered_nodes[crop_name]
	if not registered_node or
			core.get_item_group(crop_name, plantname) ~= plant.steps then
		return nil, "crop definition does not match the mature node"
	end
	if not under or core.get_item_group(under.name, "soil") <= 0 then
		return nil, "crop soil is not farmable"
	end
	if not standing or not api.line_to_node_clear(standing, work) then
		return nil, "no safe crop harvest position"
	end
	-- Validate the crop and its access before consulting the stockpile. This
	-- keeps malformed or stale direct API requests from doing inventory work.
	local seed_index=api.find_unreserved_stockpile_slot(village_id,area.actor,seed)
	if not seed_index then
		return nil, "no reserved seed or field"
	end
	return queue_managed(village_id, area_id, work, standing, node, "crop", "farmer", seed,
		planned, {crop_node=crop_name, soil_node=under.name,
			sapling_reservation={index=seed_index,name=seed,count=1}})
end

function api.queue_wheat_till(village_id, area_id, soil, planned, resident_id,
		preferred_standing)
	local village = village_view(village_id,{"jobs","residents","resource_areas"})
	local area = village and api.area_for(village, area_id)
	if not area or area.kind ~= "field" or not api.in_approved_area(village, soil, area_id) or
			not api.is_safe_node_position(soil) or
			(resident_id and not village.residents[resident_id]) or
			not api.default_wheat_irrigation_near(soil) then
		return nil, "no approved irrigated field site"
	end
	local node = core.get_node_or_nil(soil)
	local crop = {x=soil.x, y=soil.y+1, z=soil.z}
	local above = api.is_safe_node_position(crop) and core.get_node_or_nil(crop)
	if not node or not above or node.name == "ignore" or above.name == "ignore" or
			core.get_item_group(node.name, "soil") ~= 1 or above.name ~= "air" or
			core.is_protected(soil, area.actor) or core.is_protected(crop, area.actor) or
			core.is_protected(soil, "") or core.is_protected(crop, "") then
		return nil, "soil or crop site changed"
	end
	if planned and api.is_till_site_avoided(village_id, soil) then
		return nil, "soil site temporarily avoided"
	end
	for _, job in ipairs(village.jobs) do
		if job.kind == "prepare_soil" and job.work_pos and api.near(job.work_pos, soil, 0.01) then
			return nil, "soil preparation already queued"
		end
	end
	local standing = preferred_standing
	if standing then
		local feet = core.get_node_or_nil(standing)
		local floor = core.get_node_or_nil({x=standing.x,y=standing.y-1,z=standing.z})
		local floor_def = floor and core.registered_nodes[floor.name]
		if not feet or not floor or not clear_field_feet(standing, feet) or
				not floor_def or not floor_def.walkable or
				core.is_protected(standing, area.actor) or
				core.is_protected(standing, "") then
			standing = nil
		end
	end
	standing = standing or api.find_standing(soil, area.actor, nil, clear_field_feet)
	-- Hoe targeting uses Farming's pointed node above the soil; the ray from
	-- eye height can pass beside the soil block while still reaching that crop
	-- cell. Match the execution handler's line-of-sight check to the crop cell.
	if not standing or not api.line_to_node_clear(standing, crop) then
		return nil, "no clear standing position"
	end
	local id, err = core.native_village_store_append_job(village_id, {kind="prepare_soil", role="farmer",
		priority=planned and 100 or 55, target=standing, work_pos=api._copy(soil), area_id=area_id,
		expected={name=node.name, param2=node.param2 or 0}, actor=area.actor,
		reach=1.5, planned=planned == true, resident=resident_id})
	if not id then return nil, err end
	return id
end

function api.queue_registered_crop_till(village_id, area_id, soil, seed_name,
		planned, resident_id)
	local village = village_view(village_id,{"jobs","residents","resource_areas"})
	local area = village and api.area_for(village, area_id)
	local modname, plantname
	if type(seed_name) == "string" then
		modname, plantname = seed_name:match("^([%w_-]+):seed_([%w_-]+)$")
	end
	local farming_mod = rawget(_G, "farming")
	local plant = plantname and farming_mod and farming_mod.registered_plants and
		farming_mod.registered_plants[plantname]
	if not area or area.kind ~= "field" or not plant or
			(resident_id and not village.residents[resident_id]) or
			not api.in_approved_area(village, soil, area_id) or
			not api.is_safe_node_position(soil) then
		return nil, "no approved registered-crop field site"
	end
	local node = core.get_node_or_nil(soil)
	local crop = {x=soil.x,y=soil.y+1,z=soil.z}
	local above = api.is_safe_node_position(crop) and core.get_node_or_nil(crop)
	local soil_def = node and api.get_crop_soil_profile(node.name)
	if not node or not above or node.name == "ignore" or above.name ~= "air" or
			core.get_item_group(node.name, "soil") ~= 1 or not soil_def or
			type(soil_def.base) ~= "string" or type(soil_def.dry) ~= "string" or
			type(soil_def.wet) ~= "string" or not core.registered_nodes[soil_def.base] or
			not core.registered_nodes[soil_def.dry] or not core.registered_nodes[soil_def.wet] or
			core.is_protected(soil, area.actor) or core.is_protected(crop, area.actor) or
			core.is_protected(soil, "") or core.is_protected(crop, "") or
			not api.is_registered_crop_soil_suitable(seed_name, node.name) or
			not api.crop_soil_irrigated(soil, node.name, soil_def and soil_def.adapter) or
			not api.is_default_crop_climate_suitable(seed_name, crop) then
		return nil, "soil or crop site is not suitable for preparation"
	end
	if planned and api.is_till_site_avoided(village_id, soil) then
		return nil, "soil site temporarily avoided"
	end
	for _, job in ipairs(village.jobs) do
		if job.kind == "prepare_soil" and job.work_pos and api.near(job.work_pos, soil, 0.01) then
			return nil, "soil preparation already queued"
		end
	end
	local standing = api.find_standing(soil, area.actor, nil, clear_field_feet)
	if not standing or not api.line_to_node_clear(standing, soil) then
		return nil, "no clear standing position"
	end
	local id, err = core.native_village_store_append_job(village_id, {kind="prepare_soil", role="farmer",
		priority=55, target=standing, work_pos=api._copy(soil), area_id=area_id,
		expected={name=node.name,param2=node.param2 or 0}, actor=area.actor,
		crop_seed=seed_name, soil_adapter=soil_def.adapter,
		expected_soil_result={dry=soil_def.dry,wet=soil_def.wet},
		reach=1.5, planned=planned == true, resident=resident_id})
	if not id then return nil, err end
	return id
end

-- Retry a blocked field job from another reachable side without changing its
-- soil target or losing the existing lease.
function api.refresh_soil_standing(travel, object)
	if not travel or travel.job.kind ~= "prepare_soil" then return false end
	local job=core.native_village_store_job_fields(travel.village, travel.job.id,
		{"kind", "till_phase", "work_pos", "expected", "resident", "target",
			"actor"})
	if not job or job.kind~="prepare_soil" or job.till_phase or not job.work_pos or not job.expected or
			(job.resident and job.resident~=travel.resident) or
			not api.has_job_lease(travel.village,travel.resident,job.id,travel.token) then return false end
	local node=core.get_node_or_nil(job.work_pos)
	local origin=object:get_pos()
	if not node or node.name~=job.expected.name or (node.param2 or 0)~=(job.expected.param2 or 0) or
			not origin then return false end
	local old=job.target
	local target=api.find_reachable_standing(origin,job.work_pos,job.actor,nil,
		clear_field_feet,function(p)
			return not (old and p.x==old.x and p.y==old.y and p.z==old.z) and
					not core.is_protected(p,job.actor) and not core.is_protected(p,"") and
					api.line_to_node_clear(p,job.work_pos)
		end,1,1)
	if not target then return false end
	if not core.native_village_store_set_job_fields(travel.village, job.id,
			{target=copy(target)}) then return false end
	if api.retarget_work(object,target,travel.village,travel.resident) then return true end
	core.native_village_store_set_job_fields(travel.village, job.id,
		{target=old})
	return false
end

local function prepared_soil_matches(node, crop_seed, expected_result)
	if not node then return false end
	if not crop_seed then
		return node.name == "farming:soil" or node.name == "farming:soil_wet"
	end
	if type(expected_result) ~= "table" or type(expected_result.dry) ~= "string" or
			type(expected_result.wet) ~= "string" then
		return false
	end
	return node.name == expected_result.dry or node.name == expected_result.wet
end

local function same_soil_result(a, b)
	if a == nil or b == nil then return a == b end
	return type(a) == "table" and type(b) == "table" and
		a.dry == b.dry and a.wet == b.wet
end

api.register_job_handler("prepare_soil", function(job, object, village_id, resident_id, lease)
	if not api.has_job_lease(village_id, resident_id, lease.job_id, lease.token) then
		return "retry"
	end
	local village = village_view(village_id, {"resource_areas"})
	local current = village and api.area_for(village, job.area_id)
	if not village or not current or current.kind ~= "field" or current.actor ~= job.actor then
		return "retry"
	end
	local queued = core.native_village_store_job_fields(village_id, lease.job_id, {
		"expected", "work_pos", "actor", "area_id", "crop_seed",
		"soil_adapter", "expected_soil_result", "till_phase", "hoe_result"})
	if not queued or type(queued.expected) ~= "table" or type(job.expected) ~= "table" or
			not job.work_pos or queued.actor ~= job.actor or queued.area_id ~= job.area_id or
			queued.expected.name ~= job.expected.name or queued.expected.param2 ~= job.expected.param2 or
			queued.crop_seed ~= job.crop_seed or queued.soil_adapter ~= job.soil_adapter or
			not api.crop_soil_adapter_exists(job.soil_adapter) or
			not same_soil_result(queued.expected_soil_result, job.expected_soil_result) or
			not api.in_approved_area(village, job.work_pos, job.area_id) then
		return "retry"
	end
	local soil = core.get_node_or_nil(job.work_pos)
	local crop = {x=job.work_pos.x, y=job.work_pos.y+1, z=job.work_pos.z}
	local above = api.is_safe_node_position(crop) and core.get_node_or_nil(crop)
	local soil_profile = soil and api.get_crop_soil_profile(soil.name)
	local worker_pos = object and object:get_pos()
	if queued.till_phase == "prepared" and soil and above and
			prepared_soil_matches(soil, queued.crop_seed, queued.expected_soil_result) then
		-- The Farming callback has already changed the node. Its returned stack
		-- is also part of the transaction, so retry only the durable commit and
		-- never invoke the hoe a second time for this prepared result.
		if queued.hoe_result then
			local worker = api.get_active_resident(village_id, resident_id)
			if worker ~= object or not object:set_wielded_item(ItemStack(queued.hoe_result)) then
				return "retry"
			end
		end
		queued.till_phase = "committed"
		if core.native_village_store_set_job_fields(village_id, lease.job_id,
					{till_phase="committed"}) then return "done" end
		queued.till_phase = "prepared"
		return "retry"
	end
	if not soil or not above or not worker_pos or soil.name ~= job.expected.name or
			(soil.param2 or 0) ~= job.expected.param2 or above.name ~= "air" or
			core.get_item_group(soil.name, "soil") ~= 1 or not soil_profile or
			soil_profile.adapter ~= job.soil_adapter or
			(job.crop_seed and not api.is_registered_crop_soil_suitable(
				job.crop_seed, soil.name)) or
			not api.crop_soil_irrigated(job.work_pos, soil.name, job.soil_adapter) or
			(job.crop_seed and not api.is_default_crop_climate_suitable(
				job.crop_seed, crop)) or
			core.is_protected(job.work_pos, job.actor) or core.is_protected(crop, job.actor) or
			core.is_protected(job.work_pos, "") or core.is_protected(crop, "") or
			not api.near(worker_pos, job.work_pos, 2.5) or
			not core.line_of_sight(worker_pos, crop) then
		return "retry"
	end
	local tool = object:get_wielded_item()
	if not api.is_farming_hoe(tool) then
		local resident=core.native_village_store_resident(village_id,resident_id)
		for index, value in ipairs(resident and resident.inventory or {}) do
			local stack = ItemStack(value)
			if api.is_farming_hoe(stack) and stack:get_count() == 1 then
				local swapped = api.swap_wield_inventory_slot(village_id, resident_id,
					job.actor, lease.job_id, lease.token, index, value)
				return swapped and "wait" or "retry"
			end
		end
	end
	if not api.is_farming_hoe(tool) or
		type(api.prepare_crop_soil) ~= "function" then
		return "retry"
	end
	queued.till_phase = "prepared"
	queued.hoe_result = tool:to_string()
	if not core.native_village_store_set_job_fields(village_id, lease.job_id,
				{till_phase="prepared", hoe_result=queued.hoe_result}) then
		queued.till_phase = nil
		queued.hoe_result = nil
		return "retry"
	end
	local remaining = api.prepare_crop_soil(job.soil_adapter, tool, object,
		{type="node", under=job.work_pos, above=crop}, job.actor)
	soil = core.get_node_or_nil(job.work_pos)
	if not remaining or not prepared_soil_matches(
			soil, job.crop_seed, job.expected_soil_result) then
		core.native_village_store_clear_job_fields(village_id, lease.job_id,
			{"till_phase", "hoe_result"})
		return "retry"
	end
	queued.hoe_result = remaining:to_string()
	if api.get_active_resident(village_id, resident_id) ~= object or
			not api.has_job_lease(village_id, resident_id, lease.job_id, lease.token) then
		return "retry"
	end
	if not core.native_village_store_set_job_fields(village_id, lease.job_id,
				{hoe_result=queued.hoe_result}) then return "retry" end
	if not object:set_wielded_item(remaining) then return "retry" end
	queued.till_phase = "committed"
	if core.native_village_store_set_job_fields(village_id, lease.job_id,
				{till_phase="committed"}) then return "done" end
	queued.till_phase = "prepared"
	return "retry"
end)


local function successors(job)
	if job.managed_adapter=="path_repair_cut" then
		return api.path_repair_cut_successors and
			api.path_repair_cut_successors(job) or {}
	end
	if job.managed_adapter=="stuck_path_cut" then return {} end
	if job.managed_adapter=="grade" or job.managed_adapter=="bootstrap_flora" or
			job.managed_adapter=="field_flora" or
			job.managed_adapter=="room_extension" or job.managed_adapter=="snow" or
			job.managed_adapter=="perimeter_dismantle" or
			job.managed_adapter=="quarry_overburden" or
			job.managed_adapter=="quarry_descent" or
			job.managed_adapter=="quarry_descent_clearance" then return {} end
	if job.managed_adapter=="wheat" or job.managed_adapter=="crop" then
		return {{kind="replant",target=copy(job.target),
			work_pos={x=job.work_pos.x,y=job.work_pos.y-1,z=job.work_pos.z},
			expected={name=job.soil_node or "farming:soil_wet",param2=0},
			sapling=job.sapling_name,
			sapling_reservation=copy(job.sapling_reservation),
			actor=job.actor,area_id=job.area_id,role="farmer",priority=70}}
	end
	local base = job.tree_base
	local remaining = {}
	for _, cell in ipairs(job.tree_cells or {}) do
		if not base or cell.y < base.y then base = cell end
		local current = cell.x == job.work_pos.x and cell.y == job.work_pos.y and
			cell.z == job.work_pos.z
		local node = not current and core.get_node_or_nil(cell)
		if not current and node and node.name == job.expected.name then
			remaining[#remaining+1] = copy(cell)
		end
	end
	if not base then return nil,"tree base unavailable" end
	table.sort(remaining, function(a,b) return a.y<b.y end)
	if #remaining > 0 then
		local cell=remaining[1]
		local standing=api.find_standing(cell,job.actor,3)
		local node=core.get_node_or_nil(cell)
		if not standing or not node or node.name~=job.expected.name then
			return nil,"tree changed"
		end
		local cut=api._copy(job)
		cut.id,cut.harvest_phase,cut.harvest_resident,cut.resident=nil,nil,nil,nil
		cut.work_pos,cut.target,cut.tree_cells,cut.tree_base=copy(cell),standing,remaining,copy(base)
		cut.expected={name=node.name,param2=node.param2 or 0}
		-- A higher cut settles payloads against the remaining trunk. Finish
		-- that compact timber transaction ahead of unrelated stockpile work.
		cut.priority=95
		return {cut}
	end
	return {{kind="replant",target=api.find_standing(base,job.actor) or copy(job.target),
		work_pos=copy(base),expected={name="air",param2=0},sapling=trunks[job.expected.name],
		sapling_reservation=copy(job.sapling_reservation),
		actor=job.actor,area_id=job.area_id,role="lumberjack",priority=70}}
end

function api.validate_quarry_overburden_cut(village_id,job)
	local soil = {
		["default:dirt"] = true,
		["default:dirt_with_grass"] = true,
		["default:dirt_with_dry_grass"] = true,
		["default:dirt_with_snow"] = true,
	}
	local village=village_view(village_id,{"resource_areas","setup_actor"})
	local area=village and api.area_for(village,job and job.area_id)
	local pos=job and job.work_pos
	if not village or not area or area.kind~="stone" or
			area.actor~=village.setup_actor or job.actor~=village.setup_actor or
			not pos or not job.expected or not soil[job.expected.name] or
			not api.in_approved_area(village,pos,job.area_id) then return false end
	local above=core.get_node_or_nil({x=pos.x,y=pos.y+1,z=pos.z})
	if not above or above.name~="air" then return false end
	local cursor={x=pos.x,y=pos.y-1,z=pos.z}
	for _=1,8 do
		local node=core.get_node_or_nil(cursor)
		if not node then return false end
		if node.name=="default:stone" then
			return not core.is_protected(pos,job.actor) and
				not core.is_protected(pos,"") and
				not core.is_protected(cursor,job.actor) and
				not core.is_protected(cursor,"")
		end
		if not soil[node.name] or core.is_protected(cursor,job.actor) or
				core.is_protected(cursor,"") then return false end
		cursor={x=cursor.x,y=cursor.y-1,z=cursor.z}
	end
	return false
end

local function snow_job_is_valid(village_id,job)
	if job.managed_adapter=="stuck_path_cut" then
		return api.stuck_path_cut_valid and api.stuck_path_cut_valid(village_id,job) or false
	end
	if job.managed_adapter=="path_repair_cut" then
		return api.path_repair_cut_valid and api.path_repair_cut_valid(village_id,job) or false
	end
	local village=village_view(village_id, {
		"alarm", "bootstrap_clearance", "bootstrap_field_clearance", "boundary",
		"grade_plan", "meeting", "perimeter_loops", "resource_areas",
		"room_extension", "sector_approach_bounds", "sectors", "setup_actor",
		"stockpile"})
	if job.managed_adapter=="perimeter_dismantle" then
		local loop=village and village.perimeter_loops and
			village.perimeter_loops[tostring(job.perimeter_retire_loop)]
		local retirement=loop and loop.retirement
		local index=job.perimeter_retire_index
		local item=retirement and retirement.items and retirement.items[index]
		local replacement=village and village.perimeter_loops and
			village.perimeter_loops[tostring(job.perimeter_replacement_loop)]
		local area=village and loop and api.area_for(village,loop.area)
		local node=job.work_pos and core.get_node_or_nil(job.work_pos)
		if not village or village.alarm or not loop or not loop.complete or not retirement or
				retirement.phase~="removing" or retirement.next_index~=index or
				type(index)~="number" or index%1~=0 or not item or
				item.job_id~=job.id or not replacement or not replacement.complete or
				replacement.id~=tostring(job.perimeter_replacement_loop) or
				not area or area.kind~="perimeter" or area.actor~=loop.actor or
				job.actor~=loop.actor or job.area_id~=loop.area or
				not api.in_approved_area(village,job.work_pos,job.area_id) or
				not node or node.name~=item.expected.name or
				(node.param2 or 0)~=(item.expected.param2 or 0) or
				core.is_protected(job.work_pos,job.actor) or
				core.is_protected(job.work_pos,"") then return false end
		local replacement_area=api.area_for(village,replacement.area)
		if not replacement_area or replacement_area.kind~="perimeter" or
				replacement_area.actor~=replacement.actor then return false end
		for _,segment in ipairs(replacement.segments or {}) do
			if not api._perimeter_segment_cells_intact or
					not api._perimeter_segment_cells_intact(village,replacement_area,
						replacement.actor,segment) then return false end
		end
		return true
	end
	if job.managed_adapter=="quarry_descent" then
		return api.validate_quarry_descent_cut(village_id, job)
	end
	if job.managed_adapter=="quarry_descent_clearance" then
		return api.validate_quarry_descent_clearance(village_id, job)
	end
	if job.managed_adapter=="quarry_escape" then
		return api.validate_quarry_escape(village_id,job)
	end
	if job.managed_adapter=="quarry_overburden" then
		return api.validate_quarry_overburden_cut(village_id,job)
	end
	if job.managed_adapter=="field_flora" then
		local area=village and api.area_for(village,job.area_id)
		local bootstrap_plan=village and village.bootstrap_field_clearance
		local soil_pos=job.field_soil or bootstrap_plan and bootstrap_plan.soil
		local soil_pos_valid=soil_pos and api.is_safe_node_position(soil_pos)
		local soil=soil_pos_valid and core.get_node_or_nil(soil_pos)
		local pos=soil_pos and {x=soil_pos.x,y=soil_pos.y+1,z=soil_pos.z}
		local node=pos and core.get_node_or_nil(pos)
		local def=node and core.registered_nodes[node.name]
		local common=pos and api.near(pos,job.work_pos,0.01) and area and
			area.id==job.area_id and (area.kind=="field_clearance" or
				area.kind=="field") and
			area.actor==job.actor and job.actor==village.setup_actor and
			node and node.name==job.expected.name and def and
			api.is_bootstrap_clearable and api.is_bootstrap_clearable(node) and
			soil and core.get_item_group(soil.name,"soil")==1 and
			api.inside_village(village,soil_pos) and
			not core.is_protected(pos,job.actor) and not core.is_protected(pos,"") and
			not core.is_protected(soil_pos,job.actor) and not core.is_protected(soil_pos,"")
		if job.field_soil then
			return common and def.buildable_to and not def.walkable and
				core.get_item_group(node.name,"flora")>0 and area.kind=="field" and
				api.in_approved_area(village,soil_pos,job.area_id) and
				api.default_wheat_irrigation_near(soil_pos)
		end
		local plan=bootstrap_plan
		return common and plan and plan.area_id==job.area_id and
			plan.soil and api.near(plan.soil,soil_pos,0.01) and
			plan.cover==job.expected.name and area.kind=="field_clearance" and
			api.in_approved_area(village,pos,job.area_id) and
			job.actor==village.setup_actor and node and node.name==job.expected.name and
			api.inside_village(village,plan.soil)
	end
	if job.managed_adapter=="bootstrap_flora" then
		local plan=village and village.bootstrap_clearance
		local area=village and api.area_for(village,job.area_id)
		local node=job.work_pos and core.get_node_or_nil(job.work_pos)
		return plan and area and area.id==plan.area_id and area.kind=="bootstrap_clearance" and
			area.actor==job.actor and api.in_approved_area(village,job.work_pos,job.area_id) and
			plan.origin and plan.bounds and
			job.work_pos.x>=plan.origin.x+plan.bounds.min_x and job.work_pos.x<=plan.origin.x+plan.bounds.max_x and
			job.work_pos.y>=plan.origin.y+plan.bounds.min_y and job.work_pos.y<=plan.origin.y+plan.bounds.max_y and
			job.work_pos.z>=plan.origin.z+plan.bounds.min_z and job.work_pos.z<=plan.origin.z+plan.bounds.max_z and
			api.is_bootstrap_clearable and api.is_bootstrap_clearable(node) and
			not core.is_protected(job.work_pos,job.actor) and not core.is_protected(job.work_pos,"")
	end
	if job.managed_adapter=="room_extension" then
		local plan=village and village.room_extension
		local area=village and api.area_for(village,job.area_id)
		local cut=plan and plan.cuts and plan.cuts[plan.cut_index]
		return plan and plan.id==job.room_extension_id and plan.actor==job.actor and
			area and area.id==plan.area.id and area.kind=="grade" and
			area.actor==job.actor and cut and api.near(cut.pos,job.work_pos,0.01) and
			job.expected and cut.expected.name==job.expected.name and
			(cut.expected.param2 or 0)==(job.expected.param2 or 0) and
			api.in_approved_area(village,job.work_pos,job.area_id) and
			not core.is_protected(job.work_pos,job.actor) and
			not core.is_protected(job.work_pos,"") or false
	end
	if job.managed_adapter=="grade" then
		local plan=village and village.grade_plan
		local area=village and api.area_for(village,job.area_id)
		if not plan or plan.id~=job.grade_plan_id or plan.actor~=job.actor or
				not area or area.kind~="grade" or
				area.actor~=job.actor or job.expected==nil or job.work_pos==nil or
				not api.in_approved_area(village,job.work_pos,job.area_id) then return false end
		for _,cut in ipairs(plan.cuts or {}) do
			if cut.pos.x==job.work_pos.x and cut.pos.y==job.work_pos.y and
					cut.pos.z==job.work_pos.z and cut.expected.name==job.expected.name and
					(cut.expected.param2 or 0)==(job.expected.param2 or 0) then
				return api.inspect_grade_change(job.work_pos,job.actor,"cut")
			end
		end
		return false
	end
	if job.managed_adapter~="snow" then return true end
	if type(job.snow_road_pos)~="table" or
			not api.is_safe_node_position(job.snow_road_pos) then return false end
	local area=village and api.area_for(village,job.area_id)
	local road=core.get_node_or_nil(job.snow_road_pos)
	return area and area.kind=="road" and area.actor==job.actor and
		job.expected and api.is_fresh_snow_node and
		api.is_fresh_snow_node(job.expected.name) and
		job.work_pos and job.snow_road_pos and
		job.work_pos.x==job.snow_road_pos.x and
		job.work_pos.y==job.snow_road_pos.y+1 and
		job.work_pos.z==job.snow_road_pos.z and
		api.in_approved_area(village,job.work_pos,job.area_id) and
		api.is_safe_road_surface(road) and
		(road.param2 or 0)==(job.snow_road_expected or 0) and
		not core.is_protected(job.snow_road_pos,job.actor) and
		not core.is_protected(job.work_pos,job.actor) and
		not core.is_protected(job.snow_road_pos,"") and not core.is_protected(job.work_pos,"")
end

local function pack_results(...)
	return {n=select("#",...),...}
end

local function dig_with_actual_drops(job,object,node)
	local previous = core.get_node_drops
	local previous_minetest = type(minetest)=="table" and minetest.get_node_drops
	local previous_add_item = core.add_item
	local seen
	local actual_drops={}
	local function get_drops(candidate,...)
		local values = previous(candidate,...)
		local name = type(candidate)=="table" and candidate.name or candidate
		local pos = select(4,...)
		if not seen and name==job.expected.name and type(values)=="table" and pos and
				pos.x==job.work_pos.x and pos.y==job.work_pos.y and pos.z==job.work_pos.z then
			seen=true
		end
		return values
	end
	core.get_node_drops=get_drops
	-- Managed harvests journal their drops into resident cargo below. Avoid
	-- creating transient item entities from inside the worker step.
	core.add_item=function(_, item)
		local stack=ItemStack(item)
		if not stack:is_empty() then actual_drops[#actual_drops+1]=stack:to_string() end
		return true
	end
	if type(minetest)=="table" and type(minetest.get_node_drops)=="function" then
		minetest.get_node_drops=get_drops
	end
	local result = pack_results(pcall(core.node_dig,job.work_pos,node,object))
	core.get_node_drops=previous
	core.add_item=previous_add_item
	if type(minetest)=="table" then minetest.get_node_drops=previous_minetest end
	if not result[1] then error(result[2],0) end
	if not result[2] or not seen then return false,"drop capture requires inspection" end
	if (#actual_drops==0 and job.managed_adapter~="bootstrap_flora" and
			job.managed_adapter~="field_flora") or #actual_drops>8 then
		return false,"drop contents require inspection"
	end
	return true,actual_drops
end

local managed_retry_log = {}
local function retarget_lumber_cut(job, object, village_id, resident_id, lease)
	if job.managed_adapter ~= "lumber" or not api.find_reachable_standing or
			not api.retarget_work then return false end
	local origin = object:get_pos()
	local village = village_view(village_id, {
		"boundary", "meeting", "resource_areas", "sector_approach_bounds",
		"sectors", "setup_actor", "stockpile"})
	if not origin or not village then return false end
	-- Migrate saved top-down tree jobs. Earlier lumber jobs target the highest
	-- trunk cell, but the lower logs block a ground-level worker's cut ray. Move
	-- the same leased job to the lowest still-present trunk before retrying.
	if type(job.tree_cells) == "table" and not job.harvest_phase and
			not job.tree_scaffold and type(lease) == "table" and
			api.has_job_lease(village_id, resident_id, job.id, lease.token) then
		local cells = api._copy(job.tree_cells)
		table.sort(cells, function(a, b) return a.y < b.y end)
		local lowest
		for _, cell in ipairs(cells) do
			local node = core.get_node_or_nil(cell)
			if node and node.name == job.expected.name then
				lowest = cell
				break
			end
		end
		if lowest and lowest.y < job.work_pos.y then
			local node = core.get_node_or_nil(lowest)
			local standing = node and api.find_standing(lowest, job.actor, 2)
			if standing and api.line_to_node_clear(standing, lowest) then
				local queued=core.native_village_store_job_fields(village_id,
					job.id, {"work_pos", "expected"})
				if queued and api.has_job_lease(village_id, resident_id,
						job.id, lease.token) then
					local old_work, old_expected = api._copy(queued.work_pos),
						api._copy(queued.expected)
					local new_expected={name=node.name, param2=node.param2 or 0}
					if core.native_village_store_set_job_fields(village_id, job.id,
								{work_pos=api._copy(lowest), expected=new_expected}) then
						if api.retarget_work(object, standing, village_id, resident_id) then
							job.work_pos = api._copy(lowest)
							job.expected = api._copy(new_expected)
							return true
						end
					end
					if not core.native_village_store_set_job_fields(village_id,
								job.id, {work_pos=old_work, expected=old_expected}) then
						core.log("error", "[freeminer_villagers] lumber cut migration " ..
							"rollback failed village=" .. tostring(village_id) ..
							" job=" .. tostring(job.id))
					end
				end
			end
		end
	end
	local old = job.target
	local target = api.find_reachable_standing(origin, job.work_pos, job.actor,
		2, nil, function(candidate)
		return not (old and api.near(candidate, old, 0.01)) and
			not core.is_protected(candidate, job.actor) and
			not core.is_protected(candidate, "") and
			api.resource_standing_allowed(village, job.area_id, job.work_pos,
				candidate) and
			api.line_to_node_clear(candidate, job.work_pos)
	end, 1, 1, 3)
	if not target then return false end
	return api.retarget_work(object, target, village_id, resident_id) == true
end
local function managed_harvest_retry(job, village_id, resident_id, reason)
	local now = core.get_us_time() / 1000000
	local key = tostring(village_id) .. ":" .. tostring(job.id)
	local previous = managed_retry_log[key]
	if not previous or previous.reason ~= reason or now - previous.at >= 10 then
		managed_retry_log[key] = {reason=reason, at=now}
		core.log("action", "[fm_villagers] event=managed_harvest_retry village=" ..
			tostring(village_id) .. " resident=" .. tostring(resident_id) ..
			" job=" .. tostring(job.id) .. " adapter=" ..
			tostring(job.managed_adapter) .. " reason=" .. tostring(reason))
	end
	return "retry"
end

function api.perform_managed_harvest(job,object,village_id,resident_id,lease)
	if job.harvest_phase=="prepared" then return "wait" end
	local carry=api.get_resident_carry(village_id,resident_id)
	if carry.transfer or carry.stack~="" then
		if carry.transfer then api.resolve_transfer(village_id,resident_id,job.actor) end
		return carry.transfer and "wait" or
			managed_harvest_retry(job, village_id, resident_id, "resident cargo is occupied")
	end
	local resident=core.native_village_store_resident(village_id,resident_id)
	if resident and api.resident_inventory_deliverable_count(resident)>0 and
			not api.resident_inventory_has_free_slot(resident) then
		if api.queue_delivery then
			local delivery = api.queue_delivery(village_id,resident_id,
				job.actor or core.native_village_store_field(village_id,
					"setup_actor") or "",nil,true)
			if delivery then return "retry" end
		end
		return managed_harvest_retry(job, village_id, resident_id,
			"inventory delivery could not be queued")
	end
	local checked, check_error=api.check_gather_job(village_id,resident_id,lease.job_id,lease.token)
	local adapter_valid = snow_job_is_valid(village_id, job)
	local sapling_ready=(job.managed_adapter=="lumber" or
		job.managed_adapter=="wheat" or job.managed_adapter=="crop") and
		api.validate_sapling_job_reservation(village_id,resident_id,lease.job_id,lease.token,job.actor)
	if not checked or checked.managed_adapter~=job.managed_adapter or
			not adapter_valid or
			((job.managed_adapter=="lumber" or job.managed_adapter=="wheat" or
				job.managed_adapter=="crop") and not sapling_ready) then
		-- Terrain can change after managed work is planned. Retrying an adapter
		-- whose saved target no longer validates pins the resident to a job that
		-- can never pass inspect_resource_site again. Let its planner survey the
		-- changed site and queue a fresh job.
		local quarry_adapter = job.managed_adapter == "quarry_overburden" or
			job.managed_adapter == "quarry_descent" or
			job.managed_adapter == "quarry_descent_clearance" or
			job.managed_adapter == "quarry_escape"
		local path_repair_adapter = job.managed_adapter == "path_repair_cut" or
			job.managed_adapter == "stuck_path_cut"
		if (quarry_adapter or path_repair_adapter) and
				(check_error == "resource changed" or not adapter_valid) then
			core.log("action", "[fm_villagers] event=managed_harvest_superseded village=" ..
				tostring(village_id) .. " resident=" .. tostring(resident_id) ..
				" job=" .. tostring(lease.job_id) .. " adapter=" ..
				tostring(job.managed_adapter) .. " reason=" ..
				(check_error == "resource changed" and "resource changed" or
					"managed plan no longer validates this work"))
			return "done"
		end
		return managed_harvest_retry(job, village_id, resident_id,
			"lease validation failed: " .. tostring(check_error or
				checked and checked.managed_adapter ~= job.managed_adapter and "adapter changed" or
				not adapter_valid and "managed adapter rejected work" or
				"harvest precondition changed"))
	end
	-- Managed lumber and crop harvests use the same game-defined tool ranking
	-- as ordinary gathering. This lets a resident use a carried axe or hoe
	-- without treating an empty hand as an automatic failure.
	if api.ensure_best_stockpile_dig_tool and
			api.ensure_best_stockpile_dig_tool(checked,object,village_id,resident_id) then
		return managed_harvest_retry(job, village_id, resident_id,
			"waiting to equip a better tool")
	end
	local choice=api.worker_dig_tool and
		api.worker_dig_tool(checked,object,village_id,resident_id)
	if not choice or not choice.available then
		return managed_harvest_retry(job, village_id, resident_id, "no usable dig tool")
	end
	local tool=object:get_wielded_item()
	if choice.source=="inventory" then
		local swapped=api.swap_wield_inventory_slot(village_id,resident_id,
			checked.actor,lease.job_id,lease.token,choice.index,choice.item)
		return swapped and "wait" or "retry"
	elseif choice.source=="hand" and not tool:is_empty() then
		local resident=core.native_village_store_resident(village_id,resident_id)
		local empty_slot
		for index=1,api.resident_inventory_size or 8 do
			if ItemStack(resident and resident.inventory and resident.inventory[index] or ""):is_empty() then
				empty_slot=index
				break
			end
		end
		if not empty_slot then return "retry" end
		local swapped=api.swap_wield_inventory_slot(village_id,resident_id,
			checked.actor,lease.job_id,lease.token,empty_slot,"")
		return swapped and "wait" or "retry"
	end
	local def=core.registered_nodes[checked.expected.name]
	local clear_line=api.line_to_node_clear(object:get_pos(),job.work_pos)
	local quarry_cut=job.managed_adapter=="quarry_descent" and
		api.validate_quarry_descent_cut and
		api.validate_quarry_descent_cut(village_id,job) and
		api.near(object:get_pos(),job.work_pos,2.5)
	local quarry_overburden=job.managed_adapter=="quarry_overburden" and
		api.validate_quarry_overburden_cut and
		api.validate_quarry_overburden_cut(village_id,job) and
		api.near(object:get_pos(),job.work_pos,2.5)
	local quarry_clearance=job.managed_adapter=="quarry_descent_clearance" and
		api.validate_quarry_descent_clearance and
		api.validate_quarry_descent_clearance(village_id,job) and
		api.near(object:get_pos(),job.work_pos,2.5)
	local quarry_escape=job.managed_adapter=="quarry_escape" and
		api.validate_quarry_escape and api.validate_quarry_escape(village_id,job) and
		api.near(object:get_pos(),job.work_pos,2.5)
	-- Bootstrap field preparation intentionally removes solid dirt or other
	-- clearable cover above a surveyed soil node. The adapter validation above
	-- pins this cut to its saved field plan; requiring a ray through the cover
	-- itself makes the only useful close-range approach impossible.
	local field_clearance=job.managed_adapter=="field_flora" and not job.field_soil and
		adapter_valid and api.near(object:get_pos(),job.work_pos,2.5)
	local bootstrap_clearance=job.managed_adapter=="bootstrap_flora" and
		adapter_valid and api.near(object:get_pos(),job.work_pos,2.5)
	local path_repair_cut=job.managed_adapter=="path_repair_cut" and
		api.path_repair_cut_valid and api.path_repair_cut_valid(village_id,job) and
		api.near(object:get_pos(),job.work_pos,2.5)
	local stuck_path_cut=job.managed_adapter=="stuck_path_cut" and
		api.stuck_path_cut_valid and api.stuck_path_cut_valid(village_id,job) and
		api.near(object:get_pos(),job.work_pos,2.5)
	if not def or (not clear_line and not quarry_cut and not quarry_overburden and
			not quarry_clearance and not quarry_escape and not field_clearance and not bootstrap_clearance and
			not path_repair_cut and not stuck_path_cut) then
		if not clear_line and retarget_lumber_cut(job, object, village_id, resident_id,
				lease) then
			return "wait"
		end
		return managed_harvest_retry(job, village_id, resident_id,
			"cut validation failed clear_line=" .. tostring(clear_line) ..
			" quarry_cut=" .. tostring(quarry_cut) ..
			" quarry_overburden=" .. tostring(quarry_overburden) ..
			" clearance=" .. tostring(quarry_clearance) ..
			" field_clearance=" .. tostring(field_clearance) ..
			" bootstrap_clearance=" .. tostring(bootstrap_clearance) ..
			" stuck_path_cut=" .. tostring(stuck_path_cut))
	end
	local params={diggable=true,time=choice.time}
	if type(params.time)~="number" or params.time<0 or params.time>30 then
		return managed_harvest_retry(job, village_id, resident_id, "invalid dig duration")
	end
	local now=core.get_us_time()/1000000
	local progress=started[object]
	if not progress or progress.token~=lease.token or progress.tool~=tool:to_string() then
		started[object]={token=lease.token,tool=tool:to_string(),at=now}
		return "wait"
	end
	if now-progress.at<params.time then return "wait" end
	started[object]=nil
	local node=core.get_node_or_nil(job.work_pos)
	local before=api._item_sources(job.work_pos)
	if not node or not before or not snow_job_is_valid(village_id,job) or
			not api.check_gather_job(village_id,resident_id,lease.job_id,lease.token) then
		return managed_harvest_retry(job, village_id, resident_id,
			"node, drop scan, job plan, or reach changed before dig")
	end
	local following, successor_error=successors(job)
	if following==nil then
		return managed_harvest_retry(job, village_id, resident_id,
			"successor planning failed: " .. tostring(successor_error or "no successors"))
	end
	if job.managed_adapter=="lumber" and type(job.tree_cells)~="table" then
		return managed_harvest_retry(job, village_id, resident_id,
			"lumber job has no saved tree cells")
	end
	local prepared, prepare_error=api.prepare_gather_harvest(village_id,resident_id,
		lease.job_id,lease.token)
	if not prepared then
		return managed_harvest_retry(job, village_id, resident_id,
			"harvest journal preparation failed: " .. tostring(prepare_error))
	end
	local applied,drops=dig_with_actual_drops(job,object,node)
	if not applied then
		core.log("warning","[fm_villagers] harvest requires inspection village="..village_id..
			" job="..lease.job_id.." reason="..tostring(drops))
		return managed_harvest_retry(job, village_id, resident_id,
			"game dig path rejected drop capture: " .. tostring(drops))
	end
	local dispersed, reason = api.disperse_harvest(village_id,
			resident_id,lease,before,drops,following,false,true)
	if not dispersed then
		core.log("warning", "[freeminer_villagers] harvest requires inspection village=" .. village_id ..
				" job=" .. lease.job_id .. " reason=" .. tostring(reason))
		return managed_harvest_retry(job, village_id, resident_id,
			"harvest delivery journal failed: " .. tostring(reason))
	end
	return "done"
end

dofile(core.get_modpath("freeminer_villagers") ..
		"/fm_default_wood_processing.lua")(api, copy, trunks, trees_for_planks,
		production_tools, next_woodlot_search, area_cursor, unmet_stock)
dofile(core.get_modpath("freeminer_villagers") ..
		"/fm_default_crop_planning.lua")(api, is_farming_replant, area_cursor, unmet_stock)
