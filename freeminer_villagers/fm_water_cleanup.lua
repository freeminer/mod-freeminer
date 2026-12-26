-- Bucket one nearby isolated source that blocks a concrete construction job.
local api = freeminer_villagers
local copy = api._copy
local PAD = "freeminer_villagers:absorbent_pad"
local WET_PAD = "freeminer_villagers:wet_absorbent_pad"
local MAX_PAD_PATH_BATCH = 16
if core.register_craftitem and core.register_craft then
	core.register_craftitem(PAD, {description="Absorbent Wood Pad",
		inventory_image="default_wood.png^[colorize:#e1c96a:100"})
	core.register_craftitem(WET_PAD, {description="Wet Absorbent Wood Pad",
		inventory_image="default_wood.png^[colorize:#528ac1:140"})
	core.register_craft({type="shapeless",output=PAD,
		recipe={"group:wood","group:wood","group:wood","group:wood"}})
	core.register_craft({type="cooking",output=PAD,recipe=WET_PAD,cooktime=3})
end
local directions = {{1,0,0},{-1,0,0},{0,1,0},{0,-1,0},{0,0,1},{0,0,-1}}
local function village_view(id, fields)
	if type(core) == "table" and
			type(core.native_village_store_fields) == "function" then
		local view = core.native_village_store_fields(id, fields)
		if view then return view end
	end
	return api._load(id)
end
local function key(p) return p.x .. ":" .. p.y .. ":" .. p.z end
local function water(node)
	return node and (node.name == "default:water_source" or node.name == "default:water_flowing" or
			node.name == "default:river_water_source" or node.name == "default:river_water_flowing")
end
local function same_pos(a,b)
	return a and b and a.x==b.x and a.y==b.y and a.z==b.z
end
local function build_replaces_water(village, cleanup)
	for _,parent in ipairs(village.jobs or {}) do
		if parent.kind=="build" and parent.expected and water(parent.expected) and
				same_pos(parent.work_pos,cleanup.work_pos) and
				parent.expected.name==cleanup.expected.name then
			for _,dependency in ipairs(parent.depends_on or {}) do
				if dependency==cleanup.id then return parent end
			end
		end
	end
end
local function source(node)
	return node and (node.name == "default:water_source" or node.name == "default:river_water_source")
end
local function protected(p, actor)
	return core.is_protected(p, actor) or core.is_protected(p, "")
end

