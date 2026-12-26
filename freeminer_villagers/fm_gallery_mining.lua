-- Straight, explicitly approved galleries are cut one ordinary gather job at
-- a time. The saved plan advances only after the previous target is observed
-- empty and its tagged gather job has left the village queue.
local api = freeminer_villagers
local function gallery_view(id)
	if type(core) == "table" and
			type(core.native_village_store_fields) == "function" then
		local view = core.native_village_store_fields(id, {
			"auto_gallery_last_started", "boundary", "id", "jobs", "meeting",
			"next_gallery_plan", "quarry_gallery", "resource_areas",
			"sector_approach_bounds", "sectors", "stockpile"})
		if view then return view end
	end
	return api._load(id)
end
local MAX_LENGTH = 64
local MAX_AUTO_LENGTH = 16
local MAX_COORD = 300000
local directions = {
	east = {x=1, z=0},
	west = {x=-1, z=0},
	north = {x=0, z=-1},
	south = {x=0, z=1},
}
local ordered_directions = {
	{name="east", x=1, z=0}, {name="west", x=-1, z=0},
	{name="north", x=0, z=-1}, {name="south", x=0, z=1},
}
local auto_gallery_retry_after = {}

local function world_time()
	if type(core.get_gametime) ~= "function" then return nil end
	local ok, value = pcall(core.get_gametime)
	if not ok or type(value) ~= "number" or value ~= value or
			value == math.huge or value == -math.huge or value < 0 or
			value % 1 ~= 0 then
		return nil
	end
	return value
end

local function same_position(a, b)
	return a and b and a.x == b.x and a.y == b.y and a.z == b.z
end

local function valid_position(pos)
	if type(pos) ~= "table" then return false end
	for _, axis in ipairs({"x", "y", "z"}) do
		local value = pos[axis]
		if type(value) ~= "number" or value ~= value or value % 1 ~= 0 or
				value < -MAX_COORD or value > MAX_COORD then return false end
	end
	return true
end

local function miner_min_light()
	local value = tonumber(core.settings:get("fm_village_miner_min_light")) or 8
	if value ~= math.floor(value) then return 8 end
	return math.max(0, math.min(14, value))
end

local function gallery_spawn_min_light()
	local minimum = miner_min_light()
	for _, rule in pairs(core.registered_native_mob_spawns or {}) do
		if type(rule) == "table" and rule.enabled ~= false then
			local maximum = rule.max_light
			local dark_rule = rule.requires_dark == true or
				(type(maximum) == "number" and maximum < 8)
			if rule.requires_dark then
				maximum = type(maximum) == "number" and math.min(maximum, 7) or 7
			end
			if dark_rule and type(maximum) == "number" and maximum == math.floor(maximum) and
					maximum >= 0 then
				minimum = math.max(minimum, maximum + 1)
			end
		end
	end
	return minimum
end

function api.gallery_work_light_valid(work, standing, plan, village)
	if not valid_position(work) or not valid_position(standing) or
			type(core.get_node_light) ~= "function" then return false end
	-- Check the exposed cell immediately in front of the face and the miner's
	-- head position. A dark face must not become an ordinary gather reservation.
	local face = {x=work.x, y=work.y, z=work.z}
	local dx, dz
	if work.x ~= standing.x then dx = work.x > standing.x and 1 or -1
	elseif work.z ~= standing.z then dz = work.z > standing.z and 1 or -1 end
	if dx then face.x = work.x - dx elseif dz then face.z = work.z - dz end
	local eye = {x=standing.x, y=standing.y+1, z=standing.z}
	local minimum = miner_min_light()
	local dark_sample
	for _, sample in ipairs({face, eye}) do
		if not api.is_safe_node_position(sample) then return false, sample end
		local node = core.get_node_or_nil(sample)
		if not node or node.name == "ignore" then return false, sample end
		local ok, light = pcall(core.get_node_light, sample, 0)
		if not ok or type(light) ~= "number" then return false, sample end
		if light < minimum then dark_sample = dark_sample or sample end
	end
	if plan then
		if not valid_position(plan.start) or type(plan.column) ~= "number" or
				plan.column % 1 ~= 0 or plan.column < 1 or plan.column > MAX_LENGTH or
				not ((math.abs(plan.direction_x or 0) == 1 and plan.direction_z == 0) or
					(math.abs(plan.direction_z or 0) == 1 and plan.direction_x == 0)) then
			return false
		end
		-- The planned gallery is straight. Check each already-open column's
		-- worker head space and the mob spawn sample at floor/body height.
		local spawn_minimum = gallery_spawn_min_light()
		for column = 0, plan.column - 1 do
			local route_sample = {
				x=plan.start.x + column * plan.direction_x,
				y=plan.start.y + 1,
				z=plan.start.z + column * plan.direction_z,
			}
			for _, sample in ipairs({route_sample,
					{x=route_sample.x,y=route_sample.y+1,z=route_sample.z}}) do
				if not api.is_safe_node_position(sample) then return false, sample end
				local node = core.get_node_or_nil(sample)
				if not node or node.name == "ignore" then return false, sample end
				local ok, light = pcall(core.get_node_light, sample, 0)
				if not ok or type(light) ~= "number" then return false, sample end
				if light < spawn_minimum then return false, sample end
			end
		end
		if plan.stairway_project_id then
			if type(api.gallery_stairway_light_valid) ~= "function" then return false end
			local stair_lit, stair_sample = api.gallery_stairway_light_valid(village,
				plan.stairway_project_id, plan.area_id, plan.actor,
				plan.start, minimum, spawn_minimum)
			if not stair_lit then return false, stair_sample end
		end
	end
	if dark_sample then return false, dark_sample end
	return true
