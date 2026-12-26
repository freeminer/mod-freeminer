-- Fill a verified one-node pit after a resident is rescued from it.
local api = freeminer_villagers
local function village_view(id, fields)
	if type(core) == "table" and
			type(core.native_village_store_fields) == "function" then
		local view = core.native_village_store_fields(id, fields)
		if view then return view end
	end
	return api._load(id)
end
local MATERIALS = {"default:dirt", "default:cobble"}
local SIDES = {{1,0},{-1,0},{0,1},{0,-1}}
local MAX_STUCK_PATH_CUT_DEPTH = 4
local CUT_DROPS = {
	["default:dirt"] = "default:dirt",
	["default:dirt_with_grass"] = "default:dirt",
	["default:dirt_with_dry_grass"] = "default:dirt",
	["default:dirt_with_snow"] = "default:dirt",
	["default:stone"] = "default:cobble",
	["default:ice"] = "default:ice",
	-- Tree canopies can block headroom even when the ground path is clear.
	-- Cut only leaf nodes; trunks still go through the reserved lumber job.
	["default:leaves"] = "default:leaves",
	["default:jungleleaves"] = "default:jungleleaves",
	["default:pine_needles"] = "default:pine_needles",
	["default:acacia_leaves"] = "default:acacia_leaves",
	["default:aspen_leaves"] = "default:aspen_leaves",
}

local function offset(pos, x, y, z)
	return {x=pos.x+x,y=pos.y+y,z=pos.z+z}
end

local function same(a, b)
	return a and b and a.x==b.x and a.y==b.y and a.z==b.z
end

function api.link_stuck_path_clearance(worker, clear_job)
	local travel = worker and worker.travel
	local parent = travel and travel.job
	if not parent or not clear_job or not api.link_existing_job_prerequisite then
		return false
	end
	local ok, linked, reason = pcall(api.link_existing_job_prerequisite,
		worker.village, parent.id, clear_job)
	if not ok or linked ~= true then
		core.log("action", "[fm_villagers] event=stuck_path_dependency_failed village=" ..
			tostring(worker.village) .. " resident=" .. tostring(worker.resident) ..
			" parent=" .. tostring(parent.id) .. " clearance=" ..
			tostring(clear_job) .. " reason=" .. tostring(ok and reason or linked))
		return false
	end
	return true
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

local function mining_area_at(village, pos)
	if type(core.native_mob_stuck_cut_mining_area) ~= "function" then return false end
	local ok, allowed = pcall(core.native_mob_stuck_cut_mining_area, village, pos)
	return ok and allowed == true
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

local function close_to_failed_route(work, feet, target, route_width)
	if not feet or not target then return false end
	local route_dx, route_dy, route_dz = target.x-feet.x, target.y-feet.y,
		target.z-feet.z
	local route_len2 = route_dx*route_dx + route_dy*route_dy + route_dz*route_dz
	if route_len2 < 1 or route_len2 > 12*12 then return false end
	local dx, dy, dz = work.x-feet.x, work.y-feet.y, work.z-feet.z
	local projection = dx*route_dx + dy*route_dy + dz*route_dz
	if projection < 0 or projection > route_len2 then return false end
	local cross_x, cross_y, cross_z = dy*route_dz-dz*route_dy,
		dz*route_dx-dx*route_dz, dx*route_dy-dy*route_dx
	route_width = route_width or math.sqrt(2)
	return cross_x*cross_x + cross_y*cross_y + cross_z*cross_z <=
		route_len2*route_width*route_width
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

-- Execution requires a stable ledge and clear space below/at the cutting face
-- when standing one node above it. Admission must use this same invariant.
function api.stuck_path_raised_support(work, actor)
	local step_space=node_at(offset(work,0,1,0))
	local step_head=node_at(offset(work,0,2,0))
	return stable(offset(work,0,-1,0),actor) and
		step_space and step_space.name=="air" and step_head and step_head.name=="air"
end