-- The pad can draw water around a corner through a short, open passage.
-- It cannot draw through solid or protected nodes.
local function pad_connected(from, target, actor)
	local start={x=math.floor(from.x+0.5),y=math.floor(from.y+0.5),z=math.floor(from.z+0.5)}
	local queue,seen,index={{pos=start,steps=0}},{[key(start)]=true},1
	while index<=#queue and index<=512 do
		local current=queue[index]; index=index+1
		if key(current.pos)==key(target) then return true end
		if current.steps<6 then
			for _,d in ipairs(directions) do
				local p={x=current.pos.x+d[1],y=current.pos.y+d[2],z=current.pos.z+d[3]}
				local k=key(p)
				if not seen[k] and api.is_safe_node_position(p) and not protected(p,actor) then
					seen[k]=true
					local n=core.get_node_or_nil(p)
					local def=n and core.registered_nodes[n.name]
					if def and not def.walkable and n.name~="ignore" and
							(def.damage_per_second or 0)<=0 and
							((def.liquidtype or "none")=="none" or water(n)) then
						queue[#queue+1]={pos=p,steps=current.steps+1}
					end
				end
			end
		end
	end
	return false
end

local isolated_source
local function pad_approach(source_pos, stock, actor, avoid)
	if type(core.native_mob_has_ground_path)~="function" then return nil end
	local pending_paths={}
	local function resolve_paths()
		if #pending_paths==0 then return nil end
		local candidates=pending_paths
		pending_paths={}
		if type(core.native_mob_has_ground_paths)=="function" and #candidates>1 then
			local targets={}
			for index,candidate in ipairs(candidates) do targets[index]=candidate end
			local ok,routes=pcall(core.native_mob_has_ground_paths,stock,targets,1,1,true)
			local valid=ok and type(routes)=="table"
			local route_count=valid and #routes or 0
			if valid and (route_count==0 or route_count>#targets or
					(route_count<#targets and routes[route_count]~=true)) then
				valid=false
			end
			if valid then
				for index=1,route_count do
					if type(routes[index])~="boolean" then valid=false; break end
				end
			end
			if valid then
				for index=1,route_count do
					if routes[index] then return candidates[index] end
				end
				return nil
			end
		end
		for _,candidate in ipairs(candidates) do
			if core.native_mob_has_ground_path(stock,candidate,1,1)==true then
				return candidate
			end
		end
		return nil
	end
	for dx=-3,3 do for dz=-3,3 do for dy=-1,2 do
		if dx*dx+dy*dy+dz*dz<=12.25 then
			local p={x=source_pos.x+dx,y=source_pos.y+dy,z=source_pos.z+dz}
			local below={x=p.x,y=p.y-1,z=p.z}; local head={x=p.x,y=p.y+1,z=p.z}
			if (not avoid or key(p)~=key(avoid)) and api.is_safe_node_position(p) and api.is_safe_node_position(below) and
					api.is_safe_node_position(head) and not protected(p,actor) and
					not protected(below,actor) and not protected(head,actor) then
				local a,b,c=core.get_node_or_nil(p),core.get_node_or_nil(below),core.get_node_or_nil(head)
				local ad,bd,cd=a and core.registered_nodes[a.name],b and core.registered_nodes[b.name],
						c and core.registered_nodes[c.name]
				if ad and bd and cd and not ad.walkable and bd.walkable and not cd.walkable and
						(ad.liquidtype or "none")=="none" and (cd.liquidtype or "none")=="none" and
						api.is_stable_build_support(b,bd,below) and (ad.damage_per_second or 0)<=0 and
						(bd.damage_per_second or 0)<=0 and (cd.damage_per_second or 0)<=0 and
						pad_connected(p,source_pos,actor) then
						pending_paths[#pending_paths+1]=p
						if #pending_paths>=MAX_PAD_PATH_BATCH or
							type(core.native_mob_has_ground_paths)~="function" then
							local found=resolve_paths()
							if found then return found end
						end
					end
			end
		end
	end end end
	return resolve_paths()
end

function api.refresh_water_standing(travel, object)
	if not travel or travel.job.kind~="clear_water" then return false end
	local village=village_view(travel.village, {
		"boundary", "meeting", "projects", "resource_areas",
		"sector_approach_bounds", "sectors", "stockpile"})
	local job = core.native_village_store_job_fields(travel.village,
		travel.job.id, {"kind", "cleanup_phase", "bucket_before", "resident",
			"work_pos", "expected", "tool_item", "actor", "field_target",
			"target"})
	if not job or job.kind~="clear_water" or job.cleanup_phase or not job.bucket_before or
			job.resident~=travel.resident or
			not api.has_job_lease(travel.village,travel.resident,job.id,travel.token) then return false end
	local node=core.get_node_or_nil(job.work_pos)
	local origin=object:get_pos()
	local source_ok=job.tool_item==PAD and water(node) or
		isolated_source(village,job.work_pos,node,job.actor)
	if not origin or not node or node.name~=job.expected.name or
			(node.param2 or 0)~=(job.expected.param2 or 0) or not source_ok then
		return false
	end
	local target
	if job.tool_item==PAD then
		target=pad_approach(job.work_pos,origin,job.actor,job.field_target)
	else
		target=api.find_reachable_standing(origin,job.work_pos,job.actor,1,nil,function(p)
			return key(p)~=key(job.field_target) and api.line_to_node_clear(p,job.work_pos)
		end,1,1)
	end
	if not target then return false end
	local old_target,old_field=job.target,job.field_target
	local target_copy=copy(target)
	if not core.native_village_store_set_job_fields(travel.village, job.id,
			{target=target_copy, field_target=copy(target_copy)}) then return false end
	if api.retarget_work(object,target,travel.village,travel.resident) then return true end
	core.native_village_store_set_job_fields(travel.village, job.id,
		{target=old_target, field_target=old_field})
	return false
end
isolated_source = function(village, p, node, actor)
	if not source(node) or not api.inside_village(village,p) or protected(p,actor) then return false end
	for _, project in pairs(village.projects or {}) do
		if project.template == "bootstrap_cistern" and project.origin and
				api.near(project.origin,p,0.01) then return false end
	end
	for _, d in ipairs(directions) do
		local q={x=p.x+d[1],y=p.y+d[2],z=p.z+d[3]}
		local neighbor=api.is_safe_node_position(q) and core.get_node_or_nil(q)
		if not neighbor or neighbor.name=="ignore" or source(neighbor) then return false end
	end
	return true
end

local function find_source(village, start, actor, accept, allow_flowing)
	local first=core.get_node_or_nil(start)
	if not water(first) then return nil end
	local queue, seen, index, sources = {copy(start)}, {[key(start)]=true}, 1, 0
	while index<=#queue and index<=512 do
		local p=queue[index]; index=index+1
		local node=core.get_node_or_nil(p)
		if isolated_source(village,p,node,actor) or
				(allow_flowing and water(node) and
					api.inside_village(village,p) and not protected(p,actor)) then
			sources=sources+1
			local approach=accept(p)
			if approach then return p,node,approach end
			if sources>=8 then return nil end
		end
		for _, d in ipairs(directions) do
			local q={x=p.x+d[1],y=p.y+d[2],z=p.z+d[3]}
			local k=key(q)
			if not seen[k] and math.abs(q.x-start.x)<=6 and math.abs(q.y-start.y)<=4 and
					math.abs(q.z-start.z)<=6 and api.is_safe_node_position(q) then
				seen[k]=true
				if water(core.get_node_or_nil(q)) then queue[#queue+1]=q end
			end
		end
	end
end

function api.plan_water_cleanup(id)
	local village=village_view(id,
		{"alarm", "jobs", "projects", "residents", "setup_actor"})
	if not village or village.alarm or
			(not core.registered_items["bucket:bucket_empty"] and not core.registered_items[PAD]) then return end
	local actor=village.setup_actor or ""
	for _, job in ipairs(village.jobs) do
		if job.kind=="clear_water" then
			local node=job.work_pos and core.get_node_or_nil(job.work_pos)
			local resident=job.resident and village.residents[job.resident]
			if not job.cleanup_phase and node and job.expected and
					node.name==job.expected.name and
					(node.param2 or 0)==(job.expected.param2 or 0) and
					build_replaces_water(village,job) and
					not (resident and resident.transfer) then
				if resident and (resident.carried or "")~="" then
					local delivery=api.queue_delivery(id,job.resident,job.actor)
					if not delivery then
						delivery=core.native_village_store_has_job_field(id,
							"deliver", "resident", job.resident)
					end
					if not delivery then return end
				end
				for _,worker in ipairs(api._active_workers or {}) do
					if worker.village==id and worker.travel and
							worker.travel.job.id==job.id then
						if api.end_travel and not api.end_travel(worker.travel,false) then return end
						worker.travel=nil
					end
				end
				return api.retire_job_prerequisite(id,job.id,"clear_water")
			end
			if not job.cleanup_phase and node and node.name~="ignore" and job.expected and
					(node.name~=job.expected.name or (node.param2 or 0)~=job.expected.param2) and
					not (resident and resident.transfer) then
				if resident and (resident.carried or "")~="" then
					local delivery=api.queue_delivery(id,job.resident,job.actor)
					if not delivery then
						delivery=core.native_village_store_has_job_field(id,
							"deliver", "resident", job.resident)
				end
					end
				for _, worker in ipairs(api._active_workers or {}) do
					if worker.village==id and worker.travel and worker.travel.job.id==job.id then
						if not api.end_travel(worker.travel,false) then return end
						worker.travel=nil
					end
				end
				return api.retire_job_prerequisite(id,job.id,"clear_water")
			end
			return
		end
	end
	local carried_tool_deliveries={}
	for resident_id, resident in pairs(village.residents or {}) do
		local carried=resident.transfer and resident.transfer.carried_after or resident.carried or ""
		local item=ItemStack(carried):get_name()
		if item=="bucket:bucket_empty" or item==PAD then
			local delivery=api.queue_delivery and api.queue_delivery(id,resident_id,actor)
			if not delivery then
				for _,job in ipairs(village.jobs) do
					if job.kind=="deliver" and job.resident==resident_id then
						delivery=job.id
						break
					end
				end
			end
			if delivery then carried_tool_deliveries[item]=delivery end
		end
	end
	local parents={}
	for _,job in ipairs(village.jobs) do parents[#parents+1]=job end
	local clearance=village.bootstrap_clearance
	if clearance and clearance.origin and clearance.bounds then
		local origin,bounds=clearance.origin,clearance.bounds
		local blocker
		for x=bounds.min_x,bounds.max_x do
			for y=bounds.min_y,bounds.max_y do
				for z=bounds.min_z,bounds.max_z do
					local p={x=origin.x+x,y=origin.y+y,z=origin.z+z}
					if api.is_safe_node_position(p) and water(core.get_node_or_nil(p)) then
						blocker=p; break
					end
				end
				if blocker then break end
			end
			if blocker then break end
		end
		if blocker then parents[#parents+1]={kind="bootstrap_water",work_pos=blocker,
			expected={name="air"},priority=80,actor=actor} end
	end
	for _, parent in ipairs(parents) do
		if (parent.kind=="build" or parent.kind=="replant" or parent.kind=="bootstrap_water") and parent.work_pos and parent.expected and
				api.job_dependencies_satisfied(parent) then
			local parent_worker
			for _, worker in ipairs(api._active_workers or {}) do
				if worker.village==id and worker.travel and worker.travel.job.id==parent.id then
					parent_worker=worker; break
				end
			end
			local blocker
			local placement_water=parent.kind=="build" and parent.expected and
				water(parent.expected) and parent.work_pos and
				core.get_node_or_nil(parent.work_pos)
			if not (placement_water and placement_water.name==parent.expected.name and
					(placement_water.param2 or 0)==(parent.expected.param2 or 0)) then
				for _, point in ipairs({parent.work_pos, parent.standing or parent.field_target or parent.work_pos,
						parent.target or parent.work_pos}) do
					if water(core.get_node_or_nil(point)) then blocker=point; break end
				end
			end
			if not parent.build_phase and not parent.plant_phase and blocker then
				local stock=api.find_standing(village.stockpile,actor)
				local pos,node,approach,tool_item
				if stock then
					pos,node,approach=find_source(village,blocker,actor,function(source_pos)
						return api.find_standing(source_pos,actor,1,function(candidate)
							if protected(candidate,actor) or protected({x=candidate.x,y=candidate.y-1,
									z=candidate.z},actor) then return false end
							if not api.line_to_node_clear(candidate,source_pos) then return false end
							if type(core.native_mob_has_ground_path)~="function" then return true end
							return core.native_mob_has_ground_path(stock,candidate,1,1)==true
						end)
					end)
					if not approach and core.registered_items[PAD] then
						pos,node,approach=find_source(village,blocker,actor,function(source_pos)
							return pad_approach(source_pos,stock,actor)
						end,true)
						if approach then tool_item=PAD end
					end
				end
				if approach then
					local function add(child)
						local child_id,err
						if parent.kind=="bootstrap_water" then
							if not core.native_village_store_field(id,
									"bootstrap_clearance") then return nil end
							child_id,err=core.native_village_store_append_job(id,child)
						else
							child_id,err=api.add_job_prerequisite(id,parent.id,child)
						end
						if child_id and parent_worker and parent_worker.travel and
								api.end_travel(parent_worker.travel,false) then
							parent_worker.travel=nil
						end
						return child_id,err
					end
					local function link_existing(child_id)
						if parent.kind=="bootstrap_water" then return child_id end
						local linked,err=api.link_existing_job_prerequisite(id,parent.id,child_id)
						if not linked then return nil,err end
						if parent_worker and parent_worker.travel and
							api.end_travel(parent_worker.travel,false) then
							parent_worker.travel=nil
						end
						return child_id
					end
					local priority=math.min(100,math.max(90,(parent.priority or 75)+1))
					tool_item=tool_item or "bucket:bucket_empty"
					if api.find_unreserved_stockpile_slot(id,actor,tool_item) then
						return add({kind="clear_water",role="builder",
							priority=priority,actor=actor,target=stock,work_pos=pos,field_target=approach,
							expected={name=node.name,param2=node.param2 or 0},reach=1,tool_item=tool_item})
					end
					local stacks=api.get_stockpile(id,actor)
					local locks=api.get_stockpile_slot_locks(id,actor)
					local steel,wood,wet=0,{},0
					for index,value in ipairs(stacks or {}) do
						local stack=ItemStack(value)
						if locks and not locks[index] then
							local name=stack:get_name()
							if name=="default:steel_ingot" then steel=steel+stack:get_count() end
							if name==WET_PAD then wet=wet+stack:get_count() end
							if core.get_item_group and core.get_item_group(name,"wood")>0 then
								wood[name]=(wood[name] or 0)+stack:get_count()
							end
						end
					end
					if tool_item~="bucket:bucket_empty" or steel>=3 then
						-- The selected implement is already suitable.
					elseif core.registered_items[PAD] then
						local pad_target=pad_approach(pos,stock,actor)
						if pad_target then tool_item,approach=PAD,pad_target end
					end
					if carried_tool_deliveries[tool_item] then
						return link_existing(carried_tool_deliveries[tool_item])
					end
					for _,queued in ipairs(village.jobs) do
						if queued.kind=="process" and
								ItemStack(queued.output or ""):get_name()==tool_item then
							return link_existing(queued.id)
						end
					end
					if tool_item==PAD then
						for _,queued in ipairs(village.jobs) do
							if queued.kind=="cook" and
									ItemStack(queued.output or ""):get_name()==PAD then
								return link_existing(queued.id)
							end
						end
						if api.find_unreserved_stockpile_slot(id,actor,PAD) then
							return add({kind="clear_water",role="builder",priority=priority,actor=actor,
								target=stock,work_pos=pos,field_target=approach,tool_item=PAD,
								expected={name=node.name,param2=node.param2 or 0},reach=1})
						end
						if wet>0 and api.queue_default_cooking_recipe then
							local cook=api.queue_default_cooking_recipe(id,WET_PAD,PAD)
							if cook then return link_existing(cook) end
						end
						local names={}; for name in pairs(wood) do names[#names+1]=name end; table.sort(names)
						for _,name in ipairs(names) do
							if wood[name]>=4 then
								local inputs={[name]=4}
								local recipe=api.find_processing_recipe(inputs,PAD)
								if recipe then return add({kind="process",role="builder",priority=priority,
									actor=actor,target=stock,inputs=inputs,input=name,input_count=4,
									output=recipe.output,reach=1}) end
							end
						end
					elseif steel>=3 then
						local inputs={["default:steel_ingot"]=3}
						local recipe=api.find_processing_recipe(inputs,"bucket:bucket_empty")
						if recipe then
							return add({kind="process",role="builder",
								priority=priority,actor=actor,target=stock,inputs=inputs,
								input="default:steel_ingot",input_count=3,output=recipe.output,reach=1})
						end
					end
				end
			end
		end
	end
end

api.register_job_handler("clear_water",function(_, object, village_id, resident_id, lease)
	local job=core.native_village_store_job_fields(village_id, lease.job_id, {
		"kind", "tool_item", "actor", "work_pos", "expected", "cleanup_phase",
		"bucket_before", "bucket_after", "resident", "target", "field_target"})
	local resident=core.native_village_store_resident(village_id, resident_id)
	local village=village_view(village_id, {
		"boundary", "meeting", "projects", "resource_areas",
		"sector_approach_bounds", "sectors", "stockpile"})
	if not job or job.kind~="clear_water" or not resident or not village or
			not api.has_job_lease(village_id,resident_id,job.id,lease.token) or
			(job.resident and job.resident~=resident_id) then return "retry" end
	local tool_item=job.tool_item or "bucket:bucket_empty"
	if resident.transfer then api.resolve_transfer(village_id,resident_id,job.actor); return "wait" end
	if not job.cleanup_phase and job.bucket_before and
			resident.carried~=job.bucket_before then
		local current=core.get_node_or_nil(job.work_pos)
		if current and current.name==job.expected.name and
				(current.param2 or 0)==(job.expected.param2 or 0) then
			if not core.native_village_store_clear_job_fields(village_id, job.id,
						{"bucket_before", "bucket_after", "resident"}) then return "wait" end
			if not core.native_village_store_set_job_fields(village_id, job.id,
						{target=copy(village.stockpile)}) then return "wait" end
			if api._release_stock_reservation then
				api._release_stock_reservation(village_id,resident_id,job.id,lease.token)
			end
			core.log("action","[fm_villagers] event=water_tool_recovery village="..
				tostring(village_id).." resident="..tostring(resident_id)..
				" job="..tostring(job.id).." tool="..tostring(tool_item)..
				" reason=carried_tool_missing")
			return "retry"
		end
	end
	if job.cleanup_phase=="prepared" then
		if tool_item~=PAD then return "wait" end
		local current=core.get_node_or_nil(job.work_pos)
		if current and current.name==job.expected.name and (current.param2 or 0)==job.expected.param2 and
				resident.carried==job.bucket_before then
			core.native_village_store_clear_job_fields(village_id, job.id, {"cleanup_phase"})
		elseif current and current.name=="air" and resident.carried==job.bucket_before then
			if not core.native_village_store_set_resident_fields(village_id,
						resident_id, {carried=WET_PAD}) then return "wait" end
			core.native_village_store_set_job_fields(village_id, job.id,
				{bucket_after=WET_PAD, cleanup_phase="committed"})
		end
		return "wait"
	end
	if job.cleanup_phase=="committed" then
		if resident.carried~=job.bucket_after then return "retry" end
		if api.queue_delivery(village_id,resident_id,job.actor) then return "done" end
		if core.native_village_store_has_job_field(village_id, "deliver",
				"resident", resident_id) then return "done" end
		return "wait"
	end
	local observed=core.get_node_or_nil(job.work_pos)
	if observed and observed.name~="ignore" and (observed.name~=job.expected.name or
			(observed.param2 or 0)~=job.expected.param2) then
		if (resident.carried or "")=="" then return "done" end
		if resident.carried==job.bucket_before or
				(not job.bucket_before and ItemStack(resident.carried):get_name()==tool_item) then
			return api.queue_delivery(village_id,resident_id,job.actor) and "done" or "wait"
		end
		return "retry"
	end
	if not job.bucket_before then
		if not (api.stockpile_target_in_range and
				api.stockpile_target_in_range(village.stockpile, object:get_pos()) or
				api.near(object:get_pos(),village.stockpile,2)) then return "retry" end
		local held=ItemStack(resident.carried or "")
		if held:get_name()==tool_item and held:get_count()==1 then
			if not core.native_village_store_set_job_fields(village_id, job.id, {
						resident=resident_id, bucket_before=held:to_string(),
						target=copy(job.field_target)}) then return "wait" end
			api.retarget_work(object,job.field_target,village_id,resident_id)
			return "wait"
		end
		if not held:is_empty() then return "retry" end
		if not core.native_village_store_set_job_fields(village_id, job.id,
					{resident=resident_id}) then return "wait" end
		local reservation=api.get_stockpile_reservation(village_id,resident_id,job.id,lease.token,job.actor)
		if not reservation and not api.reserve_stockpile(village_id,resident_id,job.id,lease.token,
				job.actor,{[tool_item]=1}) then return "retry" end
		reservation=api.get_stockpile_reservation(village_id,resident_id,job.id,lease.token,job.actor)
		for index in pairs(reservation or {}) do
			if api.pickup_reserved_slot(village_id,resident_id,job.id,lease.token,job.actor,index) then
				api.resolve_transfer(village_id,resident_id,job.actor)
				return "wait"
			end
		end
		return "retry"
	end
	if resident.carried~=job.bucket_before or not api.near(object:get_pos(),job.work_pos,
			tool_item==PAD and 3.8 or 2.5) or
			(tool_item==PAD and not pad_connected(object:get_pos(),job.work_pos,job.actor)) or
			(tool_item~=PAD and not api.line_to_node_clear(object:get_pos(),job.work_pos)) then return "retry" end
	local node=core.get_node_or_nil(job.work_pos)
	if not node or node.name~=job.expected.name or (node.param2 or 0)~=(job.expected.param2 or 0) or
			(tool_item==PAD and not water(node)) or
			(tool_item~="freeminer_villagers:absorbent_pad" and
				not isolated_source(village,job.work_pos,node,job.actor)) then return "retry" end
	if tool_item==PAD then
		if not core.native_village_store_set_job_fields(village_id, job.id,
					{cleanup_phase="prepared"}) then return "wait" end
		core.remove_node(job.work_pos)
		local after=core.get_node_or_nil(job.work_pos)
		if not after or after.name~="air" then return "wait" end
		if not core.native_village_store_set_resident_fields(village_id,
					resident_id, {carried=WET_PAD}) then return "wait" end
		core.native_village_store_set_job_fields(village_id, job.id,
			{bucket_after=WET_PAD, cleanup_phase="committed"})
		return "wait"
	end
	local item=core.registered_items["bucket:bucket_empty"]
	local liquid=type(bucket)=="table" and bucket.liquids and bucket.liquids[node.name]
	if not item or type(item.on_use)~="function" or not liquid or not liquid.itemname then return "retry" end
	if not core.native_village_store_set_job_fields(village_id, job.id,
				{cleanup_phase="prepared"}) then return "wait" end
	local stack=ItemStack(job.bucket_before)
	local user={get_player_name=function() return job.actor end,get_wielded_item=function() return stack end}
	local ok, filled=pcall(item.on_use,stack,user,{type="node",under=job.work_pos,above=job.field_target})
	local after=core.get_node_or_nil(job.work_pos)
	if not ok or not filled or filled:get_name()~=liquid.itemname or not after or after.name~="air" then return "wait" end
	local after_string=filled:to_string()
	if not core.native_village_store_set_resident_fields(village_id,
				resident_id, {carried=after_string}) then return "wait" end
	core.native_village_store_set_job_fields(village_id, job.id,
		{bucket_after=after_string, cleanup_phase="committed"})
	return "wait"
end)