end

local function valid_plan(plan)
	if type(plan) ~= "table" or type(plan.id) ~= "string" or #plan.id > 64 or
			not plan.id:match("^[%w_-]+$") or type(plan.area_id) ~= "string" or
			#plan.area_id > 64 or not plan.area_id:match("^[%w_-]+$") or
		type(plan.actor) ~= "string" or #plan.actor > 64 or
		not valid_position(plan.start) or type(plan.length) ~= "number" or
		plan.length % 1 ~= 0 or plan.length < 1 or plan.length > MAX_LENGTH or
		type(plan.column) ~= "number" or plan.column % 1 ~= 0 or
		plan.column < 1 or plan.column > plan.length or
		(plan.phase ~= "lower" and plan.phase ~= "upper") or
		type(plan.direction_x) ~= "number" or type(plan.direction_z) ~= "number" then
		return false
	end
	if plan.stairway_project_id ~= nil and
			(type(plan.stairway_project_id) ~= "string" or
				#plan.stairway_project_id > 16 or
				not plan.stairway_project_id:match("^%d+$")) then
		return false
	end
	return (plan.direction_x == 1 or plan.direction_x == -1) and plan.direction_z == 0 or
		(plan.direction_z == 1 or plan.direction_z == -1) and plan.direction_x == 0
end

local function stable_support(pos)
	if not api.is_safe_node_position(pos) then return false end
	local node = core.get_node_or_nil(pos)
	local def = node and core.registered_nodes[node.name]
	return node and node.name ~= "ignore" and def and def.walkable and
		(def.damage_per_second or 0) <= 0 and
		(def.liquidtype == nil or def.liquidtype == "none") and
		core.get_item_group(node.name, "falling_node") <= 0 and
		core.get_item_group(node.name, "water") <= 0 and
		core.get_item_group(node.name, "lava") <= 0
end

local function target_for(plan)
	if not valid_plan(plan) then return nil end
	local offset = plan.column
	local x = plan.start.x + offset * plan.direction_x
	local z = plan.start.z + offset * plan.direction_z
	local lower = {x=x, y=plan.start.y+1, z=z}
	if plan.phase == "lower" then
		return lower, {x=x-plan.direction_x, y=lower.y, z=z-plan.direction_z}
	end
	return {x=x, y=lower.y+1, z=z},
		{x=x-plan.direction_x, y=lower.y, z=z-plan.direction_z}
end

function api.gallery_plan_target_matches(plan, plan_id, work)
	if not valid_plan(plan) or plan.id ~= plan_id then return false end
	local expected = target_for(plan)
	return same_position(expected, work)
end

local function has_ground_path(from, to)
	if type(core.native_mob_has_ground_path) ~= "function" then return false end
	local ok, reachable = pcall(core.native_mob_has_ground_path, from, to, 1, 2)
	return ok and reachable == true
end

local function batch_ground_paths(from, targets)
	if type(core.native_mob_has_ground_paths) == "function" then
		local ok, routes = pcall(core.native_mob_has_ground_paths, from, targets, 1, 2)
		local valid = ok and type(routes) == "table" and #routes == #targets
		if valid then
			for index = 1, #targets do
				if type(routes[index]) ~= "boolean" then
					valid = false
					break
				end
			end
		end
		if valid then return routes end
	end
	return nil
end

