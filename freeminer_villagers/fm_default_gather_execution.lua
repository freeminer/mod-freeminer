-- Native gather execution, equipment selection, and drop recovery.
return function(api, trunks, ore_drops, wild_food_drops, wild_resource_drops, started)
	local function stable_mining_support(node)
		if not node or node.name == "ignore" then return false end
		if type(core.native_mob_stable_mining_support) == "function" then
			local ok, result = pcall(core.native_mob_stable_mining_support, node.name)
			if ok and type(result) == "boolean" then return result end
		end
		local def = core.registered_nodes[node.name]
		return def and def.walkable and (def.damage_per_second or 0) <= 0 and
				(def.liquidtype == nil or def.liquidtype == "none") and
				core.get_item_group(node.name, "falling_node") <= 0 and
				core.get_item_group(node.name, "water") <= 0 and
				core.get_item_group(node.name, "lava") <= 0
	end

	-- Avoid sending an unequipped worker to a resource another resident can
	-- handle. A started harvest remains assigned to its owner for recovery.
	local function dig_profile(node_name, tool)
		local def = core.registered_nodes[node_name]
		if not def then return nil end
		local capabilities
		if tool:is_empty() then
			local hand = core.registered_items[""]
			capabilities = hand and hand.tool_capabilities
		else
			capabilities = tool:get_tool_capabilities()
		end
		if not capabilities then return nil end
		local params = core.get_dig_params(def.groups, capabilities, tool:get_wear())
		if not params.diggable or type(params.time) ~= "number" or params.time < 0 or
				params.time > 30 then return nil end
		return params.time
	end

	-- Pick the fastest usable item just as a player would select a hotbar slot.
	-- Hand is a real candidate from the game's registered hand capabilities.
	function api.worker_dig_tool(job, object, village_id, resident_id, resident_data)
		if job.kind ~= "gather" or job.harvest_phase or not job.expected then
			return {available=true, time=0}
		end
		local node_name = job.expected.name
		local needs_dig_check = job.managed_adapter ~= nil or trunks[node_name] or
			node_name == "default:stone" or
			ore_drops[node_name] or wild_food_drops[node_name] or
			wild_resource_drops[node_name]
		if needs_dig_check and ((node_name == "default:stone" and job.drop_name ~= "default:cobble") or
				(ore_drops[node_name] and job.drop_name ~= ore_drops[node_name]) or
				(wild_resource_drops[node_name] and
					job.drop_name ~= wild_resource_drops[node_name])) then
			return {available=false}
		end
		local entity = object:get_luaentity()
		village_id = village_id or entity and entity.village_id
		resident_id = resident_id or entity and entity.resident_id
		local resident = resident_data
		if not resident then
			local village = village_id and resident_id and api._load(village_id)
			resident = village and village.residents and village.residents[resident_id]
		end
		if type(core.native_mob_worker_dig_tool) == "function" then
			local ok, result = pcall(core.native_mob_worker_dig_tool, object,
				node_name, resident and resident.inventory or {},
				api.resident_inventory_size or 8)
			if ok and type(result) == "table" and
					type(result.available) == "boolean" then
				if not result.available then return result end
				if type(result.time) == "number" and result.time >= 0 and result.time <= 30 and
						(result.source == "wield" or result.source == "inventory" or
								result.source == "hand") and
						(result.source ~= "inventory" or
								(type(result.index) == "number" and
										result.index % 1 == 0 and result.index >= 1 and
										result.index <= (api.resident_inventory_size or 8) and
									type(result.item) == "string")) then
					return result
				end
			end
		end
		local current = object:get_wielded_item()
		local current_def = core.registered_items[current:get_name()]
		local current_time = current_def and current_def.type == "tool" and
			dig_profile(node_name, current) or nil
		local best = current_time and {available=true,time=current_time,source="wield"} or nil
		local empty_inventory_slot
		for index = 1, api.resident_inventory_size or 8 do
			if ItemStack(resident and resident.inventory and resident.inventory[index] or ""):is_empty() then
				empty_inventory_slot = empty_inventory_slot or index
			end
		end
		for index, value in ipairs(resident and resident.inventory or {}) do
			local stack = ItemStack(value)
			local def = core.registered_items[stack:get_name()]
			if def and def.type == "tool" and stack:get_count() == 1 then
				local time = dig_profile(node_name, stack)
				if time and (not best or time < best.time) then
					best = {available=true,time=time,source="inventory",index=index,
						item=stack:to_string()}
				end
			end
		end
		local hand_time = dig_profile(node_name, ItemStack(""))
		if hand_time and (current:is_empty() or empty_inventory_slot) and
				(not best or hand_time < best.time) then
			best = {available=true,time=hand_time,source="hand"}
		end
		return best or {available=false}
	end

	local function resident_can_fetch_tool(village, resident_id, object)
		local resident=village and village.residents and village.residents[resident_id]
		if not resident or resident.transfer or (resident.carried or "")~="" then
			return false
		end
		if object:get_wielded_item():is_empty() then return true end
		for index=1,api.resident_inventory_size or 8 do
			if ItemStack(resident.inventory and resident.inventory[index] or ""):is_empty() then
				return true
			end
		end
		return false
	end

	local function best_stockpile_dig_tool(job, village_id, actor)
		if not job or job.kind~="gather" or job.harvest_phase or not job.expected then
			return nil
		end
		local stock=api.get_stockpile(village_id,actor)
		local locks=api.get_stockpile_slot_locks(village_id,actor)
		if not stock or not locks then return nil end
		if type(core.native_mob_stockpile_dig_tool) == "function" then
			local ok, result = pcall(core.native_mob_stockpile_dig_tool,
				job.expected.name, stock, locks)
			if ok and type(result) == "table" and
					type(result.available) == "boolean" then
				if result.available and type(result.name) == "string" and
						type(result.time) == "number" and result.time >= 0 and
						result.time <= 30 then
					return result.name, result.time
				end
				if not result.available then return nil end
			end
		end
		local best_name,best_time
		for index,value in ipairs(stock) do
			if not locks[index] then
				local stack=ItemStack(value)
				local definition=core.registered_items[stack:get_name()]
				local time=definition and definition.type=="tool" and
					dig_profile(job.expected.name,stack)
				if time and (not best_time or time<best_time or
						(time==best_time and stack:get_name()<best_name)) then
					best_name,best_time=stack:get_name(),time
				end
			end
		end
		return best_name,best_time
	end

	-- When a queued harvest can be improved by an unlocked stockpile tool, make
	-- fetching it an explicit prerequisite of that harvest. The same resident
	-- performs both steps, so the tool is ready when the harvest is released.
	function api.ensure_best_stockpile_dig_tool(job, object, village_id,
			resident_id)
		if not job or job.kind~="gather" or job.harvest_phase or
				not api.add_job_prerequisite then return false end
		local village=api._load(village_id)
		local resident=village and village.residents and village.residents[resident_id]
		if not village or not resident then return false end
		local choice=api.worker_dig_tool(job,object,village_id,resident_id)
		local name,time=best_stockpile_dig_tool(job,village_id,job.actor or
			village.setup_actor or "")
		if not name or choice.available and time>=choice.time or
				not resident_can_fetch_tool(village,resident_id,object) then
			return false
		end
		for _,candidate in ipairs(village.jobs or {}) do
			if candidate.kind=="fetch_tool" and candidate.resident==resident_id and
					candidate.tool==name then
				if candidate.id then
					return api.link_existing_job_prerequisite(village_id,
						job.id,candidate.id)==true
				end
			end
		end
		local current_job
		for _,candidate in ipairs(village.jobs or {}) do
			if candidate.id==job.id then current_job=candidate;break end
		end
		if not current_job then return false end
		if current_job.resident and current_job.resident~=resident_id then return false end
		local fetch_id,reason=api.add_job_prerequisite(village_id,job.id,{
			kind="fetch_tool",target=api._copy(village.stockpile),priority=70,
			role=resident.role,resident=resident_id,actor=job.actor or
				village.setup_actor or "",tool=name,reach=1.9},resident_id)
		if not fetch_id then return false,reason end
		core.log("action","[fm_villagers] event=gather_tool_fetch village=" ..
			tostring(village_id) .. " resident=" .. tostring(resident_id) ..
			" job=" .. tostring(job.id) .. " tool=" .. name)
		return true
	end

	function api.can_worker_gather(job, object, village_id, resident_id, resident_data)
		local choice = api.worker_dig_tool(job, object, village_id, resident_id,
			resident_data)
		if choice.available then return true,choice.time end
		local entity=object and object:get_luaentity()
		village_id=village_id or entity and entity.village_id
		resident_id=resident_id or entity and entity.resident_id
		local village=village_id and api._load(village_id)
		local resident=resident_data or
			(village and village.residents and village.residents[resident_id])
		if not village or not resident or
				not resident_can_fetch_tool(village,resident_id,object) then
			return false
		end
		local _,time=best_stockpile_dig_tool(job,village_id,job.actor or
			village.setup_actor or "")
		return time~=nil,time
	end

	local function item_sources(pos, radius)
		local objects = core.get_objects_inside_radius(pos, radius or 2.5)
		if #objects > 64 then return nil end
		local result = {}
		for _, object in ipairs(objects) do
			local entity = object:get_luaentity()
			if entity and entity.name == "__builtin:item" and type(entity.itemstring) == "string" then
				local guid = object:get_guid()
				if guid then result[guid] = object end
			end
		end
		return result
	end

	-- Harvested drops can settle away from the original work stance. Rebuild a
	-- reachable, visible approach from the resident's recovered position instead
	-- of repeatedly sending it to the stale target saved on the dig job.
	function api.refresh_gather_standing(travel, object)
		if not travel or travel.job.kind ~= "gather" then return false end
		local job = api.get_claimed_gather_job(travel.village, travel.resident,
			travel.job.id, travel.token)
		if not job or not job.work_pos then return false end
		local village = api._load(travel.village)
		local area = village and api.area_for(village, job.area_id)
		local origin = object and object:get_pos()
		if not area or not origin then return false end
		if job.harvest_phase ~= "harvested" then
			-- A valid target can still be unreachable from its originally selected
			-- standing tile after terrain or resident positions change. Retry another
			-- adjacent tile in the same approved area before postponing the whole job.
			local interaction_radius = (area.kind == "stone" or
				job.managed_adapter == "stuck_path_cut") and
				(api.QUARRY_DESCENT_CLEARANCE_REACH or 2.5) or nil
			local current = api.inspect_resource_site(travel.village, job.area_id,
				job.work_pos, job.target, job.expected,
				interaction_radius)
			if not current or current.actor ~= job.actor then return false end
			local target = api.find_reachable_standing(origin, job.work_pos, job.actor, 1,
				nil, function(pos)
					local site = api.inspect_resource_site(travel.village, job.area_id,
						job.work_pos, pos, job.expected, interaction_radius)
					return site ~= nil and site.actor == job.actor and
						(job.managed_adapter ~= "stuck_path_cut" or
							pos.y ~= job.work_pos.y+1 or
							not api.stuck_path_raised_support or
							api.stuck_path_raised_support(job.work_pos,job.actor))
				end,1,1,4)
			local current_target = travel.job.target or job.target
			local changed = target and current_target and (target.x ~= current_target.x or
				target.y ~= current_target.y or target.z ~= current_target.z) and
				api.retarget_work(object,target,travel.village,travel.resident) or false
			core.log("action", "[fm_villagers] event=gather_approach_recovery village=" ..
				tostring(travel.village) .. " resident=" .. tostring(travel.resident) ..
				" job=" .. tostring(job.id) .. " old=" .. core.pos_to_string(job.target) ..
				" new=" .. (target and core.pos_to_string(target) or "none") ..
				" result=" .. (changed and "retargeted" or "no_reachable_alternative"))
			return changed
		end
		if not job.source_guid or job.source_guid == "" then return false end
		local sources = item_sources(job.work_pos)
		local source = sources and sources[job.source_guid]
		local source_pos = source and source.get_pos and source:get_pos()
		if not source_pos then return false end
		local exact_harvest_drop = job.harvest_phase == "harvested" and
			job.source_guid ~= nil and job.source_guid ~= ""
		-- The source GUID ties this entity to the exact block this worker just
		-- harvested, so one nearby terrain obstruction must not strand the job.
		local allow_harvest_obstruction = exact_harvest_drop
		local minimum_standing_y = math.floor(origin.y)
		local quarry_descent = api.quarry_descent_area_id and
			job.area_id == api.quarry_descent_area_id
		local node_pos = {x=math.floor(source_pos.x+0.5),
			y=math.floor(source_pos.y+0.5),z=math.floor(source_pos.z+0.5)}
		local properties = object and object:get_properties()
		local box = properties and properties.collisionbox
		local standing_offset = type(box) == "table" and type(box[2]) == "number" and
			(-0.5-box[2]) or 0
		local current_target = travel.job.target
		local failed_targets = travel.pickup_failed_targets
		if type(failed_targets) ~= "table" then
			failed_targets = {}
			travel.pickup_failed_targets = failed_targets
		end
		-- A native arrival can be within its reach radius while the actual worker
		-- position still has an obstructed pickup ray. Reject that reached stance
		-- so the next attempt chooses another visible approach instead of cycling.
		local current_body_target = current_target and {x=current_target.x,
			y=current_target.y+standing_offset,z=current_target.z}
		local current_dx = current_body_target and origin.x-current_body_target.x
		local current_dy = current_body_target and origin.y-current_body_target.y
		local current_dz = current_body_target and origin.z-current_body_target.z
		if current_body_target and current_dx*current_dx+current_dy*current_dy+
				current_dz*current_dz <= 0.75*0.75 and
			not api.gather_pickup_visible(origin,source_pos,allow_harvest_obstruction) then
			local key = current_target.x .. ":" .. current_target.y .. ":" .. current_target.z
			if not failed_targets[key] then
				local count = 0
				for _ in pairs(failed_targets) do count = count + 1 end
				if count >= 8 then return false end
				failed_targets[key] = true
			end
		end
		local target = api.find_reachable_standing(origin, node_pos, job.actor, 2,
			function(pos)
				-- A drop can settle in a one-node depression. Prefer an approach at
				-- the worker's current height or above so recovery does not send it
				-- back down into the same trap, and keep the pickup within reach.
				local safe_height = (area.kind == "wood" and pos.y >= minimum_standing_y-1 and
						pos.y <= minimum_standing_y or
					area.kind ~= "wood" and pos.y >= minimum_standing_y) or
					quarry_descent and api.quarry_descent_pickup_standing_valid and
					api.quarry_descent_pickup_standing_valid(village, pos)
				local support = core.get_node_or_nil({x=pos.x,y=pos.y-1,z=pos.z})
				local stable_wood_approach = area.kind ~= "wood" or
					(support and core.get_item_group(support.name,"tree") <= 0)
				local body_pos = {x=pos.x,y=pos.y+standing_offset,z=pos.z}
				local key = pos.x .. ":" .. pos.y .. ":" .. pos.z
				return not failed_targets[key] and safe_height and stable_wood_approach and
					api.inside_village(village,pos) and
				api.near(body_pos,source_pos,exact_harvest_drop and 2.6 or 1.49) and
					not core.is_protected(pos,job.actor) and not core.is_protected(pos,"") and
				api.gather_pickup_visible and api.gather_pickup_visible(body_pos,source_pos,
					allow_harvest_obstruction)
			end,nil,1,1,3)
		local unchanged = target and current_target and target.x == current_target.x and
			target.y == current_target.y and target.z == current_target.z
		local retargeted = target and
			api.retarget_work(object,target,travel.village,travel.resident,0.25) or false
		local recovery_worker_found = false
		for _, worker in ipairs(api._active_workers or {}) do
			if worker.village == travel.village and worker.resident == travel.resident then
				recovery_worker_found = true
				if retargeted then
					worker.unreachable_drop_job = nil
					worker.unreachable_drop_since = nil
				elseif not worker.unreachable_drop_job or
						worker.unreachable_drop_job ~= job.id then
					worker.unreachable_drop_job = job.id
					worker.unreachable_drop_since = core.get_us_time() / 1000000
				end
				break
			end
		end
		core.log("action", "[fm_villagers] event=gather_drop_recovery village=" ..
			tostring(travel.village) .. " resident=" .. tostring(travel.resident) ..
			" job=" .. tostring(job.id) .. " source=" .. core.pos_to_string(source_pos) ..
			" old=" .. (current_target and core.pos_to_string(current_target) or "none") ..
			" new=" .. (target and core.pos_to_string(target) or "none") ..
			" result=" .. (retargeted and unchanged and "approach_unchanged" or
				retargeted and "approach_found" or "no_reachable_approach") ..
			" recovery_worker=" .. tostring(recovery_worker_found))
		return retargeted
	end

	-- Loose drops can be picked up by someone else or settle outside reach. Keep
	-- route retries bounded and persist misses so reassignment cannot reset the
	-- abandonment threshold.
	local pickup_retry_state = setmetatable({}, {__mode="k"})

	function api.record_unreachable_pickup(village_id, resident_id, lease, job)
		if not api.has_job_lease(village_id, resident_id, lease.job_id, lease.token) then
			return nil
		end
		local village = api._load(village_id)
		local current
		for _, candidate in ipairs(village and village.jobs or {}) do
			if candidate.id == lease.job_id and candidate.kind == "gather" then
				current = candidate
				break
			end
		end
		if not current or current.harvest_phase ~= "harvested" or
				current.source_guid ~= job.source_guid then return nil end
		local previous = current.pickup_failures
		current.pickup_failures = math.min(3, (tonumber(previous) or 0) + 1)
		if not api._save(village) then
			current.pickup_failures = previous
			return nil
		end
		return current.pickup_failures
	end

	function api.abandon_unreachable_pickup(village_id, resident_id, lease)
		local village = api._load(village_id)
		local job
		for _, candidate in ipairs(village and village.jobs or {}) do
			if candidate.id == lease.job_id and candidate.kind == "gather" then
				job = candidate
				break
			end
		end
		if not job or job.harvest_phase ~= "harvested" or
				type(job.source_guid) ~= "string" or job.source_guid == "" or
				(job.pickup_failures or 0) < 3 or
				not api.has_job_lease(village_id, resident_id, lease.job_id, lease.token) then
			return false
		end
		local completed, reason = api.complete(village_id, resident_id, lease.job_id, lease.token)
		if completed then
			core.log("warning", "[fm_villagers] event=pickup_abandoned village=" ..
				tostring(village_id) .. " resident=" .. tostring(resident_id) ..
				" job=" .. tostring(lease.job_id) .. " item=" ..
				tostring(job.drop_name or job.expected and job.expected.name) ..
				" reason=unreachable_after_3_attempts; mining replacement")
		end
		return completed, reason
	end

	api.register_job_handler("gather", function(job, object, village_id, resident_id, lease)
		local current_job = api.get_claimed_gather_job(village_id, resident_id, lease.job_id, lease.token)
		if not current_job then return "retry" end
		if current_job.dispersed or current_job.cargo_collected then return "done" end
		if current_job.managed_adapter and not current_job.harvest_phase then
			return api.perform_managed_harvest(current_job,object,village_id,resident_id,lease)
		end
		if current_job.harvest_phase == "prepared" then return "wait" end
		if current_job.harvest_phase == "harvested" then
			local carry = api.get_resident_carry(village_id, resident_id)
			if not carry then return "retry" end
			if carry.transfer then
				if api.resolve_transfer then api.resolve_transfer(village_id, resident_id, current_job.actor) end
				return "wait"
			end
			if carry.stack ~= "" then
				if current_job.perimeter_retire_loop and
						current_job.perimeter_retire_index then
					local receipt = {loop=tostring(current_job.perimeter_retire_loop),
						index=current_job.perimeter_retire_index}
					local delivery = api.queue_delivery(village_id, resident_id,
						current_job.actor, nil, false, receipt)
					return delivery and "done" or "retry"
				end
				if api.stow_harvest and api.stow_harvest(village_id, resident_id, lease) then return "done" end
				local delivery = api.queue_delivery(village_id, resident_id, current_job.actor)
				if delivery then return "done" end
				local village = api.get(village_id)
				for _, queued in ipairs(village and village.jobs or {}) do
					if queued.kind == "deliver" and queued.resident == resident_id then return "done" end
				end
				return "retry"
			end
			if not current_job.source_guid or current_job.source_guid == "" then return "wait" end
			local sources = item_sources(current_job.work_pos)
			local source = sources and sources[current_job.source_guid]
			if not source then
				-- Item entities expire. If the mined node is still intact, discard
				-- the stale journal and let the job be retried. If the node changed,
				-- the drop was lost; complete the job rather than pinning this resident
				-- and the queue forever.
				if not sources then return "wait" end
				local node = core.get_node_or_nil(current_job.work_pos)
				if not node or node.name == "ignore" then return "wait" end
				local unchanged = node.name == current_job.expected.name and
					(node.param2 or 0) == (current_job.expected.param2 or 0)
				if unchanged then
					if current_job.loose_drop then
						core.log("action", "[fm_villagers] event=idle_food_drop_expired village=" ..
							tostring(village_id) .. " resident=" .. tostring(resident_id) ..
							" job=" .. tostring(current_job.id))
						return "done"
					end
					local reset = api.reset_missing_gather_drop and
						api.reset_missing_gather_drop(village_id, resident_id,
							lease.job_id, lease.token, current_job.source_guid)
					if not reset then return "wait" end
					core.log("action", "[fm_villagers] event=gather_drop_recovery village=" ..
						tostring(village_id) .. " resident=" .. tostring(resident_id) ..
						" job=" .. tostring(current_job.id) .. " result=retry_intact_node")
					return "retry"
				end
				core.log("action", "[fm_villagers] event=gather_drop_recovery village=" ..
					tostring(village_id) .. " resident=" .. tostring(resident_id) ..
					" job=" .. tostring(current_job.id) .. " result=finish_missing_drop")
				return "done"
			end
			local source_pos=source.get_pos and source:get_pos()
			local village = api._load(village_id)
			local area = village and api.area_for(village, current_job.area_id)
			local exact_harvest_drop = current_job.harvest_phase == "harvested" and
				current_job.source_guid ~= nil and current_job.source_guid ~= ""
			local allow_harvest_obstruction = exact_harvest_drop
			local pickup_distance = exact_harvest_drop and 2.6 or 1.49
			local worker_pos = object:get_pos()
			local in_pickup_range = source_pos and
				api.near(worker_pos, source_pos, pickup_distance)
			local pickup_visible = source_pos and api.gather_pickup_visible and
				api.gather_pickup_visible(worker_pos, source_pos, allow_harvest_obstruction)
			if source_pos and (not in_pickup_range or not pickup_visible) then
				local now = core.get_us_time() / 1000000
				local attempt = pickup_retry_state[object]
				if not attempt or attempt.token ~= lease.token then
					attempt = {token=lease.token, next_repath_at=0}
					pickup_retry_state[object] = attempt
				end
				if now < attempt.next_repath_at then return "wait" end
				attempt.next_repath_at = now + 2
				local retargeted = api.refresh_gather_standing({job=current_job,
					village=village_id,resident=resident_id,token=lease.token}, object)
				if not retargeted then
					local failures = api.record_unreachable_pickup(village_id, resident_id,
						lease, current_job)
					if failures and failures >= 3 then return "done" end
					if failures == nil then return "wait" end
					return "retry"
				end
				core.log("action", "[fm_villagers] event=gather_pickup_repath village=" ..
					tostring(village_id) .. " resident=" .. tostring(resident_id) ..
					" job=" .. tostring(current_job.id) .. " in_range=" ..
					tostring(in_pickup_range) .. " visible=" .. tostring(pickup_visible) ..
					" distance=" .. string.format("%.2f", vector.distance(worker_pos, source_pos)))
				return "wait"
			end
			local ok = api.pickup_dropped_item(village_id, resident_id, lease.job_id, lease.token,
					current_job.actor, source, current_job.drop_name or current_job.expected.name, 65535)
			return ok and "wait" or "retry"
		end
		local checked = api.check_gather_job(village_id, resident_id, lease.job_id, lease.token)
		if not checked then return "retry" end
		local village = api.get(village_id)
		local area
		for _, entry in ipairs(village.resource_areas or {}) do
			if entry.id == checked.area_id then area = entry; break end
		end
		local is_wood = area and area.kind == "wood" and trunks[checked.expected.name]
		local is_stone = area and area.kind == "stone" and checked.expected.name == "default:stone" and
			checked.drop_name == "default:cobble"
		local is_ore = area and area.kind == "stone" and ore_drops[checked.expected.name] ==
				checked.drop_name
		local is_wild_food = area and area.kind == "wild_food" and
				wild_food_drops[checked.expected.name] == checked.drop_name
		local is_wild_resource = area and area.kind == "wild_food" and
				wild_resource_drops[checked.expected.name] == checked.drop_name
		if not is_wood and not is_stone and not is_ore and not is_wild_food and
				not is_wild_resource then
			if checked.stockpile_recovery_wood then
				core.log("action", "[fm_villagers] event=survivor_wood_rejected reason=invalid_area village=" .. village_id)
			end
			return "retry"
		end
		local work = checked.work_pos
		local standing = checked.target
		local above = core.get_node_or_nil({x=work.x,y=work.y+1,z=work.z})
		local below = core.get_node_or_nil({x=work.x,y=work.y-1,z=work.z})
		local function has_exposed_ore_face()
			if not is_ore or not standing or standing.y ~= work.y or
					math.abs(standing.x-work.x) + math.abs(standing.z-work.z) ~= 1 then
				return false
			end
			local current_village = api.get(village_id)
			if not current_village or
					not api.in_approved_area(current_village, work, area.id) or
					not api.in_approved_area(current_village, standing, area.id) then
				return false
			end
			local face = core.get_node_or_nil(standing)
			return face and face.name == "air"
		end
		local function has_exposed_stone_face()
			if not is_stone or not standing then
				return false
			end
			local current_village = api.get(village_id)
			local registered_area = current_village and api.area_for(current_village, area.id)
			local surface_stance = registered_area and work.y == registered_area.max.y and
				standing.y == work.y + 1 and standing.x == work.x and standing.z == work.z and
				work.x >= registered_area.min.x and work.x <= registered_area.max.x and
				work.z >= registered_area.min.z and work.z <= registered_area.max.z
			local adjacent_stance = standing.y == work.y and
				math.abs(standing.x-work.x) + math.abs(standing.z-work.z) == 1 and
				current_village and api.in_approved_area(current_village, standing, area.id)
			if not current_village or not api.in_approved_area(current_village, work, area.id) or
				(not surface_stance and not adjacent_stance) then
				return false
			end
			local face = core.get_node_or_nil(standing)
			local head = core.get_node_or_nil({x=standing.x,y=standing.y+1,z=standing.z})
			local floor_pos = surface_stance and work or
				{x=standing.x,y=standing.y-1,z=standing.z}
			local floor = core.get_node_or_nil(floor_pos)
			return face and face.name == "air" and head and head.name == "air" and
					stable_mining_support(floor)
		end
		local function has_vertical_mining_face()
			if (not is_stone and not is_ore) or not standing or standing.x ~= work.x or
					standing.z ~= work.z or standing.y + 1 ~= work.y then
				return false
			end
			local current_village = api.get(village_id)
			if not current_village or
					not api.in_approved_area(current_village, work, area.id) or
					not api.in_approved_area(current_village, standing, area.id) then
				return false
			end
			local feet = core.get_node_or_nil(standing)
			local floor = core.get_node_or_nil({x=standing.x,y=standing.y-1,z=standing.z})
			local roof = core.get_node_or_nil({x=work.x,y=work.y+1,z=work.z})
			return feet and feet.name == "air" and stable_mining_support(floor) and
					roof and roof.name ~= "ignore" and
					(roof.name == "air" or stable_mining_support(roof))
		end
		local function safe_resource(top, bottom)
			if not top or top.name == "ignore" or not bottom or bottom.name == "ignore" then
				return false
			end
			local vertical_face = has_vertical_mining_face()
			return (is_wood and top.name ~= "ignore" and not trunks[top.name] and
					bottom.name == checked.expected.name) or
					(is_stone and (top.name == "air" or has_exposed_stone_face() or
						vertical_face) and
						(vertical_face or stable_mining_support(bottom))) or
					(is_ore and (vertical_face or stable_mining_support(bottom)) and
						(top.name == "air" or has_exposed_ore_face() or
							vertical_face)) or
					is_wild_food or is_wild_resource
		end
		if not safe_resource(above, below) then
			if checked.stockpile_recovery_wood then
				core.log("action", "[fm_villagers] event=survivor_wood_rejected reason=unsafe_tree village=" .. village_id)
			end
			return "retry"
		end
		-- The native NPC has no player name; node_dig performs this same public
		-- protection check in addition to the area's configured actor policy.
		if core.is_protected(work, "") then return "retry" end
		local sight_origin = object:get_pos()
		if is_wood and sight_origin then
			-- A resident sees upper trunk nodes from their head, as a player does.
			sight_origin = {x=sight_origin.x,y=sight_origin.y+0.9,z=sight_origin.z}
		end
		local visible, blocked = core.line_of_sight(sight_origin, work)
		if not visible and (not blocked or blocked.x ~= work.x or blocked.y ~= work.y or blocked.z ~= work.z) then
			if checked.stockpile_recovery_wood then
				core.log("action", "[fm_villagers] event=survivor_wood_rejected reason=obstructed village=" .. village_id)
			end
			return "retry"
		end
		local def = core.registered_nodes[checked.expected.name]
		local tool = object:get_wielded_item()
		if not def or not def.on_dig then
			if checked.stockpile_recovery_wood then
				core.log("action", "[fm_villagers] event=survivor_wood_rejected reason=no_dig_callback village=" .. village_id)
			end
			return "retry"
		end
		if api.ensure_best_stockpile_dig_tool and
				api.ensure_best_stockpile_dig_tool(checked,object,village_id,resident_id) then
			return "retry"
		end
		local choice = api.worker_dig_tool(checked, object, village_id, resident_id)
		if not choice.available then
			if checked.stockpile_recovery_wood then
				core.log("action", "[fm_villagers] event=survivor_wood_rejected reason=undiggable village=" .. village_id)
			end
			return "retry"
		end
		if choice.source == "inventory" then
			local swapped = api.swap_wield_inventory_slot(village_id, resident_id,
				checked.actor, lease.job_id, lease.token, choice.index, choice.item)
			return swapped and "wait" or "retry"
		elseif choice.source == "hand" and not tool:is_empty() then
			local village = api._load(village_id)
			local resident = village and village.residents and village.residents[resident_id]
			local empty_slot
			for index = 1, api.resident_inventory_size or 8 do
				if ItemStack(resident and resident.inventory and resident.inventory[index] or ""):is_empty() then
					empty_slot = index
					break
				end
			end
			if not empty_slot then return "retry" end
			local swapped = api.swap_wield_inventory_slot(village_id, resident_id,
				checked.actor, lease.job_id, lease.token, empty_slot, "")
			return swapped and "wait" or "retry"
		end
		local params = {time=choice.time}
		local now = core.get_us_time() / 1000000
		local progress = started[object]
		local tool_state = tool:to_string()
		if not progress or progress.token ~= lease.token or progress.job_id ~= lease.job_id or
				progress.village ~= village_id or progress.tool ~= tool_state or
				progress.duration ~= params.time then
			started[object] = {token=lease.token, job_id=lease.job_id, village=village_id,
					tool=tool_state, duration=params.time, at=now}
			return "wait"
		end
		if now - progress.at < params.time then return "wait" end
		started[object] = nil
		-- Recheck immediately before invoking the registered node interaction.
		if not api.check_gather_job(village_id, resident_id, lease.job_id, lease.token) or
				core.is_protected(work, "") then return "retry" end
		if checked.gallery_plan_id then
			local current_village = api.get(village_id)
			local gallery_plan = current_village and current_village.quarry_gallery
			if not gallery_plan or gallery_plan.id ~= checked.gallery_plan_id or
					not api.gallery_work_light_valid or
					not api.gallery_work_light_valid(work, standing, gallery_plan,
						current_village) then
				return "retry"
			end
		end
		local current = core.get_node_or_nil(work)
		above = core.get_node_or_nil({x=work.x,y=work.y+1,z=work.z})
		below = core.get_node_or_nil({x=work.x,y=work.y-1,z=work.z})
		if not safe_resource(above, below) then return "retry" end
		if not current or current.name ~= checked.expected.name or
				(current.param2 or 0) ~= checked.expected.param2 then return "retry" end
		local village = api._load(village_id)
		local resident = village and village.residents and village.residents[resident_id]
		if resident and api.resident_inventory_has_free_slot and
				not api.resident_inventory_has_free_slot(resident) then
			if api.queue_delivery then
				api.queue_delivery(village_id, resident_id,
					checked.actor or village.setup_actor or "", nil, true)
			end
			return "retry"
		end
		local before = item_sources(work)
		if not before then return "retry" end
		if not api.prepare_gather_harvest(village_id, resident_id, lease.job_id, lease.token) then
			return "retry"
		end
		-- Run the normal game dig path so tool wear, registered drops, callbacks,
		-- and hand capabilities follow the same rules as a player mining this node.
		core.log("action", "[fm_villagers] event=worker_dig village=" ..
			tostring(village_id) .. " resident=" .. tostring(resident_id) ..
			" job=" .. tostring(lease.job_id) .. " node=" ..
			tostring(current.name) .. " pos=" .. core.pos_to_string(work) ..
			" tool=" .. tostring(tool:get_name()))
		local actual_drops = {}
		local previous_add_item = core.add_item
		core.add_item = function(_, item)
			local stack = ItemStack(item)
			if not stack:is_empty() then
				actual_drops[#actual_drops + 1] = stack:to_string()
			end
			return true
		end
		local dig_ok, dig_error = pcall(core.node_dig, work, current, object)
		core.add_item = previous_add_item
		if not dig_ok then error(dig_error, 0) end
		local after = core.get_node_or_nil(work)
		if after and (after.name ~= current.name or (after.param2 or 0) ~= (current.param2 or 0)) then
			if api.disperse_harvest and api.disperse_harvest(village_id,
					resident_id, lease, before, actual_drops, {}, false, true) then
				return "done"
			end
			return "wait"
		end
		return "retry"
	end)
end
