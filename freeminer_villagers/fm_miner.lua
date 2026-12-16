-- Replenish mining equipment and find a quarry for existing settlements.
local api = freeminer_villagers
local woods = {"default:wood", "default:junglewood", "default:pine_wood",
	"default:acacia_wood", "default:aspen_wood"}
local quarry_soil = {
	["default:dirt"] = true,
	["default:dirt_with_grass"] = true,
	["default:dirt_with_dry_grass"] = true,
	["default:dirt_with_snow"] = true,
}
local next_quarry_search = {}

local function queued_quarry_overburden(village)
	for _, job in ipairs(village.jobs or {}) do
		if job.managed_adapter == "quarry_overburden" then return job.id end
	end
end

local function queue_quarry_overburden(village_id, village, area)
	if not area or area.kind ~= "stone" or not area.min or not area.max then return end
	local existing = queued_quarry_overburden(village)
	if existing then return existing end
	local origin = api.find_standing(village.meeting, village.setup_actor or "")
	if not origin then return nil, "no reachable meeting stance" end
	local stone_matches, covered_stone, reachable_caps = 0, 0, 0
	local sample_stone
	local queue_error
	for x = area.min.x, area.max.x do
		for z = area.min.z, area.max.z do
			for y = area.max.y - 1, area.min.y, -1 do
				local stone_pos = {x=x,y=y,z=z}
				local stone = core.get_node_or_nil(stone_pos)
				if stone and stone.name == "default:stone" then
					stone_matches = stone_matches + 1
					if not sample_stone then
						local cap = core.get_node_or_nil({x=x,y=y+1,z=z})
						sample_stone = core.pos_to_string(stone_pos) .. ":" ..
							tostring(cap and cap.name)
					end
				end
				if stone and stone.name == "default:stone" then
					local top_y = y + 1
					local cap = core.get_node_or_nil({x=x,y=top_y,z=z})
					local depth = 0
					while cap and quarry_soil[cap.name] and depth < 8 and
							top_y <= area.max.y do
						depth = depth + 1
						top_y = top_y + 1
						cap = core.get_node_or_nil({x=x,y=top_y,z=z})
					end
					local work = {x=x,y=top_y-1,z=z}
					local node = core.get_node_or_nil(work)
					local above = core.get_node_or_nil({x=x,y=work.y+1,z=z})
					-- Remove only the uppermost exposed soil node above this stone
					-- seam. Repeated passes peel a deep cap from the surface downward;
					-- they never dig a vertical shaft from below the cap.
					if depth > 0 then covered_stone = covered_stone + 1 end
					if depth >= 1 and depth <= 8 and node and quarry_soil[node.name] and above and
							above.name == "air" then
						local standing = api.find_standing(work, area.actor)
						if standing and api.find_reachable_standing then
							standing = api.find_reachable_standing(origin, work, area.actor,
								1, nil, nil, 1, 2)
						end
						if standing and not core.is_protected(work, area.actor) and
								not core.is_protected(work, "") then
							reachable_caps = reachable_caps + 1
							local job = api.queue_gather(village_id, area.id, work, standing,
								node.name, true, node.name,
								{adapter="quarry_overburden",role="miner",priority=90})
							if job then return job end
							queue_error = "gather queue rejected exposed cap"
						end
					end
				end
			end
		end
	end
	local reason = queue_error or string.format(
		"no accessible exposed cap (stone=%d covered=%d reachable=%d bounds=%s..%s sample=%s)",
		stone_matches, covered_stone, reachable_caps, core.pos_to_string(area.min),
		core.pos_to_string(area.max), tostring(sample_stone))
	core.log("action", "[fm_villagers] event=quarry_overburden_survey village=" ..
		tostring(village_id) .. " area=" .. tostring(area.id) .. " result=none reason=" .. reason)
	return nil, reason
end

