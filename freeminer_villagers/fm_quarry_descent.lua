-- Cut stairs into natural terrain so a new mine needs no stock of stair blocks.
local api = freeminer_villagers
local function village_view(id, fields)
	if type(core) == "table" and
			type(core.native_village_store_fields) == "function" then
		local view = core.native_village_store_fields(id, fields)
		if view then return view end
	end
	return api._load(id)
end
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

local function quarry_drop(name)
	if name == "default:stone" then return "default:cobble" end
	return (api.gallery_ore_drops or {})[name] or name
end
api._quarry_descent_drop_name = quarry_drop

local function allowed(village, pos, actor)
	if not api.inside_village(village, pos) or core.is_protected(pos, actor) or
			core.is_protected(pos, "") then return false end
	for _, area in ipairs(village.resource_areas or {}) do
		if area.id ~= AREA and api.in_approved_area(village, pos, area.id) then return false end
	end
	return true
end

local function escape_allowed(village, pos, actor)
	if not allowed(village, pos, actor) then return false end
	for _, project in pairs(village.projects or {}) do
		if project.origin then
			local bounds = api.get_template_bounds and api.get_template_bounds(
				project.template, project.rotation or 0, project.template_definition)
			-- A missing template cannot safely prove that a nearby cut avoids it.
			if not bounds then return false end
			if pos.x >= project.origin.x + bounds.min_x - 1 and
					pos.x <= project.origin.x + bounds.max_x + 1 and
					pos.y >= project.origin.y + bounds.min_y - 1 and
					pos.y <= project.origin.y + bounds.max_y + 1 and
					pos.z >= project.origin.z + bounds.min_z - 1 and
					pos.z <= project.origin.z + bounds.max_z + 1 then return false end
		end
	end
	return true
end

-- Resource areas reserve nodes against digging, but a stair entrance and its
-- landings are only traversed. A later farm or woodlot reservation must not
-- invalidate an already cut, safe return route through that area.
local function allowed_route(village, pos, actor)
	return api.inside_village(village, pos) and not core.is_protected(pos, actor) and
		not core.is_protected(pos, "")
end

local function landing(pos)
	return safe_node(pos) == "air" and safe_node(offset(pos,0,1,0)) == "air" and
		solid(safe_node(offset(pos,0,-1,0)))
end

local function route_exists(from, to)
	return api.near(from, to, 0.01) or api.find_reachable_candidate(from, {to}, 1, 1)
end

local function side_landing(village, plan, feet, work)
	local side_x, side_z = -plan.dz, plan.dx
	-- Keep the approach behind the new cut. The forward side invites the
	-- path follower to shortcut through the one-node descent and fall into it.
	for _, sign in ipairs({-1, 1}) do
		local standing = offset(feet, side_x*sign, 1, side_z*sign)
		local area = api.area_for(village, AREA)
		local approved = area and api.in_approved_area(village, standing, AREA) or
			(not area and api.inside_village(village, standing))
		if approved and landing(standing) and
			route_exists(plan.entry, standing) and route_exists(standing, plan.entry) and
			not core.is_protected(standing, plan.actor) and
			not core.is_protected(standing, "") then
			return standing, true
		end
	end
end

