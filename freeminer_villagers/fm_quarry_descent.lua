-- Cut stairs into natural terrain so a new mine needs no stock of stair blocks.
local api = freeminer_villagers
local AREA = "quarry_descent"
api.quarry_descent_area_id = AREA
local directions = {{1,0}, {0,1}, {-1,0}, {0,-1}}
local soil = {
	["default:dirt"] = true,
	["default:dirt_with_grass"] = true,
	["default:dirt_with_dry_grass"] = true,
	["default:dirt_with_snow"] = true,
	["default:snow"] = true,
}

local function offset(pos, x, y, z)
	return {x=pos.x+x, y=pos.y+y, z=pos.z+z}
end

local function tread_at(plan, step)
	return offset(plan.entry, step*plan.dx, -step, step*plan.dz)
end

local function safe_node(pos)
	local node = api.is_safe_node_position(pos) and core.get_node_or_nil(pos)
	local def = node and core.registered_nodes[node.name]
	if def and node.name ~= "ignore" and (def.damage_per_second or 0) <= 0 and
			(def.liquidtype or "none") == "none" then return node.name end
end

local function falling(name)
	return type(name) == "string" and core.registered_nodes[name] ~= nil and
		core.get_item_group(name, "falling_node") > 0
end

local function solid(name)
	local def = type(name) == "string" and core.registered_nodes[name]
	return def and def.walkable and not falling(name) or false
end

local function natural(name)
	local def = type(name) == "string" and core.registered_nodes[name]
	return def and (soil[name] or name == "default:stone" or
		(api.gallery_ore_drops or {})[name] or
		(falling(name) and def.on_dig == core.node_dig)) or false
end

local function allowed(village, pos, actor)
	if not api.inside_village(village, pos) or core.is_protected(pos, actor) or
			core.is_protected(pos, "") then return false end
	for _, area in ipairs(village.resource_areas or {}) do
		if area.id ~= AREA and api.in_approved_area(village, pos, area.id) then return false end
	end
	return true
end

local function landing(pos)
	return safe_node(pos) == "air" and safe_node(offset(pos,0,1,0)) == "air" and
		solid(safe_node(offset(pos,0,-1,0)))
end

local function route_exists(from, to)
	return api.near(from, to, 0.01) or api.find_reachable_candidate(from, {to}, 1, 1)
end

-- Lower pickup positions are safe only when they lie beside the approved
-- stair route and the native pathfinder can walk the approach both ways.
function api.quarry_descent_pickup_standing_valid(village, standing)
	local plan = village and village.quarry_descent
	if type(plan) ~= "table" or not api._position(standing) or
			not api.in_approved_area(village, standing, AREA) or not landing(standing) then
		return false
	end
	local beside_stair = false
	for step = 0, plan.steps or 0 do
		if api.near(standing, tread_at(plan, step), 2.1) then
			beside_stair = true
			break
		end
	end
	return beside_stair and route_exists(plan.entry, standing) and
		route_exists(standing, plan.entry)
end

-- The extra headroom above the next tread lets a worker jump back uphill.
-- Inspect the column from the top so sand never has to be dug from underneath.
local function next_cut(village, plan, step)
	local feet = tread_at(plan, step)
	local floor = offset(feet,0,-1,0)
	local roof = offset(feet,0,3,0)
	local roof_name = safe_node(roof)
	if not solid(safe_node(floor)) or not allowed(village, floor, plan.actor) or
			not roof_name or falling(roof_name) then return false end
	local first, first_name, cobble
	for y = 2, 0, -1 do
		local pos = offset(feet,0,y,0)
		local name = safe_node(pos)
		if not name or not allowed(village, pos, plan.actor) then return false end
		if name ~= "air" then
			if not natural(name) then return false end
			for _, side in ipairs(directions) do
				if not safe_node(offset(pos,side[1],0,side[2])) then return false end
			end
			if not first then first, first_name = pos, name end
			cobble = cobble or name == "default:stone"
		end
	end
	return true, first, first_name, cobble
end

local function current_work(village, plan)
	if not landing(plan.entry) or not allowed(village, plan.entry, plan.actor) or
			not allowed(village, offset(plan.entry,0,-1,0), plan.actor) then return false end
	for step = 1, plan.steps do
		local valid, work, name = next_cut(village, plan, step)
		if not valid then return false end
		local stand = tread_at(plan, step-1)
		if work then
			if not landing(stand) or not route_exists(plan.entry, stand) or
					not route_exists(stand, plan.entry) then return false end
			return true, work, stand, name
		end
	end
	return true
end

function api.validate_quarry_descent_cut(village_id, job)
	local village = api._load(village_id)
	local plan = village and village.quarry_descent
	if not plan or job.area_id ~= AREA or job.actor ~= plan.actor then return false end
	local valid, work, stand, name = current_work(village, plan)
	return valid and work and api.near(work, job.work_pos, 0.01) and
		api.near(stand, job.target, 0.01) and name == job.expected.name
