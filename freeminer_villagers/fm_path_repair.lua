-- Fill a verified one-node pit after a resident is rescued from it.
local api = freeminer_villagers
local MATERIALS = {"default:dirt", "default:cobble"}
local SIDES = {{1,0},{-1,0},{0,1},{0,-1}}
local CUT_DROPS = {
	["default:dirt"] = "default:dirt",
	["default:dirt_with_grass"] = "default:dirt",
	["default:dirt_with_dry_grass"] = "default:dirt",
	["default:dirt_with_snow"] = "default:dirt",
	["default:stone"] = "default:cobble",
}

local function offset(pos, x, y, z)
	return {x=pos.x+x,y=pos.y+y,z=pos.z+z}
end

local function same(a, b)
	return a and b and a.x==b.x and a.y==b.y and a.z==b.z
end

local function quarry_descent_owns_hole(village, hole)
	local plan = village and village.quarry_descent
	if type(plan) ~= "table" or type(plan.entry) ~= "table" or
		type(plan.steps) ~= "number" or plan.steps < 1 then return false end
	for step = 0, plan.steps do
		local tread = {x=plan.entry.x + step * plan.dx,
			y=plan.entry.y - step, z=plan.entry.z + step * plan.dz}
		-- Protect the tread and the support directly below it. Recovery may
		-- rescue a worker from an intentional stair hole, but must not cut the
		-- entry floor or fill a stair step as if the route were damaged.
		if hole.x == tread.x and hole.z == tread.z and
				(hole.y == tread.y or hole.y == tread.y - 1) then
			return true
		end
	end
	return false
end

local function node_at(pos)
	if not api.is_safe_node_position(pos) then return nil end
	local node = core.get_node_or_nil(pos)
	if not node or node.name=="ignore" then return nil end
	return node
end

local function stable(pos, actor)
	local node = node_at(pos)
	local def = node and core.registered_nodes[node.name]
	return def and api.is_stable_build_support(node,def,pos) and
		(def.damage_per_second or 0)<=0 and (def.liquidtype or "none")=="none" and
		core.get_item_group(node.name,"water")<=0 and
		core.get_item_group(node.name,"lava")<=0 and
		not core.is_protected(pos,actor) and not core.is_protected(pos,"")
end

local function fill_site_valid(village, job, ignore_object)
	local work = job.work_pos
	local actor = job.actor
	if not work or type(actor)~="string" or actor=="" or
			actor~=village.setup_actor or not api.inside_village(village,work) or
			core.is_protected(work,actor) or core.is_protected(work,"") then return false end
	if job.path_repair_step then
		local hole, rim=job.path_repair_hole,job.path_repair_rim
		if not hole or not rim or rim.y~=hole.y or
				math.abs(rim.x-hole.x)+math.abs(rim.z-hole.z)~=1 or
				work.x~=rim.x or work.y~=rim.y-1 or work.z~=rim.z or
				not stable(offset(hole,0,-1,0),actor) then return false end
		local step,head,above,opened_rim=node_at(work),node_at(offset(work,0,1,0)),
			node_at(offset(work,0,2,0)),node_at(rim)
		if not step or step.name~="air" or not head or head.name~="air" or
				not above or above.name~="air" or not opened_rim or opened_rim.name~="air" then
			return false
		end
		if api.object_intersects_box and api.object_intersects_box({
				min={x=work.x-0.5,y=work.y-0.5,z=work.z-0.5},
				max={x=work.x+0.5,y=work.y+2.5,z=work.z+0.5}},ignore_object) then
			return false
		end
		return true
	end
	local opening = node_at(work)
	local head = node_at(offset(work,0,1,0))
	local above = node_at(offset(work,0,2,0))
	if not opening or opening.name~="air" or not head or head.name~="air" or
			not above or above.name~="air" or not stable(offset(work,0,-1,0),actor) then
		return false
	end
	for _, side in ipairs(SIDES) do
		local rim = offset(work,side[1],0,side[2])
		if not stable(rim,actor) or not api.inside_village(village,rim) then return false end
	end
	if api.object_intersects_box and api.object_intersects_box({
			min={x=work.x-0.5,y=work.y-0.5,z=work.z-0.5},
			max={x=work.x+0.5,y=work.y+2.5,z=work.z+0.5}},ignore_object) then
		return false
	end
	return true