local function side_landing_clearance(village, plan, feet, approach)
	local side_x, side_z = -plan.dz, plan.dx
	for _, sign in ipairs({-1, 1}) do
		local standing = offset(feet, side_x*sign, 1, side_z*sign)
		local area = api.area_for(village, AREA)
		local approved = area and api.in_approved_area(village, standing, AREA) or
			(not area and api.inside_village(village, standing))
		local floor = safe_node(offset(standing,0,-1,0))
		local node = safe_node(standing)
		local head = safe_node(offset(standing,0,1,0))
		local clear_pos, clear_name
		if head and head ~= "air" and natural(head) then
			clear_pos, clear_name = offset(standing,0,1,0), head
		elseif node and node ~= "air" and natural(node) then
			clear_pos, clear_name = standing, node
		end
		if approved and clear_pos and
			(not api.is_gather_site_avoided or
				not api.is_gather_site_avoided(village.id, clear_pos)) and
			solid(floor) and landing(approach) and
			route_exists(plan.entry, approach) and route_exists(approach, plan.entry) and
			not core.is_protected(clear_pos, plan.actor) and
			not core.is_protected(clear_pos, "") and
			api.near(approach, standing,
				api.QUARRY_DESCENT_CLEARANCE_REACH or 2.5) then
			return clear_pos, approach, clear_name
		end
	end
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
	local floor_node = api.is_safe_node_position(floor) and core.get_node_or_nil(floor)
	local floor_name = floor_node and floor_node.name or "unloaded"
	local safe_floor = safe_node(floor)
	if not solid(safe_floor) then
		return false, nil, nil, nil, "unsupported floor raw=" .. tostring(floor_name) ..
			" walkable=" .. tostring(floor_node and core.registered_nodes[floor_name] and
				core.registered_nodes[floor_name].walkable) ..
			" falling=" .. tostring(floor_node and falling(floor_name)) ..
			" at " .. core.pos_to_string(floor)
	end
	if not allowed(village, floor, plan.actor) then return false, nil, nil, nil, "floor outside approved area" end
	if not roof_name then return false, nil, nil, nil, "unknown roof" end
	if falling(roof_name) then return false, nil, nil, nil, "falling roof" end
	local first, first_name, cobble
	for y = 2, 0, -1 do
		local pos = offset(feet,0,y,0)
		local name = safe_node(pos)
		if not name then return false, nil, nil, nil, "unknown cut node" end
		if not allowed(village, pos, plan.actor) then return false, nil, nil, nil, "cut outside approved area" end
		if name ~= "air" then
			if not natural(name) then return false, nil, nil, nil, "unsupported cut node " .. name end
			for _, side in ipairs(directions) do
				if not safe_node(offset(pos,side[1],0,side[2])) then
					return false, nil, nil, nil, "unknown adjacent node"
				end
			end
			if not first then first, first_name = pos, name end
			cobble = cobble or name == "default:stone"
		end
	end
	return true, first, first_name, cobble
end

local function current_work(village, plan)
	if not landing(plan.entry) then return false, nil, nil, nil, false, nil, "entry is not a landing" end
	if not allowed_route(village, plan.entry, plan.actor) then
		return false, nil, nil, nil, false, nil, "entry outside approved terrain"
	end
	if not allowed_route(village, offset(plan.entry,0,-1,0), plan.actor) then
		return false, nil, nil, nil, false, nil, "entry floor outside approved terrain"
	end
	for step = 1, plan.steps do
		local valid, work, name, _, reason = next_cut(village, plan, step)
		if not valid then return false, nil, nil, nil, false, step, reason end
		local stand = tread_at(plan, step-1)
		if work then
			local lateral, corner_cut = side_landing(village, plan,
				tread_at(plan, step), work)
			local previous_lateral = not lateral and side_landing(village, plan,
				tread_at(plan, step-1), work)
			stand = lateral or previous_lateral or stand
			if not landing(stand) then return false, nil, nil, nil, false, step, "no clear landing" end
			if not route_exists(plan.entry, stand) or not route_exists(stand, plan.entry) then
				return false, nil, nil, nil, false, step, "landing route blocked"
			end
			return true, work, stand, name, corner_cut == true, step, nil, not lateral
		end
	end
	return true
end

function api.quarry_descent_safe_tread(village, position)
	local plan = village and village.quarry_descent
	if type(plan) ~= "table" or not api._position(position) then return false end
	local valid = current_work(village, plan)
	if not valid then return false end
	for step = 0, plan.steps do
		local tread = tread_at(plan, step)
		if api.near(position, tread, 2.0) and landing(tread) and
			allowed(village, tread, plan.actor) and
			route_exists(tread, plan.entry) and route_exists(plan.entry, tread) then
			return true
		end
	end
	return false
end

