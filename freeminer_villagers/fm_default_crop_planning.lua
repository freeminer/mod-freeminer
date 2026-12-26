-- Crop-field surveys and managed crop job admission.
return function(api, is_farming_replant, area_cursor, unmet_stock)
local function crop_view(id, fields)
	if type(core) == "table" and
			type(core.native_village_store_fields) == "function" then
		local view = core.native_village_store_fields(id, fields)
		if view then return view end
	end
	return api._load(id)
end
function api.plan_default_wheat_harvest(id)
	local village=crop_view(id,{"jobs", "residents", "resource_areas"})
	if not village then return end
	local managed_count=0
	for _,job in ipairs(village.jobs) do
		if job.managed_adapter=="wheat" or job.managed_adapter=="crop" then
			managed_count=managed_count+1
		elseif not job.returning_seed and (is_farming_replant(job) or job.kind=="fetch_wheat_seed" or
				job.kind=="plant_crop" or job.kind=="fetch_crop_seed" or
				job.kind=="prepare_soil" or
				(job.kind=="plant_wheat" and job.plant_phase~="committed")) then return end
	end
	local resident_count=0
	for _ in pairs(village.residents or {}) do resident_count=resident_count+1 end
	local harvest_limit=math.min(4,math.max(1,resident_count))
	if managed_count>=harvest_limit then return end
	-- A worker carrying planting seed cannot take a gather job. Finish using
	-- that seed before admitting a harvest that would block the field planner.
	local returning = {}
	for _,job in ipairs(village.jobs) do
		if job.returning_seed and job.resident then returning[job.resident] = true end
	end
	for id,resident in pairs(village.residents or {}) do
		if resident.carried and resident.carried ~= "" and
				not returning[id] and ItemStack(resident.carried):get_name()=="farming:seed_wheat" then return end
	end
	for _,area in ipairs(village.resource_areas or {}) do
		if managed_count<harvest_limit and area.kind=="field" and
				api.find_unreserved_stockpile_slot(id,area.actor,"farming:seed_wheat") then
			local state=area_cursor("crop",id,area)
			local survey=api.survey_default_wheat_field(id,area.id,state.cursor,32)
			if survey then
				state.cursor=survey.next_cursor or 0
				for _,entry in ipairs(survey.mature) do
					local jid=api.queue_wheat_harvest(id,area.id,entry.soil,true)
					if jid then
						managed_count=managed_count+1
						if managed_count>=harvest_limit then return jid end
					end
				end
			end
		end
	end
	local farming_mod = rawget(_G, "farming")
	if not (farming_mod and farming_mod.registered_plants) then return end
	local crops_by_harvest = {}
	for node_name in pairs(core.registered_nodes or {}) do
		local modname, plantname, stage = node_name:match("^([%w_-]+):([%w_-]+)_(%d+)$")
		local plant = plantname and farming_mod.registered_plants[plantname]
		local seed = modname and modname .. ":seed_" .. plantname
		local harvest = modname and modname .. ":" .. plantname
		if plant and tonumber(stage) == plant.steps and core.registered_nodes[seed] and
				core.registered_items[harvest] and
				core.get_item_group(node_name, plantname) == plant.steps then
			crops_by_harvest[harvest] = {node=node_name, seed=seed, harvest=harvest}
		end
	end
	if not next(crops_by_harvest) then return end
	for _,area in ipairs(village.resource_areas or {}) do
		if area.kind == "field" then
			local shortages = api.get_stock_shortages(id, area.actor)
			local unmet = {}
			for _, shortage in ipairs(shortages or {}) do
				if type(shortage) == "table" and type(shortage.name) == "string" and
						shortage.pending_transfers == 0 and unmet_stock(shortage) > 0 and
						crops_by_harvest[shortage.name] then
					local desired = type(shortage.desired) == "number" and
							shortage.desired == shortage.desired and shortage.desired > 0 and
							shortage.desired ~= math.huge and shortage.desired or
							math.max(1, unmet_stock(shortage))
					unmet[shortage.name] = unmet_stock(shortage) / desired
				end
			end
			local names = {}
			for name in pairs(unmet) do names[#names + 1] = name end
			table.sort(names, function(a, b)
				if unmet[a] ~= unmet[b] then return unmet[a] > unmet[b] end
				return a < b
			end)
			local mature_nodes = {}
			for _, name in ipairs(names) do
				local crop = crops_by_harvest[name]
				if api.find_unreserved_stockpile_slot(id, area.actor, crop.seed) then
					mature_nodes[crop.node] = true
				end
			end
			if next(mature_nodes) then
				local state = area_cursor("registered_crop", id, area)
				local survey = api.survey_default_wheat_field(
						id, area.id, state.cursor, 32, mature_nodes)
				if survey then
					state.cursor = survey.next_cursor or 0
					for _, entry in ipairs(survey.mature) do
						local crop = crops_by_harvest[entry.name]
						if crop and unmet[crop.harvest] and managed_count<harvest_limit and
								api.find_unreserved_stockpile_slot(id, area.actor, crop.seed) then
							local job = api.queue_registered_crop_harvest(
									id, area.id, entry.soil, crop.node, true)
							if job then
								managed_count=managed_count+1
								if managed_count>=harvest_limit then return job end
							end
						end
					end
				end
			end
		end
	end
end

-- Remove harmless grass or flowers from approved, irrigated field cells so
-- a suitable expansion does not fail solely because its crop space is covered.
function api.plan_field_clearance(id)
	local village=crop_view(id,
		{"alarm", "jobs", "resource_areas", "setup_actor"})
	if not village or village.alarm or not api.is_bootstrap_clearable or
			not api.default_wheat_irrigation_near or
			not api.is_default_crop_climate_suitable then return end
	for _,job in ipairs(village.jobs or {}) do
		if job.managed_adapter=="field_flora" then return job.id end
	end
	for _,area in ipairs(village.resource_areas or {}) do
		if area.kind=="field" and area.actor==village.setup_actor then
			local sx=area.max.x-area.min.x+1
			local sy=area.max.y-area.min.y+1
			local sz=area.max.z-area.min.z+1
			local total=sx*sy*sz
			local state=area_cursor("field_flora",id,area)
			for _=1,math.min(64,total) do
				local index=state.cursor%total
				state.cursor=(state.cursor+1)%total
				local soil_pos={x=area.min.x+(index% sx),
					y=area.min.y+(math.floor(index/sx)%sy),
					z=area.min.z+math.floor(index/(sx*sy))}
				local crop={x=soil_pos.x,y=soil_pos.y+1,z=soil_pos.z}
				local soil=api.is_safe_node_position(soil_pos) and
					core.get_node_or_nil(soil_pos)
				local cover=api.is_safe_node_position(crop) and core.get_node_or_nil(crop)
				local def=cover and core.registered_nodes[cover.name]
				if soil and core.get_item_group(soil.name,"soil")==1 and cover and
					cover.name~="air" and def and def.buildable_to and not def.walkable and
					core.get_item_group(cover.name,"flora")>0 and
					api.is_bootstrap_clearable(cover) and api.inside_village(village,crop) and
					api.default_wheat_irrigation_near(soil_pos) and
					api.is_default_crop_climate_suitable("farming:seed_wheat",crop) and
					not core.is_protected(soil_pos,area.actor) and
					not core.is_protected(soil_pos,"") and
					not core.is_protected(crop,area.actor) and not core.is_protected(crop,"") then
					local standing=api.find_standing(soil_pos,area.actor)
					local site=standing and api.inspect_resource_site(id,area.id,crop,standing,
						{name=cover.name,param2=cover.param2 or 0})
					if site and site.actor==area.actor then
						local job=api.queue_gather(id,area.id,crop,standing,cover.name,true,
							cover.name,{adapter="field_flora",role="farmer",
							priority=68,fields={soil=soil_pos}})
						if job then return job end
					end
				end
			end
		end
	end
end

end