local function link_stone_jobs(village_id, fetch_id, process_id)
	local village = api.get(village_id)
	if not village or not api.link_existing_job_prerequisite then
		return false
	end
	if fetch_id and process_id then
		api.link_existing_job_prerequisite(village_id, fetch_id, process_id)
	end
	local stone_areas = {}
	for _, area in ipairs(village.resource_areas or {}) do
		if area.kind == "stone" then stone_areas[area.id] = true end
	end
	local first_stone_gather
	for _, job in ipairs(village.jobs or {}) do
		local output = job.drop_name or job.expected and job.expected.name
		local stone_work = job.kind == "gather" and job.expected and
				job.expected.name == "default:stone"
		local ore_work = job.kind == "gather" and job.expected and
				api.gallery_ore_drops and
				api.gallery_ore_drops[job.expected.name] == output
		if (stone_work or ore_work) and stone_areas[job.area_id] and
				not job.harvest_phase then
			if stone_work and job.managed_adapter ~= "quarry_descent" then
				first_stone_gather = first_stone_gather or job.id
			end
			if fetch_id then
				api.link_existing_job_prerequisite(village_id, job.id, fetch_id)
			end
		end
	end
	if first_stone_gather then
		local current = api.get(village_id)
		for _, build in ipairs(current and current.jobs or {}) do
			if build.kind == "build" and build.item == "default:cobble" then
				api.link_existing_job_prerequisite(village_id, build.id, first_stone_gather)
				break
			end
		end
	end
	return true
end

local function stone_dig_time(stack)
	if stack:is_empty() or stack:get_count() ~= 1 then return nil end
	local definition = core.registered_items[stack:get_name()]
	local stone = core.registered_nodes["default:stone"]
	if not definition or definition.type ~= "tool" or not stone or
			core.get_item_group(stack:get_name(),"pickaxe")<=0 then return nil end
	local params = core.get_dig_params(stone.groups, stack:get_tool_capabilities(),
		stack:get_wear())
	if not params.diggable or type(params.time) ~= "number" or params.time < 0 or
			params.time > 30 then return nil end
	local hand_params = core.get_dig_params(stone.groups,
		ItemStack(""):get_tool_capabilities(), 0)
	if hand_params and hand_params.diggable and params.time >= hand_params.time then
		return nil
	end
	return params.time
end

local function shovel_dig_time(stack)
	local name=stack:get_name()
	local definition=core.registered_items[name]
	local dirt=core.registered_nodes["default:dirt"]
	if not definition or definition.type~="tool" or not dirt or
			core.get_item_group(name,"shovel")<=0 then return nil end
	local params=core.get_dig_params(dirt.groups,stack:get_tool_capabilities(),
		stack:get_wear())
	if not params.diggable or type(params.time)~="number" or params.time<0 or
			params.time>30 then return nil end
	local hand=core.get_dig_params(dirt.groups,
		ItemStack(""):get_tool_capabilities(),0)
	if hand and hand.diggable and params.time>=hand.time then return nil end
	return params.time
end

local function best_stockpile_stone_tool(village_id, actor)
	local stock = api.get_stockpile(village_id, actor)
	local locks = api.get_stockpile_slot_locks(village_id, actor)
	if not stock or not locks then return nil end
	local best_name, best_time
	for index, value in ipairs(stock) do
		if not locks[index] then
			local stack = ItemStack(value)
			local time = stone_dig_time(stack)
			local name = stack:get_name()
			if time and (not best_time or time < best_time or
					(time == best_time and name < best_name)) then
				best_name, best_time = name, time
			end
		end
	end
	return best_name,best_time
end