-- When the normal return route is blocked, clear natural debris from the
-- saved staircase one tread at a time. This keeps the resident underground
-- with its cargo and lets the ordinary player-like dig path restore the exit.
function api.plan_quarry_escape_clearance(village_id, resident_id, object, hole)
	local village = village_view(village_id, {
		"boundary", "id", "jobs", "meeting", "projects", "quarry_descent",
		"resource_areas", "sector_approach_bounds", "sectors", "setup_actor",
		"stockpile"})
	local plan = village and village.quarry_descent
	local origin = object and object.get_pos and object:get_pos()
	if not village or not plan or not origin then return nil end
	local nearest, distance
	for step = 0, plan.steps or 0 do
		local tread = tread_at(plan, step)
		local dx, dy, dz = origin.x-tread.x, origin.y-tread.y, origin.z-tread.z
		local candidate = dx*dx + dy*dy + dz*dz
		if candidate <= 9 and (not distance or candidate < distance) then
			nearest, distance = step, candidate
		end
	end
	if not nearest then
		-- A shallow pit can trap a worker outside the saved mine route. Clear
		-- the first safe side wall so it can climb out using the normal jump.
		local trapped = api._position(hole) and hole or {
			x=math.floor(origin.x+0.5), y=math.floor(origin.y+0.5),
			z=math.floor(origin.z+0.5)}
		local area = api.area_for(village, AREA)
		for _, direction in ipairs(directions) do
			local side = offset(trapped,direction[1],0,direction[2])
			local stand = landing(trapped) and trapped or nil
			local work, name
			for _, candidate in ipairs({offset(side,0,1,0), side,
					offset(side,0,2,0)}) do
				local node_name = safe_node(candidate)
				if node_name and node_name ~= "air" and natural(node_name) then
					work, name = candidate, node_name
					break
				end
			end
			local approved = area and api.in_approved_area(village, side, AREA) or
				(not area and api.inside_village(village, side))
			if stand and work and approved and escape_allowed(village,work,plan.actor) and
					not core.is_protected(work,plan.actor) and
					not core.is_protected(work,"") and
					api.near(stand,work,api.QUARRY_DESCENT_CLEARANCE_REACH or 2.5) then
				local id = api.queue_gather(village_id,AREA,work,stand,name,true,
					quarry_drop(name),{adapter="quarry_escape",role="miner",
						priority=100,fields={hole=trapped}})
				if id then
					if core.native_village_store_set_job_fields(village_id, id,
							{resident=resident_id}) then return id end
					return nil
				end
				return nil
			end
		end
		return nil
	end
	for step = nearest-1, 0, -1 do
		local feet = tread_at(plan, step)
		local approach = tread_at(plan, step+1)
		local standing = landing(approach) and approach or
			side_landing(village, plan, approach, feet)
		if standing and api.near(origin, standing, 2.6) and landing(standing) then
			local work, name
			local feet_name = safe_node(feet)
			local head = offset(feet, 0, 1, 0)
			local head_name = safe_node(head)
			if feet_name and feet_name ~= "air" and natural(feet_name) then
				work, name = feet, feet_name
			elseif head_name and head_name ~= "air" and natural(head_name) then
				work, name = head, head_name
			end
			if work and escape_allowed(village, work, plan.actor) and
					not core.is_protected(work, plan.actor) and
					not core.is_protected(work, "") and
					api.line_to_node_clear(standing, work) then
				for _, job in ipairs(village.jobs or {}) do
					if job.kind == "gather" and job.managed_adapter == "quarry_escape" and
							api.near(job.work_pos, work, 0.01) then
						if not job.resident or job.resident == resident_id then
							if not job.resident then
								if core.native_village_store_set_job_fields(village_id,
										job.id, {resident=resident_id}) then
									return job.id
								end
								return nil
							end
							return job.id
						end
					end
				end
				local id = api.queue_gather(village_id, AREA, work, standing,
					name, true, quarry_drop(name), {adapter="quarry_escape",
						role="miner",priority=100,fields={hole=standing}})
				if id then
					if core.native_village_store_set_job_fields(village_id, id,
							{resident=resident_id}) then
						core.log("action", "[fm_villagers] event=quarry_escape_clearance village=" ..
							tostring(village_id) .. " resident=" .. tostring(resident_id) ..
							" step=" .. tostring(step) .. " pos=" .. core.pos_to_string(work))
						return id
					end
					return nil
				end
			end
		end
	end
	return nil
end

function api.validate_quarry_descent_cut(village_id, job)
	local village = village_view(village_id, {
		"boundary", "meeting", "projects", "quarry_descent", "resource_areas",
		"sector_approach_bounds", "sectors", "setup_actor", "stockpile"})
	local plan = village and village.quarry_descent
	if not plan or not job or not job.expected or job.area_id ~= AREA or
			job.actor ~= plan.actor then return false end
	if not api._position(job.work_pos) or not api._position(job.target) then return false end
	for index = 1, plan.steps or 0 do
		local tread = tread_at(plan, index)
		if job.work_pos.x == tread.x and job.work_pos.z == tread.z and
				job.work_pos.y >= tread.y and job.work_pos.y <= tread.y + 2 then
			local name = safe_node(job.work_pos)
			local previous_tread = tread_at(plan, index - 1)
			local previous_lateral = side_landing(village, plan, previous_tread,
				job.work_pos)
			local current_lateral = side_landing(village, plan, tread,
				job.work_pos)
			local target_is_lateral =
				(previous_lateral and api.near(job.target, previous_lateral, 0.01)) or
				(current_lateral and api.near(job.target, current_lateral, 0.01))
			local target_is_landing = landing(job.target) and
				allowed_route(village, job.target, job.actor) and
				(api.near(job.target, previous_tread, 0.01) or
					(previous_lateral and api.near(job.target, previous_lateral, 0.01)) or
					(api.near(job.target, offset(tread, -plan.dz, 1, plan.dx), 0.01) or
					 api.near(job.target, offset(tread, plan.dz, 1, -plan.dx), 0.01)))
			if name == job.expected.name and natural(name) and target_is_landing and
					allowed(village, job.work_pos, job.actor) and
					not core.is_protected(job.work_pos, job.actor) and
					not core.is_protected(job.work_pos, "") then
				return api.line_to_node_clear(job.target, job.work_pos) or
					api.near(job.target, previous_tread, 0.01) or target_is_lateral == true
			end
		end
	end
	return false
