-- Recover residents enclosed by a grown node or unable to leave a local trap.
local api = freeminer_villagers

function api.recover_embedded_resident(worker)
	local object = worker and worker.object
	local pos = object and object:get_pos()
	if not pos or (object.get_attach and object:get_attach()) then return false end
	local center = {x=math.floor(pos.x+0.5), y=math.floor(pos.y+0.5),
		z=math.floor(pos.z+0.5)}
	local now = core.get_us_time() / 1000000
	if worker.unreachable_drop_job and (not worker.travel or not worker.travel.job or
			worker.unreachable_drop_job ~= worker.travel.job.id) then
		worker.unreachable_drop_job = nil
		worker.unreachable_drop_since = nil
	end
	local recovery_targets = worker.recovery_targets or {}
	worker.recovery_targets = recovery_targets
	local origin = worker.recovery_origin
	if origin and (pos.x-origin.x)^2+(pos.y-origin.y)^2+(pos.z-origin.z)^2 > 36 then
		recovery_targets = {}
		worker.recovery_targets, worker.recovery_origin = recovery_targets, nil
	end
	for index = #recovery_targets, 1, -1 do
		if now - recovery_targets[index].at > 45 then
			table.remove(recovery_targets,index)
		end
	end
	if type(core.get_node_boxes) ~= "function" then return false end
	local embedded = false
	local village = api.get(worker.village)
	if not village then return false end
	local actor = village.setup_actor or ""
	local properties = object:get_properties()
	local box = properties and properties.collisionbox
	if type(box) ~= "table" or #box < 6 or box[1] < -0.5 or box[3] < -0.5 or
			box[4] > 0.5 or box[6] > 0.5 or box[5] - box[2] > 2 then return false end
	-- Check every node touched by the whole resident body. Dirt and flowing-sand
	-- physics can leave the feet node open while a side or head node still
	-- overlaps the collision box, which the center-node-only test missed.
	local first = {
		x=math.floor(pos.x + box[1] + 0.5),
		y=math.floor(pos.y + box[2] + 0.5),
		z=math.floor(pos.z + box[3] + 0.5),
	}
	local last = {
		x=math.floor(pos.x + box[4] + 0.5),
		y=math.floor(pos.y + box[5] + 0.5),
		z=math.floor(pos.z + box[6] + 0.5),
	}
	for x=first.x,last.x do
	for y=first.y,last.y do
	for z=first.z,last.z do
		local node_pos = {x=x,y=y,z=z}
		local node = api.is_safe_node_position(node_pos) and
			core.get_node_or_nil(node_pos)
		local def = node and core.registered_nodes[node.name]
		for _, collision in ipairs(def and def.walkable and
				core.get_node_boxes("collision_box", node_pos, node) or {}) do
			local body_min = {pos.x+box[1]-x,pos.y+box[2]-y,pos.z+box[3]-z}
			local body_max = {pos.x+box[4]-x,pos.y+box[5]-y,pos.z+box[6]-z}
			if body_min[1] < collision[4]-0.02 and body_max[1] > collision[1]+0.02 and
					body_min[2] < collision[5]-0.02 and body_max[2] > collision[2]+0.02 and
					body_min[3] < collision[6]-0.02 and body_max[3] > collision[3]+0.02 then
				embedded = true
				break
			end
		end
	end
	end
	end
	-- Collision positions at a node boundary can be a few ulps below the
	-- exact surface. Without tolerance, flat ground is mistaken for a pit.
	local foot_y = math.floor(pos.y + box[2] + 0.5 + 0.001)
	local last_failure, task, trapped, failed_drop_waiting = nil, nil, false, false
	local function trapped_in_one_node_hole()
		local current_floor_pos = {x=center.x,y=foot_y-1,z=center.z}
		local current_floor = api.is_safe_node_position(current_floor_pos) and
			core.get_node_or_nil(current_floor_pos)
		local current_def = current_floor and core.registered_nodes[current_floor.name]
		if not current_floor or not current_def or
				not api.is_stable_build_support(current_floor,current_def,current_floor_pos) then
			return false
		end
		local raised_sides = 0
		for _, direction in ipairs({{1,0},{-1,0},{0,1},{0,-1}}) do
			local floor = {x=center.x+direction[1],y=foot_y,z=center.z+direction[2]}
			local feet = {x=floor.x,y=foot_y+1,z=floor.z}
			local head = {x=floor.x,y=foot_y+2,z=floor.z}
			local support = api.is_safe_node_position(floor) and core.get_node_or_nil(floor)
			local support_def = support and core.registered_nodes[support.name]
			local feet_node = api.is_safe_node_position(feet) and core.get_node_or_nil(feet)
			local head_node = api.is_safe_node_position(head) and core.get_node_or_nil(head)
			if support and support_def and feet_node and head_node and
					(support_def.damage_per_second or 0) <= 0 and
					api.is_stable_build_support(support,support_def,floor) and
					feet_node.name == "air" and head_node.name == "air" and
					not core.is_protected(floor,actor) and not core.is_protected(floor,"") and
					not core.is_protected(feet,actor) and not core.is_protected(feet,"") and
					not core.is_protected(head,actor) and not core.is_protected(head,"") then
				raised_sides = raised_sides + 1
			end
		end
		return raised_sides == 4
	end
	if not embedded then
		if type(core.get_native_mob_scalar) == "function" then
			last_failure = core.get_native_mob_scalar(object, "last_failure")
		else
			local info_query = core.get_native_mob_summary or core.get_native_mob_info
			local info = info_query and info_query(object, {"last_failure"})
			last_failure = info and info.last_failure
		end
		task = core.get_native_mob_task_status and core.get_native_mob_task_status(object)
		trapped = trapped_in_one_node_hole()
		failed_drop_waiting = worker.travel and
			worker.unreachable_drop_job == worker.travel.job.id and
			type(worker.unreachable_drop_since) == "number" and
			now - worker.unreachable_drop_since >= 15 and task == "arrived"
		if failed_drop_waiting and now >= (worker.failed_drop_recovery_log_at or 0) then
			worker.failed_drop_recovery_log_at = now + 30
			core.log("action", "[fm_villagers] event=failed_drop_trap_detected village=" ..
				tostring(worker.village) .. " resident=" .. tostring(worker.resident) ..
				" job=" .. tostring(worker.unreachable_drop_job) ..
				" position=" .. tostring(pos.x) .. "," .. tostring(pos.y) .. "," ..
				tostring(pos.z))
		end
		-- last_failure survives completed and cancelled tasks, so it cannot by
		-- itself prove that an idle resident is stuck. Require an active native
		-- movement owned by this worker, direct collision/trap evidence, or a
		-- harvested drop that has no reachable pickup approach.
		local movement_task = worker.travel ~= nil and task ~= nil and task ~= "arrived"
		local evidence = trapped or movement_task or failed_drop_waiting
		if (task == "arrived" and not trapped and not failed_drop_waiting) or not evidence then
			worker.stranded_since, worker.stranded_pos = nil, nil
			return false
		end
		local previous = worker.stranded_pos
		if not previous or (pos.x-previous.x)^2+(pos.y-previous.y)^2+(pos.z-previous.z)^2 > 0.04 then
			worker.stranded_since = now
			worker.stranded_pos = {x=pos.x,y=pos.y,z=pos.z}
			if not trapped and not failed_drop_waiting then return false end
		end
		-- A closed one-node pit is already conclusive evidence that native
		-- jumping cannot escape. Recover immediately instead of waiting for
		-- the generic stalled-travel timeout below.
		if not trapped and not failed_drop_waiting and
				now-(worker.stranded_since or now) < 15 then return false end
	end
	local function candidate(feet, allow_water)
		local floor = {x=feet.x,y=feet.y-1,z=feet.z}
		local head = {x=feet.x,y=feet.y+1,z=feet.z}
		if not api.is_safe_node_position(floor) or not api.is_safe_node_position(head) or
				not api.inside_village(village, feet) then return nil end
		for _, p in ipairs({floor,feet,head}) do
			if core.is_protected(p, actor) or core.is_protected(p, "") then return nil end
		end
		local a,b,c = core.get_node_or_nil(feet),core.get_node_or_nil(floor),core.get_node_or_nil(head)
		local ad,bd,cd = a and core.registered_nodes[a.name],b and core.registered_nodes[b.name],
				c and core.registered_nodes[c.name]
		if not ad or not bd or not cd or a.name == "ignore" or b.name == "ignore" or
				c.name == "ignore" or ad.walkable or cd.walkable or not bd.walkable or
				(ad.damage_per_second or 0) > 0 or (bd.damage_per_second or 0) > 0 or
				(cd.damage_per_second or 0) > 0 or
				not api.is_stable_build_support(b,bd,floor) or
				(cd.liquidtype or "none") ~= "none" then return nil end
		local water = (ad.liquidtype or "none") ~= "none"
		if water and (not allow_water or core.get_item_group(a.name,"water") <= 0 or
				core.get_item_group(a.name,"lava") > 0) then return nil end
		local supported = false
		for _, ground in ipairs(core.get_node_boxes("collision_box", floor, b) or {}) do
			if ground[1] <= box[1] and ground[3] <= box[3] and
					ground[4] >= box[4] and ground[6] >= box[6] and ground[5] == 0.5 then
				supported = true; break
			end
		end
		if not supported then return nil end
		local target = {x=feet.x,y=feet.y-0.5-box[2],z=feet.z}
		for _, previous in ipairs(recovery_targets) do
			if (target.x-previous.x)^2+(target.y-previous.y)^2+
					(target.z-previous.z)^2 < 0.04 then
				-- Don't cycle between adjacent landings that each leave the
				-- resident unable to move. Recent locations expire, and moving
				-- away from the recovery area clears the history.
				return nil
			end
		end
		if api.object_intersects_box({min={x=target.x+box[1],y=target.y+box[2],z=target.z+box[3]},
				max={x=target.x+box[4],y=target.y+box[5],z=target.z+box[6]}}, object) then return nil end
		return target
	end
	for _, allow_water in ipairs({false,true}) do
		for radius=1,8 do
			for x=-radius,radius do for z=-radius,radius do
				if math.max(math.abs(x),math.abs(z)) == radius then
					for _, dy in ipairs({0,1,-1}) do
						local target = candidate({x=center.x+x,y=foot_y+dy,z=center.z+z},allow_water)
						if target then
							if trapped or failed_drop_waiting then
								worker.last_recovery_hole = {x=center.x,y=foot_y,z=center.z}
							end
							-- A stranded worker's old destination can lead straight back
							-- into the same trap after relocation. Cancel it so the normal
							-- travel failure path releases the lease and chooses new work.
							if type(core.set_native_mob_task_target) == "function" then
								pcall(core.set_native_mob_task_target, object, nil)
							end
							object:set_pos(target)
							worker.recovery_origin = worker.recovery_origin or
								{x=pos.x,y=pos.y,z=pos.z}
							recovery_targets[#recovery_targets + 1] =
								{x=target.x,y=target.y,z=target.z,at=now}
							while #recovery_targets > 16 do table.remove(recovery_targets,1) end
							worker.stranded_since, worker.stranded_pos = nil, nil
							worker.unreachable_drop_job = nil
							worker.unreachable_drop_since = nil
							worker.last_recovery_reason = embedded and "embedded" or
								(trapped or failed_drop_waiting) and "one_node_hole" or "stuck_position"
							core.log("action", "[fm_villagers] event=resident_recovered village=" ..
								worker.village .. " resident=" .. worker.resident ..
						" reason=" .. worker.last_recovery_reason ..
								" from=" .. pos.x .. "," .. pos.y .. "," .. pos.z ..
								" to=" .. target.x .. "," .. target.y .. "," .. target.z ..
								" last_failure=" .. tostring(last_failure) ..
								" task=" .. tostring(task) ..
								" active_travel=" .. tostring(worker.travel ~= nil))
							return true
						end
					end
				end
			end end
		end
	end
	if now >= (worker.recovery_failure_log_at or 0) then
		worker.recovery_failure_log_at = now + 30
		core.log("warning", "[fm_villagers] event=resident_recovery_blocked village=" ..
			tostring(worker.village) .. " resident=" .. tostring(worker.resident) ..
			" reason=no_safe_landing embedded=" .. tostring(embedded) ..
			" one_node_hole=" .. tostring(trapped) ..
			" position=" .. pos.x .. "," .. pos.y .. "," .. pos.z)
	end
	return false
end