local function batch_ground_paths_to(starts, target)
	if type(core.native_mob_has_ground_paths_to) ~= "function" then return nil end
	local ok, routes = pcall(core.native_mob_has_ground_paths_to,
		starts, target, 1, 2, true)
	if not ok or type(routes) ~= "table" or #routes == 0 or
			#routes > #starts then
		return nil
	end
	for index = 1, #routes do
		if type(routes[index]) ~= "boolean" then return nil end
		if routes[index] then return true end
	end
	if #routes == #starts then return false end
	return nil
end

local function batch_ground_paths_to_all(starts, target)
	if type(core.native_mob_has_ground_paths_to) ~= "function" then return nil end
	local ok, routes = pcall(core.native_mob_has_ground_paths_to,
		starts, target, 1, 2)
	if not ok or type(routes) ~= "table" or #routes ~= #starts then return nil end
	for index = 1, #routes do
		if type(routes[index]) ~= "boolean" then return nil end
	end
	return routes
end

function api.gallery_plan_access_valid(village, plan, target, worker_position)
	if type(village) ~= "table" or not valid_plan(plan) or
			type(target) ~= "table" then return false end
	local area = api.area_for(village, plan.area_id)
	if not area or area.kind ~= "stone" or area.actor ~= plan.actor then return false end
	if plan.stairway_project_id and
			(type(api.gallery_stairway_exit_matches) ~= "function" or
				not api.gallery_stairway_exit_matches(village, plan.stairway_project_id,
					area.id, plan.actor, plan.start)) then return false end
	local entry = {x=plan.start.x, y=plan.start.y + 1, z=plan.start.z}
	if not has_ground_path(entry, target) or not has_ground_path(target, entry) then
		return false
	end
	if worker_position and (not has_ground_path(worker_position, entry) or
			not has_ground_path(entry, worker_position)) then return false end
	return true
end

function api.gallery_plan_return_position(village, plan)
	if type(village) ~= "table" or not valid_plan(plan) then return nil end
	if plan.stairway_project_id then
		if type(api.gallery_stairway_return_position) ~= "function" then return nil end
		return api.gallery_stairway_return_position(village, plan.stairway_project_id,
			plan.area_id, plan.actor, plan.start)
	end
	return {x=plan.start.x, y=plan.start.y + 1, z=plan.start.z}
end

function api.gallery_plan_return_path_valid(village, plan, _standing, worker_position)
	if type(village) ~= "table" or not valid_plan(plan) then return false end
	local area = api.area_for(village, plan.area_id)
	if not area or area.kind ~= "stone" or area.actor ~= plan.actor then return false end
	if plan.stairway_project_id and
			(type(api.gallery_stairway_exit_matches) ~= "function" or
				not api.gallery_stairway_exit_matches(village, plan.stairway_project_id,
					area.id, plan.actor, plan.start)) then return false end
	local destination = api.gallery_plan_return_position(village, plan)
	if not destination or not worker_position then return false end
	return has_ground_path(worker_position, destination) and
		has_ground_path(destination, worker_position)
end

local function request_gallery_retreat(village_id, village, plan, job, standing, resident_id)
	local entry = api.gallery_plan_return_position(village, plan)
	if not entry then return false end
	for _, worker in ipairs(api._active_workers or {}) do
		local travel = worker.village == village_id and worker.travel
		local matches_job = job and travel and travel.job and travel.job.id == job.id
		local matches_idle_resident = resident_id and worker.village == village_id and
			worker.resident == resident_id and not travel
		if (matches_job or matches_idle_resident) and worker.object then
			local from = worker.object.get_pos and worker.object:get_pos()
			if from then
				local route_plan = api._copy(plan)
				local route_standing = api._copy(standing)
				local resident = core.native_village_store_resident(village_id,
					worker.resident)
				if not resident then return false end
				if not core.native_village_store_set_resident_fields(village_id,
							worker.resident, {gallery_retreat={
								target=api._copy(entry),
								standing=api._copy(route_standing), plan_id=plan.id,
								plan=api._copy(route_plan)}}) then
					core.log("warning", "[fm_villagers] event=gallery_retreat_save_failed " ..
						"village=" .. village_id .. " resident=" .. worker.resident ..
						" plan=" .. plan.id)
					return false
				end
				worker.gallery_retreat = {target=entry, retry_at=0, plan_id=plan.id,
					plan=route_plan, standing=route_standing}
				if not api.gallery_plan_return_path_valid(village, plan, standing, from) then
					return true
				end
				pcall(core.set_native_mob_task_target, worker.object, nil)
				local ok, moving = pcall(core.set_native_mob_task_target,
					worker.object, entry, 1)
				if not ok or not moving then worker.gallery_retreat.retry_at = 0 end
				return true
			end
		end
	end
	return false
end