end

local function survey(village, origin, actor, cursor)
	local direction = directions[cursor % #directions + 1]
	local side = directions[math.floor(cursor / 4) % #directions + 1]
	local radius = 8 + math.floor(cursor / 16) % 17
	local across = math.floor(cursor / 272) % 7 - 3
	local center = offset(origin, side[1]*radius-side[2]*across, 0,
		side[2]*radius+side[1]*across)
	for dy = 1, -3, -1 do
		local entry = offset(center,0,dy,0)
		if landing(entry) and allowed(village, entry, actor) then
			local plan = {entry=entry, dx=direction[1], dz=direction[2], actor=actor}
			local has_cut = false
			for step = 1, 8 do
				local valid, work, _, stone = next_cut(village, plan, step)
				if not valid then break end
				has_cut = has_cut or work ~= nil
				if stone and has_cut then plan.steps = step end
			end
			if plan.steps then
				local valid, work, stand = current_work(village, plan)
				if valid and work and not api.is_gather_site_avoided(village.id, work) and
						api.line_to_node_clear(stand, work) and
						route_exists(origin, entry) and route_exists(entry, origin) then
					return plan
				end
			end
		end
	end
end

local scans = {}
local last_plan_diagnostic = {}
local function plan_diagnostic(village, reason)
	local now = core.get_us_time() / 1000000
	if now < (last_plan_diagnostic[village.id] or 0) then return end
	last_plan_diagnostic[village.id] = now + 30
	local plan = village.quarry_descent
	core.log("action", "[fm_villagers] event=quarry_descent_wait village=" ..
		tostring(village.id) .. " reason=" .. tostring(reason) ..
		" plan=" .. tostring(plan and core.pos_to_string(plan.entry)) ..
		" steps=" .. tostring(plan and plan.steps))
end

local function start(village)
	local actor = village.setup_actor or ""
	local origin = api.find_standing(village.meeting, actor, 2)
	if not origin then plan_diagnostic(village, "no reachable meeting stance"); return end
	local cursor = scans[village.id] or 0
	for _ = 1, 32 do
		local plan = survey(village, origin, actor, cursor)
		cursor = (cursor+1) % 1904
		scans[village.id] = cursor
		if plan then
			local areas = {}
			for _, area in ipairs(village.resource_areas or {}) do
				if area.id ~= AREA then areas[#areas+1] = area end
			end
			local entry, last = plan.entry, tread_at(plan, plan.steps)
			areas[#areas+1] = {id=AREA, kind="stone", actor=actor,
				min={x=math.min(entry.x,last.x), y=last.y-1, z=math.min(entry.z,last.z)},
				max={x=math.max(entry.x,last.x), y=entry.y+2, z=math.max(entry.z,last.z)}}
			if not api.set_resource_areas(village.id, areas) then return end
			local current = api._load(village.id)
			current.quarry_descent = plan
			if api._save(current) then
				core.log("action", "[fm_villagers] event=quarry_descent_start village=" ..
					village.id .. " entry=" .. core.pos_to_string(entry) .. " steps=" .. plan.steps)
				return current
			end
		return
		end
	plan_diagnostic(village, "bounded survey found no safe descent")
	end
end

function api.plan_quarry_descent(village)
	local plan = village.quarry_descent
	if plan then
		local valid, work = current_work(village, plan)
		-- A changed node can invalidate the next cut while leaving the route
		-- useful. Re-survey from the meeting point before discarding the descent;
		-- the bounded survey may find a neighboring safe entry.
		if not valid or not work or api.is_gather_site_avoided(village.id, work) then
			village.quarry_descent = nil
			if not api._save(village) then return end
			plan = nil
		end
	end
	if not plan then
		village = start(village)
		if not village then return end
		plan = village.quarry_descent
	end
	local valid, work, stand, name = current_work(village, plan)
	if not valid or not work then
		plan_diagnostic(village, "replanned descent has no safe next cut")
		village.quarry_descent = nil
		api._save(village)
		return
	end
	if not api.line_to_node_clear(stand, work) or api.is_gather_site_avoided(village.id, work) then
		plan_diagnostic(village, "current stair cut invalid or avoided")
		return
	end
	for _, job in ipairs(village.jobs) do
		if job.area_id == AREA and job.kind == "gather" and
				api._position(job.work_pos) and api.near(job.work_pos, work, 0.01) then
			return job.id
		end
	end
	local drop = name == "default:stone" and "default:cobble" or
		(api.gallery_ore_drops or {})[name] or name
	local job, err = api.queue_gather(village.id, AREA, work, stand, name, true, drop,
		{adapter="quarry_descent", role="miner", priority=90})
	if not job then plan_diagnostic(village, "cut queue failed: " .. tostring(err)) end
	return job
end
