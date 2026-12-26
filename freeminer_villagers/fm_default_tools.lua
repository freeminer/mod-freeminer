-- Native tool and lumber prerequisite planning for Default Game jobs.
return function(api, trunks, trees_for_planks, copy)
local function village_jobs(id, fields)
	if type(core) == "table" and
			type(core.native_village_store_jobs) == "function" then
		local jobs = core.native_village_store_jobs(id, fields)
		if jobs then return jobs end
	end
	local village = api._load(id)
	return village and village.jobs or nil
end

local function village_view(id, fields)
	if type(core) == "table" and
			type(core.native_village_store_fields) == "function" then
		local view = core.native_village_store_fields(id, fields)
		if view then return view end
	end
	return api._load(id)
end
	local restock_recipes = {
		["wool:white"]={{["farming:cotton"]=4}},
		["default:axe_wood"]={{["default:wood"]=3,["default:stick"]=2}},
		["farming:hoe_wood"]={
			{["default:wood"]=2,["default:stick"]=2},
			{["default:junglewood"]=2,["default:stick"]=2},
			{["default:pine_wood"]=2,["default:stick"]=2},
			{["default:acacia_wood"]=2,["default:stick"]=2},
			{["default:aspen_wood"]=2,["default:stick"]=2},
		},
		["doors:door_wood"]={
			{["default:wood"]=6},{["default:junglewood"]=6},
			{["default:pine_wood"]=6},{["default:acacia_wood"]=6},
			{["default:aspen_wood"]=6},
		},
		["default:stick"]={
			{["default:wood"]=1},{["default:junglewood"]=1},
			{["default:pine_wood"]=1},{["default:acacia_wood"]=1},
			{["default:aspen_wood"]=1},
		},
		["default:torch"]={{["default:coal_lump"]=1,["default:stick"]=1}},
		["stairs:stair_cobble"]={{["default:cobble"]=6}},
		-- Bronze tools are a useful intermediate tier between stone and steel.
		-- Default Game crafts the ingot directly from copper and tin ingots.
		["default:bronze_ingot"]={{["default:copper_ingot"]=8,
			["default:tin_ingot"]=1}},
		-- Furnace output dependencies feed iron ore shortages back into the same
		-- gather and mining planners when a registered tool recipe needs steel.
		["default:steel_ingot"]={{["default:iron_lump"]=1}},
		["default:copper_ingot"]={{["default:copper_lump"]=1}},
		["default:tin_ingot"]={{["default:tin_lump"]=1}},
		["default:gold_ingot"]={{["default:gold_lump"]=1}},
	}
	local furnace_outputs = {
		["default:steel_ingot"] = true,
		["default:copper_ingot"] = true,
		["default:tin_ingot"] = true,
		["default:gold_ingot"] = true,
	}
	local next_tool_bootstrap_log = {}
	local function unmet_stock(shortage)
		return api.unmet_stock_count(shortage)
	end
	local function processing_input_count(job, name)
		if type(job.inputs) == "table" and type(job.inputs[name]) == "number" then
			return job.inputs[name]
		end
		return job.input == name and (job.input_count or 1) or 0
	end

	local function recipes_for_output(name, village)
		if name == "beds:bed_bottom" and core.registered_items["wool:white"] then
			local wood = village.building_wood or "default:wood"
			return {{["wool:white"]=3,[wood]=3}}
		end
		if restock_recipes[name] then return restock_recipes[name] end
		-- Planks should come from the corresponding log whenever the game has
		-- that recipe. Reverse/recycling recipes can otherwise form a dependency
		-- cycle (planks -> slabs -> planks) and starve an active construction bill.
		local tree = trees_for_planks[name]
		if tree and core.registered_items[tree] and
				api.find_processing_recipe(tree, name, 1) then
			return {{[tree]=1}}
		end
		local definition=core.registered_items[name]
		-- Build materials can be craftable nodes as well as tools (for example a
		-- furnace). Use the game's registered normal recipes for every output and
		-- leave unsupported methods, replacements, and group inputs filtered below.
		if not definition or type(core.get_all_craft_recipes)~="function" then return nil end
		local recipes=core.get_all_craft_recipes(name) or {}
		if #recipes>64 then return nil end
		local options={}
		local wood_options={village.building_wood or "default:wood",
			"default:wood","default:junglewood","default:pine_wood",
			"default:acacia_wood","default:aspen_wood"}
		local group_options={
			stick={"default:stick"}, stone={"default:cobble","default:stone",
				"default:stonebrick"}, wood=wood_options,
		}
		for _,recipe in ipairs(recipes) do
			local method=recipe.method or "normal"
			local items=recipe.items
			local replacements=type(recipe.replacements)=="table" and recipe.replacements or {}
			local inputs,valid={},method=="normal" and type(items)=="table" and
				next(replacements)==nil
			if valid then
				for index,item in ipairs(items) do
					if index>20 then valid=false;break end
					if item~="" then
						local group=type(item)=="string" and item:match("^group:(.+)$")
						local matched
						if group then
							for _,candidate in ipairs(group_options[group] or {}) do
								if core.registered_items[candidate] and
									core.get_item_group(candidate,group)>0 then
									matched=candidate
									break
								end
							end
						else
							matched=core.registered_items[item] and item
						end
						if not matched then valid=false;break end
						inputs[matched]=(inputs[matched] or 0)+1
					end
				end
			end
			if valid and next(inputs) and api.find_processing_recipe(inputs,name,1) then
				options[#options+1]=inputs
			end
		end
		return #options>0 and options or nil
	end

	api.tool_recipe_options=function(name,village)
		if type(name)~="string" then return nil end
		return recipes_for_output(name,village or {})
	end

	-- Tell the tool planners whether an ingredient has a route into the village
	-- supply graph. This includes items that need another normal craft step (such
	-- as bronze ingots), furnace outputs, and ores that the gallery miner knows.
	function api.can_source_tool_ingredient(name,village_id,village)
		village=village or village_id and
			village_view(village_id, {"building_wood"}) or {}
		if type(name)~="string" then return false end
		if name=="default:wood" or name=="default:junglewood" or
				name=="default:pine_wood" or name=="default:acacia_wood" or
				name=="default:aspen_wood" or name=="default:stick" or
				name=="default:cobble" or name=="default:stone" then return true end
		for _,drop in pairs(api.gallery_ore_drops or {}) do
			if drop==name then return true end
		end
		if furnace_outputs[name] then
			local furnace=api.get_default_furnace and village_id and
				api.get_default_furnace(village_id)
			local lump=name:gsub("_ingot$","_lump")
			return furnace~=nil and core.registered_items[lump]~=nil
		end
		return recipes_for_output(name,village)~=nil
	end
	local hoe_tiers = {"farming:hoe_wood", "farming:hoe_stone", "farming:hoe_steel"}
	local hoe_tier_by_name = {}
	for index, name in ipairs(hoe_tiers) do hoe_tier_by_name[name] = index end

	function api.is_farming_hoe(value)
		local name
		local value_type = type(value)
		if value_type == "string" then
			name = ItemStack(value):get_name()
		elseif (value_type == "userdata" or value_type == "table") and
				type(value.get_name) == "function" then
			name = value:get_name()
		end
		local definition = name and core.registered_items[name]
		return definition and definition.type == "tool" and
			core.get_item_group(name, "hoe") > 0 and type(definition.on_use) == "function"
	end

	function api.best_stockpile_hoe(village_id, actor)
		local stock = api.get_stockpile(village_id, actor)
		local locks = api.get_stockpile_slot_locks(village_id, actor)
		if not stock or not locks then return nil end
		local best_name, best_tier
		for index, value in ipairs(stock) do
			if not locks[index] and api.is_farming_hoe(value) then
				local name = ItemStack(value):get_name()
				local tier = hoe_tier_by_name[name] or #hoe_tiers + 1
				if not best_name or tier > best_tier or
						(tier == best_tier and name < best_name) then
					best_name, best_tier = name, tier
				end
			end
		end
		return best_name
	end

	function api.next_hoe_upgrade(village_id)
		local village = village_view(village_id,
			{"setup_actor", "residents", "building_wood"})
		if not village or not api.tool_recipe_options then return nil end
		local best_tier = 0
		local function observe(value)
			local stack = ItemStack(value or "")
			local name = stack:get_name()
			if api.is_farming_hoe(stack) then
				best_tier = math.max(best_tier,
					hoe_tier_by_name[name] or #hoe_tiers)
			end
		end
		for _, value in ipairs(api.get_stockpile(village_id,
				village.setup_actor or "") or {}) do observe(value) end
		for resident_id, resident in pairs(village.residents or {}) do
			observe(resident.carried)
			for _, value in ipairs(resident.inventory or {}) do observe(value) end
			local object = api.get_active_resident(village_id, resident_id)
			if object then observe(object:get_wielded_item():to_string()) end
		end
		for tier = best_tier + 1, #hoe_tiers do
			local name = hoe_tiers[tier]
			local recipes = api.tool_recipe_options(name, village)
			if core.registered_items[name] and recipes then
				return name, recipes[1]
			end
		end
		return nil
	end

	local function sword_rank(value)
		local stack=ItemStack(value or "")
		local name=stack:get_name()
		local definition=core.registered_items[name]
		if stack:is_empty() or not definition or definition.type~="tool" or
				core.get_item_group(name,"sword")<=0 then return nil end
		local capabilities=stack:get_tool_capabilities()
		local damage=capabilities and capabilities.damage_groups and
			capabilities.damage_groups.fleshy or 0
		local interval=capabilities and capabilities.full_punch_interval or 1.0
		if type(damage)~="number" or damage<=0 or type(interval)~="number" or
				interval<=0 then return nil end
		return damage,interval,name
	end

	api.sword_rank=sword_rank

	function api.next_sword_upgrade(village_id)
		local village=village_view(village_id,
			{"setup_actor", "residents", "building_wood"})
		if not village or not api.tool_recipe_options then return nil end
		local guards=0
		local best_damage,best_interval=0,math.huge
		local function observe(value)
			local damage,interval=sword_rank(value)
			if damage and (damage>best_damage or
					(damage==best_damage and interval<best_interval)) then
				best_damage,best_interval=damage,interval
			end
		end
		for _,resident in pairs(village.residents or {}) do
			if resident.role=="guard" then guards=guards+1 end
			observe(resident.carried)
			for _,value in ipairs(resident.inventory or {}) do observe(value) end
		end
		for _,value in ipairs(api.get_stockpile(village_id,
				village.setup_actor or "") or {}) do observe(value) end
		for resident_id in pairs(village.residents or {}) do
			local object=api.get_active_resident(village_id,resident_id)
			if object then observe(object:get_wielded_item():to_string()) end
		end
		if guards==0 then return nil end
		local available={}
		for _,value in ipairs(api.get_stockpile(village_id,
				village.setup_actor or "") or {}) do
			local stack=ItemStack(value)
			available[stack:get_name()]=(available[stack:get_name()] or 0)+stack:get_count()
		end
		local candidates={}
		for name,definition in pairs(core.registered_items or {}) do
			if definition.type=="tool" and core.get_item_group(name,"sword")>0 then
				local damage,interval=sword_rank(name)
				local recipes=api.tool_recipe_options(name,village)
				if damage and recipes then
					for _,inputs in ipairs(recipes) do
						local viable=true
						for item,count in pairs(inputs) do
							local source=api.can_source_tool_ingredient and
								api.can_source_tool_ingredient(item,village_id,village)
							if (available[item] or 0)<count and not source then
								viable=false;break
							end
						end
						if viable then
							candidates[#candidates+1]={name=name,damage=damage,
								interval=interval,inputs=inputs}
							break
						end
					end
				end
			end
		end
		table.sort(candidates,function(a,b)
			if a.damage~=b.damage then return a.damage<b.damage end
			if a.interval~=b.interval then return a.interval>b.interval end
			return a.name<b.name
		end)
		for _,candidate in ipairs(candidates) do
			if candidate.damage>best_damage or
					(candidate.damage==best_damage and candidate.interval<best_interval) then
				return candidate.name,candidate.inputs,guards
			end
		end
		return nil
	end

	function api.best_stockpile_sword(village_id,actor)
		local stock=api.get_stockpile(village_id,actor)
		local locks=api.get_stockpile_slot_locks(village_id,actor)
		if not stock or not locks then return nil end
		local best_name,best_damage,best_interval
		for index,value in ipairs(stock) do
			if not locks[index] then
				local damage,interval,name=sword_rank(value)
				if damage and (not best_name or damage>best_damage or
						(damage==best_damage and interval<best_interval)) then
					best_name,best_damage,best_interval=name,damage,interval
				end
			end
		end
		return best_name,best_damage,best_interval
	end

	function api.plan_guard_weapon(village_id)
		local village=village_view(village_id, {"setup_actor", "residents"})
		if not village then return nil end
		local stock_sword,stock_damage,stock_interval=api.best_stockpile_sword(village_id,
			village.setup_actor or "")
		local residents={}
		for resident_id,resident in pairs(village.residents or {}) do
			if resident.role=="guard" then residents[#residents+1]=resident_id end
		end
		table.sort(residents)
		for _,resident_id in ipairs(residents) do
			local resident=village.residents[resident_id]
			local object=api.get_active_resident(village_id,resident_id)
			if object and not resident.transfer and (resident.carried or "")=="" then
				local wielded=object:get_wielded_item():to_string()
				local owned_damage,owned_interval=sword_rank(wielded)
				local owned_name=owned_damage and wielded or nil
				local inventory_name,inventory_damage,inventory_interval
				for _,value in ipairs(resident.inventory or {}) do
					local name=ItemStack(value):get_name()
					local item_damage,item_interval=sword_rank(value)
					if item_damage and (not inventory_damage or
							item_damage>inventory_damage or
							(item_damage==inventory_damage and
							item_interval<inventory_interval)) then
						inventory_name,inventory_damage,inventory_interval=
							name,item_damage,item_interval
					end
				end
				if inventory_damage and (not owned_damage or
						inventory_damage>owned_damage or
						(inventory_damage==owned_damage and
						inventory_interval<owned_interval)) then
					owned_name,owned_damage,owned_interval=inventory_name,
						inventory_damage,inventory_interval
				end
				local sword,damage,interval=owned_name,owned_damage,owned_interval
				if stock_sword and (not damage or stock_damage>damage or
						(stock_damage==damage and stock_interval<interval)) then
					sword,damage,interval=stock_sword,stock_damage,stock_interval
				end
				local held_damage,held_interval=sword_rank(
					object:get_wielded_item():to_string())
				if sword and (not held_damage or damage>held_damage or
						(damage==held_damage and interval<held_interval)) then
					local queued = type(core.native_village_store_has_job_field) ==
						"function" and core.native_village_store_has_job_field(
							village_id, "fetch_tool", "resident", resident_id)
					if not queued then
						return api.queue_tool_pickup(village_id,resident_id,
							village.setup_actor or "",sword)
					end
				end
			end
		end
	end

	local function connect_lumber_chain(village_id, actor, tree, plank, gather_id)
		local fields = {"kind", "actor", "output", "inputs", "input", "input_count",
			"item", "id"}
		local jobs = village_jobs(village_id, fields)
		if not jobs then return false end
		local process_id
		for _, job in ipairs(jobs) do
			local input_count = processing_input_count(job, tree)
			if job.kind == "process" and job.actor == actor and
					ItemStack(job.output or ""):get_name() == plank and input_count > 0 then
				process_id = job.id
				break
			end
		end
		if not process_id then
			local recipe = api.find_processing_recipe(tree, plank, 1)
			if recipe then process_id = api.queue_processing(village_id, actor, recipe) end
			jobs = village_jobs(village_id, fields)
			for _, job in ipairs(jobs or {}) do
				local input_count = processing_input_count(job, tree)
				if job.kind == "process" and job.actor == actor and
						ItemStack(job.output or ""):get_name() == plank and input_count > 0 then
					process_id = job.id
					break
				end
			end
		end
		if not process_id then return false end
		if gather_id then
			local current = village_jobs(village_id, fields)
			local process
			for _, job in ipairs(current or {}) do
				if job.id == process_id then process = job; break end
			end
			local stocks = api.get_stockpile(village_id, actor)
			local locks = api.get_stockpile_slot_locks(village_id, actor)
			local available_logs = 0
			if stocks and locks then
				for index, value in ipairs(stocks) do
					local stack = ItemStack(value)
					if not locks[index] and stack:get_name() == tree then
						available_logs = available_logs + stack:get_count()
					end
				end
			end
			local required_logs = processing_input_count(process or {}, tree)
			if available_logs >= required_logs and api.unlink_existing_job_prerequisite then
				api.unlink_existing_job_prerequisite(village_id, process_id, gather_id)
			elseif api.link_existing_job_prerequisite then
				api.link_existing_job_prerequisite(village_id, process_id, gather_id)
			end
		end
		jobs = village_jobs(village_id, fields)
		for _, job in ipairs(jobs or {}) do
			if job.kind == "build" and job.actor == actor and job.item == plank and
					api.link_existing_job_prerequisite then
				api.link_existing_job_prerequisite(village_id, job.id, process_id)
			end
		end
		return true
	end

	local function axe_dig_time(stack)
		if stack:is_empty() or stack:get_count() ~= 1 or
				core.get_item_group(stack:get_name(), "axe") <= 0 then return nil end
		local node = core.registered_nodes["default:tree"]
		local definition = core.registered_items[stack:get_name()]
		if not node or not definition or definition.type ~= "tool" then return nil end
		local params = core.get_dig_params(node.groups, stack:get_tool_capabilities(),
			stack:get_wear())
		if not params.diggable or type(params.time) ~= "number" or params.time < 0 or
				params.time > 30 then return nil end
		return params.time
	end

	local function best_stockpile_axe(village_id, actor)
		local stock = api.get_stockpile(village_id, actor)
		local locks = api.get_stockpile_slot_locks(village_id, actor)
		if not stock or not locks then return nil end
		local best_name, best_time
		for index, value in ipairs(stock) do
			if not locks[index] then
				local stack = ItemStack(value)
				local time = axe_dig_time(stack)
				local name = stack:get_name()
				if time and (not best_time or time < best_time or
						(time == best_time and name < best_name)) then
					best_name, best_time = name, time
				end
			end
		end
		return best_name, best_time
	end

	local function ensure_lumber_tool(village, gather)
		local village_id, actor = village.id, village.setup_actor or ""
		local tree = gather.expected and gather.expected.name
		local sapling = trunks[tree]
		if not sapling or gather.harvest_phase then return end
		local can_work=false
		local gather_in_progress=false
		local resident_ids = {}
		for resident_id in pairs(village.residents or {}) do
			resident_ids[#resident_ids + 1] = resident_id
		end
		table.sort(resident_ids)
		local free = {}
		local resident_best_time
		for _, resident_id in ipairs(resident_ids) do
			local resident = village.residents[resident_id]
			local object = api.get_active_resident(village_id, resident_id)
			local busy_job = api.get_resident_job and
					api.get_resident_job(village_id, resident_id)
			local busy = api.is_resident_busy(village_id, resident_id)
			local available_for_gather = object and not resident.transfer and
					(resident.carried or "") == "" and
					(not busy or busy_job and busy_job.id == gather.id)
			if busy_job and busy_job.id == gather.id then gather_in_progress=true end
			if available_for_gather then
				local choice = api.worker_dig_tool(gather, object, village_id, resident_id)
				if choice.available then
					can_work = true
					if not resident_best_time or choice.time < resident_best_time then
						resident_best_time = choice.time
					end
				end
				if not busy and object:get_wielded_item():is_empty() then
					free[#free + 1] = resident_id
				end
			end
		end
		-- Never retarget a leased gather job to a second resident just to change
		-- tools. The current worker can finish or release it before equipment is
		-- reassigned on a later planner pass.
		if gather_in_progress then return gather.id end
		local desired_axe=api.next_axe_upgrade and api.next_axe_upgrade(village_id)
		local process_id, fetch_id, fetch_resident, fetch_tool
		for _, job in ipairs(village.jobs or {}) do
			if job.kind == "process" and ItemStack(job.output or ""):get_name() ==
					(desired_axe or "default:axe_wood") then
				process_id = process_id or job.id
			elseif job.kind == "fetch_tool" and job.tool == (desired_axe or "default:axe_wood") then
				fetch_id, fetch_resident, fetch_tool = job.id, job.resident, job.tool
			end
		end
		local upgrade_in_stock=desired_axe and
			api.find_unreserved_stockpile_slot(village_id,actor,desired_axe)
		local stock_axe, stock_axe_time = best_stockpile_axe(village_id, actor)
		local stock_axe_useful = stock_axe and
				(not resident_best_time or stock_axe_time < resident_best_time)
		if can_work and not process_id and not fetch_id and not upgrade_in_stock and
				not stock_axe_useful then return end
		-- Migrate stockpile-start villages created before they were provisioned with
		-- a lumber tool. Without this first axe, logs cannot be harvested to craft
		-- the replacement axe, so the normal recipe graph would be circular.
		if village.stockpile_start and core.registered_items["default:axe_wood"] and
				not process_id and not fetch_id and
				not village.lumber_tool_bootstrap then
			local stock = api.get_stockpile(village_id, actor)
			if not stock then return end
			local axe_count, provisioned = 0, false
			for _, value in ipairs(stock) do
				local stack = ItemStack(value)
				if stack:get_name() == "default:axe_wood" then
					axe_count = axe_count + stack:get_count()
				end
			end
			if axe_count == 0 and village.stockpile then
				local inventory = core.get_meta(village.stockpile):get_inventory()
				local leftover = inventory:add_item("main", ItemStack("default:axe_wood"))
				if leftover:is_empty() then
					axe_count, provisioned = 1, true
				else
					local resident_id = free[1]
					if not resident_id then
						local now = core.get_gametime and core.get_gametime() or 0
						if now >= (next_tool_bootstrap_log[village_id] or 0) then
							next_tool_bootstrap_log[village_id] = now + 60
							core.log("action", "[fm_villagers] event=lumber_tool_bootstrap_wait village=" ..
								village_id .. " reason=stockpile_full_no_idle_resident")
						end
						return
					end
					if type(core.native_village_store_append_job) ~= "function" then
						return
					end
					local id = core.native_village_store_append_job(village_id, {
						kind="fetch_tool", target=copy(village.stockpile), priority=70,
						role=village.residents[resident_id].role,
						resident=resident_id, actor=actor, tool="default:axe_wood",
						bootstrap=true, reach=1.9})
					if not id then return end
					if type(core.native_village_store_set_village_fields) == "function" then
						core.native_village_store_set_village_fields(village_id,
							{lumber_tool_bootstrap=true})
					end
					fetch_id, fetch_resident = id, resident_id
					core.log("action", "[fm_villagers] event=lumber_tool_bootstrap village=" ..
						village_id .. " source=starter_job")
				end
			end
			if axe_count > 0 and
					type(core.native_village_store_set_village_fields) == "function" and
					core.native_village_store_set_village_fields(village_id,
						{lumber_tool_bootstrap=true}) then
				core.log("action", "[fm_villagers] event=lumber_tool_bootstrap village=" ..
					village_id .. " source=" .. (provisioned and "migration" or "stockpile"))
			end
		end
		if not fetch_id and stock_axe and free[1] and
				(not resident_best_time or stock_axe_time < resident_best_time) then
			fetch_id = api.queue_tool_pickup(village_id, free[1], actor, stock_axe)
			if fetch_id then fetch_resident = free[1] end
		end
		-- Lumber production can be the first job that needs a tool. Once wood and
		-- sticks are in storage, create the axe step here instead of relying on the
		-- general restock planner to discover it while this harvest is blocked.
		if not process_id and not fetch_id and not desired_axe then
			local available, stock = {}, api.get_stockpile(village_id, actor) or {}
			local locks = api.get_stockpile_slot_locks(village_id, actor) or {}
			for index, value in ipairs(stock) do
				if not locks[index] then
					local stack = ItemStack(value)
					if not stack:is_empty() then
						available[stack:get_name()] = (available[stack:get_name()] or 0) + stack:get_count()
					end
				end
			end
			if available["default:wood"] and available["default:wood"] >= 3 and
					available["default:stick"] and available["default:stick"] >= 2 then
				local recipe = api.find_processing_recipe(
					{["default:wood"]=3,["default:stick"]=2}, "default:axe_wood", 1)
				if recipe then process_id = api.queue_processing(village_id, actor, recipe) end
			end
		end
		local targets = copy(village.stock_targets or {})
		local residents = #resident_ids
		local target_changed = false
		for item, needed in pairs({["default:wood"] = 3, ["default:stick"] = 2,
				["default:axe_wood"] = 1}) do
			if core.registered_items[item] then
				local current = type(targets[item]) == "table" and targets[item] or
					{base=0,per_resident=0}
				local base = tonumber(current.base) or 0
				local per_resident = tonumber(current.per_resident) or 0
				if base + per_resident * residents < needed then
					current.base = math.max(base, math.ceil(needed - per_resident * residents))
					current.per_resident = per_resident
					targets[item] = current
					target_changed = true
				end
			end
		end
		if target_changed then api.set_stock_targets(village_id, targets) end
		if can_work and not process_id and not fetch_id and not upgrade_in_stock then return end
		if fetch_id then
			local resident_id = fetch_resident
			if not resident_id and #free > 0 then resident_id = free[1] end
			if resident_id then
				local current = core.native_village_store_job_fields(
						village_id, gather.id, {"harvest_phase"})
					if current and not current.harvest_phase then
						core.native_village_store_set_job_fields(village_id,
							gather.id, {resident=resident_id})
					end
				if process_id and desired_axe and fetch_tool == desired_axe then
					api.link_existing_job_prerequisite(village_id, fetch_id, process_id)
				end
				api.link_existing_job_prerequisite(village_id, gather.id, fetch_id)
			end
			return fetch_id
		end
		if #free > 0 and (process_id or upgrade_in_stock or
				(not desired_axe and api.find_unreserved_stockpile_slot(
					village_id, actor, "default:axe_wood"))) then
			fetch_id = api.queue_tool_pickup(village_id, free[1], actor,
				desired_axe or "default:axe_wood")
			if fetch_id then
				local current = core.native_village_store_job_fields(
						village_id, gather.id, {"harvest_phase"})
					if current and not current.harvest_phase then
						core.native_village_store_set_job_fields(village_id,
							gather.id, {resident=free[1]})
					end
				if process_id then api.link_existing_job_prerequisite(village_id, fetch_id, process_id) end
				api.link_existing_job_prerequisite(village_id, gather.id, fetch_id)
			end
		end
		return process_id or fetch_id
	end
		return {
			connect_lumber_chain = connect_lumber_chain,
			ensure_lumber_tool = ensure_lumber_tool,
			furnace_outputs = furnace_outputs,
			recipes_for_output = recipes_for_output,
		}
end