local function standing_valid(village, work, actor, candidate)
	local dx,dy,dz=candidate.x-work.x,candidate.y-work.y,candidate.z-work.z
	if math.abs(dx)+math.abs(dz) ~= 1 or dy < -1 or dy > 1 or
			not api.inside_village(village,candidate) or
			core.is_protected(candidate,actor) or core.is_protected(candidate,"") then
		return false
	end
	if dy==1 and not api.stuck_path_raised_support(work,actor) then
		return false
	end
	local feet, head = node_at(candidate), node_at(offset(candidate,0,1,0))
	return feet and head and feet.name=="air" and head.name=="air" and
		stable(offset(candidate,0,-1,0),actor) and
		api.line_to_node_clear(candidate,work)
end

local function safe_path_cut(village, work, actor, mining_area, target, feet,
		route_width)
	if (not api.inside_village(village,work) and
		not close_to_failed_route(work,feet,target,route_width)) or
		core.is_protected(work,actor) or core.is_protected(work,"" ) then
		return false,"outside_route_or_protected"
	end
	for _, area in ipairs(village.resource_areas or {}) do
		if area.kind ~= "path_repair" and api.in_approved_area(village,work,area.id) then
			local authorized_mining_cut = mining_area and area.kind == "stone"
			local dx, dz = target and work.x-target.x, target and work.z-target.z
			local forage_area = (area.id == "auto_forage" or
				area.id == "idle_gather") and area.kind == "wild_food"
			local authorized_forage_approach = forage_area and target and
				dx*dx+dz*dz > 1
			local authorized_rescue_corridor = area.kind == "path_repair" and
				close_to_failed_route(work,feet,target)
			if not authorized_mining_cut and not authorized_forage_approach and
					not authorized_rescue_corridor then
				return false,"reserved_area:" .. tostring(area.id)
			end
			if authorized_rescue_corridor and
					(area.kind == "field" or area.kind == "house" or
						area.kind == "housing" or area.kind == "construction" or
						area.kind == "building" or area.kind == "farm" or
						area.kind == "perimeter" or area.kind == "road") then
				return false,"reserved_project_area:" .. tostring(area.id)
			end
		end
	end
	for project_id, project in pairs(village.projects or {}) do
		if project.origin then
			local b=api.get_template_bounds(project.template,project.rotation or 0,
				project.template_definition)
			if not b then return false,"unknown_project_bounds" end
			local p=project.origin
			if work.x>=p.x+b.min_x-1 and work.x<=p.x+b.max_x+1 and
					work.y>=p.y+b.min_y-1 and work.y<=p.y+b.max_y+1 and
				work.z>=p.z+b.min_z-1 and work.z<=p.z+b.max_z+1 then
				return false,"project_footprint:" .. tostring(project_id)
			end
		end
	end
	local node=node_at(work)
	local above=node_at(offset(work,0,1,0))
	local def=node and core.registered_nodes[node.name]
	if not node or not def then return false,"unknown_node" end
	if not CUT_DROPS[node.name] then return false,"not_cuttable:" .. node.name end
	if not def.walkable then return false,"not_walkable:" .. node.name end
	if (def.damage_per_second or 0)>0 or (def.liquidtype or "none")~="none" then
		return false,"hazardous_node:" .. node.name
	end
	if core.get_item_group(node.name,"falling_node")~=0 or not above or
			core.get_item_group(above.name,"falling_node")~=0 then
		return false,"falling_node_risk"
	end
	return true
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

local function repair_area_bounds(area, hole)
	local minp,maxp=api._copy(area.min),api._copy(area.max)
	for _,axis in ipairs({"x","y","z"}) do
		local radius=axis=="y" and 2 or 3
		minp[axis]=math.min(minp[axis],hole[axis]-radius)
		maxp[axis]=math.max(maxp[axis],hole[axis]+radius)
		if maxp[axis]-minp[axis]+1>32 then return nil end
	end
	local volume=1
	for _,axis in ipairs({"x","y","z"}) do
		volume=volume*(maxp[axis]-minp[axis]+1)
	end
	if volume>4096 then return nil end
	return minp,maxp
end

