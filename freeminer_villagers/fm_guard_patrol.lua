-- Routine guard patrols when no alarm or queued village work needs attention.
-- Movement state and routes are deliberately process-local.
local api = freeminer_villagers
local patrols = setmetatable({}, {__mode="k"})
local PATROL_LEASH = 32
local PATROL_TIMEOUT = 90
local PATROL_PAUSE = 12
local MAX_POINTS = 6

local function now()
	return core.get_us_time() / 1000000
end

local function add_point(points, pos)
	if pos and api._position(pos) then points[#points + 1] = api._position(pos) end
end

local function points_for(village)
	local points = {}
	add_point(points, village.entrance)
	add_point(points, village.meeting)
	local areas = {}
	for _, area in ipairs(village.resource_areas or {}) do
		if area.kind == "field" and area.min and area.max then areas[#areas + 1] = area end
	end
	table.sort(areas, function(a, b) return a.id < b.id end)
	for _, area in ipairs(areas) do
		if #points >= MAX_POINTS then break end
		local z = math.floor((area.min.z + area.max.z) / 2)
		add_point(points, {x=area.min.x-1,y=area.min.y+1,z=z})
		add_point(points, {x=area.max.x+1,y=area.min.y+1,z=z})
	end
	return points
end

function api.step_guard_patrol(worker)
	local object = worker and worker.object
	local state = object and patrols[object]
	if not object or type(object.get_pos) ~= "function" or
			type(core.get_native_mob_task_status) ~= "function" or
			type(core.set_native_mob_task_target) ~= "function" or
			(type(core.native_mob_has_ground_path) ~= "function" and
				type(core.native_mob_has_ground_paths) ~= "function") or
			not api.find_standing then return false end
	-- Alarms are handled by step_defense. A durable job uses the normal lease
	-- scheduler and takes over native task ownership immediately.
	if type(core.native_village_store_resident) ~= "function" or
			type(core.native_village_store_field) ~= "function" or
			type(core.native_village_store_job_count) ~= "function" then
		return false
	end
	local resident = core.native_village_store_resident(worker.village, worker.resident)
	local job_count = core.native_village_store_job_count(worker.village)
	local alarm = core.native_village_store_field(worker.village, "alarm")
	if worker.travel or not resident or not job_count or
			resident.role ~= "guard" or alarm or job_count > 0 then
		if state and state.target and not worker.travel then
			core.set_native_mob_task_target(object, nil)
		end
		patrols[object] = nil
		return false
	end
	if (worker.pause_until or 0) > now() then return false end
	if state then
		if not state.target and state.not_before > now() then return false end
		if state.target then
			local status = core.get_native_mob_task_status(object)
			if status == "moving" and now() - state.started <= PATROL_TIMEOUT then return true end
			if status == "arrived" then
				core.set_native_mob_task_target(object, nil)
				state.target, state.not_before = nil, now() + PATROL_PAUSE
			else
				core.set_native_mob_task_target(object, nil)
				patrols[object] = nil
			end
			return false
		end
	end
	local position = object:get_pos()
	local points = points_for(village)
	if not position or #points == 0 then return false end
	state = state or {cursor=0,not_before=0}
	patrols[object] = state
	local batch_paths = type(core.native_mob_has_ground_paths) == "function"
	if batch_paths then
		local candidates = {}
		for _ = 1, #points do
			state.cursor = state.cursor % #points + 1
			local point = points[state.cursor]
			if api.near(point, village.meeting, PATROL_LEASH) and
					not api.near(point, position, 2) then
				local standing = api.find_standing(point, village.setup_actor or "")
				if standing and api.inside_village(village, standing) and
						api.near(standing, village.meeting, PATROL_LEASH) then
					candidates[#candidates + 1] = {standing=standing, cursor=state.cursor}
				end
			end
		end
		local scan_cursor = state.cursor
		if #candidates == 0 then return false end
		local targets = {}
		for i, candidate in ipairs(candidates) do targets[i] = candidate.standing end
		local ok, routes = pcall(core.native_mob_has_ground_paths, position, targets, 1, 2)
		local routes_valid = ok and type(routes) == "table" and #routes == #candidates
		if routes_valid then
			for i = 1, #routes do
				if type(routes[i]) ~= "boolean" then
					routes_valid = false
					break
				end
			end
		end
		if not routes_valid then
			routes = {}
			for i, candidate in ipairs(candidates) do
				routes[i] = type(core.native_mob_has_ground_path) == "function" and
					core.native_mob_has_ground_path(
							position, candidate.standing, 1, 2) == true or false
			end
		end
		for i, candidate in ipairs(candidates) do
			if routes[i] and core.set_native_mob_task_target(object, candidate.standing, 1) then
				state.cursor = candidate.cursor
				state.target = candidate.standing
				state.started = now()
				return true
			end
		end
		state.cursor = scan_cursor
		return false
	end
	for _ = 1, #points do
		state.cursor = state.cursor % #points + 1
		local point = points[state.cursor]
		if api.near(point, village.meeting, PATROL_LEASH) and not api.near(point, position, 2) then
			local standing = api.find_standing(point, village.setup_actor or "")
			if standing and api.inside_village(village, standing) and
					api.near(standing, village.meeting, PATROL_LEASH) and
					core.native_mob_has_ground_path(position, standing, 1, 2) and
					core.set_native_mob_task_target(object, standing, 1) then
				state.target = standing
				state.started = now()
				return true
			end
		end
	end
	return false
end