end

-- Keep mine travel on verified stair treads in both directions. The ground
-- path query can report a direct route through several one-node drops that the
-- physical NPC cannot reliably climb or descend in one movement task.
function api.quarry_descent_travel_waypoints(village_id, origin, destination)
	if type(origin) ~= "table" or type(destination) ~= "table" then
		return nil, "invalid endpoints"
	end
	local village = village_view(village_id, {"quarry_descent"})
	local plan = village and village.quarry_descent
	if not plan then return nil, "quarry plan unavailable" end
	if not api._position(destination) then return nil, "invalid destination" end
	local origin_node = {x=math.floor(origin.x + 0.5), y=math.floor(origin.y + 0.5),
		z=math.floor(origin.z + 0.5)}
	local destination_node = {x=math.floor(destination.x + 0.5),
		y=math.floor(destination.y + 0.5), z=math.floor(destination.z + 0.5)}
	if not api._position(origin_node) or not api._position(destination_node) then
		return nil, "invalid route position"
	end
	local origin_inside = api.in_approved_area(village, origin_node, AREA) ~= nil
	local destination_inside = api.in_approved_area(village, destination_node, AREA) ~= nil
	if not origin_inside and not destination_inside then return nil end
	-- When a collision correction leaves the worker already beside the job's
	-- safe standing position, no stair traversal is needed. Let the caller set
	-- this short final movement instead of rejecting an empty waypoint route.
	if api.near(origin, destination, 0.65) then
		return {api._copy(destination)}
	end
	local function safe_tread(step, near_position)
		local tread = tread_at(plan, step)
		local safe_tread = landing(tread) and allowed_route(village, tread, plan.actor) and
			route_exists(plan.entry, tread) and route_exists(tread, plan.entry)
		local lateral = side_landing(village, plan, tread)
		if safe_tread and lateral and near_position then
			local function distance_squared(position)
				local dx, dy, dz = position.x-near_position.x,
					position.y-near_position.y, position.z-near_position.z
				return dx*dx + dy*dy + dz*dz
			end
			if distance_squared(lateral) < distance_squared(tread) then return lateral end
		end
		if safe_tread then return tread end
		return lateral
	end
	local function near_safe_tread(position, stand)
		return api.near(position, stand, 1.6)
	end
	local function nearest_step(position, from_origin)
		local best_step, best_distance
		for step = 0, plan.steps or 0 do
			local stand = safe_tread(step, position)
			-- A worker at a verified landing may be offset from its center by
			-- collision correction. The native path query can reject that short
			-- recovery, so don't require a path back to a nearby safe tread.
			if stand and (near_safe_tread(position, stand) or route_exists(position, stand)) then
				local dx, dy, dz = position.x-stand.x, position.y-stand.y,
					position.z-stand.z
				local distance = dx*dx + dy*dy + dz*dz
				if not best_distance or distance < best_distance or
						(distance == best_distance and from_origin and step < best_step) then
					best_step, best_distance = step, distance
				end
			end
		end
		return best_step
	end
	local start_step = 0
	if origin_inside then
		start_step = nearest_step(origin, true)
	end
	local end_step = 0
	if destination_inside then
		end_step = nearest_step(destination, false)
	end
	if start_step == nil or end_step == nil then
		return nil, start_step == nil and "no reachable origin tread" or
			"no reachable destination tread"
	end
	local result, previous = {}, origin
	local start_stand = origin_inside and safe_tread(start_step, origin)
	if origin_inside and not start_stand then return nil, "origin tread is unsafe" end
	if not origin_inside then
		local entry = safe_tread(0)
		if not entry then return nil, "quarry entry is unsafe" end
		if not route_exists(previous, entry) then return nil, "quarry entry is unreachable" end
		if not api.near(previous, entry, 0.65) then result[#result + 1] = api._copy(entry) end
		previous = entry
	elseif not near_safe_tread(previous, start_stand) then
		if not route_exists(previous, start_stand) then
			return nil, "origin tread is unreachable"
		end
		result[#result + 1] = api._copy(start_stand)
		previous = start_stand
	else
		previous = start_stand
	end
	local step = start_step
	local direction = end_step < start_step and -1 or 1
	while step ~= end_step do
		step = step + direction
		local stand = safe_tread(step)
		if not stand then return nil, "stair tread is unsafe at step " .. step end
		local dx, dy, dz = previous.x-stand.x, previous.y-stand.y,
			previous.z-stand.z
		local adjacent_verified_treads = math.abs(dx) <= 1 and
			math.abs(dy) <= 1 and math.abs(dz) <= 1 and
			(dx*dx + dy*dy + dz*dz <= 2) and landing(previous) and landing(stand)
		if not adjacent_verified_treads and not route_exists(previous, stand) then
			return nil, "stair tread is unreachable at step " .. step
		end
		if not api.near(previous, stand, 0.65) then
			result[#result + 1] = api._copy(stand)
		end
		previous = stand
	end
	if not route_exists(previous, destination) then
		return nil, "quarry destination is unreachable"
	end
	if not api.near(previous, destination, 0.65) then
		result[#result + 1] = api._copy(destination)
	end
	if #result > 0 then return result end
	-- The worker can already be within interaction reach of the quarry target.
	-- Return a final short leg so start_travel doesn't mistake this for an
	-- unreachable route merely because the stair route needs no intermediate
	-- waypoint.
	if api.near(origin, destination, 0.65) then return {api._copy(destination)} end
	return nil
end

-- Quarrying, hauling and recovery are one job chain. Do not send a worker who
-- is below the household meal threshold on a separate stockpile errand while
-- they are underground; food consumption runs from the stockpile independently.
function api.resident_is_in_quarry(village_id, object)
	local village = api.get(village_id)
	local pos = object and object.get_pos and object:get_pos()
	if not village or not pos then return false end
	if type(core.native_mob_in_quarry) == "function" then
		local ok, result = pcall(core.native_mob_in_quarry, village, pos, AREA)
		if ok and type(result) == "boolean" then return result end
	end
	local plan = village.quarry_descent
	if plan then
		for step=0,plan.steps or 0 do
			if api.near(pos,tread_at(plan,step),2.5) then return true end
		end
	end
	return api.in_approved_area(village, {x=math.floor(pos.x+0.5),
		y=math.floor(pos.y+0.5),z=math.floor(pos.z+0.5)}, AREA) ~= nil
end

local function save_quarry_cargo_state(village, resident, value)
	local previous = resident.quarry_cargo
	resident.quarry_cargo = value
	if api._save(village) then return true end
	resident.quarry_cargo = previous
	if core.log then
		core.log("warning", "[fm_villagers] event=quarry_cargo_save_failed village=" ..
			tostring(village.id) .. " resident=" .. tostring(resident.id))
	end
	return false
end

function api.quarry_cargo_return_needed(village_id,resident_id,object)
	local village=api.get(village_id)
	local resident=village and village.residents and village.residents[resident_id]
	if not resident then return false end
	local summary=api.resident_inventory_summary and
		api.resident_inventory_summary(resident)
	local inventory_count=summary and summary.deliverable_count or
		api.resident_inventory_deliverable_count and
		api.resident_inventory_deliverable_count(resident) or 0
	local has_cargo=inventory_count>0 or (resident.carried or "")~=""
	local in_quarry=not resident.quarry_cargo and has_cargo and
		api.resident_is_in_quarry(village_id,object) or false
	if summary and type(core.native_mob_quarry_cargo_decision)=="function" then
		local ok, decision=pcall(core.native_mob_quarry_cargo_decision,
			resident,summary,in_quarry)
		if ok and type(decision)=="table" and
				type(decision.action)=="string" and
				type(decision.return_needed)=="boolean" then
			if decision.action=="set" then
				if not save_quarry_cargo_state(village,resident,true) then decision=nil end
			elseif decision.action=="clear" then
				if not save_quarry_cargo_state(village,resident,nil) then decision=nil end
			elseif decision.action~="none" then
				decision=nil
			end
			if decision then return decision.return_needed end
		end
	end
	if resident.quarry_cargo then
		if has_cargo then
			-- A mined block is temporary cargo, not a reason to interrupt the
			-- cut. Carry the batch until all eight inventory slots are occupied.
			return api.resident_inventory_quarry_batch_full and
				api.resident_inventory_quarry_batch_full(resident,summary) or false
		end
		if not save_quarry_cargo_state(village,resident,nil) then return false end
		return false
	end
	if has_cargo and in_quarry then
		if not save_quarry_cargo_state(village,resident,true) then return false end
		return api.resident_inventory_quarry_batch_full and
			api.resident_inventory_quarry_batch_full(resident,summary) or false
	end
	return false
end

api.quarry_descent_return_waypoints = api.quarry_descent_travel_waypoints

local function active_descent_cut(village, plan)
	local active = {}
	for _, worker in ipairs(api._active_workers or {}) do
		if worker.village == village.id and worker.travel and worker.travel.job then
			active[worker.travel.job.id] = true
		end
	end
	for _, job in ipairs(village.jobs or {}) do
		if active[job.id] and job.kind == "gather" and
				job.managed_adapter == "quarry_descent" and
				api.validate_quarry_descent_cut(village.id, job) then
			return job.id
		end
	end
end

local function active_descent_resident(village)
	for _, worker in ipairs(api._active_workers or {}) do
		if worker.village == village.id and worker.object and
				api.resident_is_in_quarry(village.id, worker.object) then
			return worker.resident
		end
	end
end

function api.validate_quarry_descent_clearance(village_id, job)
	local village = village_view(village_id, {
		"boundary", "meeting", "projects", "quarry_descent", "resource_areas",
		"sector_approach_bounds", "sectors", "setup_actor", "stockpile"})
	local plan = village and village.quarry_descent
	if not plan or job.area_id ~= AREA or job.actor ~= plan.actor or
		job.managed_adapter ~= "quarry_descent_clearance" then return false end
	local valid, work, stand, _, _, step = current_work(village, plan)
	if not valid or not work or not stand or not step then return false end
	local feet = tread_at(plan, step)
	local clear_pos, approach, name = side_landing_clearance(village, plan, feet, stand)
	return clear_pos and api.near(clear_pos, job.work_pos, 0.01) and
		api.near(approach, job.target, 0.01) and name == job.expected.name or false
end

function api.validate_quarry_escape(village_id, job)
	local village = village_view(village_id, {
		"boundary", "meeting", "projects", "quarry_descent", "resource_areas",
		"sector_approach_bounds", "sectors", "setup_actor", "stockpile"})
	local plan = village and village.quarry_descent
	local hole = job and job.quarry_escape_hole
	if not village or not plan or not job or job.area_id ~= AREA or
			job.actor ~= plan.actor or job.managed_adapter ~= "quarry_escape" or
			not api._position(hole) or not api.inside_village(village, hole) then
		return false
	end
	local dx, dz = job.work_pos.x-hole.x, job.work_pos.z-hole.z
	if math.abs(dx)+math.abs(dz) ~= 1 or
			(job.work_pos.y ~= hole.y and job.work_pos.y ~= hole.y+1 and
				job.work_pos.y ~= hole.y+2) or
			not api.near(job.target, hole, 0.01) or
			not escape_allowed(village, job.work_pos, job.actor) then return false end
	local node = safe_node(job.work_pos)
	return node == job.expected.name and natural(node)
end

local function survey(village, origin, actor, cursor, stats)
	local direction = directions[cursor % #directions + 1]
	local side = directions[math.floor(cursor / 4) % #directions + 1]
	-- Start close to the already surveyed quarry. On fresh terrain the first
	-- diggable stone is usually under the village's surface soil, so a staircase
	-- searched only from radius eight can miss the only reachable entrance for
	-- many planner cycles while overburden work keeps changing the surface.
	local radius = 3 + math.floor(cursor / 16) % 22
	local across = math.floor(cursor / 272) % 7 - 3
	local center = offset(origin, side[1]*radius-side[2]*across, 0,
		side[2]*radius+side[1]*across)
	for dy = 1, -3, -1 do
		local entry = offset(center,0,dy,0)
		if landing(entry) and allowed_route(village, entry, actor) then
			stats.entries = stats.entries + 1
			local plan = {entry=entry, dx=direction[1], dz=direction[2], actor=actor}
			local has_cut = false
			for step = 1, 8 do
				local valid, work, _, stone = next_cut(village, plan, step)
				if not valid then stats.invalid_steps = stats.invalid_steps + 1; break end
				has_cut = has_cut or work ~= nil
				if stone and has_cut then
					-- Reach the first stone seam quickly, then carry this same safe
					-- stair a few blocks into the stone. Ending at the first seam made
					-- every cobble require a new surface approach and another descent.
					plan.steps = step
					stats.stone_reached = stats.stone_reached + 1
					for deeper = step + 1, math.min(step + 3, 8) do
						local extension_valid = next_cut(village, plan, deeper)
						if not extension_valid then break end
						plan.steps = deeper
					end
					break
				end
			end
			if plan.steps then
			local valid, work, stand, _, corner_cut, _, current_reason = current_work(village, plan)
				local avoided = work and api.is_gather_site_avoided(village.id, work)
				local clear = valid and work and stand and
					(api.line_to_node_clear(stand, work) or corner_cut)
				local outward = valid and work and clear and route_exists(origin, entry)
				local returning = outward and route_exists(entry, origin)
				if valid and work and not avoided and clear and outward and returning then
					return plan
				end
				stats.unreachable = stats.unreachable + 1
				if not valid then
					stats.cut_invalid = stats.cut_invalid + 1
					stats.last_reason = current_reason or "current work rejected without reason"
				elseif not work then stats.no_cut = stats.no_cut + 1
				elseif avoided then stats.avoided = stats.avoided + 1
				elseif not clear then stats.blocked_face = stats.blocked_face + 1
				elseif not outward then stats.no_outbound_route = stats.no_outbound_route + 1
				elseif not returning then stats.no_return_route = stats.no_return_route + 1 end
			end
		else
			stats.rejected_entries = stats.rejected_entries + 1
		end
	end
end

local scans = {}
local last_plan_diagnostic = {}
local last_unknown_emerge = {}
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

local function request_unknown_cut_emerge(village, plan, step)
	if type(core.emerge_area) ~= "function" then return false end
	local now = core.get_us_time() / 1000000
	if now < (last_unknown_emerge[village.id] or 0) then return true end
	local feet = tread_at(plan, step or 1)
	local minp = offset(feet, -1, -1, -1)
	local maxp = offset(feet, 1, 3, 1)
	local ok = pcall(core.emerge_area, minp, maxp)
	if not ok then return false end
	last_unknown_emerge[village.id] = now + 10
	core.log("action", "[fm_villagers] event=quarry_descent_emerge_requested village=" ..
		tostring(village.id) .. " step=" .. tostring(step) .. " bounds=" ..
		core.pos_to_string(minp) .. ".." .. core.pos_to_string(maxp))
	return true
end

local function start(village)
	local actor = village.setup_actor or ""
	local origin = api.find_standing(village.meeting, actor, 2)
	if not origin then plan_diagnostic(village, "no reachable meeting stance"); return end
	local cursor = scans[village.id] or 0
	local stats = {entries=0, rejected_entries=0, invalid_steps=0,
		stone_reached=0, unreachable=0, cut_invalid=0, no_cut=0, avoided=0,
		blocked_face=0, no_outbound_route=0, no_return_route=0}
	for _ = 1, 32 do
		local plan = survey(village, origin, actor, cursor, stats)
		cursor = (cursor+1) % 1904
		scans[village.id] = cursor
		if plan then
			local areas = {}
			for _, area in ipairs(village.resource_areas or {}) do
				if area.id ~= AREA then areas[#areas+1] = area end
			end
			local entry, last = plan.entry, tread_at(plan, plan.steps)
			areas[#areas+1] = {id=AREA, kind="stone", actor=actor,
				min={x=math.min(entry.x,last.x)-2, y=last.y-1,
					z=math.min(entry.z,last.z)-2},
				max={x=math.max(entry.x,last.x)+2, y=entry.y+2,
					z=math.max(entry.z,last.z)+2}}
			if not api.set_resource_areas(village.id, areas) then return end
			if type(core.native_village_store_set_village_fields) ~= "function" or
					not core.native_village_store_set_village_fields(village.id,
						{quarry_descent=plan}) then return end
			village.quarry_descent = plan
			core.log("action", "[fm_villagers] event=quarry_descent_start village=" ..
				village.id .. " entry=" .. core.pos_to_string(entry) .. " steps=" .. plan.steps)
			return village
		end
	plan_diagnostic(village, string.format("bounded survey found no safe descent entries=%d rejected=%d invalid_steps=%d stone_steps=%d candidates=%d cut_invalid=%d no_cut=%d avoided=%d blocked_face=%d outbound=%d return=%d last=%s",
		stats.entries, stats.rejected_entries, stats.invalid_steps,
		stats.stone_reached, stats.unreachable, stats.cut_invalid, stats.no_cut,
		stats.avoided, stats.blocked_face, stats.no_outbound_route,
		stats.no_return_route, tostring(stats.last_reason)))
	end
end

function api.plan_quarry_descent(village)
	local plan = village.quarry_descent
	if plan then
		local valid, work, _, _, _, failed_step, reason = current_work(village, plan)
		-- A changed node can invalidate the next cut while leaving the route
		-- useful. Re-survey from the meeting point before discarding the descent;
		-- the bounded survey may find a neighboring safe entry.
		if not valid or not work or api.is_gather_site_avoided(village.id, work) then
			local active_job = active_descent_cut(village, plan)
			if active_job then
				plan_diagnostic(village, "keeping saved descent while active cut " .. active_job .. " completes")
				return active_job
			end
			local active_resident = active_descent_resident(village)
			if active_resident then
				plan_diagnostic(village, "keeping saved descent while resident " ..
					tostring(active_resident) .. " remains inside")
				return nil
			end
			if not valid then
				plan_diagnostic(village, "saved descent invalid at step " ..
					tostring(failed_step) .. ": " .. tostring(reason))
				if reason == "unknown adjacent node" and
						request_unknown_cut_emerge(village, plan, failed_step) then
					return
				end
			end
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
	local valid, work, stand, name, corner_cut, step, reason, needs_lateral =
		current_work(village, plan)
	if not valid or not work then
		plan_diagnostic(village, "replanned descent has no safe next cut: " .. tostring(reason))
		village.quarry_descent = nil
		api._save(village)
		return
	end
	local feet = tread_at(plan, step)
	local clear_pos, clear_stand, clear_name
	if (needs_lateral or not api.line_to_node_clear(stand, work)) and not corner_cut then
		clear_pos, clear_stand, clear_name =
			side_landing_clearance(village, plan, feet, stand)
	end
	if clear_pos then
		for _, job in ipairs(village.jobs) do
			if job.kind == "gather" and job.area_id == AREA and
				api.near(job.work_pos, clear_pos, 0.01) and
				job.managed_adapter == "quarry_descent_clearance" and
				not job.harvest_phase then
				return job.id
			end
		end
		local clearance, clearance_error = api.queue_gather(village.id, AREA, clear_pos, clear_stand,
			clear_name, true, quarry_drop(clear_name), {adapter="quarry_descent_clearance",
				role="miner",priority=91})
		if not clearance then
			plan_diagnostic(village, "side landing clearance could not be queued: " ..
				tostring(clearance_error))
		end
		return clearance
	end
	if needs_lateral then
		plan_diagnostic(village, "no safe lateral landing for next stair cut")
		return nil
	end
	if (not api.line_to_node_clear(stand, work) and not corner_cut) or
			api.is_gather_site_avoided(village.id, work) then
		plan_diagnostic(village, "current stair cut invalid or avoided")
		return
	end
	local active_jobs = {}
	for _, worker in ipairs(api._active_workers or {}) do
		if worker.village == village.id and worker.travel and worker.travel.job then
			active_jobs[worker.travel.job.id] = worker
		end
	end
	local retained, changed, matching = {}, false, nil
	for _, job in ipairs(village.jobs) do
		if job.area_id == AREA and job.kind == "gather" and not job.harvest_phase then
			local same_cut = api._position(job.work_pos) and
				api.near(job.work_pos, work, 0.01)
			if same_cut then
				local active_worker = active_jobs[job.id]
				if active_worker then
					local recovered_target = not api.near(job.target, stand, 0.01) and
						api.validate_quarry_descent_cut and
						api.validate_quarry_descent_cut(village.id, job)
					if not recovered_target and not api.near(job.target, stand, 0.01) and
						api.retarget_work then
						if api.retarget_work(active_worker.object, stand, village.id,
							active_worker.resident, 1) then
							job.target = api._copy(stand)
							changed = true
						end
					end
					retained[#retained + 1] = job
					matching = job.id
				elseif not api.near(job.target, stand, 0.01) then
					-- A retry can outlive a terrain change. Refresh its landing
					-- from the validated stair step instead of sending workers to
					-- the old, now-blocked target again.
					job.target = api._copy(stand)
					retained[#retained + 1] = job
					matching = job.id
					changed = true
				else
					retained[#retained + 1] = job
					matching = job.id
				end
			elseif active_jobs[job.id] then
				retained[#retained + 1] = job
			else
				-- The descent advanced or was replanned. Do not leave an
				-- unstarted old cut in the queue to be retried indefinitely.
				changed = true
			end
		else
			retained[#retained + 1] = job
		end
	end
	if changed then
		local previous_jobs = village.jobs
		village.jobs = retained
		if not api._save(village) then
			village.jobs = previous_jobs
			return
		end
	end
	if matching then return matching end
	local job, err = api.queue_gather(village.id, AREA, work, stand, name, true,
		quarry_drop(name),
		{adapter="quarry_descent", role="miner", priority=90})
	if not job then plan_diagnostic(village, "cut queue failed: " .. tostring(err)) end
	return job
end
