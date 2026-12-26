-- Lumber expansion and material processing planners for Default Game jobs.
return function(api, copy, trunks, trees_for_planks, production_tools,
		next_woodlot_search, area_cursor, unmet_stock)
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
	function api.plan_lumber(id)
		local village=village_view(id, {
			"alarm", "boundary", "building_wood", "id", "jobs",
			"lumber_tool_bootstrap", "meeting", "projects", "residents",
			"resource_areas", "sector_approach_bounds", "sectors",
			"setup_actor", "stockpile", "stockpile_start", "stock_targets"})
		if not village then return end
		for _,job in ipairs(village.jobs) do
			if job.managed_adapter=="lumber" then
				local tree = job.expected and job.expected.name
				local plank
				for item, source in pairs(trees_for_planks) do
					if source == tree then plank = item; break end
				end
				if tree and plank then production_tools.connect_lumber_chain(id, job.actor or village.setup_actor or "",
					tree, plank, job.id) end
				production_tools.ensure_lumber_tool(village_view(id, {
					"id", "setup_actor", "residents", "jobs", "stockpile",
					"stockpile_start", "lumber_tool_bootstrap",
					"stock_targets"}) or village, job)
				return job.id
			end
		end
		local shortages=api.get_stock_shortages(id,village.setup_actor or "")
		local needed={}
		for _,entry in ipairs(shortages or {}) do
			if (entry.pending_transfers or 0) == 0 and trunks[entry.name] and
					unmet_stock(entry) > 0 then needed[entry.name]=true end
		end
		local has_wood_area = false
		for _, area in ipairs(village.resource_areas or {}) do
			if area.kind == "wood" then has_wood_area = true; break end
		end
		local plank = village.building_wood or "default:wood"
		local tree = trees_for_planks[plank]
		local lumber_needed = tree ~= nil and needed[tree] == true
		for _, bill in ipairs(api.get_build_bill(id) or {}) do
			if (bill[plank] or 0) > 0 then lumber_needed = true; break end
		end
		for _, shortage in ipairs(shortages or {}) do
			if shortage.name == plank and (shortage.pending_transfers or 0) == 0 and
					unmet_stock(shortage) > 0 then
				lumber_needed = true
				break
			end
		end
		-- A plank/build bill creates demand for logs even when the stockpile has
		-- no explicit raw-tree target. Survey registered wood areas for the tree
		-- itself so visible timber can satisfy that production chain.
		local survey_needed = copy(needed)
		if lumber_needed and tree then survey_needed[tree] = true end
		local function within_wood_work_radius(pos)
			if api.inside_village(village, pos) then return true end
			for _, anchor in ipairs({village.meeting, village.stockpile}) do
				if anchor then
					local dx, dy, dz = pos.x-anchor.x, pos.y-anchor.y, pos.z-anchor.z
					if dx*dx+dz*dz <= 48*48 and math.abs(dy) <= 12 then return true end
				end
			end
			return false
		end
		local function add_auto_woodlot()
			if village.alarm or not api.find_auto_woodlot or not tree or not lumber_needed or
					#(village.resource_areas or {}) >= (api.MAX_RESOURCE_AREAS or 32) then return false end
			local now = core.get_us_time() / 1000000
			if now < (next_woodlot_search[id] or 0) then return false end
			next_woodlot_search[id] = now + 10
			local actor = village.setup_actor or ""
			local function clear_of_construction(minp, maxp)
				for _, project in pairs(village.projects or {}) do
					if not project.complete and project.origin then
						local bounds = api.get_template_bounds(project.template,
							project.rotation or 0, project.template_definition)
						if bounds and minp.x <= project.origin.x + bounds.max_x + 2 and
								maxp.x >= project.origin.x + bounds.min_x - 2 and
								minp.y <= project.origin.y + bounds.max_y and
								maxp.y >= project.origin.y + bounds.min_y - 1 and
								minp.z <= project.origin.z + bounds.max_z + 2 and
								maxp.z >= project.origin.z + bounds.min_z - 2 then
							return false
						end
					end
				end
				return true
			end
			-- Advance the bounded 8,192-cell survey across planner passes. A full
			-- 48-node radius is intentionally split across ticks to avoid one
			-- expensive terrain scan blocking every villager.
			local candidate = api.find_auto_woodlot(village.meeting, actor, tree, true,
				clear_of_construction)
			core.log("action", "[fm_villagers] event=woodlot_survey village=" .. id ..
				" tree=" .. tree .. " found=" .. tostring(candidate ~= nil) ..
				" area_count=" .. #(village.resource_areas or {}))
			if not candidate or candidate.item ~= tree or not candidate.sapling or
					not within_wood_work_radius(candidate.min) or
					not within_wood_work_radius(candidate.max) then return false end
			local planting_slot
			if candidate.plant_pos then
				planting_slot = api.find_unreserved_stockpile_slot(id, actor, candidate.sapling)
				if not planting_slot then return false end
			end
			local areas = copy(village.resource_areas or {})
			for index, area in ipairs(areas) do
				if area.kind == "wood" and area.min.x == candidate.min.x and
						area.max.x == candidate.max.x and area.min.z == candidate.min.z and
						area.max.z == candidate.max.z and
						candidate.min.y >= area.min.y and candidate.min.y <= area.max.y then
					-- A harvested woodlot can contain a replanted sapling. Extend
					-- its registered survey column to cover the trunk it will grow,
					-- instead of rejecting the sapling as an overlapping resource.
					area.min.y = math.min(area.min.y, candidate.min.y)
					area.max.y = math.max(area.max.y, candidate.max.y)
					if not api.set_resource_areas(id, areas) then return false end
					return true
				end
			end
			for _, area in ipairs(village.resource_areas or {}) do
				if candidate.min.x <= area.max.x and
						candidate.max.x >= area.min.x and candidate.min.y <= area.max.y and
						candidate.max.y >= area.min.y and candidate.min.z <= area.max.z and
						candidate.max.z >= area.min.z then
					return false
				end
			end
			local suffix = 1
			local area_id = "auto_woodlot"
			while api.area_for(village, area_id) do
				suffix = suffix + 1
				area_id = "auto_woodlot_" .. suffix
			end
			candidate.id = area_id
			local planting_pos = candidate.plant_pos
			candidate.plant_pos = nil
			areas[#areas + 1] = candidate
			if not api.set_resource_areas(id, areas) then return false end
			local targets = copy(village.stock_targets or {})
			targets[tree] = {base=4, per_resident=0}
			if api.find_unreserved_stockpile_slot(id, actor, candidate.sapling) then
				targets[candidate.sapling] = {base=2, per_resident=0}
			end
			if not api.set_stock_targets(id, targets) then
				api.set_resource_areas(id, village.resource_areas or {})
				return false
			end
			if planting_pos then
				local resident_id
				for resident_key, resident in pairs(village.residents or {}) do
					if resident.role == "lumberjack" and
							(not resident_id or resident_key < resident_id) then
						resident_id = resident_key
					end
				end
				local planted, plant_error = api.queue_seed_task(id, actor,
					planting_pos, candidate.sapling, area_id, resident_id)
				if not planted then
					api.set_resource_areas(id, village.resource_areas or {})
					api.set_stock_targets(id, village.stock_targets or {})
					core.log("action", "[fm_villagers] event=woodlot_plant_wait village=" .. id ..
						" reason=" .. tostring(plant_error))
					return false
				end
				core.log("action", "[fm_villagers] event=woodlot_plant_queued village=" .. id ..
					" job=" .. tostring(planted) .. " resident=" .. tostring(resident_id) ..
					" sapling=" .. candidate.sapling .. " pos=" .. core.pos_to_string(planting_pos))
			end
			return true, area_id
		end
		if not has_wood_area and add_auto_woodlot() then return true end
		local wood_areas_empty, wood_scan_complete = true, true
		for _,area in ipairs(village.resource_areas or {}) do
			if area.kind=="wood" and next(survey_needed) then
				local names={}
				for name in pairs(survey_needed) do
					names[#names+1]=name
				end
				table.sort(names)
				if #names>0 then
					local state=area_cursor("wood",id,area)
					local survey, survey_error=api.survey_resource_area(id,area.id,names,state.cursor,32)
					if not survey or survey.next_cursor then wood_scan_complete = false end
					if survey and #survey.matches > 0 then wood_areas_empty = false end
					local now = core.get_us_time() / 1000000
					local log_key = id .. ":" .. area.id
					if now >= (next_woodlot_search[log_key] or 0) then
						next_woodlot_search[log_key] = now + 60
						core.log("action", "[fm_villagers] event=lumber_survey village=" .. id ..
							" area=" .. area.id .. " matches=" .. tostring(survey and #survey.matches) ..
							" cursor=" .. tostring(state.cursor) .. " error=" .. tostring(survey_error))
					end
					if survey then
						state.cursor=survey.next_cursor or 0
						table.sort(survey.matches,function(a,b)
							if a.pos.y~=b.pos.y then return a.pos.y>b.pos.y end
							if a.pos.x~=b.pos.x then return a.pos.x<b.pos.x end
							return a.pos.z<b.pos.z
						end)
						for _,match in ipairs(survey.matches) do
							if api.reserve_before_harvest(id,area.actor,trunks[match.name]) then
								local jid, reason=api.queue_tree(id,area.id,match.pos,true)
								if not jid then
									core.log("action", "[fm_villagers] event=lumber_queue_failed village=" .. id ..
										" pos=" .. core.pos_to_string(match.pos) .. " reason=" .. tostring(reason))
								end
								if jid then
									production_tools.connect_lumber_chain(id,area.actor,match.name,
										village.building_wood or "default:wood",jid)
									return jid
								end
							else
								local above=core.get_node_or_nil({x=match.pos.x,
									y=match.pos.y+1,z=match.pos.z})
								local standing=api.find_standing(match.pos,area.actor,2)
								if above and above.name~=match.name and standing then
									local jid=api.queue_gather(id,area.id,match.pos,
										standing,match.name,true,match.name)
									if jid then
										production_tools.connect_lumber_chain(id,area.actor,match.name,
											village.building_wood or "default:wood",jid)
										return jid
									end
								end
							end
						end
					end
				end
			end
		end
		if wood_areas_empty and wood_scan_complete and add_auto_woodlot() then return true end
	end

	function api.processing_conflicts_with_build(job,id)
		if type(job)~="table" or job.kind~="process" or type(job.inputs)~="table" then
			return false
		end
		local village=village_view(id,
			{"residents", "setup_actor", "building_wood"})
		if not village then return false end
		local stock=api.get_stockpile(id,village.setup_actor or "") or {}
		local locks=api.get_stockpile_slot_locks(id,village.setup_actor or "") or {}
		local available={}
		for index,value in ipairs(stock) do
			if not locks[index] then
				local stack=ItemStack(value)
				if not stack:is_empty() then
					local name=stack:get_name()
					available[name]=(available[name] or 0)+stack:get_count()
				end
			end
		end
		for _,bill in ipairs(api.get_build_bill(id) or {}) do
			if bill.actor==village.setup_actor then
				for output,count in pairs(bill) do
					if output~="actor" and output~="project" and type(count)=="number" and
							count>0 and not api.find_unreserved_stockpile_slot(id,bill.actor,output) then
						for _,inputs in ipairs(production_tools.recipes_for_output(output,village) or {}) do
							local has_partial=false
							for name,amount in pairs(inputs) do
								if (available[name] or 0)>0 and (available[name] or 0)<amount then
									has_partial=true
									if (job.inputs[name] or 0)>0 then return true end
								end
							end
							if has_partial then break end
						end
					end
				end
			end
		end
		return false
	end

	local function builder_has_material(village, id, job)
		if not api.build_material_available then return false end
		for resident_id in pairs(village.residents or {}) do
			if (not job.resident or job.resident == resident_id) and
					(not job.assigned_resident or job.assigned_resident == resident_id) and
					api.build_material_available(job, id, resident_id) then return true end
		end
		return false
	end

	function api.plan_material_processing(id)
		local village=village_view(id, {
			"alarm", "building_wood", "job_stock_targets", "jobs", "residents",
			"resource_areas", "setup_actor", "stock_targets"})
		if not village or village.alarm then return end
		local build_bills=api.get_build_bill(id) or {}
		local job_targets={}
		local old_job_targets=type(village.job_stock_targets)=="table" and
			village.job_stock_targets or {}
		local stock_remaining={}
		local stock=api.get_stockpile(id,village.setup_actor or "") or {}
		local stock_locks=api.get_stockpile_slot_locks(id,village.setup_actor or "") or {}
		for index,value in ipairs(stock) do
			if not stock_locks[index] then
				local stack=ItemStack(value)
				if not stack:is_empty() then
					local name=stack:get_name()
					stock_remaining[name]=(stock_remaining[name] or 0)+stack:get_count()
				end
			end
		end
		local function add_target(name,count,depth,visiting,include_item,preferred_recipe)
			if visiting[name] then return end
			local options=production_tools.recipes_for_output(name,village)
			local function cyclic_recipe(inputs)
				for input_name in pairs(inputs) do
					if visiting[input_name] then return true end
				end
				return false
			end
			-- A recipe path that immediately consumes one of its own ancestors
			-- creates shortages for both sides of the conversion (for example,
			-- cobble <-> cobble slabs). Do not publish that cyclic ingredient as
			-- another job target.
			if depth > 0 and options and #options > 0 then
				local has_acyclic_option = false
				for _, inputs in ipairs(options) do
					if not cyclic_recipe(inputs) then
						has_acyclic_option = true
						break
					end
				end
				if not has_acyclic_option then return end
			end
			if include_item then
				job_targets[name]=(job_targets[name] or 0)+count
			end
			local available=stock_remaining[name] or 0
			local satisfied=math.min(count,available)
			stock_remaining[name]=available-satisfied
			local missing=count-satisfied
			if name=="farming:cotton" and core.registered_items["farming:seed_cotton"] then
				job_targets["farming:seed_cotton"] = math.max(
					job_targets["farming:seed_cotton"] or 0,1)
			end
			if missing<=0 or depth>=6 or visiting[name] then return end
			if not options then return end
			local preferred=village.building_wood
			local selected
			if preferred_recipe and not cyclic_recipe(preferred_recipe) and
					api.find_processing_recipe(
					preferred_recipe,name,1) then
				selected=preferred_recipe
			end
			for _,inputs in ipairs(options) do
				if selected then break end
				local preferred_input=not preferred
				for input_name in pairs(inputs) do
					if input_name==preferred then preferred_input=true; break end
				end
				if not cyclic_recipe(inputs) and (preferred_input or
						name=="default:torch" or name=="stairs:stair_cobble") and
					api.find_processing_recipe(inputs,name,1) then
					selected=inputs
					break
				end
			end
			if not selected then
				for _, inputs in ipairs(options) do
					if not cyclic_recipe(inputs) then selected=inputs; break end
				end
			end
			if not selected then return end
			visiting[name]=true
			-- Furnace input recipes omit their fuel. Keep an accepted wood fuel in
			-- the same shortage graph, so smelting can proceed even when the village
			-- has no coal vein or its starter coal has already been consumed.
			if production_tools.furnace_outputs[name] and
					core.registered_items["default:wood"] then
				add_target("default:wood",missing,depth+1,visiting,true)
			end
			for input,amount in pairs(selected) do
				add_target(input,amount*missing,depth+1,visiting,true)
			end
			visiting[name]=nil
		end
		for _,bill in ipairs(build_bills) do
			if bill.actor==village.setup_actor then
				for name,count in pairs(bill) do
					if name~="actor" and name~="project" and type(count)=="number" and count>0 then
						add_target(name,count,0,{},false)
					end
				end
			end
		end
		-- Recipe dependencies for explicitly requested registered tools join the
		-- same gathering and processing graph as construction materials. This lets
		-- pick upgrades raise stone, stick, ore, and smelted-ingot needs from their
		-- actual game recipes instead of assuming every tool is wooden.
		local population=0
		for _ in pairs(village.residents or {}) do population=population+1 end
		for name,target in pairs(village.stock_targets or {}) do
			if type(target)=="table" and production_tools.recipes_for_output(name,village) then
				local base=tonumber(target.base) or 0
				local per_resident=tonumber(target.per_resident) or 0
				local desired=base+per_resident*population
				if desired>0 then add_target(name,desired,0,{},false) end
			end
		end
		local pick_upgrade,pick_recipe
		if api.next_pickaxe_upgrade then
			pick_upgrade,pick_recipe=api.next_pickaxe_upgrade(id)
		end
		local pick_needed=pick_upgrade and api.has_usable_pickaxe and
			not api.has_usable_pickaxe(id)
		local pick_recipe_ready=pick_needed and type(pick_recipe)=="table"
		if pick_upgrade then
			-- Keep the tool itself in the shortage list as well as expanding its
			-- recipe ingredients. Without this target, the gathered ingredients can
			-- sit idle because no processing job sees the pick as something to make.
			add_target(pick_upgrade,1,0,{},true,pick_recipe)
		end
		local axe_upgrade,axe_recipe
		if not pick_needed and api.next_axe_upgrade then
			axe_upgrade,axe_recipe=api.next_axe_upgrade(id)
		end
		if axe_upgrade then
			add_target(axe_upgrade,1,0,{},true,axe_recipe)
		end
		local shovel_upgrade,shovel_recipe
		if not pick_needed and api.next_shovel_upgrade then
			shovel_upgrade,shovel_recipe=api.next_shovel_upgrade(id)
		end
		if shovel_upgrade then
			add_target(shovel_upgrade,1,0,{},true,shovel_recipe)
		end
		local sword_upgrade,sword_recipe,guard_count
		if api.next_sword_upgrade then
			sword_upgrade,sword_recipe,guard_count=api.next_sword_upgrade(id)
		end
		if sword_upgrade then
			add_target(sword_upgrade,guard_count or 1,0,{},true,sword_recipe)
		end
		local has_field = false
		for _,area in ipairs(village.resource_areas or {}) do
			if area.kind=="field" and area.actor==(village.setup_actor or "") then
				has_field=true
				break
			end
		end
		local hoe_upgrade,hoe_recipe
		if has_field and api.next_hoe_upgrade then
			hoe_upgrade,hoe_recipe=api.next_hoe_upgrade(id)
		end
		if hoe_upgrade then
			add_target(hoe_upgrade,1,0,{},true,hoe_recipe)
		end
		-- Keep the basic farming tool in the village's production graph. A field
		-- without any hoe otherwise has seeds and soil but can never start the
		-- prepare-soil job that unlocks planting.
		local has_hoe = false
		local hoe_stock = api.get_stockpile(id, village.setup_actor or "") or {}
		local hoe_locks = api.get_stockpile_slot_locks(id, village.setup_actor or "") or {}
		for index, value in ipairs(hoe_stock) do
			if not hoe_locks[index] and api.is_farming_hoe and api.is_farming_hoe(value) then
				has_hoe = true
				break
			end
		end
		if not has_hoe then
			for _,job in ipairs(village.jobs or {}) do
				if job.actor==(village.setup_actor or "") and
					((job.kind=="process" and api.is_farming_hoe and
						api.is_farming_hoe(job.output or "")) or
					(job.kind=="fetch_tool" and api.is_farming_hoe and
						api.is_farming_hoe(job.tool))) then
					has_hoe=true
					break
				end
			end
		end
		if not has_hoe then
			for resident_id,resident in pairs(village.residents or {}) do
				for _,value in ipairs(resident.inventory or {}) do
					if api.is_farming_hoe and api.is_farming_hoe(value) then
						has_hoe=true
						break
					end
				end
				local object=api.get_active_resident(id,resident_id)
				if object and api.is_farming_hoe and
						api.is_farming_hoe(object:get_wielded_item()) then
					has_hoe=true
				end
				if has_hoe then break end
			end
		end
		if has_field and not has_hoe then
			local needed_hoe=hoe_upgrade or "farming:hoe_wood"
			if core.registered_items[needed_hoe] then
				add_target(needed_hoe,1,0,{},true)
			end
		end
		local changed=false
		for name,count in pairs(old_job_targets) do
			if job_targets[name]~=count then changed=true;break end
		end
		if not changed then
			for name,count in pairs(job_targets) do
				if old_job_targets[name]~=count then changed=true;break end
			end
		end
		if changed then
			if type(core.native_village_store_set_village_fields) ~= "function" or
					not core.native_village_store_set_village_fields(id,
						{job_stock_targets=job_targets}) then
				return nil,"could not save construction supply targets"
			end
			village.job_stock_targets=job_targets
		end
		-- Keep material producers under the construction step that consumes their
		-- output. This lets a nearly completed house pass its urgency down into the
		-- processing and harvesting work that is actually blocking it.
		if api.link_existing_job_prerequisite then
			for _,bill in ipairs(build_bills or {}) do
				if bill.actor==village.setup_actor then
					for output in pairs(bill) do
						if output~="actor" and output~="project" then
							for _,producer in ipairs(village.jobs or {}) do
								local produced=producer.kind=="process" and producer.output or
									producer.kind=="cook" and producer.output
								if produced and ItemStack(produced):get_name()==output and
									producer.actor==bill.actor then
									for _,build in ipairs(village.jobs or {}) do
										if build.kind=="build" and build.item==output and
											build.actor==bill.actor and not build.build_item then
											if builder_has_material(village,id,build) or
													api.find_unreserved_stockpile_slot(id,bill.actor,output) then
												if api.unlink_existing_job_prerequisite then
													api.unlink_existing_job_prerequisite(id,build.id,producer.id)
												end
											else
												api.link_existing_job_prerequisite(id,build.id,producer.id)
											end
										end
									end
								end
							end
						end
					end
				end
			end
		end
		local shortages=api.get_stock_shortages(id,village.setup_actor or "") or {}
		for _,bill in ipairs(build_bills) do
			if bill["default:wood"] and bill["default:wood"]>0 then
				local slots=api.get_stockpile(id,bill.actor)
				local locks=api.get_stockpile_slot_locks(id,bill.actor)
				local have,logs=0,0
				for index,value in ipairs(slots or {}) do
					local item=ItemStack(value)
					if locks and not locks[index] then
						if item:get_name()=="default:wood" then have=have+item:get_count() end
						if item:get_name()=="default:tree" then logs=logs+item:get_count() end
					end
				end
				if have<bill["default:wood"] and logs>0 then
					local recipe=api.find_processing_recipe("default:tree","default:wood",1)
					if recipe then
						local job_id = api.queue_processing(id,bill.actor,recipe)
						production_tools.connect_lumber_chain(id,bill.actor,"default:tree","default:wood")
						if job_id then return job_id end
					end
				end
			end
		end
		-- Expansion projects require their complete material bill before they can
		-- be created. Process planks directly from stock shortages as well, so the
		-- project gate cannot deadlock waiting for a build job that does not exist.
		local stock=api.get_stockpile(id,village.setup_actor or "")
		local locks=api.get_stockpile_slot_locks(id,village.setup_actor or "")
		local available={}
		for index,value in ipairs(stock or {}) do
			local stack=ItemStack(value)
			if not (locks and locks[index]) and not stack:is_empty() then
				local name=stack:get_name()
				available[name]=(available[name] or 0)+stack:get_count()
			end
		end
		-- Turn ingredients into the item blocking an active construction step
		-- before optional tools or building stock consume those same ingredients.
		-- Otherwise cobble for a starter furnace can be spent on stairs forever.
		local build_dependency_waiting=false
		for _,bill in ipairs(build_bills) do
			if bill.actor==village.setup_actor then
				for output,count in pairs(bill) do
					local supplied = false
					for _,job in ipairs(village.jobs or {}) do
						if job.kind == "build" and tostring(job.project) == tostring(bill.project) and
								job.item == output and builder_has_material(village,id,job) then
							supplied = true
							break
						end
					end
					if output~="actor" and output~="project" and type(count)=="number" and
							count>0 and not supplied and
							not api.find_unreserved_stockpile_slot(id,bill.actor,output) then
						local options=production_tools.recipes_for_output(output,village) or {}
						local has_partial_ingredients=false
						for _,inputs in ipairs(options) do
							local enough,has_ingredient=true,false
							for name,amount in pairs(inputs) do
								local have=available[name] or 0
								if have>0 then has_ingredient=true end
								if have<amount then enough=false end
							end
							if enough then
								local recipe=api.find_processing_recipe(inputs,output)
								local process_id=recipe and api.queue_processing(id,bill.actor,recipe)
								if process_id then
									local jobs=village_jobs(id,
										{"kind", "actor", "item", "build_item", "id"})
									for _,job in ipairs(jobs or {}) do
										if job.kind=="build" and job.actor==bill.actor and
											job.item==output and not job.build_item then
											api.link_existing_job_prerequisite(id,job.id,process_id)
										end
									end
									return process_id
								end
							elseif has_ingredient then
								has_partial_ingredients=true
							end
						end
						if has_partial_ingredients then build_dependency_waiting=true end
					end
				end
			end
		end
		-- Keep partial ingredients available for the missing part of the active
		-- build recipe. The gather planners can source what is still short; making
		-- optional stairs or tools from the partial pile would reset that progress.
		if build_dependency_waiting then return nil end
		-- Stone bricks and cisterns may need smooth stone, while mining yields
		-- cobble. Satisfy the actual build bill before replenishing optional stock.
		if (available["default:cobble"] or 0) > 0 and api.queue_default_cooking_recipe then
			for _, bill in ipairs(api.get_build_bill(id) or {}) do
				if (bill["default:stone"] or 0) > (available["default:stone"] or 0) then
					local job = api.queue_default_cooking_recipe(id, "default:cobble", "default:stone")
					if job then return job end
				end
			end
		end
		local smelting = {
			{"default:iron_lump", "default:steel_ingot"},
			{"default:copper_lump", "default:copper_ingot"},
			{"default:tin_lump", "default:tin_ingot"},
			{"default:gold_lump", "default:gold_ingot"},
		}
		for _,recipe in ipairs(smelting) do
			local input,output=recipe[1],recipe[2]
			if not pick_needed and (available[input] or 0)>0 and core.registered_items[output] then
				for _,shortage in ipairs(shortages) do
					if shortage.name==output and
						(shortage.pending_transfers or 0)==0 and unmet_stock(shortage)>0 and
							api.queue_default_cooking_recipe then
						local cooking_id=api.queue_default_cooking_recipe(id,input,output)
						if cooking_id then return cooking_id end
					end
				end
			end
		end
		-- A mine cannot replenish its stone reserve without a working pickaxe.
		-- Once the village has none, reserve the exact available recipe inputs
		-- for a replacement pick before crafting optional axes, shovels, or stairs.
		if pick_recipe_ready and pick_upgrade then
			local enough=true
			for input,count in pairs(pick_recipe) do
				if (available[input] or 0)<count then enough=false;break end
			end
			if enough then
				local recipe=api.find_processing_recipe(pick_recipe,pick_upgrade)
				if recipe then
					local process_id=api.queue_processing(id,village.setup_actor or "",recipe)
					if process_id then return process_id end
				end
			end
		end
		for _,shortage in ipairs(shortages) do
			if pick_recipe_ready and shortage.name~=pick_upgrade and
					not pick_recipe[shortage.name] then
				local sources=production_tools.recipes_for_output(shortage.name,village) or {}
				local consumes_pick_material=false
				for _,inputs in ipairs(sources) do
					for input in pairs(inputs) do
						if pick_recipe[input] then consumes_pick_material=true;break end
					end
					if consumes_pick_material then break end
				end
				if consumes_pick_material then shortage=nil end
			end
			local sources=shortage and production_tools.recipes_for_output(shortage.name,village)
			if sources and (shortage.pending_transfers or 0)==0 and
					unmet_stock(shortage)>0 then
				for _,inputs in ipairs(sources) do
					local pick_material_conflict=false
					if pick_needed and pick_recipe and shortage.name~=pick_upgrade and
						not pick_recipe[shortage.name] then
						for input in pairs(inputs) do
							if pick_recipe[input] then
								pick_material_conflict=true
								break
							end
						end
					end
					local ingredients_available=not pick_material_conflict
					for name,count in pairs(inputs) do
						if (available[name] or 0)<count then ingredients_available=false;break end
					end
					if ingredients_available then
						local recipe=api.find_processing_recipe(inputs,shortage.name)
						if recipe then
							local process_id=api.queue_processing(id,village.setup_actor or "",recipe)
							if process_id then
								local jobs=village_jobs(id,
									{"kind", "actor", "item", "id"})
								local residents=village_view(id, {"residents"})
								for _,job in ipairs(jobs or {}) do
									if job.kind=="build" and job.actor==(village.setup_actor or "") and
										job.item==shortage.name and
										not builder_has_material(residents,id,job) then
										api.link_existing_job_prerequisite(id,job.id,process_id)
									end
								end
								return process_id
							end
						end
					end
				end
			end
		end
		local plank_sources={
			["default:tree"]="default:wood",
			["default:jungletree"]="default:junglewood",
			["default:pine_tree"]="default:pine_wood",
			["default:acacia_tree"]="default:acacia_wood",
			["default:aspen_tree"]="default:aspen_wood",
		}
		for _,shortage in ipairs(shortages) do
			if (shortage.pending_transfers or 0)==0 and unmet_stock(shortage)>0 then
				for tree,plank in pairs(plank_sources) do
					if shortage.name==plank then
						local slots=api.get_stockpile(id,village.setup_actor or "")
						local locks=api.get_stockpile_slot_locks(id,village.setup_actor or "")
						local logs=0
						for index,value in ipairs(slots or {}) do
							local stack=ItemStack(value)
							if not (locks and locks[index]) and stack:get_name()==tree then
								logs=logs+stack:get_count()
							end
						end
						if logs>0 then
							local recipe=api.find_processing_recipe(tree,plank,1)
							if recipe then return api.queue_processing(id,village.setup_actor or "",recipe) end
						end
					end
				end
			end
		end
	end
end