end

local function standing_valid(village, work, actor, candidate)
	local dx,dy,dz=candidate.x-work.x,candidate.y-work.y,candidate.z-work.z
	if dx*dx+dy*dy+dz*dz>4 or dx*dx+dz*dz==0 or
			not api.inside_village(village,candidate) or
			core.is_protected(candidate,actor) or core.is_protected(candidate,"") then
		return false
	end
	local feet, head = node_at(candidate), node_at(offset(candidate,0,1,0))
	return feet and head and feet.name=="air" and head.name=="air" and
		stable(offset(candidate,0,-1,0),actor) and
		api.line_to_node_clear(candidate,work)
end

local function fill_standing_valid(village, work, actor, candidate)
	if candidate.y~=work.y+1 or
			math.abs(candidate.x-work.x)+math.abs(candidate.z-work.z)~=1 or
			not api.inside_village(village,candidate) or
			core.is_protected(candidate,actor) or core.is_protected(candidate,"") then
		return false
	end
	local feet,head=node_at(candidate),node_at(offset(candidate,0,1,0))
	return feet and head and feet.name=="air" and head.name=="air" and
		stable(offset(candidate,0,-1,0),actor) and api.line_to_node_clear(candidate,work)
end

local function ensure_area(village, hole, actor)
	for _, area in ipairs(village.resource_areas or {}) do
		if area.id == "path_repair" then
			if area.kind ~= "path_repair" or area.actor ~= actor then
				return nil, "repair area belongs to another plan"
			end
			local minp,maxp=api._copy(area.min),api._copy(area.max)
			for _,axis in ipairs({"x","y","z"}) do
				minp[axis]=math.min(minp[axis],hole[axis]-2)
				maxp[axis]=math.max(maxp[axis],hole[axis]+2)
				if maxp[axis]-minp[axis]+1>32 then return nil,"repair area bounds exceeded" end
			end
			if minp.x~=area.min.x or minp.y~=area.min.y or minp.z~=area.min.z or
					maxp.x~=area.max.x or maxp.y~=area.max.y or maxp.z~=area.max.z then
				local areas=api._copy(village.resource_areas)
				for _,entry in ipairs(areas) do
					if entry.id==area.id then entry.min,entry.max=minp,maxp end
				end
				if not api.set_resource_areas(village.id,areas) then
					return nil,"could not expand repair area"
				end
			end
			return area.id
		end
	end
	if #(village.resource_areas or {}) >= (api.MAX_RESOURCE_AREAS or 32) then return nil, "resource area limit reached" end
	local area = {id="path_repair", kind="path_repair", actor=actor,
		min={x=hole.x-2,y=hole.y-1,z=hole.z-2},
		max={x=hole.x+2,y=hole.y+1,z=hole.z+2}}
	local areas = api._copy(village.resource_areas or {})
	areas[#areas+1] = area
	if not api.set_resource_areas(village.id, areas) then return nil, "could not reserve repair area" end
	return area.id
end

local function safe_path_cut(village, work, actor)
	if not api.inside_village(village,work) or core.is_protected(work,actor) or
			core.is_protected(work,"") then return false end
	for _, area in ipairs(village.resource_areas or {}) do
		if area.id ~= "path_repair" and api.in_approved_area(village,work,area.id) then
			return false
		end
	end
	for _, project in pairs(village.projects or {}) do
		if project.origin then
			local b=api.get_template_bounds(project.template,project.rotation or 0,
				project.template_definition)
			if not b then return false end
			local p=project.origin
			if work.x>=p.x+b.min_x-1 and work.x<=p.x+b.max_x+1 and
					work.y>=p.y+b.min_y-1 and work.y<=p.y+b.max_y+1 and
					work.z>=p.z+b.min_z-1 and work.z<=p.z+b.max_z+1 then return false end
		end
	end
	local node=node_at(work)
	local above=node_at(offset(work,0,1,0))
	local def=node and core.registered_nodes[node.name]
	return node and CUT_DROPS[node.name] and def and def.walkable and
		(def.damage_per_second or 0)==0 and (def.liquidtype or "none")=="none" and
		core.get_item_group(node.name,"falling_node")==0 and above and
		core.get_item_group(above.name,"falling_node")==0
end

function api.stuck_path_cut_valid(id, job)
	local village=api._load(id)
	if not village or not job or job.area_id~="path_repair" or
			job.actor~=village.setup_actor or not job.target or not job.work_pos or
			not job.expected or not api.in_approved_area(village,job.work_pos,job.area_id) or
			math.abs(job.work_pos.x-job.target.x)+math.abs(job.work_pos.z-job.target.z)~=1 or
			job.work_pos.y<job.target.y or job.work_pos.y>job.target.y+1 then return false end
	local node=node_at(job.work_pos)
	return node and node.name==job.expected.name and
		(node.param2 or 0)==(job.expected.param2 or 0) and
		safe_path_cut(village,job.work_pos,job.actor)
end

function api.plan_stuck_path_cut(worker, feet)
	local village = api._load(worker.village)
	local travel = worker.travel
	local target = travel and travel.job and travel.job.target
	local resident = village and village.residents and village.residents[worker.resident]
	local actor = village and village.setup_actor
	local function diagnostic(reason)
		local now = core.get_us_time() / 1000000
		if now < (worker.stuck_cut_diagnostic_at or 0) then return end
		worker.stuck_cut_diagnostic_at = now + 20
		core.log("action", "[fm_villagers] event=stuck_path_cut_skipped village=" ..
			tostring(worker.village) .. " resident=" .. tostring(worker.resident) ..
			" reason=" .. tostring(reason) .. " feet=" .. core.pos_to_string(feet))
	end
	if not village or not resident then diagnostic("missing_village_or_resident"); return nil end
	if not target or not actor or actor == "" then diagnostic("missing_target_or_actor"); return nil end
	if resident.transfer then diagnostic("item_transfer_pending"); return nil end
	if (resident.carried or "") ~= "" then diagnostic("carrying_item"); return nil end
	if travel.job.managed_adapter == "stuck_path_cut" then
		diagnostic("already_clearing_path"); return nil
	end
	if not api.resident_inventory_has_free_slot(resident) then
		diagnostic("inventory_full"); return nil
	end
	local sides = {}
	for _, side in ipairs(SIDES) do sides[#sides + 1] = side end
	table.sort(sides, function(a, b)
		return (feet.x + a[1] - target.x)^2 + (feet.z + a[2] - target.z)^2 <
			(feet.x + b[1] - target.x)^2 + (feet.z + b[2] - target.z)^2
	end)
	local rejection = "no_adjacent_clearable_node"
	for _, side in ipairs(sides) do
		local column = offset(feet, side[1], 0, side[2])
		-- The cell below the worker's feet is the adjacent walking surface.
		-- Removing it creates a hole rather than opening a blocked route.
		for _, dy in ipairs({1, 0}) do
			local work = offset(column, 0, dy, 0)
			local node = node_at(work)
			if node and CUT_DROPS[node.name] then
				if not safe_path_cut(village, work, actor) then
					rejection = "adjacent_node_is_unsafe_reserved_or_a_project_boundary"
				elseif not standing_valid(village, work, actor, feet) then
					rejection = "no_safe_standing_cell_beside_adjacent_node"
				else
					local area = ensure_area(village, feet, actor)
					if not area then
						rejection = "path_repair_area_unavailable"
					else
						local id, err = api.queue_gather(worker.village, area, work, feet,
							node.name, false, CUT_DROPS[node.name], {
							adapter = "stuck_path_cut", role = resident.role or "gatherer",
							priority = 100})
						if id then
							local updated = api._load(worker.village)
							for _, job in ipairs(updated and updated.jobs or {}) do
								if job.id == id then
									job.resident = worker.resident
									if api._save(updated) then
										core.log("action", "[fm_villagers] event=stuck_path_cut_queued village=" ..
											tostring(worker.village) .. " resident=" ..
											tostring(worker.resident) .. " job=" .. tostring(id) ..
											" pos=" .. core.pos_to_string(work))
										return id
									end
								end
							end
						else
							rejection = err or "clearance_job_rejected"
						end
					end
				end
			end
		end
	end
	diagnostic(rejection)
	return nil
end

local function queue_cut(village, resident_id, resident, hole, origin, actor)
	local area_id, area_error = ensure_area(village, hole, actor)
	if not area_id then return nil, area_error end
	local reasons = {}
	for _, side in ipairs(SIDES) do
		local work = offset(hole, side[1], 0, side[2])
		local node = node_at(work)
		local def = node and core.registered_nodes[node.name]
		if node and def and def.walkable and node.name ~= "ignore" and
				CUT_DROPS[node.name] and (def.damage_per_second or 0)<=0 and
				(def.liquidtype or "none")=="none" and
				core.get_item_group(node.name,"falling_node")<=0 and
				api.inside_village(village, work) and
				not core.is_protected(work, actor) and not core.is_protected(work, "") then
			local direct={x=math.floor(origin.x+0.5),y=math.floor(origin.y+0.5),
				z=math.floor(origin.z+0.5)}
			local standing=standing_valid(village,work,actor,direct) and direct or
				api.find_reachable_standing(origin, work, actor, 1, nil,
					function(candidate) return standing_valid(village, work, actor, candidate) end, 1, 2)
			if standing then
				local drop = CUT_DROPS[node.name]
				if type(drop) == "string" and drop:match("^[%w_-]+:[%w_-]+$") then
					local object=api.get_active_resident and
						api.get_active_resident(village.id,resident_id)
					local probe={kind="gather",expected={name=node.name},drop_name=drop,
						managed_adapter="path_repair_cut",work_pos=work,actor=actor}
					local tool=object and api.worker_dig_tool and
						api.worker_dig_tool(probe,object,village.id,resident_id)
					if not tool or not tool.available then
						reasons[#reasons+1]="no game-defined tool can dig rim"
					else
						local id, err = api.queue_gather(village.id, area_id, work, standing,
							node.name, false, drop, {adapter="path_repair_cut",
							role=resident.role or "builder", priority=99,
							fields={hole=hole,stockpile=village.stockpile}})
						if id then return id end
						reasons[#reasons+1] = err or "cut queue rejected"
					end
				else
					reasons[#reasons+1] = "rim has no safe item drop"
				end
			else
				reasons[#reasons+1] = "no reachable rim block"
			end
		else
			reasons[#reasons+1] = "no safe diggable rim block"
		end
	end
	return nil, table.concat(reasons, "; ")
end

function api.path_repair_cut_valid(village_id, job)
	local village=api._load(village_id)
	local hole=job and job.path_repair_hole
	local work=job and job.work_pos
	local area=village and job and api.area_for(village,job.area_id)
	if not village or not hole or not work or not area or area.kind~="path_repair" or
			area.actor~=village.setup_actor or job.actor~=area.actor or
			job.expected==nil or not api.inside_village(village,hole) or
			not api.in_approved_area(village,work,job.area_id) or
			math.abs(work.x-hole.x)+math.abs(work.z-hole.z)~=1 or work.y~=hole.y or
			not stable(offset(hole,0,-1,0),job.actor) or
			core.is_protected(work,job.actor) or core.is_protected(work,"") then return false end
	local node=node_at(work)
	local def=node and core.registered_nodes[node.name]
	return node and def and def.walkable and CUT_DROPS[node.name] and
		(def.damage_per_second or 0)<=0 and (def.liquidtype or "none")=="none" and
		core.get_item_group(node.name,"falling_node")<=0 and node.name==job.expected.name and
		(node.param2 or 0)==(job.expected.param2 or 0)
end

function api.path_repair_cut_successors(job)
	local item=job.drop_name
	local hole,rim=job.path_repair_hole,job.work_pos
	if not hole or not rim or (item~="default:dirt" and item~="default:cobble") then
		return {}
	end
	local work=offset(rim,0,-1,0)
	return {{kind="path_repair_fill",role="builder",priority=100,actor=job.actor,
		target=api._copy(job.path_repair_stock_target or job.target),
		stock_target=api._copy(job.path_repair_stock_target or job.target),
		work_pos=work,standing=api._copy(job.target),expected={name="air",param2=0},
		fill_item=item,path_repair_step=true,path_repair_hole=api._copy(hole),
		path_repair_rim=api._copy(rim),reach=1.5}}
end

function api.queue_path_hole_repair(village_id, resident_id, hole, origin)
	local village=api._load(village_id)
	local resident=village and village.residents and village.residents[resident_id]
	local actor=village and village.setup_actor
	if not village or not resident or not actor or type(hole)~="table" or
			not api.is_safe_node_position(hole) or not api.is_safe_node_position(origin) then
		return nil,"invalid recovery hole"
	end
	local work={x=math.floor(hole.x),y=math.floor(hole.y),z=math.floor(hole.z)}
	if quarry_descent_owns_hole(village, work) then
		return nil,"hole belongs to active quarry descent"
	end
	local probe={work_pos=work,actor=actor}
	for _, job in ipairs(village.jobs or {}) do
		if (job.kind=="path_repair_fill" or job.managed_adapter=="path_repair_cut") and
				(job.path_repair_hole and same(job.path_repair_hole,work) or same(job.work_pos,work)) then
			return job.id
		end
	end
	if fill_site_valid(village,probe) then
	local has_material=false
	for _, name in ipairs(MATERIALS) do
		if api.find_unreserved_stockpile_slot and
				api.find_unreserved_stockpile_slot(village_id,actor,name) then
			has_material=true
			break
		end
	end
	if has_material then
	local standing=api.find_reachable_standing(origin,work,actor,1,nil,function(candidate)
		return fill_standing_valid(village,work,actor,candidate)
	end,1,2)
	if standing then return api.append_job_saved(village,{kind="path_repair_fill",role=resident.role or "builder",
		priority=96,actor=actor,target=api._copy(village.stockpile),stock_target=api._copy(village.stockpile),
		work_pos=work,standing=api._copy(standing),expected={name="air",param2=0},
		fill_item=nil,reach=1.5}) end
	end
	end
	return queue_cut(village,resident_id,resident,work,origin,actor)
end

local function get_job(village, id)
	for _, job in ipairs(village.jobs or {}) do
		if job.id==id and job.kind=="path_repair_fill" then return job end
	end
end

api.register_job_handler("path_repair_fill",function(_, object, village_id, resident_id, lease)
	local village=api._load(village_id)
	local job=village and get_job(village,lease.job_id)
	local resident=village and village.residents[resident_id]
	if not job then return "done" end
	if not resident or not api.has_job_lease(village_id,resident_id,
			job.id,lease.token) then return "retry" end
	local carried=ItemStack(resident.carried or "")
	if job.fill_phase=="placed" then
		local placed=node_at(job.work_pos)
		if not placed then return "wait" end
		if placed.name=="air" then
			job.fill_phase,job.fill_before=nil,nil
			if not api._save(village) then return "wait" end
		else
			return "done"
		end
	end
	if job.fill_phase=="prepared" then
		local placed=node_at(job.work_pos)
		if placed and placed.name==job.fill_item then
			local previous_carried,previous_phase=resident.carried,job.fill_phase
			if resident.carried==job.fill_before then resident.carried="" end
			job.fill_phase="placed"
			if not api._save(village) then
				resident.carried=previous_carried
				job.fill_phase=previous_phase
				return "wait"
			end
			return "done"
		end
	end
	if not fill_site_valid(village,job,object) then
		return node_at(job.work_pos) and "done" or "wait"
	end
	if not job.fill_item or carried:get_name()~=job.fill_item then
		if not carried:is_empty() then return "retry" end
		if not (api.stockpile_target_in_range and
				api.stockpile_target_in_range(village.stockpile, object:get_pos()) or
				api.near(object:get_pos(),village.stockpile,2)) then
			local previous_target=job.target
			job.target=api._copy(village.stockpile)
			if not api._save(village) then job.target=previous_target;return "wait" end
			api.retarget_work(object,job.target,village_id,resident_id)
			return "wait"
		end
		local selected=job.fill_item
		if not selected then
			for _, name in ipairs(MATERIALS) do
				if api.reserve_stockpile(village_id,resident_id,job.id,lease.token,job.actor,
						{[name]=1}) then
					selected=name
					break
				end
			end
		end
		if not selected then return "retry" end
		if not api.get_stockpile_reservation(village_id,resident_id,
				job.id,lease.token,job.actor) then
			if not api.reserve_stockpile(village_id,resident_id,job.id,lease.token,
				job.actor,{[selected]=1}) then return "retry" end
		end
		local previous_item,previous_resident=job.fill_item,job.resident
		job.fill_item,job.resident=selected,resident_id
		if not api._save(village) then
			job.fill_item,job.resident=previous_item,previous_resident
			return "wait"
		end
		local reservation=api.get_stockpile_reservation(village_id,resident_id,
			job.id,lease.token,job.actor)
			local index
		for slot in pairs(reservation or {}) do index=slot;break end
		if not index or not api.pickup_reserved_slot(village_id,resident_id,
				job.id,lease.token,job.actor,index) then return "wait" end
		if not api.resolve_transfer(village_id,resident_id,job.actor) then return "wait" end
		village=api._load(village_id)
		job=get_job(village,lease.job_id)
		resident=village and village.residents[resident_id]
		if not job or not resident then return "retry" end
		local previous_target=job.target
		job.target=api._copy(job.standing)
		if not api._save(village) then
			job.target=previous_target
			return "wait"
		end
		api.retarget_work(object,job.target,village_id,resident_id)
		return "wait"
	end
	if not api.near(object:get_pos(),job.standing,1.5) or carried:get_name()~=job.fill_item or
			carried:get_count()<1 or not fill_standing_valid(village,job.work_pos,job.actor,job.standing) then
		return "retry"
	end
	local support=job.path_repair_step and offset(job.path_repair_hole,0,-1,0) or
		offset(job.work_pos,0,-1,0)
	job.fill_phase="prepared"
	job.fill_before=carried:to_string()
	if not api._save(village) then job.fill_phase,job.fill_before=nil,nil;return "wait" end
	local remainder=api.place_village_node(carried,object,
		{type="node",under=support,above=job.work_pos},0,job.actor)
	local placed=node_at(job.work_pos)
	if not placed or placed.name~=job.fill_item or not remainder or
			not remainder:is_empty() then return "retry" end
	job.fill_phase="placed"
	resident.carried=""
	if not api._save(village) then resident.carried=carried:to_string();return "wait" end
	core.log("action","[fm_villagers] event=path_repair_filled village=" ..
		tostring(village_id) .. " resident=" .. tostring(resident_id) ..
		" job=" .. tostring(job.id) .. " item=" .. tostring(job.fill_item) ..
		" position=" .. core.pos_to_string(job.work_pos))
	return "done"
end)
