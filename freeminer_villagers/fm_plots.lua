-- Conservative expansion with a small, restartable cut-and-fill stage.
local api = freeminer_villagers
local MEALS = api._meal_values
-- The first offset aligns the west-facing house entrance with the east end of
-- the automatic village's four-node road (x=+3, z=-4).
local OFFSETS = {{4, -5}, {4, 0}, {-4, 0}, {0, 4}, {0, -4}, {7, 0}, {-7, 0}, {0, 7}, {0, -7}}
local offset_seen = {}
for _,offset in ipairs(OFFSETS) do offset_seen[offset[1]..":"..offset[2]]=true end
-- Rough ground should move a house across the settlement rather than force a
-- large cut. Later offsets remain deterministic and bounded.
for radius=11,15,4 do
	for _,offset in ipairs({{radius,0},{-radius,0},{0,radius},{0,-radius},
			{radius,4},{radius,-4},{-radius,4},{-radius,-4}}) do
		local key=offset[1]..":"..offset[2]
		if not offset_seen[key] then OFFSETS[#OFFSETS+1]=offset;offset_seen[key]=true end
	end
end
local MAX_GRADE_EDITS = 8

	local function available(village, actor)
	local slots=api.get_stockpile(village.id,actor)
	local locks=api.get_stockpile_slot_locks(village.id,actor)
	local result={}
	if not slots or not locks then return nil end
	for index,value in ipairs(slots) do
		local stack=ItemStack(value)
		if not locks[index] then
			result[stack:get_name()]=(result[stack:get_name()] or 0)+stack:get_count()
		end
	end
	return result
end

local function same_pos(a,b)
	return a and b and a.x==b.x and a.y==b.y and a.z==b.z
end

local function natural_grade_node(node)
	if not node then return false end
	local name=node.name
	return name=="default:dirt" or name=="default:dirt_with_grass" or
		name=="default:dirt_with_snow" or name=="default:dirt_with_dry_grass" or
		name=="default:dirt_with_rainforest_litter" or name=="default:dirt_with_coniferous_litter" or
		name=="default:stone" or
		name=="default:sand" or name=="default:gravel"
end

local GRADE_FILL_TEMPLATES = {
	"grade_fill_dirt", "grade_fill_stone", "grade_fill",
}

local function choose_grade_fill_template(stock, reserved, count)
	if count == 0 then return "grade_fill" end
	for _, template_id in ipairs(GRADE_FILL_TEMPLATES) do
		local requirements = api.get_template_materials(template_id)
		local available_material = requirements ~= nil
		for item, amount in pairs(requirements or {}) do
			if (stock[item] or 0) < (reserved[item] or 0) + amount * count then
				available_material = false
				break
			end
		end
		if available_material then return template_id end
	end
	return nil
end

local function projected_grade_stock(stock, cuts)
	local projected = {}
	for item, count in pairs(stock) do projected[item] = count end
	for _, cut in ipairs(cuts or {}) do
		if cut.expected and type(cut.expected.name) == "string" then
			local ok, drops = pcall(core.get_node_drops, cut.expected.name)
			if ok and type(drops) == "table" then
				for _, drop in ipairs(drops) do
					local stack = ItemStack(drop)
					local name, count = stack:get_name(), stack:get_count()
					if name ~= "" and count > 0 then
						projected[name] = (projected[name] or 0) + count
					end
				end
			end
		end
	end
	return projected
end

local function box_for_positions(positions)
	local minp,maxp
	for _,p in ipairs(positions) do
		if not minp then minp={x=p.x,y=p.y,z=p.z};maxp={x=p.x,y=p.y,z=p.z}
		else for _,axis in ipairs({"x","y","z"}) do
			minp[axis]=math.min(minp[axis],p[axis]);
	maxp[axis] = math.max(maxp[axis], p[axis]) end end end return minp,
	maxp end

local function template_floor(template_id, rotation)
	local cells=api.get_template_cells(template_id,rotation or 0)
	if not cells then return nil end
	local floor={}
	for _,cell in pairs(cells) do
		if cell.pos.y==0 then floor[#floor+1]=cell.pos end
	end
	table.sort(floor,function(a,b)
		if a.x~=b.x then return a.x<b.x end
		return a.z<b.z
	end)
	return #floor>0 and floor or nil
end

local function inspect_grade(village,template_id,origin,actor,rotation)
	rotation = rotation or 0
	if api.plan_native_pads and type(core.native_village_plan_pads)=="function" then
		local plans=api.plan_native_pads(village,template_id,{origin},actor,rotation)
		if plans and plans[1] then return plans[1] end
	end
	local floor = template_floor(template_id,rotation)
	if not floor then return nil end
	local heights, tops = {}, {}
	for _,offset in ipairs(floor) do
		local x,z=origin.x+offset.x,origin.z+offset.z
		local found
		for y=origin.y-3,origin.y+3 do
			local p={x=x,y=y,z=z}
			local node=api.is_safe_node_position(p) and core.get_node_or_nil(p)
			local def=node and core.registered_nodes[node.name]
			if not node or node.name=="ignore" then return nil end
			if def and def.walkable and natural_grade_node(node) then
				local above=core.get_node_or_nil({x=x,y=y+1,z=z})
				if above and above.name=="air" then found={pos=p,node=node};break end
			end
		end
		if not found or core.is_protected(found.pos,actor) then return nil end
		heights[#heights+1]=found.pos.y
		tops[#tops+1]=found
	end
	local candidate_set={[origin.y-1]=true}
	for _,height in ipairs(heights) do candidate_set[height]=true end
	local candidates={}
	for grade in pairs(candidate_set) do candidates[#candidates+1]=grade end
	table.sort(candidates,function(a,b)
		local a_offset,b_offset=math.abs(a-(origin.y-1)),math.abs(b-(origin.y-1))
		if a_offset~=b_offset then return a_offset<b_offset end
		return a<b
	end)
	local best
	for _,grade in ipairs(candidates) do
		if math.abs(grade-(origin.y-1))<=1 then
			local cuts,fills,edits={}, {},0
			for index,top in ipairs(tops) do
				local delta=heights[index]-grade
				if delta==1 then
					local cut=top.pos
					local above=core.get_node_or_nil({x=cut.x,y=cut.y+1,z=cut.z})
					local standing=api.find_standing(cut,actor)
					if not above or above.name~="air" or not standing or core.is_protected(cut,actor) then
						edits=MAX_GRADE_EDITS+1;
							break
						end
						cuts[#cuts + 1] = {pos = cut,
							expected = {name = top.node.name, param2 = top.node.param2 or 0},
							standing = standing}
						edits = edits + 1
					elseif delta < 0 and delta >= -2 then
						for fill_y=top.pos.y+1,grade do
							local fill={x=top.pos.x,y=fill_y,z=top.pos.z}
							local current=core.get_node_or_nil(fill)
							if not current or current.name~="air" or
									core.is_protected(fill,actor) or
								not api.inspect_grade_change(fill,actor,"fill",
									fill_y>top.pos.y+1) then
								edits=MAX_GRADE_EDITS+1
								break
							end
							fills[#fills+1]=fill
							edits=edits+1
						end
					elseif delta ~= 0 then
						edits = MAX_GRADE_EDITS + 1
						break
					end
				if edits<=MAX_GRADE_EDITS and delta>=0 and
						not api.inspect_grade_change(top.pos,actor,
							delta==1 and "cut" or "keep") then
					edits=MAX_GRADE_EDITS+1
					break
				end
			end
			if edits<=MAX_GRADE_EDITS and (not best or edits<#best.cuts+#best.fills) then
				best={grade=grade,cuts=cuts,fills=fills,rotation=rotation,
					origin={x=origin.x,y=grade+1,z=origin.z}}
			end
		end
	end
	return best
end

local function grade_jobs_pending(village,plan_id)
	for _,job in ipairs(village.jobs or {}) do
		if job.grade_plan_id==plan_id then return true end
	end
	return false
end

local function project_at(village,template,origin,rotation)
	for id,project in pairs(village.projects or {}) do
		if (project.template==template or project.base_template==template) and
				same_pos(project.origin,origin) and
				(not api.adaptive_house_template or not api.adaptive_house_template(template) or
					(project.rotation or 0)==(rotation or 0)) then
			return tostring(id),project
		end
	end
end

local function clear_pending_house_plot(village)
	local pending = village.pending_house_plot
	if not pending then return true end
	village.pending_house_plot = nil
	if api._save(village) then return true end
	village.pending_house_plot = pending
	return false
end

local function safe_standing(pos, actor)
	local below={x=pos.x,y=pos.y-1,z=pos.z}
	local head_pos={x=pos.x,y=pos.y+1,z=pos.z}
	if not api.is_safe_node_position(pos) or not api.is_safe_node_position(below) or
			not api.is_safe_node_position(head_pos) then return false end
	local feet=core.get_node_or_nil(pos)
	local floor=core.get_node_or_nil(below)
	local head=core.get_node_or_nil(head_pos)
	local feet_def=feet and core.registered_nodes[feet.name]
	local floor_def=floor and core.registered_nodes[floor.name]
	local head_def=head and core.registered_nodes[head.name]
	return feet_def and floor_def and head_def and feet.name~="ignore" and
		floor.name~="ignore" and head.name~="ignore" and not feet_def.walkable and
		floor_def.walkable and not head_def.walkable and
		(feet_def.liquidtype or "none")=="none" and
		(head_def.liquidtype or "none")=="none" and
		(feet_def.damage_per_second or 0)==0 and
		(floor_def.damage_per_second or 0)==0 and
		(head_def.damage_per_second or 0)==0 and
		not core.is_protected(pos,actor) and
		not core.is_protected(below,actor)
end

local function house_entrance_connected(village,plan)
	local can_batch_paths=type(core.native_mob_has_ground_paths_to)=="function"
	local can_single_path=type(core.native_mob_has_ground_path)=="function"
	if not can_batch_paths and not can_single_path then
		return false,"ground path query is unavailable"
	end
	local entrance=api.house_entrance_position and
		api.house_entrance_position(plan.origin,plan.rotation or 0) or
		{x=plan.origin.x-1,y=plan.origin.y+1,z=plan.origin.z+1}
	if not safe_standing(entrance,plan.actor) then
		return false,"house entrance approach is not safe"
	end
	local checked,visited=0,0
	local pending_starts={}
	local function any_reachable(starts)
		return api.find_reachable_origin(starts,entrance,1,2)~=nil
	end
	for _,area in ipairs(village.resource_areas or {}) do
		if area.kind=="road" and area.min and area.max then
			for y=area.min.y,area.max.y do
				for x=area.min.x,area.max.x do
					for z=area.min.z,area.max.z do
						visited=visited+1
						if visited>128 then
							if any_reachable(pending_starts) then return true end
							return false,"road survey exceeded its node budget"
						end
						local road={x=x,y=y,z=z}
						if safe_standing(road,plan.actor) then
							checked=checked+1
							pending_starts[#pending_starts+1]=road
							if #pending_starts>=16 then
								if any_reachable(pending_starts) then return true end
								pending_starts={}
							end
							if checked>=32 then
								if any_reachable(pending_starts) then return true end
								return false,"no safe route found in the bounded road survey"
							end
						end
					end
				end
			end
		end
	end
	if any_reachable(pending_starts) then return true end
	return false,checked==0 and "village has no safe road approach" or
		"no safe route found from the village road"
end

local function finish_grade(village,plan)
	if grade_jobs_pending(village,plan.id) then return nil,"grading drops are still being delivered" end
	-- Keep the grading area reserved until the successor road or house project
	-- has been durably admitted.  Otherwise an interrupted/failed handoff can
	-- leave the now-level plot unprotected and the saved plan unrecoverable.
	local connected,route_error=house_entrance_connected(village,plan)
	if not connected then
		local pending = village.pending_house_plot
		local road_job, road_error
		if pending and pending.project_id and pending.template == plan.template and
				same_pos(pending.origin, plan.origin) and pending.actor == plan.actor and
				(pending.rotation or 0) == (plan.rotation or 0) then
			road_job = pending.project_id
		else
			road_job, road_error = api.start_house_road_link(village.id,
				plan.template, plan.origin, plan.actor, nil, plan.rotation or 0)
		end
		if road_job then
			village=api._load(village.id)
			if not village then return nil,"road link started but village could not be reloaded" end
			village.grade_plan=nil
			if not api._save(village) then
				-- The project and pending road continuation are durable. Keep the
				-- live record in that committed state so the next pass resumes it.
				return nil,"road link started but completed grading plan could not be saved"
			end
			local areas={}
			for _,area in ipairs(village.resource_areas or {}) do
				if area.id~=plan.area.id then areas[#areas+1]=area end
			end
			if not api.set_resource_areas(village.id,areas) then
				return nil,"road link started but grading area could not be released"
			end
			return road_job, plan.origin
		end
		return nil,"finished grade but no road link is available: " ..
			tostring(road_error or route_error)
	end
	local project_id = project_at(village, plan.template, plan.origin, plan.rotation)
	local job,origin
	if project_id then
		job, origin = project_id, plan.origin
	else
		job,origin=api.add_build_project(village.id,plan.template,plan.origin,plan.actor,
			plan.rotation or 0,nil,nil,nil,plan.for_existing_residents)
	end
	if not job then return nil,"finished grade; house project could not start" end
	village=api._load(village.id)
	if not village then return nil,"house project started but village could not be reloaded" end
	village.grade_plan=nil
	local pending=village.pending_house_plot
	if pending and pending.clearance_ready and pending.template==plan.template and
			same_pos(pending.origin,plan.origin) and
			(pending.rotation or 0)==(plan.rotation or 0) then
		village.pending_house_plot=nil
	end
	if not api._save(village) then
		-- The house project is durable and independently resumable. Do not put
		-- the completed grade plan back into live state after its persisted clear.
		return nil,"house project started but completed grading plan could not be saved"
	end
	local areas={}
	for _,area in ipairs(village.resource_areas or {}) do
		if area.id~=plan.area.id then areas[#areas+1]=area end
	end
	if not api.set_resource_areas(village.id,areas) then
		return nil,"house project started but grading area could not be released"
	end
	return job,origin
end

function api.advance_grade_plan(village_id)
	local village=api._load(village_id)
	local plan=village and village.grade_plan
	if not plan then return nil,"no active grading plan" end
	if type(plan.id)~="string" or type(plan.actor)~="string" or not plan.area then
		return nil,"invalid saved grading plan"
	end
	local fill_template=plan.fill_template or "grade_fill"
	if fill_template~="grade_fill" and fill_template~="grade_fill_dirt" and
			fill_template~="grade_fill_stone" then
		return nil,"invalid saved grading fill material"
	end
	local fill_materials=api.get_template_materials(fill_template)
	if not fill_materials or not next(fill_materials) then
		return nil,"saved grading fill template is unavailable"
	end
	local fill_node
	for name in pairs(fill_materials) do
		if fill_node then return nil,"saved grading fill template is ambiguous" end
		fill_node=name
	end
	local function area_reserved(record)
		for _,area in ipairs(record.resource_areas or {}) do
			if area.id==plan.area.id then
				return area.kind=="grade" and area.actor==plan.actor and
					same_pos(area.min,plan.area.min) and same_pos(area.max,plan.area.max)
			end
		end
		return false
	end
	if not area_reserved(village) then
		if not api.set_resource_areas(village_id,village.resource_areas or {}) then
			return nil,"could not reserve grading area"
		end
		village=api._load(village_id)
		plan=village and village.grade_plan
		if not plan or not area_reserved(village) then
			return nil,"grading area reservation changed; plan needs review"
		end
	end
	if plan.phase=="cuts" then
		local cut=plan.cuts[plan.cut_index]
		if cut then
			for _,job in ipairs(village.jobs or {}) do
				if job.grade_plan_id==plan.id and same_pos(job.work_pos,cut.pos) then return job.id end
			end
			local node=api.is_safe_node_position(cut.pos) and core.get_node_or_nil(cut.pos)
			if node and node.name=="air" then
				local key=cut.pos.x..":"..cut.pos.y..":"..cut.pos.z
				if not (plan.completed_cuts and plan.completed_cuts[key]) then
					return nil,"grading cut changed without a harvest record"
				end
				plan.cut_index=plan.cut_index+1
				if not api._save(village) then return nil,"could not save grading cut progress" end
				return nil,"cut complete"
			end
			if not api.inspect_grade_change(cut.pos,plan.actor,"cut") then
				return nil,"grading cut has unstable support or liquid exposure"
			end
			if not node or node.name~=cut.expected.name or (node.param2 or 0)~=(cut.expected.param2 or 0) or
				core.is_protected(cut.pos,plan.actor) then return nil,"grading cut changed; plan needs review" end
			local drop_name=node.name
			local drops_ok,drops=pcall(core.get_node_drops,node.name)
			if drops_ok and type(drops)=="table" and drops[1] then
				local first_drop=ItemStack(drops[1]):get_name()
				if first_drop~="" then drop_name=first_drop end
			end
			local jid,queue_error=api.queue_gather(village_id,plan.area.id,cut.pos,cut.standing,
				node.name,false,drop_name,{adapter="grade",role="builder",plan_id=plan.id})
			if not jid then return nil,queue_error or "grading cut is not currently reachable" end
			return jid
		end
		plan.phase="fills"
		if not api._save(village) then return nil,"could not save grading phase" end
	end
	if plan.phase=="fills" then
		local fill=plan.fills[plan.fill_index]
		if fill then
			local node=api.is_safe_node_position(fill) and core.get_node_or_nil(fill)
			if not api.inspect_grade_change(fill,plan.actor,"fill") then
				return nil,"grading fill has unstable support or liquid exposure"
			end
			local _,project=project_at(village,fill_template,fill)
			if node and node.name==fill_node then
				if not project or not project.complete then return nil,"grading fill is underway or changed" end
				plan.fill_index=plan.fill_index+1
				plan.fill_project=nil
				if not api._save(village) then return nil,"could not save grading fill progress" end
				return nil,"fill complete"
			end
			if not node or node.name~="air" or core.is_protected(fill,plan.actor) then
				return nil,"grading fill changed; plan needs review"
			end
			if project then
				if not project.complete then return nil,"grading fill is underway" end
				return nil,"completed fill is missing"
			end
			local job=api.add_build_project(village_id,fill_template,fill,plan.actor,0,
					nil,nil,nil,plan.for_existing_residents)
			if not job then return nil,"grading fill could not start" end
			return job
		end
		plan.phase="finish"
		if not api._save(village) then return nil,"could not save grading phase" end
	end
	if plan.phase=="finish" then return finish_grade(village,plan) end
	return nil,"invalid grading phase"
end

function api.plan_plot(village_id,template_id,for_existing_residents)
	local village=api._load(village_id)
	if not village then return nil,"unknown village" end
	if village.grade_plan then return api.advance_grade_plan(village_id) end
	if village.pending_house_plot and not village.pending_house_plot.road_ready and
			not village.pending_house_plot.clearance_ready then
		local ready,reason=api.advance_house_road_link(village_id)
		if not ready then return nil,reason end
		village=api._load(village_id)
		if not village then return nil,"could not reload village after road verification" end
	end
	if village.pending_house_plot and village.pending_house_plot.template~=template_id then
		if api.house_layout_same_family and
				api.house_layout_same_family(village.pending_house_plot.template,template_id) then
			template_id = village.pending_house_plot.template
		elseif not clear_pending_house_plot(village) then
			return nil,"could not release stale house plot"
		end
		village=api._load(village_id)
	end
	if village.alarm or type(village.setup_actor)~="string" then
		return nil,"incomplete village policy"
	end
	local bounds=api.get_template_bounds(template_id,0)
	local materials=api.get_template_materials(template_id)
	if not bounds or not materials then return nil,"unknown construction template" end
	local actor=village.setup_actor
	local food=api.get_food_reserve(village_id,actor,MEALS,3)
	local capacity=village.population_cap or 4
	local food_state=village.food or {}
	local population=0
	for _ in pairs(village.residents or {}) do population=population+1 end
	if not for_existing_residents and (population>=capacity or (food_state.healthy_checks or 0)<3 or not food or
			not food.reliable or food.meals<(population+1)*3 or
			(village.food_checked_at or 0)+120<
				(core.get_gametime and core.get_gametime() or os.time())) then
		return nil,"housing is not authorized"
	end
	local active_projects = 0
	for _,project in pairs(village.projects or {}) do
		if not project.complete and not (for_existing_residents and project.repair) then
			active_projects = active_projects + 1
		end
	end
	local project_limit = for_existing_residents and 2 or 1
	if active_projects >= project_limit then return nil,"construction project limit reached" end
	local spare=0
	for bed_id,bed in pairs(village.beds or {}) do
		if bed.usable and not bed.resident and
				not api.guest_bed_is_reserved(village, bed_id) and
				api.inspect_bed(village,bed,actor) then
			spare=spare+1
		end
	end
	if spare>0 then
		local reserved=village.pending_house_plot
		if reserved and reserved.clearance_ready and not reserved.project_id and
				not village.grade_plan then
			clear_pending_house_plot(village)
		end
		return nil,"a usable spare bed already exists"
	end
	local stock=available(village,actor)
	if not stock then return nil,"no stockpile" end
	local variants=api.house_layout_alternatives and
		api.house_layout_alternatives(template_id) or {template_id}
	local feasible_templates, feasible_bills = {}, {}
	local first_supply_error, any_feasible = nil, false
	for _,variant in ipairs(variants) do
		local supplied, bill, supply_error
		if api.resolve_build_template_materials then
			local resolved, resolved_bill, _, detail = api.resolve_build_template_materials(variant,stock)
			supplied, bill, supply_error = resolved, resolved_bill, detail
		else
			supplied = true
			bill = api.get_template_materials(variant)
			for item,count in pairs(bill or {}) do
				if (stock[item] or 0)<count then
					supplied = false
					break
				end
			end
			if not supplied then supply_error = "insufficient whole-template supplies" end
		end
		feasible_templates[variant] = supplied == true
		if supplied == true then feasible_bills[variant] = bill end
		any_feasible = any_feasible or supplied == true
		if not supplied and not first_supply_error then
			first_supply_error = supply_error or "insufficient template supplies"
		end
	end
	if village.pending_house_plot and not feasible_templates[template_id] then
		return nil,first_supply_error or "insufficient template supplies"
	end
	if not any_feasible then
		return nil,first_supply_error or "insufficient template supplies"
	end
	local pending=village.pending_house_plot
	if pending and pending.sector_id and not pending.clearance_ready then
		if not pending.road_ready then return nil,"sector approach is under construction" end
		local site_clear,site_reason=api.check_build_site(village,template_id,
			pending.origin,actor,pending.rotation or 0)
		if not site_clear then
			if not clear_pending_house_plot(village) then
				return nil,"could not release obstructed sector house plot"
			end
			return nil,"reserved sector house plot is obstructed; released for resurvey: "..
			tostring(site_reason)
		end
		local project_id,existing=project_at(village,template_id,pending.origin,pending.rotation)
		local job,job_error
		if existing then
			job=existing.complete and true or api.queue_build(village_id,project_id,actor)
		else
			job,job_error=api.add_build_project(village_id,template_id,pending.origin,actor,
				pending.rotation or 0,nil,nil,nil,for_existing_residents)
			local saved=api._load(village_id)
			project_id=saved and project_at(saved,template_id,pending.origin,pending.rotation)
		end
		if not job and not existing then
			return nil,"sector house could not start: "..tostring(job_error)
		end
		village=api._load(village_id)
		if not clear_pending_house_plot(village) then
			return nil,"house started but plot reservation could not be cleared"
		end
		return job or project_id,pending.origin
	end
	local candidates,offsets={},nil
	if pending and (pending.road_ready or pending.clearance_ready) then
		-- A road/clearance reservation only records where we intended to build.
		-- Re-survey the whole foundation before committing: nearby completed
		-- projects (for example the starter cistern) may occupy the footprint.
		local grade=inspect_grade(village,template_id,pending.origin,actor,pending.rotation or 0)
		if grade then grade.rotation = pending.rotation or 0 end
		if not grade then
			if not clear_pending_house_plot(village) then
				return nil,"could not release blocked house plot"
			end
			return nil,"reserved house plot is obstructed; released for resurvey"
		end
		candidates[1]=grade
	else
		offsets={}
		local sector_offsets = api.sector_housing_offsets and
			api.sector_housing_offsets(village) or
			(api.sector_house_offsets and api.sector_house_offsets(village) or {})
		for _,offset in ipairs(sector_offsets) do
			offsets[#offsets+1]={offset.x,offset.z}
		end
		for _,value in ipairs(OFFSETS) do offsets[#offsets+1]=value end
		local goal_house = village.goal_house_target
		if goal_house and (not goal_house.template or goal_house.template == template_id) then
			for index=#offsets,1,-1 do offsets[index+1]=offsets[index] end
			offsets[1] = {goal_house.origin.x-village.meeting.x,
				goal_house.origin.z-village.meeting.z}
		end
			local plot_cursor = village.plot_cursor or 0
		if #sector_offsets > 0 and village.sector_plot_order_version ~= 1 then
			plot_cursor = 0
		end
		local clearance
		for index=1,math.min(#offsets,24) do
			local index_in_list=((plot_cursor+index-1)%#offsets)+1
			local actual=offsets[index_in_list]
			local origin={x=village.meeting.x+actual[1],y=village.meeting.y,z=village.meeting.z+actual[2]}
			local ranked = {}
			local layouts = api.house_layout_family_candidates and
				api.house_layout_family_candidates(template_id,origin) or
				{{origin=origin,variant_id=template_id,rotation=0,bounds=bounds}}
			for layout_index,layout in ipairs(layouts) do
				local variant = layout.variant_id or template_id
				local local_bounds=layout.bounds
				local allowed=local_bounds ~= nil and api.inside_village(village,origin)
				if allowed then
					for _,x in ipairs({local_bounds.min_x,local_bounds.max_x}) do
						for _,y in ipairs({local_bounds.min_y,local_bounds.max_y}) do
							for _,z in ipairs({local_bounds.min_z,local_bounds.max_z}) do
								if not api.inside_village(village,{x=origin.x+x,y=origin.y+y,z=origin.z+z}) then allowed=false end
							end
						end
					end
					if local_bounds.min_y<0 or local_bounds.max_y>4 or local_bounds.min_x<-4 or
							local_bounds.max_x>4 or local_bounds.min_z<-4 or local_bounds.max_z>4 then
						allowed=false
					end
				end
				for _,area in ipairs(village.resource_areas or {}) do
					if allowed and origin.x+local_bounds.max_x>=area.min.x and
							origin.x+local_bounds.min_x<=area.max.x and
							origin.z+local_bounds.max_z>=area.min.z and
							origin.z+local_bounds.min_z<=area.max.z and
							origin.y+local_bounds.max_y>=area.min.y-1 and
							origin.y+local_bounds.min_y<=area.max.y+1 then allowed=false end
				end
				if allowed and feasible_templates[variant] then
					local grade=inspect_grade(village,variant,origin,actor,layout.rotation)
					if not grade and layout.rotation == 0 and not clearance then
						clearance={origin=origin,template=variant,bounds=local_bounds}
					end
					if grade then
						grade.template=variant
						grade.origin={x=origin.x,y=grade.grade+1,z=origin.z}
						grade.rotation=layout.rotation
						local in_bounds=true
						for _,x in ipairs({local_bounds.min_x,local_bounds.max_x}) do
							for _,y in ipairs({local_bounds.min_y,local_bounds.max_y}) do
								for _,z in ipairs({local_bounds.min_z,local_bounds.max_z}) do
									if not api.inside_village(village,{x=grade.origin.x+x,
											y=grade.origin.y+y,z=grade.origin.z+z}) then in_bounds=false end
								end
							end
						end
						if in_bounds then
							grade.layout_index=layout_index
							ranked[#ranked+1]=grade
						end
					end
				end
			end
			table.sort(ranked,function(first,second)
				local first_edits,second_edits=#first.cuts+#first.fills,#second.cuts+#second.fills
				if first_edits ~= second_edits then return first_edits < second_edits end
				local first_shift=math.abs(first.grade-(origin.y-1))
				local second_shift=math.abs(second.grade-(origin.y-1))
				if first_shift ~= second_shift then return first_shift < second_shift end
				return first.layout_index < second.layout_index
			end)
			for _,grade in ipairs(ranked) do candidates[#candidates+1]=grade end
		end
		if #candidates==0 and clearance and api.start_bootstrap_clearance then
			local sector_id,sector=api.sector_for_origin and
				api.sector_for_origin(village,clearance.origin)
			if (not sector_id or sector and sector.road_ready==true) and
					api.start_bootstrap_clearance(village_id,clearance.origin,clearance.template or template_id,
						clearance.bounds,sector_id,for_existing_residents) then
				return nil,"clearing obstructed house plot"
			end
		end
	end
	if offsets then
		local previous_plot_cursor = village.plot_cursor
		local previous_sector_plot_order_version = village.sector_plot_order_version
		local sector_offsets = api.sector_housing_offsets and
			api.sector_housing_offsets(village) or
			(api.sector_house_offsets and api.sector_house_offsets(village) or {})
		local plot_cursor = village.plot_cursor or 0
		if #sector_offsets > 0 and village.sector_plot_order_version ~= 1 then
			plot_cursor = 0
			village.sector_plot_order_version = 1
		end
		village.plot_cursor=(plot_cursor+2)%#offsets
		if not api._save(village) then
			village.plot_cursor = previous_plot_cursor
			village.sector_plot_order_version = previous_sector_plot_order_version
			return nil, "could not save plot survey cursor"
		end
	end
	local route_error
	for _,grade in ipairs(candidates) do
		local selected_template=grade.template or template_id
		local edit_count=#grade.cuts+#grade.fills
		local available_after_cuts=projected_grade_stock(stock,grade.cuts)
		local selected_materials=feasible_bills[grade.template or template_id] or materials
		local fill_template=choose_grade_fill_template(available_after_cuts,selected_materials,#grade.fills)
		if fill_template then
			if edit_count==0 then
				local site_clear,site_reason=api.check_build_site(village,selected_template,
					grade.origin,actor,grade.rotation or 0)
				if not site_clear then
					if pending then
						if not clear_pending_house_plot(village) then
							return nil,"could not release obstructed house plot"
						end
						return nil,"reserved house plot is obstructed; released for resurvey: "..
							tostring(site_reason)
					end
					route_error=site_reason
				else
				local connected,reason=house_entrance_connected(village,
					{origin=grade.origin,actor=actor,rotation=grade.rotation or 0})
				local sector_id, sector = api.sector_for_origin and
					api.sector_for_origin(village,grade.origin)
				local needs_sector_road = sector and sector.road_ready ~= true
				if connected and not needs_sector_road then
					local job,job_error
					if pending and pending.clearance_ready then
						local existing_id,existing=project_at(village,selected_template,grade.origin,grade.rotation)
						if existing then
							job=existing.complete and true or
								api.queue_build(village_id,existing_id,actor)
						else
							job,job_error=api.add_build_project(village_id,selected_template,grade.origin,actor,
								grade.rotation or 0,nil,nil,nil,for_existing_residents)
						end
					else
						job,job_error=api.add_build_project(village_id,selected_template,grade.origin,actor,
							grade.rotation or 0,nil,nil,nil,for_existing_residents)
					end
					if job then
						if pending then
							village=api._load(village_id)
							if not clear_pending_house_plot(village) then
								return nil, "house started but plot reservation could not be cleared"
							end
						end
						return job,grade.origin
					end
					if pending then
						return nil,"reserved house project could not start: "..
							tostring(job_error)
					end
				else
					if pending and pending.clearance_ready then
						local road_job, road_error = api.start_house_road_link(village_id,
								selected_template, grade.origin, actor, sector_id, grade.rotation or 0)
						if road_job then return road_job,grade.origin end
						route_error=road_error or reason
					elseif pending then
						village=api._load(village_id)
						if not clear_pending_house_plot(village) then
							return nil, "could not release unreachable house plot"
						end
					else
						local road_job, road_error = api.start_house_road_link(
								village_id, selected_template, grade.origin, actor,
								sector_id, grade.rotation or 0)
						if road_job then return road_job,grade.origin end
						route_error=road_error or reason
					end
				end
				end
			else
				if #(village.resource_areas or {})>=(api.MAX_RESOURCE_AREAS or 32) then return nil,"resource area limit reached" end
				local area_positions={}
				for _,cut in ipairs(grade.cuts) do
					area_positions[#area_positions+1]=cut.pos
					area_positions[#area_positions+1]=cut.standing
				end
				local minp,maxp=box_for_positions(area_positions)
				if not minp then minp,maxp=box_for_positions(grade.fills) end
				local id="grade_"..tostring(os.time()).."_"..tostring(village.next_job or 1)
				local plan={id=id,template=selected_template,origin=grade.origin,actor=actor,
					rotation=grade.rotation or 0,cuts=grade.cuts,
					for_existing_residents=for_existing_residents==true,
					fills=grade.fills,fill_template=fill_template,
					cut_index=1,fill_index=1,phase="cuts",
					area={id=id,kind="grade",actor=actor,min=minp,max=maxp}}
				village.grade_plan=plan
				if not api._save(village) then
					village.grade_plan=nil
					return nil,"could not save grading plan"
				end
				return api.advance_grade_plan(village_id)
			end
		end
	end
	if route_error then return nil,"no surveyed plot has a safe road route: "..route_error end
	return nil,"no serviceable plot in the bounded survey"
end