local function save_repair_area(village, area_id, actor, minp, maxp)
	local areas=api._copy(village.resource_areas or {})
	local found=false
	for _,area in ipairs(areas) do
		if area.id==area_id then
			if area.kind~="path_repair" or area.actor~=actor then
				return nil,"repair area belongs to another plan"
			end
			area.min,area.max=minp,maxp
			found=true
		end
	end
	if not found then
		if #areas >= (api.MAX_RESOURCE_AREAS or 32) then
			return nil,"resource area limit reached"
		end
		areas[#areas+1]={id=area_id,kind="path_repair",actor=actor,
			min=minp,max=maxp}
	end
	local ok,reason=api.set_resource_areas(village.id,areas)
	if not ok then return nil,reason or "could not reserve repair area" end
	return area_id
end

local function repair_area_in_use(village, area_id)
	for _, job in ipairs(village.jobs or {}) do
		if job.area_id == area_id then return true end
	end
	return false
end

local function ensure_area(village, hole, actor)
	local best_id,best_min,best_max,best_volume
	local has_repair_area=false
	for _,area in ipairs(village.resource_areas or {}) do
		if area.id=="path_repair" and
				(area.kind~="path_repair" or area.actor~=actor) then
			return nil,"repair area belongs to another plan"
		end
		if area.kind=="path_repair" and area.actor==actor then
			has_repair_area=true
			local minp,maxp=repair_area_bounds(area,hole)
			if minp then
				local volume=(maxp.x-minp.x+1)*(maxp.y-minp.y+1)*
					(maxp.z-minp.z+1)
				if not best_volume or volume<best_volume then
					best_id,best_min,best_max,best_volume=area.id,minp,maxp,volume
				end
			end
		end
	end
	if best_id then return save_repair_area(village,best_id,actor,best_min,best_max) end

	-- The village-wide repair box can hit the 4096-node storage limit long
	-- before its per-axis 32-node limit. Keep remote rescue cuts in a compact
	-- local box so a deep or distant stranded worker can still clear a safe path.
	local bucket_x,bucket_y,bucket_z=math.floor(hole.x/8),math.floor(hole.y/8),
		math.floor(hole.z/8)
	local local_id=has_repair_area and
		("path_repair_"..bucket_x.."_"..bucket_y.."_"..bucket_z) or "path_repair"
	local local_area
	for _,area in ipairs(village.resource_areas or {}) do
		if area.id==local_id then local_area=area; break end
	end
	if local_area and (local_area.kind~="path_repair" or local_area.actor~=actor) then
		return nil,"local repair area belongs to another plan"
	end
	local minp,maxp
	if local_area then minp,maxp=repair_area_bounds(local_area,hole) end
	if not minp then
		if local_area and repair_area_in_use(village,local_id) then
			local_area=nil
			local base_id=local_id
			local suffix=2
			local used={}
			for _,area in ipairs(village.resource_areas or {}) do
				used[area.id]=true
			end
			repeat
				local_id=base_id.."_"..suffix
				suffix=suffix+1
			until not used[local_id]
		end
		minp={x=hole.x-3,y=hole.y-2,z=hole.z-3}
		maxp={x=hole.x+3,y=hole.y+2,z=hole.z+3}
	end
	if not local_area and not best_id and
		#(village.resource_areas or {}) >= (api.MAX_RESOURCE_AREAS or 32) then
		for _, area in ipairs(village.resource_areas or {}) do
			if area.kind=="path_repair" and area.actor==actor and
					not repair_area_in_use(village,area.id) then
				return save_repair_area(village,area.id,actor,minp,maxp)
			end
		end
	end
	return save_repair_area(village,local_id,actor,minp,maxp)
end