local function save_plan(village, plan)
	local old = village.quarry_gallery
	village.quarry_gallery = plan
	if not api._save(village) then
		village.quarry_gallery = old
		return false
	end
	return true
end

local function set_plan_error(village, plan, reason)
	reason = tostring(reason):sub(1, 160)
	if plan.error == reason then return end
	local updated = api._copy(plan)
	updated.error = reason
	save_plan(village, updated)
end

function api.plan_gallery_mining_step(village_id, village)
	village = village or gallery_view(village_id)
	local plan = village and village.quarry_gallery
	if type(plan) ~= "table" then return nil, "no gallery mining plan" end
	local in_progress
	for _, job in ipairs(village.jobs or {}) do
		if job.kind == "gather" and job.gallery_plan_id == plan.id then
			in_progress = job
			break
		end
	end
	if not valid_plan(plan) then
		set_plan_error(village, plan, "saved gallery plan is malformed")
		return nil, "gallery plan requires administrator review"
	end
	local area = api.area_for(village, plan.area_id)
	if not area or area.kind ~= "stone" or area.actor ~= plan.actor then
		set_plan_error(village, plan, "approved stone area changed")
		return nil, "gallery plan paused: approved stone area changed"
	end
	local work, standing = target_for(plan)
	local light_valid, dark_sample = api.gallery_work_light_valid(work, standing,
		plan, village)
	if not light_valid then
		local harvest_pending = in_progress and in_progress.harvest_phase
		if in_progress and not in_progress.harvest_phase and api.cancel_gallery_gather_job then
			local cancelled, cancel_error =
				api.cancel_gallery_gather_job(village_id, plan.id)
			if not cancelled then return nil, cancel_error or "dark gallery job requires reconciliation" end
			local retreating = request_gallery_retreat(village_id, village,
				plan, in_progress, standing)
			if retreating then
				plan = core.native_village_store_field(village_id,
					"quarry_gallery") or plan
			end
			local jobs=core.native_village_store_jobs(village_id,
				{"kind", "gallery_plan_id", "id"})
			for _, job in ipairs(jobs or {}) do
				if job.kind == "gather" and job.gallery_plan_id == plan.id then
					core.native_village_store_remove_job(village_id, job.id)
					break
				end
			end
		end
		if dark_sample and api.queue_gallery_torch then
			local light_job, light_error = api.queue_gallery_torch(
				village_id, plan, dark_sample)
			if light_job then
				return nil, harvest_pending and
					"gallery harvest reconciliation continues; relighting queued" or
					"gallery mining paused: relighting queued"
			end
			if harvest_pending then
				return nil, "gallery harvest requires reconciliation; " ..
					tostring(light_error or "relighting unavailable")
			end
			return nil, "gallery mining paused: too dark; " ..
				tostring(light_error or "no safe light site")
		end
		if harvest_pending then
			return nil, "gallery harvest requires reconciliation before lighting repair"
		end
		return nil, "gallery mining paused: work face or route is too dark"
	end
	if not api.gallery_plan_access_valid(village, plan, standing) then
		if in_progress and not in_progress.harvest_phase and api.cancel_gallery_gather_job then
			local cancelled, cancel_error =
				api.cancel_gallery_gather_job(village_id, plan.id)
			if not cancelled then
				return nil, cancel_error or "gallery job requires reconciliation"
			end
			local retreating = request_gallery_retreat(village_id, village,
				plan, in_progress, standing)
			if retreating then
				plan = core.native_village_store_field(village_id,
					"quarry_gallery") or plan
			end
			local jobs=core.native_village_store_jobs(village_id,
				{"kind", "gallery_plan_id", "id"})
			for _, job in ipairs(jobs or {}) do
				if job.kind == "gather" and job.gallery_plan_id == plan.id then
					core.native_village_store_remove_job(village_id, job.id)
					break
				end
			end
		elseif in_progress and in_progress.harvest_phase then
			return nil, "gallery harvest requires reconciliation before route closure"
		end
		set_plan_error(village, plan, "gallery return route is no longer reachable")
		return nil, "gallery plan paused: return route is no longer reachable"
	end
	if in_progress then return nil, "gallery mining job in progress" end
	local node = api.is_safe_node_position(work) and core.get_node_or_nil(work)
	if not node or node.name == "ignore" then return nil, "gallery target is not loaded" end
	if node.name == "air" then
		local updated = api._copy(plan)
		updated.error = nil
		if updated.phase == "lower" then
			updated.phase = "upper"
		else
			updated.phase = "lower"
			updated.column = updated.column + 1
		end
		if updated.column > updated.length then
			village.quarry_gallery = nil
			if not api._save(village) then
				village.quarry_gallery = plan
				return nil, "gallery completion could not be saved"
			end
			core.log("action", "[fm_villagers] event=gallery_mining_complete village=" ..
				village_id .. " plan=" .. plan.id)
			return nil, "gallery mining complete"
		end
		if not save_plan(village, updated) then return nil, "gallery progress could not be saved" end
		return nil, "gallery progress saved"
	end
	local drop = node.name == "default:stone" and "default:cobble" or
		(api.gallery_ore_drops and api.gallery_ore_drops[node.name])
	if not drop then
		set_plan_error(village, plan, "gallery face is no longer stone or mapped ore")
		return nil, "gallery plan paused: unexpected face node"
	end
	local shortages, shortage_error = api.get_stock_shortages(village_id, plan.actor)
	if type(shortages) ~= "table" then
		return nil, shortage_error or "stockpile unavailable"
	end
	local wanted = 0
	for _, shortage in ipairs(shortages) do
		if shortage.name == drop and shortage.pending_transfers == 0 then
			wanted = api.unmet_stock_count(shortage)
			break
		end
	end
	if wanted <= 0 then
		if plan.automatic then
			if not save_plan(village, nil) then
				return nil, "automatic gallery pause could not be saved"
			end
			core.log("action", "[fm_villagers] event=gallery_mining_auto_pause " ..
				"village=" .. village_id .. " plan=" .. plan.id ..
				" reason=shortage_fulfilled")
			return nil, "automatic gallery paused because its material shortage was filled"
		end
		return nil, "gallery mining waits for a stock shortage: " .. drop
	end
	local expected = {name=node.name, param2=node.param2 or 0}
	local site, site_error = api.inspect_resource_site(village_id,
		plan.area_id, work, standing, expected)
	if not site then
		set_plan_error(village, plan, site_error or "gallery worksite changed")
		return nil, "gallery plan paused: " .. tostring(site_error or "unsafe worksite")
	end
	local reachable = false
	local capable_workers = 0
	local examined_workers = 0
	local entry = {x=plan.start.x, y=plan.start.y + 1, z=plan.start.z}
	local worker_positions = {}
	local candidate_workers = {}
	for _, worker in ipairs(api._active_workers or {}) do
		examined_workers = examined_workers + 1
		if worker.village == village_id and worker.object and worker.object.get_pos then
			local from = worker.object:get_pos()
			local mock_job = {kind="gather", expected={name=node.name}, drop_name=drop}
			local available_for_shift = type(core.native_village_plan_mine_shift) ~=
				"function" or (api.gallery_shift_worker_available and
					api.gallery_shift_worker_available(village_id,worker) ~= nil)
			if from and available_for_shift and api.can_worker_gather(mock_job, worker.object) and
					type(core.native_mob_has_ground_path) == "function" then
				capable_workers = capable_workers + 1
				worker_positions[#worker_positions + 1] = from
				candidate_workers[#candidate_workers + 1] = worker
			end
		end
		if capable_workers >= 16 or examined_workers >= 64 then break end
	end
	if capable_workers == 0 then return nil, "gallery waits for a loaded miner with a suitable pick" end
	local to_entry = batch_ground_paths_to_all(worker_positions, entry)
	local to_standing = batch_ground_paths_to_all(worker_positions, standing)
	local from_entry = batch_ground_paths(entry, worker_positions)
	if to_entry and to_standing and from_entry then
		for index = 1, #worker_positions do
			if to_entry[index] and to_standing[index] and from_entry[index] then
				reachable = true
				break
			end
		end
	else
		-- Preserve the prior ordered single-route behavior if any batch response
		-- is unavailable or malformed.
		for _, from in ipairs(worker_positions) do
			if has_ground_path(from, entry) and has_ground_path(entry, from) and
					has_ground_path(from, standing) then
				reachable = true
				break
			end
		end
	end
	if not reachable then
		set_plan_error(village, plan, "gallery entrance or face is not reachable")
		return nil, "gallery plan paused: no active miner can reach the face"
	end
	local assigned_resident
	if type(core.native_village_plan_mine_shift) == "function" and
			api.evaluate_gallery_shift then
		local first_resupply, first_return, first_evacuation = nil, nil, nil
		local evaluation_error
		local all_indices = {}
		for index in ipairs(worker_positions) do all_indices[index] = index end
		local function route_allowed(index)
			if to_entry and to_standing and from_entry then
				return to_entry[index] and to_standing[index] and from_entry[index]
			end
			local from = worker_positions[index]
			return has_ground_path(from,entry) and has_ground_path(entry,from) and
				has_ground_path(from,standing)
		end
		for _, index in ipairs(all_indices) do
			local worker = candidate_workers[index]
			local resident = route_allowed(index) and
				api.gallery_shift_worker_available(village_id,worker)
			if resident then
				local decision, decision_error = api.evaluate_gallery_shift(village,plan,worker)
				if decision and decision.action == "work" then
					assigned_resident = assigned_resident or worker.resident
				elseif decision and decision.action == "evacuate" then
					first_evacuation = first_evacuation or decision
				elseif decision and decision.action == "return" then
					first_return = first_return or decision
				elseif decision and not first_resupply then
					first_resupply = decision
				elseif not decision then
					evaluation_error = evaluation_error or tostring(decision_error or
						"invalid worker snapshot")
				end
			end
		end
		local pending_return = first_evacuation or first_return
		if pending_return then
			local retreating = request_gallery_retreat(village_id,village,plan,nil,
				standing,pending_return.resident_id)
			if not retreating then return nil, "gallery supply return requires reconciliation" end
		end
		if evaluation_error then
			return nil, "gallery shift provisioning unavailable: " .. evaluation_error
		end
		if not assigned_resident then
			if pending_return then return nil, "gallery worker returning for supplies" end
			local reason = first_resupply and first_resupply.reason or
				"no available miner has a provisioned face"
			local queued = first_resupply and api.gallery_shift_resupply and
				api.gallery_shift_resupply(village_id,first_resupply.resident_id,
					first_resupply.reason,plan.actor)
			return nil, "gallery mining paused: " .. tostring(reason) ..
				(queued and "; ordinary resupply queued" or "")
		end
	end
	local id, queue_error = api.queue_gather(village_id, plan.area_id, work,
		standing, node.name, true, drop, nil, plan.id, assigned_resident)
	if not id then return nil, queue_error or "could not queue gallery dig" end
	if plan.error then
		local updated = api._copy(plan)
		updated.error = nil
		save_plan(village, updated)
	end
	return id
end

local function parse_args(param)
	local result = {}
	for part in param:gmatch("%S+") do result[#result + 1] = part end
	return result
end

local function parse_floor(args)
	local pos = {}
	for index, axis in ipairs({"x", "y", "z"}) do
		if not args[index] or not args[index]:match("^%-?%d+$") then return nil end
		pos[axis] = tonumber(args[index])
		if not pos[axis] or pos[axis] < -MAX_COORD or pos[axis] > MAX_COORD then return nil end
	end
	return pos
end

local function set_plan(village_id, plan)
	local village = gallery_view(village_id)
	if not village then return false, "unknown village" end
	if village.quarry_gallery then return false, "A gallery mining plan is already active" end
	local automatic_started_at
	if plan.automatic then
		automatic_started_at = world_time()
		if not automatic_started_at then return false, "World clock is unavailable" end
	end
	local sequence = village.next_gallery_plan or 1
	if type(sequence) ~= "number" or sequence % 1 ~= 0 or sequence < 1 or
			sequence >= 2147483647 then return false, "Gallery plan ID limit reached" end
	plan.id = "gallery_" .. sequence
	plan.column, plan.phase = 1, "lower"
	local updates={next_gallery_plan=sequence + 1, quarry_gallery=plan}
	if automatic_started_at then updates.auto_gallery_last_started=automatic_started_at end
	if type(core.native_village_store_set_village_fields) ~= "function" or
			not core.native_village_store_set_village_fields(village_id, updates) then
		return false, "Could not save gallery mining plan"
	end
	return true, plan.id
end

local function validate_route(village, area, floor, direction, length, allow_ores)
	local function in_area(pos)
		return api.in_approved_area(village, pos, area.id) and
			api.inside_village(village, pos) and
			not core.is_protected(pos, area.actor) and
			not core.is_protected(pos, "")
	end
	local entry = {x=floor.x, y=floor.y+1, z=floor.z}
	local entry_head = {x=entry.x, y=entry.y+1, z=entry.z}
	local entry_node = core.get_node_or_nil(entry)
	local entry_head_node = core.get_node_or_nil(entry_head)
	if not in_area(entry) or not in_area(entry_head) or not in_area(floor) or
			not entry_node or entry_node.name ~= "air" or
			not entry_head_node or entry_head_node.name ~= "air" or
			not stable_support(floor) then
		return nil, "gallery entrance is not clear and supported"
	end
	local function mineable(node)
		return node and (node.name == "default:stone" or
			(allow_ores ~= false and api.gallery_ore_drops and
				api.gallery_ore_drops[node.name] ~= nil))
	end
	for column = 1, length do
		local x = floor.x + direction.x * column
		local z = floor.z + direction.z * column
		local lower = {x=x, y=floor.y+1, z=z}
		local upper = {x=x, y=floor.y+2, z=z}
		local roof = {x=x, y=floor.y+3, z=z}
		local ground = {x=x, y=floor.y, z=z}
		for _, pos in ipairs({lower, upper, roof, ground}) do
			if not in_area(pos) then
				return nil, "gallery route leaves the approved area or enters a protected cell"
			end
		end
		local lower_node = core.get_node_or_nil(lower)
		local upper_node = core.get_node_or_nil(upper)
		if not lower_node or lower_node.name == "ignore" or not upper_node or
				upper_node.name == "ignore" then
			return nil, "gallery route is not fully loaded"
		end
		if not mineable(lower_node) or not mineable(upper_node) or
				not stable_support(roof) or not stable_support(ground) then
			return nil, "gallery route needs mineable faces and a stable floor and roof"
		end
	end
	local reachable, capable = false, false
	local starts = {}
	local examined = 0
	for _, worker in ipairs(api._active_workers or {}) do
		examined = examined + 1
		if worker.village == village.id and worker.object and worker.object.get_pos then
			local from = worker.object:get_pos()
			local can_mine = from and api.can_worker_gather({kind="gather",
				expected={name="default:stone"}, drop_name="default:cobble"}, worker.object)
			if from and can_mine then
				capable = true
				starts[#starts + 1] = from
			end
		end
		if #starts >= 16 or examined >= 64 then break end
	end
	if #starts > 0 then
		reachable = batch_ground_paths_to(starts, entry)
		if reachable == nil and type(core.native_mob_has_ground_path) == "function" then
			reachable = false
			for _, from in ipairs(starts) do
				if has_ground_path(from, entry) then
					reachable = true
					break
				end
			end
		end
	end
	if not capable or (type(core.native_mob_has_ground_path) ~= "function" and
			type(core.native_mob_has_ground_paths_to) ~= "function") then
		return nil, "a loaded miner and native ground path service are required"
	end
	if not reachable then return nil, "no active miner can reach the gallery entrance" end
	return entry
end

function api.try_auto_gallery_mining(village_id, area, matches, wanted)
	if not core.settings or
			not core.settings:get_bool("fm_village_auto_galleries", true) or
			type(area) ~= "table" or area.kind ~= "stone" or
			type(matches) ~= "table" or type(wanted) ~= "table" or
			(wanted["default:stone"] or 0) <= 0 then
		return false
	end
	local village = gallery_view(village_id)
	if not village or village.quarry_gallery then return false end
	local current_area = api.area_for(village, area.id)
	if not current_area or current_area.kind ~= "stone" or
			current_area.actor ~= area.actor then
		return false
	end
	area = current_area
	for _, job in ipairs(village.jobs or {}) do
		if job.kind == "gather" and job.area_id == area.id then return false end
	end
	local now = world_time()
	if not now then return false end
	local last = village.auto_gallery_last_started
	if last ~= nil and (type(last) ~= "number" or last % 1 ~= 0 or last < 0 or last > now) then
		return false
	end
	local cooldown = tonumber(core.settings:get("fm_village_auto_gallery_cooldown")) or 21600
	if cooldown ~= cooldown or cooldown == math.huge or cooldown == -math.huge then
		cooldown = 21600
	end
	cooldown = math.max(600, math.min(604800, math.floor(cooldown)))
	if last and now - last < cooldown then return false end
	local now_us = core.get_us_time() / 1000000
	if type(now_us) ~= "number" or now_us ~= now_us then return false end
	if (auto_gallery_retry_after[village_id] or 0) > now_us then return false end
	auto_gallery_retry_after[village_id] = now_us + 60
	local preferred_length = tonumber(core.settings:get("fm_village_auto_gallery_length")) or 8
	if preferred_length ~= preferred_length or preferred_length == math.huge or
			preferred_length == -math.huge then
		preferred_length = 8
	end
	preferred_length = math.max(1,
		math.min(MAX_AUTO_LENGTH, math.floor(preferred_length)))
	local lengths = {}
	local length = preferred_length
	while length > 1 do
		lengths[#lengths + 1] = length
		length = math.floor(length / 2)
	end
	lengths[#lengths + 1] = 1
	local checked_matches = 0
	for _, match in ipairs(matches) do
		if checked_matches >= 8 then break end
		if type(match) == "table" and match.name == "default:stone" and
				type(match.pos) == "table" and valid_position(match.pos) then
			checked_matches = checked_matches + 1
			for _, direction in ipairs(ordered_directions) do
				local floor = {x=match.pos.x-direction.x, y=match.pos.y-1,
					z=match.pos.z-direction.z}
				for _, length in ipairs(lengths) do
					if validate_route(village, area, floor, direction, length, false) then
						local ok = set_plan(village_id, {
							area_id=area.id, actor=area.actor, start=floor,
							direction_x=direction.x, direction_z=direction.z,
							length=length, automatic=true})
						if ok then
							core.log("action", "[fm_villagers] event=gallery_mining_auto " ..
								"village=" .. village_id .. " area=" .. area.id ..
								" length=" .. length)
							return true
						end
						return false
					end
				end
			end
		end
	end
	return false
end

core.register_chatcommand("village_gallery_mine", {
	params = "<village> <stone_area> <floor_x> <floor_y> <floor_z> <direction> <length> [stair_project]",
	description = "Plan a short, straight supported stone gallery",
	privs = {server=true},
	func = function(actor, param)
		local args = parse_args(param)
		local floor = parse_floor({args[3], args[4], args[5]})
		local direction = directions[args[6]]
		local length = args[7] and args[7]:match("^%d+$") and tonumber(args[7])
		local stairway_project_id = args[8]
		if (#args ~= 7 and #args ~= 8) or not floor or not direction or not length or
				length < 1 or length > MAX_LENGTH then
			return false, "Usage: /village_gallery_mine <village> <stone_area> " ..
				"<floor_x> <floor_y> <floor_z> <east|west|north|south> <length 1-64> [stair_project]"
		end
		local village = gallery_view(args[1])
		local err = village and nil or "Unknown village"
		if not village then return false, err or "Unknown village" end
		if village.quarry_gallery then return false, "A gallery mining plan is already active" end
		local area = api.area_for(village, args[2])
		if not area or area.kind ~= "stone" then return false, "Select an approved stone resource area" end
		local entry, route_error = validate_route(village, area, floor, direction, length)
		if not entry then return false, route_error end
		if stairway_project_id and
				(type(api.gallery_stairway_exit_matches) ~= "function" or
					not api.gallery_stairway_exit_matches(village, stairway_project_id,
						area.id, area.actor, floor)) then
			return false, "Selected stairway project is incomplete, unsafe, or has a different exit"
		end
		local ok, plan_id = set_plan(args[1], {area_id=area.id, actor=area.actor,
			start=floor, direction_x=direction.x, direction_z=direction.z, length=length,
			stairway_project_id=stairway_project_id})
		if not ok then return false, plan_id end
		core.log("action", "[fm_villagers] event=gallery_mining_start actor=" .. actor ..
			" village=" .. args[1] .. " plan=" .. plan_id .. " length=" .. length)
		return true, "Gallery mining plan " .. plan_id .. " started; target=" .. length ..
			" columns" .. (stairway_project_id and
				("; return stairway=" .. stairway_project_id) or "")
	end,
})

core.register_chatcommand("village_gallery_mine_status", {
	params = "<village>",
	description = "Inspect the current straight gallery mining plan",
	privs = {server=true},
	func = function(_, param)
		local args = parse_args(param)
		if #args ~= 1 then return false, "Usage: /village_gallery_mine_status <village>" end
		local plan = core.native_village_store_field(args[1], "quarry_gallery")
		if not plan then return true, "No active gallery mining plan" end
		local work = target_for(plan)
		if not work then return false, "Gallery plan is malformed and needs administrator review" end
		return true, string.format("plan=%s column=%d/%d phase=%s target=%s stairway=%s error=%s",
			tostring(plan.id), plan.column or 0, plan.length or 0,
			tostring(plan.phase), core.pos_to_string(work),
			tostring(plan.stairway_project_id or "none"), tostring(plan.error or "none"))
	end,
})

core.register_chatcommand("village_gallery_mine_cancel", {
	params = "<village>",
	description = "Cancel an idle straight gallery mining plan",
	privs = {server=true},
	func = function(_, param)
		local args = parse_args(param)
		if #args ~= 1 then return false, "Usage: /village_gallery_mine_cancel <village>" end
		local village = gallery_view(args[1])
		local err = village and nil or "unknown village"
		if not village then return false, err or "Unknown village" end
		local plan = village.quarry_gallery
		if not plan then return true, "No active gallery mining plan" end
		for _, job in ipairs(village.jobs or {}) do
			if job.kind == "gather" and job.gallery_plan_id == plan.id then
				return false, "Wait for the current gather job to finish before cancelling"
			end
		end
		village.quarry_gallery = nil
		if not api._save(village) then
			village.quarry_gallery = plan
			return false, "Could not save gallery plan cancellation"
		end
		return true, "Gallery mining plan cancelled"
	end,
})
