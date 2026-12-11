-- Lumber expansion and material processing planners for Default Game jobs.
return function(api, copy, trunks, trees_for_planks, production_tools,
		next_woodlot_search, area_cursor, unmet_stock)
	function api.plan_lumber(id)
		local village=api._load(id)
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
				production_tools.ensure_lumber_tool(api._load(id) or village, job)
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
		local function add_auto_woodlot()
			if village.alarm or not api.find_auto_woodlot or not tree or not lumber_needed or
					#(village.resource_areas or {}) >= 8 then return false end
			local now = core.get_us_time() / 1000000
			if now < (next_woodlot_search[id] or 0) then return false end
			next_woodlot_search[id] = now + 10
			local actor = village.setup_actor or ""
			local candidate = api.find_auto_woodlot(village.meeting, actor, tree, true)
			core.log("action", "[fm_villagers] event=woodlot_survey village=" .. id ..
				" tree=" .. tree .. " found=" .. tostring(candidate ~= nil) ..
				" area_count=" .. #(village.resource_areas or {}))
			if not candidate or candidate.item ~= tree or not candidate.sapling or
					not api.inside_village(village, candidate.min) or
					not api.inside_village(village, candidate.max) then return false end
			for _, area in ipairs(village.resource_areas or {}) do
				if candidate.min.x <= area.max.x and
						candidate.max.x >= area.min.x and candidate.min.y <= area.max.y and
						candidate.max.y >= area.min.y and candidate.min.z <= area.max.z and
						candidate.max.z >= area.min.z then
					return false
				end
			end
			local areas = copy(village.resource_areas or {})
			local suffix = 1
			local area_id = "auto_woodlot"
			while api.area_for(village, area_id) do
				suffix = suffix + 1
				area_id = "auto_woodlot_" .. suffix
			end
			candidate.id = area_id
			areas[#areas + 1] = candidate
			if not api.set_resource_areas(id, areas) then return false end
			local targets = copy(village.stock_targets or {})
			targets[tree] = {base=4, per_resident=0}
			if api.find_unreserved_stockpile_slot(id, actor, candidate.sapling) then
				targets[candidate.sapling] = {base=2, per_resident=0}
			end
			if api.set_stock_targets(id, targets) then return true, area_id end
			api.set_resource_areas(id, village.resource_areas or {})
			return false
		end
		if not has_wood_area and add_auto_woodlot() then return true end
		local wood_areas_empty, wood_scan_complete = true, true
		for _,area in ipairs(village.resource_areas or {}) do
			if area.kind=="wood" and next(needed) then
				local names={}
				for name in pairs(needed) do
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

	function api.plan_material_processing(id)
		local village=api._load(id)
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
			local options=production_tools.recipes_for_output(name,village)
			if not options then return end
			local preferred=village.building_wood
			local selected
			if preferred_recipe and api.find_processing_recipe(
					preferred_recipe,name,1) then
				selected=preferred_recipe
			end
			for _,inputs in ipairs(options) do
				if selected then break end
				local preferred_input=not preferred
				for input_name in pairs(inputs) do
					if input_name==preferred then preferred_input=true; break end
				end
				if (preferred_input or
						name=="default:torch" or name=="stairs:stair_cobble") and
					api.find_processing_recipe(inputs,name,1) then
					selected=inputs
					break
				end
			end
			selected=selected or options[1]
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
		if pick_upgrade then
			-- Keep the tool itself in the shortage list as well as expanding its
			-- recipe ingredients. Without this target, the gathered ingredients can
			-- sit idle because no processing job sees the pick as something to make.
			add_target(pick_upgrade,1,0,{},true,pick_recipe)
		end
		local axe_upgrade,axe_recipe
		if api.next_axe_upgrade then
			axe_upgrade,axe_recipe=api.next_axe_upgrade(id)
		end
		if axe_upgrade then
			add_target(axe_upgrade,1,0,{},true,axe_recipe)
		end
		local shovel_upgrade,shovel_recipe
		if api.next_shovel_upgrade then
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
			local previous=village.job_stock_targets
			village.job_stock_targets=job_targets
			if not api._save(village) then
				village.job_stock_targets=previous
				return nil,"could not save construction supply targets"
			end
			village=api._load(id)
			if not village then return nil,"village unavailable" end
		end
		-- Keep material producers under the construction step that consumes their
		-- output. This lets a nearly completed house pass its urgency down into the
		-- processing and harvesting work that is actually blocking it.
		if api.link_existing_job_prerequisite then
			village=api._load(id)
			for _,bill in ipairs(village and build_bills or {}) do
				if bill.actor==village.setup_actor then
					for output in pairs(bill) do
						if output~="actor" and output~="project" and
								not api.find_unreserved_stockpile_slot(id,bill.actor,output) then
							for _,producer in ipairs(village.jobs or {}) do
								local produced=producer.kind=="process" and producer.output or
									producer.kind=="cook" and producer.output
								if produced and ItemStack(produced):get_name()==output and
									producer.actor==bill.actor then
									for _,build in ipairs(village.jobs or {}) do
										if build.kind=="build" and build.item==output and
											build.actor==bill.actor and not build.build_item then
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
			if (available[input] or 0)>0 and core.registered_items[output] then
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
		for _,shortage in ipairs(shortages) do
			local sources=production_tools.recipes_for_output(shortage.name,village)
			if sources and (shortage.pending_transfers or 0)==0 and
					unmet_stock(shortage)>0 then
				for _,inputs in ipairs(sources) do
					local ingredients_available=true
					for name,count in pairs(inputs) do
						if (available[name] or 0)<count then ingredients_available=false;break end
					end
					if ingredients_available then
						local recipe=api.find_processing_recipe(inputs,shortage.name)
						if recipe then
							local process_id=api.queue_processing(id,village.setup_actor or "",recipe)
							if process_id then
								local current=api._load(id)
								for _,job in ipairs(current and current.jobs or {}) do
									if job.kind=="build" and job.actor==(village.setup_actor or "") and
										job.item==shortage.name then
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
