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
	local planned_quarry_tread, actual_trapped, quarry_route_stalled
	local raised_hole_sides = 0
	local shallow_pit, movement_task, stalled_pit = false, false, false
	local function trapped_in_one_node_hole()
		local current_floor_pos = {x=center.x,y=foot_y-1,z=center.z}
		local current_floor = api.is_safe_node_position(current_floor_pos) and
			core.get_node_or_nil(current_floor_pos)
		local current_def = current_floor and core.registered_nodes[current_floor.name]
		if not current_floor or not current_def or
				not api.is_stable_build_support(current_floor,current_def,current_floor_pos) then
			return false
		end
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
				raised_hole_sides = raised_hole_sides + 1
			end
		end
		return raised_hole_sides == 4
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
		shallow_pit = raised_hole_sides >= 3
		actual_trapped = trapped
		quarry_route_stalled =
			type(worker.quarry_route_blocked_at) == "number" and
			now - worker.quarry_route_blocked_at >= 20
		if quarry_route_stalled and now >= (worker.quarry_route_recovery_log_at or 0) then
			worker.quarry_route_recovery_log_at = now + 30
			core.log("action", "[fm_villagers] event=quarry_route_recovery village=" ..
				tostring(worker.village) .. " resident=" .. tostring(worker.resident) ..
				" position=" .. tostring(pos.x) .. "," .. tostring(pos.y) .. "," ..
				tostring(pos.z) ..
				" actual_hole=" .. tostring(actual_trapped) ..
				" raised_sides=" .. tostring(raised_hole_sides) ..
				" task=" .. tostring(task) .. " embedded=" .. tostring(embedded))
		end
		planned_quarry_tread = trapped and api.quarry_descent_safe_tread and
			api.quarry_descent_safe_tread(village, center)
		-- A still-valid saved stair plan must not keep a villager in the mine
		-- after its verified route has repeatedly failed. Rescue it after 20
		-- seconds even when it is idle and the pit geometry is not fully enclosed.
		if quarry_route_stalled then
			trapped = true
			planned_quarry_tread = false
		end
		if planned_quarry_tread then
			local travel_job = worker.travel and worker.travel.job
			local active_quarry_job = travel_job and travel_job.kind == "gather" and
				travel_job.area_id == api.quarry_descent_area_id
			if travel_job and travel_job.kind == "deliver" then
				for _, job in ipairs(village.jobs or {}) do
					if job.kind == "gather" and job.area_id == api.quarry_descent_area_id and
						job.harvest_phase == "harvested" and job.resident == worker.resident then
						active_quarry_job = true
						break
					end
				end
			end
			if active_quarry_job then
				trapped = false
				shallow_pit = false
			end
			if active_quarry_job then
				worker.quarry_tread_wait_pos = nil
				worker.quarry_tread_wait_since = nil
			else
				local wait_pos = worker.quarry_tread_wait_pos
				if not wait_pos or not api.near(wait_pos, center, 0.1) then
					worker.quarry_tread_wait_pos = {x=center.x,y=center.y,z=center.z}
					worker.quarry_tread_wait_since = now
				end
				if now - (worker.quarry_tread_wait_since or now) < 15 then
					trapped = false
				end
			end
		else
			worker.quarry_tread_wait_pos = nil
			worker.quarry_tread_wait_since = nil
		end
		-- Try a player-like dig from inside the pit or at the blocked quarry
		-- stair before teleport recovery. Release the failed route lease so the
		-- resident can travel to and execute this high-priority clearance job.
		if (not worker.travel or worker.travel.job.managed_adapter ~= "quarry_escape") and
				(trapped or (shallow_pit and worker.travel ~= nil) or quarry_route_stalled) and
				api.plan_quarry_escape_clearance then
			local escape = api.plan_quarry_escape_clearance(worker.village,
				worker.resident, object, center)
			if escape then
				if worker.travel and api.end_travel then
					api.end_travel(worker.travel, false)
					worker.travel = nil
				end
				worker.last_recovery_reason = nil
				return false
			end
		end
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
		movement_task = worker.travel ~= nil and task ~= nil and task ~= "arrived"
		stalled_pit = shallow_pit and movement_task and
			worker.stranded_since and now - worker.stranded_since >= 15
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
		if worker.travel and worker.travel.job.managed_adapter ~= "stuck_path_cut" and
				api.plan_stuck_path_cut then
			local feet={x=center.x,y=foot_y,z=center.z}
			local queued=api.plan_stuck_path_cut(worker,feet)
			if queued and api.link_stuck_path_clearance then
				api.link_stuck_path_clearance(worker, queued)
			end
			if queued and api.end_travel(worker.travel,false) then
				worker.travel=nil
				worker.stranded_since,worker.stranded_pos=nil,nil
				return false
			end
		end
	end
	local preferred_landing
	local rejection_counts, rejection_samples = {}, {}
	local function rejected(reason, feet, floor, head)
		rejection_counts[reason] = (rejection_counts[reason] or 0) + 1
		if #rejection_samples < 6 and feet and floor and head then
			local function describe(pos)
				local node = core.get_node_or_nil(pos)
				local def = node and core.registered_nodes[node.name]
				return core.pos_to_string(pos) .. "=" .. tostring(node and node.name) .. ":" ..
					tostring(def and def.walkable) .. ":" .. tostring(def and def.liquidtype)
			end
			rejection_samples[#rejection_samples + 1] = reason .. "[" .. describe(feet) .. ";" ..
				describe(floor) .. ";" .. describe(head) .. "]"
		end
		return nil
	end
	local function candidate(feet, allow_water)
		local floor = {x=feet.x,y=feet.y-1,z=feet.z}
		local head = {x=feet.x,y=feet.y+1,z=feet.z}
		local function fail(reason) return rejected(reason, feet, floor, head) end
		if not api.is_safe_node_position(floor) or not api.is_safe_node_position(head) or
				not api.inside_village(village, feet) then return fail("outside_village") end
		for _, p in ipairs({floor,feet,head}) do
			if core.is_protected(p, actor) or core.is_protected(p, "") then
				return fail("protected")
			end
		end
		local a,b,c = core.get_node_or_nil(feet),core.get_node_or_nil(floor),core.get_node_or_nil(head)
		local ad,bd,cd = a and core.registered_nodes[a.name],b and core.registered_nodes[b.name],
				c and core.registered_nodes[c.name]
		if not ad or not bd or not cd then return fail("unloaded_or_unknown_definition") end
		if a.name == "ignore" or b.name == "ignore" or c.name == "ignore" then
			return fail("unloaded")
		end
		if ad.walkable or cd.walkable then return fail("solid_feet_or_head") end
		if not bd.walkable or not api.is_stable_build_support(b,bd,floor) then
			return fail("unstable_floor")
		end
		if (ad.damage_per_second or 0) > 0 or (bd.damage_per_second or 0) > 0 or
				(cd.damage_per_second or 0) > 0 then return fail("damaging_node") end
		if (cd.liquidtype or "none") ~= "none" then return fail("liquid_head") end
		local water = (ad.liquidtype or "none") ~= "none"
		if water and (not allow_water or not api.is_shallow_standing_water or
				not api.is_shallow_standing_water(a,b,c,feet)) then return fail("liquid_feet") end
		local supported = false
		for _, ground in ipairs(core.get_node_boxes("collision_box", floor, b) or {}) do
			if ground[1] <= box[1] and ground[3] <= box[3] and
					ground[4] >= box[4] and ground[6] >= box[6] and ground[5] == 0.5 then
				supported = true; break
			end
		end
		if not supported then return fail("non_full_support") end
		local target = {x=feet.x,y=feet.y-0.5-box[2],z=feet.z}
		if preferred_landing and
				(target.x-preferred_landing.x)^2+(target.y-preferred_landing.y)^2+
				(target.z-preferred_landing.z)^2 > 0.000001 then return fail("other_preferred_landing") end
		for _, previous in ipairs(recovery_targets) do
			if (target.x-previous.x)^2+(target.y-previous.y)^2+
					(target.z-previous.z)^2 < 0.04 then
				-- Don't cycle between adjacent landings that each leave the
				-- resident unable to move. Recent locations expire, and moving
				-- away from the recovery area clears the history.
				return fail("recent_landing")
			end
		end
		if api.object_intersects_box({min={x=target.x+box[1],y=target.y+box[2],z=target.z+box[3]},
				max={x=target.x+box[4],y=target.y+box[5],z=target.z+box[6]}}, object) then
			return fail("object_collision")
		end
		return target
	end
	-- A full resident collision box can overlap two wall levels. Include ledge
	-- tops above the head-height wall; a one-node vertical search misses them.
	-- A safe cell inside an isolated quarry or flooded cut is not a useful
	-- recovery destination. Prefer the first geometrically valid landing that
	-- reconnects to the active worksite or the stockpile, with a small bounded
	-- probe budget. If no route is found, retain the nearest-safe-cell fallback.
	if type(core.native_mob_has_ground_path) == "function" then
		local destinations = {}
		local destination = worker.travel and worker.travel.job and
			worker.travel.job.target or village.stockpile or village.meeting
		if destination then destinations[#destinations + 1] = destination end
		if village.stockpile and (not destination or destination.x ~= village.stockpile.x or
				destination.y ~= village.stockpile.y or destination.z ~= village.stockpile.z) then
			destinations[#destinations + 1] = village.stockpile
		end
		local meeting = village.meeting
		local meeting_seen = false
		for _, goal in ipairs(destinations) do
			if meeting and goal.x == meeting.x and goal.y == meeting.y and
					goal.z == meeting.z then
				meeting_seen = true
				break
			end
		end
		if meeting and not meeting_seen then destinations[#destinations + 1] = meeting end
		local checked, probes = {}, 0
		-- The first geometrically valid cells can all sit inside a disconnected
		-- quarry cut. Probe farther around the worker before falling back to an
		-- isolated landing; repeated fallback rescues make villagers appear idle.
		local max_route_probes = 24
		for _, allow_water in ipairs({false,true}) do
			for radius=1,8 do
				for x=-radius,radius do for z=-radius,radius do
					if not preferred_landing and probes < max_route_probes and
							math.max(math.abs(x),math.abs(z)) == radius then
						for _, dy in ipairs({0,1,2,-1,-2}) do
							local target = candidate({x=center.x+x,y=foot_y+dy,
								z=center.z+z},allow_water)
							local key_id = target and (target.x .. ":" .. target.y .. ":" .. target.z)
							if key_id and not checked[key_id] then
								checked[key_id] = true
								probes = probes + 1
								for _, goal in ipairs(destinations) do
									local ok, reachable = pcall(core.native_mob_has_ground_path,
											target, goal, 1, 2, 2)
									if ok and reachable == true then
										preferred_landing = target
										break
									end
								end
								if preferred_landing or probes >= max_route_probes then break end
							end
						end
					end
				end end
			end
		end
	end
	-- The ordinary scan can find anything within two levels. An actual
	-- collision with grown terrain also covers the original column and the
	-- next two levels above it. This stays disabled for ordinary pit recovery,
	-- which must never accept its current cell as a successful escape.
	local fallback_destinations = {}
	local failed_destination = worker.travel and worker.travel.job and
		worker.travel.job.target or village.stockpile or village.meeting
	if failed_destination then fallback_destinations[1] = failed_destination end
	local stockpile = village.stockpile or village.meeting
	if stockpile and (not failed_destination or failed_destination.x ~= stockpile.x or
			failed_destination.y ~= stockpile.y or failed_destination.z ~= stockpile.z) then
		fallback_destinations[#fallback_destinations+1] = stockpile
	end
	local elevated_path_probes = 0
	for _, allow_water in ipairs({false,true}) do
		for radius=embedded and 0 or 1,8 do
			for x=-radius,radius do for z=-radius,radius do
				if math.max(math.abs(x),math.abs(z)) == radius then
				local offsets = radius == 0 and {3,4} or
					embedded and {0,1,2,3,4,-1,-2} or {0,1,2,-1,-2}
				for _, dy in ipairs(offsets) do
					local target = candidate({x=center.x+x,y=foot_y+dy,z=center.z+z},allow_water)
					if embedded and dy >= 3 and target and not preferred_landing and
							elevated_path_probes < 4 and
							type(core.native_mob_has_ground_path) == "function" then
						elevated_path_probes = elevated_path_probes + 1
						for _, goal in ipairs(fallback_destinations) do
							local ok, reachable = pcall(core.native_mob_has_ground_path,
								target,goal,1,2,2)
							if ok and reachable == true then
								preferred_landing = target
								break
							end
						end
					end
					if target then
							if (actual_trapped and not planned_quarry_tread) or
								failed_drop_waiting or stalled_pit then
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
							worker.quarry_route_blocked_at = nil
							worker.quarry_route_blocked_pos = nil
							worker.last_recovery_reason = embedded and "embedded" or
								(actual_trapped and planned_quarry_tread) and "quarry_tread_stalled" or
								(actual_trapped or failed_drop_waiting or stalled_pit) and "one_node_hole" or
								quarry_route_stalled and "quarry_route_stalled" or
								"stuck_position"
							-- A cut cannot be planned from unsafe footing because there is
							-- no valid place to stand beside the obstruction. Retry from
							-- the safe landing we just found before releasing the blocked
							-- route, so the resident can clear its way toward useful work.
							if worker.travel and api.plan_stuck_path_cut then
								local landed_feet = {
									x=math.floor(target.x+0.5),
									y=math.floor(target.y+box[2]+0.5+0.001),
									z=math.floor(target.z+0.5),
								}
								local cut_job = api.plan_stuck_path_cut(worker, landed_feet)
								local linked = cut_job and api.link_stuck_path_clearance and
									api.link_stuck_path_clearance(worker, cut_job) == true
								if cut_job and linked and api.end_travel(worker.travel, false) then
									local failed_job = worker.travel.job.id
									worker.travel = nil
									worker.last_recovery_reason = nil
									core.log("action", "[fm_villagers] event=stuck_path_cut_after_recovery village=" ..
										tostring(worker.village) .. " resident=" ..
										tostring(worker.resident) .. " failed_job=" ..
										tostring(failed_job) .. " clear_job=" .. tostring(cut_job) ..
										" stand=" .. core.pos_to_string(landed_feet))
								end
							end
							core.log("action", "[fm_villagers] event=resident_recovered village=" ..
								worker.village .. " resident=" .. worker.resident ..
								" reason=" .. tostring(worker.last_recovery_reason) ..
								" from=" .. pos.x .. "," .. pos.y .. "," .. pos.z ..
								" to=" .. target.x .. "," .. target.y .. "," .. target.z ..
								" last_failure=" .. tostring(last_failure) ..
								" task=" .. tostring(task) ..
								" route_checked=" .. tostring(preferred_landing ~= nil) ..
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
		local reasons = {}
		for reason, count in pairs(rejection_counts) do
			reasons[#reasons + 1] = reason .. "=" .. count
		end
		table.sort(reasons)
		core.log("warning", "[fm_villagers] event=resident_recovery_blocked village=" ..
			tostring(worker.village) .. " resident=" .. tostring(worker.resident) ..
			" reason=no_safe_landing embedded=" .. tostring(embedded) ..
			" one_node_hole=" .. tostring(trapped) ..
			" position=" .. pos.x .. "," .. pos.y .. "," .. pos.z ..
			" rejected=" .. table.concat(reasons, ",") ..
			" samples=" .. table.concat(rejection_samples, " | "))
	end
	return false
end