function api.stuck_path_cut_valid(id, job)
	local function reject(reason)
		core.log("action", "[fm_villagers] event=stuck_path_cut_invalid village=" ..
			tostring(id) .. " job=" .. tostring(type(job)=="table" and job.id) ..
			" reason=" .. tostring(reason) .. " area=" ..
		tostring(type(job)=="table" and job.area_id) .. " work=" ..
		core.pos_to_string(type(job)=="table" and job.work_pos or {}) ..
		" stand=" .. core.pos_to_string(type(job)=="table" and job.target or {}) ..
		" route=" .. core.pos_to_string(type(job)=="table" and job.stuck_target or {}) ..
		" origin=" .. core.pos_to_string(type(job)=="table" and job.stuck_from or {}))
		return false
	end
	if type(job)~="table" then return reject("invalid_job") end
	local village=village_view(id, {
		"boundary", "id", "jobs", "meeting", "projects", "quarry_descent",
		"residents", "resource_areas", "sector_approach_bounds", "sectors",
		"setup_actor", "stockpile"})
	local repair_area
	for _,area in ipairs(village and village.resource_areas or {}) do
		if area.id==job.area_id and area.kind=="path_repair" and
				area.actor==job.actor then repair_area=area; break end
	end
	if not village then return reject("missing_village") end
	if not repair_area then return reject("missing_repair_area") end
	if job.actor~=village.setup_actor then return reject("actor_mismatch") end
	if not job.target or not job.work_pos or not job.expected or not job.stuck_target or
			not job.stuck_from then return reject("missing_job_metadata") end
	if not api.in_approved_area(village,job.work_pos,job.area_id) then
		return reject("work_outside_repair_area")
	end
	if math.abs(job.work_pos.x-job.target.x)+math.abs(job.work_pos.z-job.target.z)~=1 or
			job.work_pos.y<job.target.y-1 or job.work_pos.y>job.target.y+1 then
		return reject("work_not_adjacent_to_standing_cell")
	end
	local node=node_at(job.work_pos)
	local step_down = job.work_pos.y == job.target.y-1 and
		api.stuck_path_raised_support(job.work_pos,job.actor)
	if not node or node.name~=job.expected.name or
			(node.param2 or 0)~=(job.expected.param2 or 0) then
		return reject("work_node_changed")
	end
	if job.work_pos.y < job.target.y and not step_down then
		return reject("invalid_standing_height")
	end
	if job.stuck_detour ~= nil and type(job.stuck_detour) ~= "boolean" then
		return reject("invalid_detour_metadata")
	end
	if job.stuck_depth ~= nil and (type(job.stuck_depth) ~= "number" or
			job.stuck_depth % 1 ~= 0 or job.stuck_depth < 1 or
			job.stuck_depth > MAX_STUCK_PATH_CUT_DEPTH) then
		return reject("invalid_depth_metadata")
	end
	if not safe_path_cut(village,job.work_pos,job.actor,
			mining_area_at(village,job.work_pos),job.stuck_target,job.stuck_from,
			job.stuck_detour and 4 or nil) then
		return reject("route_or_project_safety_rejected")
	end
	return true
end