-- Return the next registered Default Game pick recipe better than any pick
-- already owned by the village. The production planner raises that recipe's
-- ingredient targets, so gathering and smelting become real prerequisites.
function api.next_pickaxe_upgrade(village_id)
	local village=api._load(village_id)
	if not village or not api.tool_recipe_options then return nil end
	local stock=api.get_stockpile(village_id,village.setup_actor or "") or {}
	local owned_counts,best_owned_time={},nil
	local function observe(value)
		local stack=ItemStack(value or "")
		if not stack:is_empty() then
			local name=stack:get_name()
			owned_counts[name]=(owned_counts[name] or 0)+stack:get_count()
			local time=stone_dig_time(stack)
			if time and (not best_owned_time or time<best_owned_time) then
				best_owned_time=time
			end
		end
	end
	for _,value in ipairs(stock) do observe(value) end
	for resident_id,resident in pairs(village.residents or {}) do
		observe(resident.carried)
		for _,value in ipairs(resident.inventory or {}) do observe(value) end
		local object=api.get_active_resident(village_id,resident_id)
		if object then observe(object:get_wielded_item():to_string()) end
	end
	local available={}
	for _,value in ipairs(stock) do
		local stack=ItemStack(value)
		local name=stack:get_name()
		available[name]=(available[name] or 0)+stack:get_count()
	end
	local supported={
		["default:wood"]=true,["default:junglewood"]=true,
		["default:pine_wood"]=true,["default:acacia_wood"]=true,
		["default:aspen_wood"]=true,["default:stick"]=true,
		["default:cobble"]=true,["default:stone"]=true,
	}
	local candidates={}
	for name,definition in pairs(core.registered_items or {}) do
		if definition.type=="tool" and core.get_item_group(name,"pickaxe")>0 then
			local stack=ItemStack(name)
			local time=stone_dig_time(stack)
			local recipes=api.tool_recipe_options(name,village)
			if time and recipes then
				for _,inputs in ipairs(recipes) do
					local viable=true
					for item,count in pairs(inputs) do
						local can_source=api.can_source_tool_ingredient and
							api.can_source_tool_ingredient(item,village_id,village) or
							supported[item] or
							(item=="default:steel_ingot" and
							api.queue_default_cooking_recipe and
							api.get_default_furnace and
							api.get_default_furnace(village_id) and
							core.registered_items["default:iron_lump"])
						if item=="default:mese_crystal" or item=="default:diamond" then
							can_source=false
							for _,drop in pairs(api.gallery_ore_drops or {}) do
								if drop==item then can_source=true;break end
							end
						end
						if (available[item] or 0)<count and not can_source then
							viable=false;break
						end
					end
					if viable then
						candidates[#candidates+1]={name=name,time=time,inputs=inputs}
						break
					end
				end
			end
		end
	end
	table.sort(candidates,function(a,b)
		if a.time~=b.time then return a.time>b.time end
		return a.name<b.name
	end)
	for _,candidate in ipairs(candidates) do
		if not best_owned_time or candidate.time<best_owned_time then
			return candidate.name,candidate.inputs
		end
	end
	return nil
end

-- Axe recipes use the same production graph as picks. Compare registered axe
-- capabilities against tools already held by residents or available in stock.
function api.next_axe_upgrade(village_id)
	local village=api._load(village_id)
	if not village or not api.tool_recipe_options then return nil end
	local best_owned_time
	local function observe(value)
		local stack=ItemStack(value or "")
		local def=core.registered_items[stack:get_name()]
		local node=core.registered_nodes["default:tree"]
		if not def or def.type~="tool" or not node or
				core.get_item_group(stack:get_name(),"axe")<=0 then return end
		local params=core.get_dig_params(node.groups,stack:get_tool_capabilities(),stack:get_wear())
		if params.diggable and type(params.time)=="number" and
				(not best_owned_time or params.time<best_owned_time) then
			best_owned_time=params.time
		end
	end
	for _,value in ipairs(api.get_stockpile(village_id,village.setup_actor or "") or {}) do observe(value) end
	for resident_id,resident in pairs(village.residents or {}) do
		observe(resident.carried)
		for _,value in ipairs(resident.inventory or {}) do observe(value) end
		local object=api.get_active_resident(village_id,resident_id)
		if object then observe(object:get_wielded_item():to_string()) end
	end
	local stock={}
	for _,value in ipairs(api.get_stockpile(village_id,village.setup_actor or "") or {}) do
		local stack=ItemStack(value)
		stock[stack:get_name()]=(stock[stack:get_name()] or 0)+stack:get_count()
	end
	local sourceable={
		["default:wood"]=true,["default:junglewood"]=true,
		["default:pine_wood"]=true,["default:acacia_wood"]=true,
		["default:aspen_wood"]=true,["default:stick"]=true,
		["default:cobble"]=true,["default:stone"]=true,
	}
	local candidates={}
	for name,def in pairs(core.registered_items or {}) do
		if def.type=="tool" and core.get_item_group(name,"axe")>0 then
			local node=core.registered_nodes["default:tree"]
			local params=node and core.get_dig_params(node.groups,ItemStack(name):get_tool_capabilities(),0)
			local recipes=api.tool_recipe_options(name,village)
			if params and params.diggable and type(params.time)=="number" and recipes then
				for _,inputs in ipairs(recipes) do
					local viable=true
					for item,count in pairs(inputs) do
						local source=api.can_source_tool_ingredient and
							api.can_source_tool_ingredient(item,village_id,village) or
							sourceable[item] or
							(item=="default:steel_ingot" and
							api.queue_default_cooking_recipe and
							api.get_default_furnace and
							api.get_default_furnace(village_id) and
							core.registered_items["default:iron_lump"])
						if item=="default:mese_crystal" or item=="default:diamond" then
							source=false
							for _,drop in pairs(api.gallery_ore_drops or {}) do
								if drop==item then source=true;break end
							end
						end
						if (stock[item] or 0)<count and not source then
							viable=false;break
						end
					end
					if viable then
						candidates[#candidates+1]={name=name,time=params.time,inputs=inputs}
						break
					end
				end
			end
		end
	end
	table.sort(candidates,function(a,b)
		if a.time~=b.time then return a.time>b.time end
		return a.name<b.name
	end)
	for _,candidate in ipairs(candidates) do
		if not best_owned_time or candidate.time<best_owned_time then
			return candidate.name,candidate.inputs
		end
	end
end

-- Better shovels make house plots, room openings, and construction sites
-- cheaper to prepare. Keep the chosen recipe's real inputs in the shared graph.
function api.next_shovel_upgrade(village_id)
	local village=api._load(village_id)
	if not village or not api.tool_recipe_options then return nil end
	local best_owned_time
	local function observe(value)
		local stack=ItemStack(value or "")
		local time=shovel_dig_time(stack)
		if time and (not best_owned_time or time<best_owned_time) then
			best_owned_time=time
		end
	end
	for _,value in ipairs(api.get_stockpile(village_id,
			village.setup_actor or "") or {}) do observe(value) end
	for resident_id,resident in pairs(village.residents or {}) do
		observe(resident.carried)
		for _,value in ipairs(resident.inventory or {}) do observe(value) end
		local object=api.get_active_resident(village_id,resident_id)
		if object then observe(object:get_wielded_item():to_string()) end
	end
	local stock={}
	for _,value in ipairs(api.get_stockpile(village_id,
			village.setup_actor or "") or {}) do
		local stack=ItemStack(value)
		stock[stack:get_name()]=(stock[stack:get_name()] or 0)+stack:get_count()
	end
	local supported={
		["default:wood"]=true,["default:junglewood"]=true,
		["default:pine_wood"]=true,["default:acacia_wood"]=true,
		["default:aspen_wood"]=true,["default:stick"]=true,
		["default:cobble"]=true,["default:stone"]=true,
	}
	local candidates={}
	for name,definition in pairs(core.registered_items or {}) do
		if definition.type=="tool" and core.get_item_group(name,"shovel")>0 then
			local time=shovel_dig_time(ItemStack(name))
			local recipes=api.tool_recipe_options(name,village)
			if time and recipes then
				for _,inputs in ipairs(recipes) do
					local viable=true
					for item,count in pairs(inputs) do
						local source=api.can_source_tool_ingredient and
							api.can_source_tool_ingredient(item,village_id,village) or
							supported[item] or
							(item=="default:steel_ingot" and
							api.queue_default_cooking_recipe and
							api.get_default_furnace and
							api.get_default_furnace(village_id) and
							core.registered_items["default:iron_lump"])
						if item=="default:mese_crystal" or item=="default:diamond" then
							source=false
							for _,drop in pairs(api.gallery_ore_drops or {}) do
								if drop==item then source=true;break end
							end
						end
						if (stock[item] or 0)<count and not source then
							viable=false;break
						end
					end
					if viable then
						candidates[#candidates+1]={name=name,time=time,inputs=inputs}
						break
					end
				end
			end
		end
	end
	table.sort(candidates,function(a,b)
		if a.time~=b.time then return a.time>b.time end
		return a.name<b.name
	end)
	for _,candidate in ipairs(candidates) do
		if not best_owned_time or candidate.time<best_owned_time then
			return candidate.name,candidate.inputs
		end
	end
	return nil
end

local function queued_tool_job(village, kind, resident_id)
	for _, job in ipairs(village and village.jobs or {}) do
		local name = kind == "process" and
			ItemStack(job.output or ""):get_name() or job.tool
		local matches = job.kind == kind and
			stone_dig_time(ItemStack(name or "")) ~= nil
		if matches and (not resident_id or job.resident == resident_id) then
			return job.id, name
		end
	end
end

local function ensure_pickaxe_material_targets(village)
	if best_stockpile_stone_tool(village.id, village.setup_actor or "") or
			api.find_unreserved_stockpile_slot(village.id, village.setup_actor or "",
			"default:pick_wood") or queued_tool_job(village, "process") or
			queued_tool_job(village, "fetch_tool") then return end
	local targets = api._copy(village.stock_targets or {})
	local residents = 0
	for _ in pairs(village.residents or {}) do residents = residents + 1 end
	local changed = false
	for item, needed in pairs({["default:wood"] = 3, ["default:stick"] = 2}) do
		if core.registered_items[item] then
			local current = type(targets[item]) == "table" and targets[item] or
				{base=0,per_resident=0}
			local base = tonumber(current.base) or 0
			local per_resident = tonumber(current.per_resident) or 0
			if base + per_resident * residents < needed then
				current.base = math.max(base, math.ceil(needed - per_resident * residents))
				current.per_resident = per_resident
				targets[item] = current
				changed = true
			end
		end
	end
	if changed then api.set_stock_targets(village.id, targets) end
end

function api.plan_mining_supplies(id)
	local village = api.get(id)
	if not village then return nil, "village unavailable" end
	if not village.stockpile_start then return nil, "village has no stockpile-start supply plan" end
	if village.alarm then return nil, "village alarm active" end
	local actor = village.setup_actor or ""
	local shortages = api.get_stock_shortages(id, actor)
	if not shortages then return nil, "stockpile shortage data unavailable" end
	local need, need_cobble, need_ore = false, false, false
	local needed_ore_drops = {}
	for _, shortage in ipairs(shortages) do
		local ore_needed = false
		for _, drop in pairs(api.gallery_ore_drops or {}) do
			if shortage.name == drop then ore_needed = true; break end
		end
		if (shortage.pending_transfers or 0) == 0 and
				(shortage.name == "default:cobble" or
				shortage.name == "default:gravel" or ore_needed) and
				api.unmet_stock_count(shortage) > 0 then
			need = true
			need_cobble = need_cobble or shortage.name == "default:cobble"
			need_ore = need_ore or ore_needed
			if ore_needed then needed_ore_drops[shortage.name] = true end
		end
	end
	if not need then return nil, "no unmet cobble, gravel, or ore stock target" end
	if not need_cobble and not need_ore then
		return nil, "only gravel shortage; no mining work planned"
	end

	local descent_job
	if need_cobble and api.plan_quarry_descent then
		descent_job = api.plan_quarry_descent(village)
		village = api.get(id)
	end
	local quarry
	local stone_area_ids = {}
	for _, area in ipairs(village.resource_areas or {}) do
		if area.kind == "stone" then
			stone_area_ids[area.id] = true
			if not quarry and area.id ~= api.quarry_descent_area_id then quarry = area end
		end
	end
	local stone_job_pending = false
	for _, job in ipairs(village.jobs or {}) do
		local actively_claimed = job.harvest_phase ~= nil or job.resident ~= nil
		if not actively_claimed and job.kind == "gather" and
				stone_area_ids[job.area_id] and api.get_resident_job then
			for resident_id in pairs(village.residents or {}) do
				local resident_job = api.get_resident_job(id, resident_id)
				if resident_job and resident_job.id == job.id then
					for _, worker in ipairs(api._active_workers or {}) do
						if worker.village == id and worker.resident == resident_id and
								worker.travel and worker.travel.job.id == job.id and
								core.get_us_time() / 1000000 - worker.started < 60 then
							actively_claimed = true
							break
						end
					end
					if actively_claimed then break end
				end
			end
		end
		if actively_claimed and job.kind == "gather" and stone_area_ids[job.area_id] and
				job.expected and (job.expected.name == "default:stone" or
					api.gallery_ore_drops and api.gallery_ore_drops[job.expected.name]) then
			stone_job_pending = true
			break
		end
	end
	if not descent_job and not stone_job_pending and api.find_auto_quarry and
			#(village.resource_areas or {}) < 8 then
		local now = core.get_us_time() / 1000000
		if now >= (next_quarry_search[id] or 0) then
			-- Quarry surveys are intentionally incremental and bounded, so retry
			-- often enough to finish the scan in a useful time. A one minute
			-- delay per 8k probes made an unclaimed stone shortage look like idle
			-- villagers for many minutes.
			next_quarry_search[id] = now + 10
			local candidate = api.find_auto_quarry(village.meeting, actor,
				village.resource_areas or {})
			if candidate then
				local areas = api._copy(village.resource_areas or {})
				areas[#areas + 1] = candidate
				if api.set_resource_areas(id, areas) then
					quarry = candidate
					core.log("action", "[fm_villagers] event=quarry_expansion village=" ..
						tostring(id) .. " area=" .. tostring(candidate.id) .. " bounds=" ..
						core.pos_to_string(candidate.min) .. ".." .. core.pos_to_string(candidate.max))
				end
			end
		end
	end
	if not descent_job and not quarry then
		return nil, #(village.resource_areas or {}) >= 8 and
			"no stone area and resource area limit reached" or
			"no registered stone area; automatic quarry survey found no site yet"
	end
	if quarry and not descent_job then
		local overburden_job = queue_quarry_overburden(id, village, quarry)
		if overburden_job then return overburden_job end
	end
	local probe = {kind="gather", expected={name="default:stone"}, drop_name="default:cobble"}
	local free, resident_best_time = {}, nil
	local stone_area_ids = {}
	for _, area in ipairs(village.resource_areas or {}) do
		if area.kind == "stone" then stone_area_ids[area.id] = true end
	end
	for resident_id, resident in pairs(village.residents or {}) do
		local object = api.get_active_resident(id, resident_id)
		local busy = api.is_resident_busy(id, resident_id)
		local busy_job = busy and api.get_resident_job and
				api.get_resident_job(id, resident_id)
		local busy_stone = busy_job and busy_job.kind == "gather" and
				busy_job.expected and busy_job.expected.name == "default:stone" and
				busy_job.drop_name == "default:cobble" and
				stone_area_ids[busy_job.area_id]
		local busy_ore = busy_job and busy_job.kind == "gather" and
				busy_job.expected and api.gallery_ore_drops and
				api.gallery_ore_drops[busy_job.expected.name] ==
					(busy_job.drop_name or busy_job.expected.name) and
				needed_ore_drops[busy_job.drop_name or
					api.gallery_ore_drops[busy_job.expected.name]] and
				stone_area_ids[busy_job.area_id]
		local busy_miner = need_cobble and busy_stone or need_ore and busy_ore
		local available = object and not resident.transfer and
				(not resident.carried or resident.carried == "") and
				(not busy or busy_miner)
		if available then
			local choice=api.worker_dig_tool(probe,object,id,resident_id)
			if choice.available and (not resident_best_time or choice.time<resident_best_time) then
				resident_best_time=choice.time
			end
		end
		if available and not busy and object:get_wielded_item():is_empty() then
			free[#free + 1] = resident_id
		end
	end
	table.sort(free)
	local process_id, process_tool = queued_tool_job(village, "process")
	local fetch_id, fetch_tool = queued_tool_job(village, "fetch_tool")
	if fetch_id then
		link_stone_jobs(id, fetch_id,
			process_tool == fetch_tool and process_id or nil)
		return fetch_id
	end
	local stock_tool,stock_tool_time=best_stockpile_stone_tool(id,actor)
	if stock_tool and free[1] and
			(not resident_best_time or stock_tool_time<resident_best_time) then
		fetch_id=api.queue_tool_pickup(id,free[1],actor,stock_tool)
		if fetch_id then
			link_stone_jobs(id,fetch_id,
				process_tool==stock_tool and process_id or nil)
		end
		return fetch_id
	end
	if process_id and free[1] then
		fetch_id=api.queue_tool_pickup(id,free[1],actor,process_tool)
		if fetch_id then link_stone_jobs(id,fetch_id,process_id) end
		return process_id
	end
	if resident_best_time then
		link_stone_jobs(id)
		return nil, "resident already has a usable pickaxe; waiting for gather survey"
	end
	if #free == 0 then return nil, "no idle resident can fetch or craft a pickaxe" end
	local stock = api.get_stockpile(id, actor)
	local locks = api.get_stockpile_slot_locks(id, actor)
	if not stock or not locks then return nil, "stockpile inventory unavailable" end
	local best_tool = stock_tool
	if best_tool then
		fetch_id = api.queue_tool_pickup(id, free[1], actor, best_tool)
		if fetch_id then
			link_stone_jobs(id, fetch_id,
				process_tool == best_tool and process_id or nil)
		end
		return fetch_id
	end
	ensure_pickaxe_material_targets(village)
	if process_id then return process_id end
	local available = {}
	for index, value in ipairs(stock) do
		local stack = ItemStack(value)
		if not locks[index] and not stack:is_empty() then
			local name = stack:get_name()
			available[name] = (available[name] or 0) + stack:get_count()
		end
	end
	for _, wood in ipairs(woods) do
		local count = available[wood] or 0
		if count >= 3 and (available["default:stick"] or 0) >= 2 then
			local recipe = api.find_processing_recipe({[wood]=3, ["default:stick"]=2}, "default:pick_wood")
			if recipe then
				process_id = api.queue_processing(id, actor, recipe)
				if process_id then
					fetch_id = api.queue_tool_pickup(id, free[1], actor, "default:pick_wood")
					if fetch_id then link_stone_jobs(id, fetch_id, process_id) end
					return process_id
				end
			end
		elseif count >= 4 and (available["default:stick"] or 0) < 2 then
			local recipe = api.find_processing_recipe(wood, "default:stick", 1)
			if recipe then return api.queue_processing(id, actor, recipe) end
		end
	end
	return nil, "no pickaxe in stock and no complete wood pick recipe available"
end