function api.plan_stuck_path_cut(worker, feet)
	local village = village_view(worker.village, {
		"boundary", "id", "jobs", "meeting", "projects", "quarry_descent",
		"residents", "resource_areas", "sector_approach_bounds", "sectors",
		"setup_actor", "stockpile"})
	local travel = worker.travel
	local target = travel and travel.job and travel.job.target
	local resident = village and village.residents and village.residents[worker.resident]
	local actor = village and village.setup_actor
	local function diagnostic(reason)
		local now = core.get_us_time() / 1000000
		if now < (worker.stuck_cut_diagnostic_at or 0) then return end
		worker.stuck_cut_diagnostic_at = now + 20
		local job = travel and travel.job or {}
		core.log("action", "[fm_villagers] event=stuck_path_cut_skipped village=" ..
			tostring(worker.village) .. " resident=" .. tostring(worker.resident) ..
			" reason=" .. tostring(reason) .. " failed_job=" .. tostring(job.id) ..
			" kind=" .. tostring(job.kind) .. " adapter=" ..
			tostring(job.managed_adapter) .. " feet=" .. core.pos_to_string(feet) ..
			" target=" .. (job.target and core.pos_to_string(job.target) or "nil") ..
			" work=" .. (job.work_pos and core.pos_to_string(job.work_pos) or "nil") ..
			" standing=" .. (job.standing and core.pos_to_string(job.standing) or "nil") ..
			" expected=" .. tostring(job.expected and job.expected.name) ..
			" stuck_from=" .. (job.stuck_from and core.pos_to_string(job.stuck_from) or "nil") ..
			" stuck_target=" .. (job.stuck_target and core.pos_to_string(job.stuck_target) or "nil") ..
			" stuck_detour=" .. tostring(job.stuck_detour) ..
			" stuck_depth=" .. tostring(job.stuck_depth))
	end
	if not village or not resident then diagnostic("missing_village_or_resident"); return nil end
	if not target or not actor or actor == "" then diagnostic("missing_target_or_actor"); return nil end
	if resident.transfer then diagnostic("item_transfer_pending"); return nil end
	if travel.job.managed_adapter == "stuck_path_cut" then
		local depth = tonumber(travel.job.stuck_depth) or 1
		if depth >= MAX_STUCK_PATH_CUT_DEPTH then
			diagnostic("clearance_depth_limit depth=" .. tostring(depth))
			return nil
		end
	end
	local clearance_depth = travel.job.managed_adapter == "stuck_path_cut" and
		((tonumber(travel.job.stuck_depth) or 1) + 1) or 1
	local origin_distance = (feet.x - target.x)^2 + (feet.y - target.y)^2 +
		(feet.z - target.z)^2
	local rejection = "no_adjacent_clearable_node"
	local scanned, clearable, reachable = 0, 0, 0
	local candidates, rejection_counts, solid_samples = {}, {}, {}
	local function note_rejection(reason)
		rejection = reason or rejection
		if reason then rejection_counts[reason] = (rejection_counts[reason] or 0) + 1 end
	end
	-- A blocked route may be stopped by a ridge several nodes ahead. Search a
	-- bounded corridor and clear only one node with a reachable safe stance;
	-- the interrupted job remains dependent on each cut.
	for dx = -6, 6 do
		for dz = -6, 6 do
			local horizontal = math.abs(dx) + math.abs(dz)
			if horizontal > 0 and horizontal <= 6 then
				local vertical_offsets = {0, 1, 2}
				if target.y < feet.y then
					vertical_offsets[#vertical_offsets + 1] = -1
				end
				for _, dy in ipairs(vertical_offsets) do
					local work = offset(feet, dx, dy, dz)
					local distance = (work.x - target.x)^2 + (work.y - target.y)^2 +
						(work.z - target.z)^2
					local step_space=node_at(offset(work,0,1,0))
					local step_head=node_at(offset(work,0,2,0))
					local step_down = dy == -1 and target.y < feet.y and
						stable(offset(work,0,-1,0),actor) and
						step_space and step_space.name == "air" and
						step_head and step_head.name == "air"
					if distance < origin_distance and (dy ~= -1 or step_down) then
						local direct = close_to_failed_route(work,feet,target)
						candidates[#candidates + 1] = {work=work,distance=distance,
							horizontal=horizontal,step_down=step_down,
							detour=not direct and close_to_failed_route(work,feet,target,4)}
					end
				end
			end
		end
	end
	table.sort(candidates, function(a, b)
		if a.distance ~= b.distance then return a.distance < b.distance end
		if a.step_down ~= b.step_down then return not a.step_down end
		return a.horizontal < b.horizontal
	end)
	for index, candidate in ipairs(candidates) do
		if index > 96 then break end
		scanned = scanned + 1
		local work = candidate.work
		local node = node_at(work)
		if node and CUT_DROPS[node.name] then
			clearable = clearable + 1
			if candidate.step_down and
					not standing_valid(village, work, actor, feet) then
				note_rejection("no_safe_standing_cell_beside_stair_step")
			else
				local cut_safe, cut_reason = safe_path_cut(village, work, actor,
					mining_area_at(village, work), target, feet,
					candidate.detour and 4 or nil)
				if not cut_safe then
					note_rejection(cut_reason)
				else
				local standing = api.find_reachable_standing and
					api.find_reachable_standing(feet, work, actor, 1, nil,
						function(position)
							return standing_valid(village, work, actor, position)
						end, 1, 2) or
					(standing_valid(village, work, actor, feet) and feet or nil)
				if not standing then
					note_rejection("no_reachable_safe_standing_cell_beside_nearby_node")
				else
					reachable = reachable + 1
					local cargo_ready = true
					if (resident.carried or "") ~= "" then
						local lease = travel.job and travel.job.id and travel.token and
							{job_id=travel.job.id, token=travel.token}
						if not lease or type(api.stow_resident_carry) ~= "function" or
							 not api.stow_resident_carry(worker.village, worker.resident, lease) then
							cargo_ready = false
							note_rejection("carrying_item")
						else
							village = village_view(worker.village, {
								"boundary", "id", "jobs", "meeting", "projects",
								"quarry_descent", "residents", "resource_areas",
								"sector_approach_bounds", "sectors", "setup_actor",
								"stockpile"})
							resident = village and village.residents and
								village.residents[worker.resident]
							if not resident or resident.transfer or
								(resident.carried or "") ~= "" then
								cargo_ready = false
								note_rejection("carrying_item")
							end
						end
					end
					if cargo_ready and not api.resident_inventory_has_free_slot(resident) then
						cargo_ready = false
						rejection = "inventory_full"
					end
					local area = cargo_ready and ensure_area(village, work, actor)
					if not cargo_ready then
						-- Keep checking other nearby candidates only while their route is safe;
						-- stowing is attempted again only if another candidate is reachable.
					elseif not area then
						note_rejection("path_repair_area_unavailable")
					else
						local id, err = api.queue_gather(worker.village, area, work, standing,
							node.name, false, CUT_DROPS[node.name], {
							adapter = "stuck_path_cut", role = resident.role or "gatherer",
							priority = 100, fields={stuck_from=feet,stuck_target=target,
								stuck_detour=candidate.detour or nil,
								stuck_depth=clearance_depth}})
						if id then
							if core.native_village_store_set_job_fields(worker.village,
									id, {resident=worker.resident,
										stuck_from=api._copy(feet)}) then
								core.log("action", "[fm_villagers] event=stuck_path_cut_queued village=" ..
										tostring(worker.village) .. " resident=" ..
										tostring(worker.resident) .. " job=" .. tostring(id) ..
									" work=" .. core.pos_to_string(work) ..
									" standing=" .. core.pos_to_string(standing) ..
									" expected=" .. tostring(node.name) ..
									" stuck_from=" .. core.pos_to_string(feet) ..
									" stuck_target=" .. core.pos_to_string(target) ..
									" detour=" .. tostring(candidate.detour) ..
									" depth=" .. tostring(clearance_depth) ..
									" horizontal=" .. tostring(candidate.horizontal) ..
									" step_down=" .. tostring(candidate.step_down))
								return id
							end
							note_rejection("clearance_job_assignment_failed")
						else
							note_rejection(err or "clearance_job_rejected")
						end
					end
				end
				end
			end
		elseif node and node.name ~= "air" and #solid_samples < 8 then
			local def = core.registered_nodes[node.name]
			if def and def.walkable then
				solid_samples[#solid_samples + 1] =
					core.pos_to_string(work) .. "=" .. tostring(node.name)
			end
		end
	end
	local rejection_summary = {}
	for reason, count in pairs(rejection_counts) do
		rejection_summary[#rejection_summary + 1] = reason .. ":" .. count
	end
	table.sort(rejection_summary)
	diagnostic(rejection .. " target=" .. core.pos_to_string(target) ..
		" candidates=" .. tostring(scanned) .. " clearable=" ..
		tostring(clearable) .. " reachable=" .. tostring(reachable) ..
		" rejects=" .. table.concat(rejection_summary, ",") ..
		" solid_samples=" .. table.concat(solid_samples, ","))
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
	local village=village_view(village_id, {
		"boundary", "meeting", "resource_areas", "sector_approach_bounds",
		"sectors", "setup_actor", "stockpile"})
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

function api.queue_path_hole_repair(village_id, resident_id, hole, origin, local_only)
	local village=village_view(village_id, {
		"boundary", "id", "jobs", "meeting", "projects", "quarry_descent",
		"residents", "resource_areas", "sector_approach_bounds", "sectors",
		"setup_actor", "stockpile"})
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
	local has_material,fill_item=false,nil
	for _, name in ipairs(MATERIALS) do
		if (resident.carried or "")=="" and not resident.transfer and
				api.resident_inventory_item_count and
				api.resident_inventory_item_count(resident,name)>0 then
			has_material,fill_item=true,name
			break
		end
	end
	if not has_material and not local_only then
		for _, name in ipairs(MATERIALS) do
			if api.find_unreserved_stockpile_slot and
					api.find_unreserved_stockpile_slot(village_id,actor,name) then
				has_material=true
				break
			end
		end
	end
	if has_material then
	local standing=api.find_reachable_standing(origin,work,actor,1,nil,function(candidate)
		return fill_standing_valid(village,work,actor,candidate)
	end,1,2)
	if standing then
		local use_local=fill_item~=nil
		return core.native_village_store_append_job(village_id,
			{kind="path_repair_fill",role=resident.role or "builder",
			priority=96,actor=actor,target=api._copy(use_local and standing or village.stockpile),
			stock_target=api._copy(village.stockpile),work_pos=work,
			standing=api._copy(standing),expected={name="air",param2=0},
			fill_item=fill_item,resident=use_local and resident_id or nil,reach=1.5})
	end
	end
	end
	return queue_cut(village,resident_id,resident,work,origin,actor)
end

function api.plan_stockpile_access_repair(village_id,resident_id,object)
	local village=village_view(village_id, {
		"boundary", "id", "jobs", "meeting", "projects", "quarry_descent",
		"residents", "resource_areas", "sector_approach_bounds", "sectors",
		"setup_actor", "stockpile"})
	local resident=village and village.residents and village.residents[resident_id]
	local stock=village and village.stockpile
	local actor=village and village.setup_actor
	local origin=object and object.get_pos and object:get_pos()
	if not village or not resident or not stock or not actor or actor=="" or not origin then
		return nil,"missing stockpile access context"
	end
	if api.find_stockpile_standing(stock,actor,origin) then return nil,"stockpile already accessible" end
	local offsets={{1,0},{-1,0},{0,1},{0,-1}}
	local reason="no safe adjacent stockpile repair site"
	for _,side in ipairs(offsets) do
		for y=stock.y-2,stock.y do
			local work={x=stock.x+side[1],y=y,z=stock.z+side[2]}
			local standing={x=work.x,y=work.y+1,z=work.z}
			if api.stockpile_target_in_range(stock,standing) and
					api.is_safe_node_position(work) and api.inside_village(village,work) then
				local existing
				for _,job in ipairs(village.jobs or {}) do
					if (job.kind=="path_repair_fill" or
							job.managed_adapter=="path_repair_cut") and
							(job.path_repair_hole and same(job.path_repair_hole,work) or
								same(job.work_pos,work)) then
						existing=job.id
						break
					end
				end
				if existing then return existing end
				local repair,err=api.queue_path_hole_repair(village_id,resident_id,
					work,origin,true)
				if repair then
					core.log("action","[fm_villagers] event=stockpile_access_repair_queued village="..
						tostring(village_id).." resident="..tostring(resident_id)..
						" job="..tostring(repair).." work="..core.pos_to_string(work))
					return repair
				end
				reason=err or reason
			end
		end
	end
	return nil,reason
end

local function get_job(village, id)
	for _, job in ipairs(village.jobs or {}) do
		if job.id==id and job.kind=="path_repair_fill" then return job end
	end
end

local repair_job_fields = {"id", "kind", "actor", "fill_phase", "fill_before",
	"fill_item", "work_pos", "expected", "standing", "target", "resident",
	"path_repair_step", "path_repair_hole", "path_repair_rim"}

api.register_job_handler("path_repair_fill",function(_, object, village_id, resident_id, lease)
	local job=core.native_village_store_job_fields(village_id, lease.job_id,
		repair_job_fields)
	local resident=core.native_village_store_resident(village_id, resident_id)
	local village=village_view(village_id, {
		"boundary", "meeting", "projects", "resource_areas",
		"sector_approach_bounds", "sectors", "stockpile"})
	if not job or job.kind~="path_repair_fill" then return "done" end
	if not resident or not village or not api.has_job_lease(village_id,resident_id,
			job.id,lease.token) then return "retry" end
	local carried=ItemStack(resident.carried or "")
	if job.fill_phase=="placed" then
		local placed=node_at(job.work_pos)
		if not placed then return "wait" end
		if placed.name=="air" then
			if not core.native_village_store_clear_job_fields(village_id,
						job.id, {"fill_phase", "fill_before"}) then return "wait" end
			job.fill_phase,job.fill_before=nil,nil
		else
			return "done"
		end
	end
	if job.fill_phase=="prepared" then
		local placed=node_at(job.work_pos)
		if placed and placed.name==job.fill_item then
			if resident.carried==job.fill_before and
					not core.native_village_store_set_resident_fields(village_id,
						resident_id, {carried=""}) then return "wait" end
			if not core.native_village_store_set_job_fields(village_id, job.id,
						{fill_phase="placed"}) then return "wait" end
			return "done"
		end
	end
	if not fill_site_valid(village,job,object) then
		return node_at(job.work_pos) and "done" or "wait"
	end
	if not job.fill_item or carried:get_name()~=job.fill_item then
		if not carried:is_empty() then return "retry" end
		if job.fill_item and api.resident_inventory_item_count and
				api.resident_inventory_item_count(resident,job.fill_item)>0 and
				api.take_resident_inventory_item and
				api.take_resident_inventory_item(village_id,resident_id,lease,
					job.fill_item,1) then
			job=core.native_village_store_job_fields(village_id,
				lease.job_id, repair_job_fields)
			resident=core.native_village_store_resident(village_id, resident_id)
			if not job or not resident then return "retry" end
			if not core.native_village_store_set_job_fields(village_id, job.id,
						{resident=resident_id, target=api._copy(job.standing)}) then
				return "wait"
			end
			api.retarget_work(object,job.standing,village_id,resident_id)
			return "wait"
		end
		if not (api.stockpile_target_in_range and
				api.stockpile_target_in_range(village.stockpile, object:get_pos()) or
				api.near(object:get_pos(),village.stockpile,2)) then
			if not core.native_village_store_set_job_fields(village_id, job.id,
						{target=api._copy(village.stockpile)}) then return "wait" end
			api.retarget_work(object,village.stockpile,village_id,resident_id)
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
		if not core.native_village_store_set_job_fields(village_id, job.id,
					{fill_item=selected, resident=resident_id}) then return "wait" end
		local reservation=api.get_stockpile_reservation(village_id,resident_id,
			job.id,lease.token,job.actor)
		local index
		for slot in pairs(reservation or {}) do index=slot;break end
		if not index or not api.pickup_reserved_slot(village_id,resident_id,
				job.id,lease.token,job.actor,index) then return "wait" end
		if not api.resolve_transfer(village_id,resident_id,job.actor) then return "wait" end
		job=core.native_village_store_job_fields(village_id, lease.job_id,
			repair_job_fields)
		resident=core.native_village_store_resident(village_id, resident_id)
		if not job or not resident then return "retry" end
		if not core.native_village_store_set_job_fields(village_id, job.id,
					{target=api._copy(job.standing)}) then return "wait" end
		api.retarget_work(object,job.standing,village_id,resident_id)
		return "wait"
	end
	if not api.near(object:get_pos(),job.standing,1.5) or carried:get_name()~=job.fill_item or
			carried:get_count()<1 or not fill_standing_valid(village,job.work_pos,job.actor,job.standing) then
		return "retry"
	end
	local support=job.path_repair_step and offset(job.path_repair_hole,0,-1,0) or
		offset(job.work_pos,0,-1,0)
	if not core.native_village_store_set_job_fields(village_id, job.id,
				{fill_phase="prepared", fill_before=carried:to_string()}) then
		return "wait"
	end
	local remainder=api.place_village_node(carried,object,
		{type="node",under=support,above=job.work_pos},0,job.actor)
	local placed=node_at(job.work_pos)
	if not placed or placed.name~=job.fill_item or not remainder or
			not remainder:is_empty() then return "retry" end
	if not core.native_village_store_set_resident_fields(village_id,
				resident_id, {carried=""}) then return "wait" end
	core.native_village_store_set_job_fields(village_id, job.id,
		{fill_phase="placed"})
	core.log("action","[fm_villagers] event=path_repair_filled village=" ..
		tostring(village_id) .. " resident=" .. tostring(resident_id) ..
		" job=" .. tostring(job.id) .. " item=" .. tostring(job.fill_item) ..
		" position=" .. core.pos_to_string(job.work_pos))
	return "done"
end)
