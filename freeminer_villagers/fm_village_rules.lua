-- Shared, bounded world checks for village adapters. Every result is an
-- observation; a leased job must repeat the relevant checks at its commit.
local api = freeminer_villagers
local copy = api._copy

function api.is_shallow_standing_water(node, floor, head, pos)
	local def=node and core.registered_nodes[node.name]
	local floor_def=floor and core.registered_nodes[floor.name]
	local head_def=head and core.registered_nodes[head.name]
	local level
	if node and pos and type(core.get_node_level)=="function" then
		level=core.get_node_level(pos)
	elseif def and def.liquidtype=="source" then
		level=8
	else
		level=node and (node.param2 or 0)
	end
	return def and (def.liquidtype=="flowing" or def.liquidtype=="source") and
		not def.walkable and (def.damage_per_second or 0)<=0 and
		core.get_item_group(node.name,"water")>0 and core.get_item_group(node.name,"lava")<=0 and
		type(level)=="number" and level>0 and level<=8 and
		floor_def and floor_def.walkable and (floor_def.liquidtype or "none")=="none" and
		(floor_def.damage_per_second or 0)<=0 and head_def and
		(head_def.liquidtype or "none")=="none" or false
end

-- The engine's line-of-sight test includes the destination node. A worker
-- may interact with that node when it is the first obstacle on the line.
function api.line_to_node_clear(from, target)
	local clear, blocked = core.line_of_sight(from, target)
	return clear or (blocked and blocked.x == target.x and blocked.y == target.y and
			blocked.z == target.z) or false
end

local function near(a, b, radius)
	if not a or not b then return false end
	local x, y, z = a.x - b.x, a.y - b.y, a.z - b.z
	return x*x + y*y + z*z <= radius*radius
end
api.near = near

local function inside(pos, minp, maxp)
	for _, axis in ipairs({"x", "y", "z"}) do
		if pos[axis] < minp[axis] or pos[axis] > maxp[axis] then return false end
	end
	return true
end

function api.area_for(village, id)
	for _, area in ipairs(village.resource_areas or {}) do
		if area.id == id then return area end
	end
end

function api.in_approved_area(village, pos, area_id)
	for _, area in ipairs(village.resource_areas or {}) do
		if (not area_id or area.id == area_id) and inside(pos, area.min, area.max) then return area end
	end
end

function api.inside_village(village, pos)
	-- The configured boundary describes the original village footprint. A
	-- subsequently authorized sector or resource area extends that footprint;
	-- returning false immediately for points outside the original boundary
	-- otherwise makes approved housing and its access roads unusable.
	if village.boundary and inside(pos, village.boundary.min, village.boundary.max) then
		return true
	end
	if not village.boundary then
		for _, p in ipairs({village.meeting, village.stockpile}) do
			local dx, dz = pos.x-p.x, pos.z-p.z
			if dx*dx+dz*dz <= 48*48 then return true end
		end
	end
	local approach = village.sector_approach_bounds
	if type(approach)=="table" and approach.min and approach.max and
			inside(pos, approach.min, approach.max) then return true end
	for _,sector in pairs(village.sectors or {}) do
		if type(sector)=="table" then
			local boundary=sector.boundary
			if type(boundary)=="table" and boundary.min and boundary.max and
					inside(pos,boundary.min,boundary.max) then return true end
			local cells=type(sector.path)=="table" and
				type(sector.path.cells)=="table" and sector.path.cells or {}
			for _,cell in ipairs(cells) do
				if type(cell)=="table" and type(cell.x)=="number" and
						type(cell.y)=="number" and type(cell.z)=="number" and
						pos.x==cell.x and pos.z==cell.z and pos.y>=cell.y-1 and
						pos.y<=cell.y+2 then return true end
			end
		end
	end
	for _, area in ipairs(village.resource_areas or {}) do
		if inside(pos, area.min, area.max) then return true end
		if area.kind == "road" and pos.y == area.min.y - 1 and
				pos.x >= area.min.x and pos.x <= area.max.x and
				pos.z >= area.min.z and pos.z <= area.max.z then
			return true
		end
	end
	return false
end

local function find_standing_candidates_impl(work, actor, max_down, accept_feet,
		first_only, max_radius)
	if not api.is_safe_node_position(work) then return nil, "worksite outside node API range" end
	max_down = type(max_down) == "number" and max_down % 1 == 0 and
		math.max(1, math.min(4, max_down)) or 1
	max_radius = type(max_radius) == "number" and max_radius % 1 == 0 and
		math.max(1, math.min(4, max_radius)) or 1
	local candidates = {}
	local seen = {}
	local function consider(p, a, b, c)
		if not api.is_safe_node_position(p) then return false end
		local below = {x=p.x, y=p.y-1, z=p.z}
		local head = {x=p.x, y=p.y+1, z=p.z}
		if not api.is_safe_node_position(below) or not api.is_safe_node_position(head) then
			return false
		end
		local feet, floor, top = a and core.registered_nodes[a.name],
			b and core.registered_nodes[b.name], c and core.registered_nodes[c.name]
		if feet and floor and top and not feet.walkable and not top.walkable and
				(not accept_feet or accept_feet(p, a)) and
				floor.walkable and a.name ~= "ignore" and b.name ~= "ignore" and
				c.name ~= "ignore" and (floor.damage_per_second or 0) == 0 and
				(feet.damage_per_second or 0) == 0 and (top.damage_per_second or 0) == 0 and
				((feet.liquidtype or "none") == "none" or
					api.is_shallow_standing_water(a,b,c,p)) and
				(top.liquidtype or "none") == "none" and not core.is_protected(p, actor) and
				not core.is_protected(below, actor) then
			local key = p.x .. ":" .. p.y .. ":" .. p.z
			if not seen[key] then
				seen[key] = true
				candidates[#candidates + 1] = p
			end
			return true
		end
		return false
	end
	local native_candidates
	if type(core.native_mob_standing_candidates) == "function" then
		local ok, result = pcall(core.native_mob_standing_candidates, work, max_down)
		if ok and type(result) == "table" then native_candidates = result end
	end
	if native_candidates then
		for _, record in ipairs(native_candidates) do
			if type(record) ~= "table" or type(record.position) ~= "table" or
					type(record.feet) ~= "table" then
				native_candidates = nil
				break
			end
		end
	end
	if native_candidates then
		for _, record in ipairs(native_candidates) do
			local p = record.position
			local below = {x=p.x, y=p.y-1, z=p.z}
			if api.is_safe_node_position(p) and api.is_safe_node_position(below) and
					(not accept_feet or accept_feet(p, record.feet)) and
					not core.is_protected(p, actor) and not core.is_protected(below, actor) then
				local key = p.x .. ":" .. p.y .. ":" .. p.z
				if not seen[key] then
					seen[key] = true
					candidates[#candidates + 1] = p
				end
				if first_only then return candidates end
			end
		end
	end
	-- The native fast path may validly return an empty list when no loaded,
	-- engine-supported landing is found. Still run the Lua scan: it can find
	-- adjacent candidates using the same node definitions and also covers
	-- partially loaded terrain where the native scan intentionally skips cells.
	if #candidates == 0 then native_candidates = nil end
	if not native_candidates then
		candidates = {}
		seen = {}
	end
	local first_radius = native_candidates and 2 or 1
	for radius = first_radius, max_radius do
		local offsets = radius == 1 and
			{{1,0},{0,1},{-1,0},{0,-1}} or nil
		if offsets then
			for _, offset in ipairs(offsets) do
				for y = -max_down, 1 do
					local p = {x=work.x+offset[1],y=work.y+y,z=work.z+offset[2]}
					local below = {x=p.x,y=p.y-1,z=p.z}
					local head = {x=p.x,y=p.y+1,z=p.z}
					if api.is_safe_node_position(p) and
							api.is_safe_node_position(below) and
							api.is_safe_node_position(head) then
						consider(p,core.get_node_or_nil(p),core.get_node_or_nil(below),
							core.get_node_or_nil(head))
						if first_only and #candidates > 0 then return candidates end
					end
				end
			end
		else
			for dx = -radius, radius do
				for dz = -radius, radius do
					if math.max(math.abs(dx), math.abs(dz)) == radius then
						for y = -max_down, 1 do
							local p = {x=work.x+dx,y=work.y+y,z=work.z+dz}
							local below = {x=p.x,y=p.y-1,z=p.z}
							local head = {x=p.x,y=p.y+1,z=p.z}
							if api.is_safe_node_position(p) and
									api.is_safe_node_position(below) and
									api.is_safe_node_position(head) then
								consider(p,core.get_node_or_nil(p),core.get_node_or_nil(below),
										core.get_node_or_nil(head))
								if first_only and #candidates > 0 then return candidates end
							end
						end
					end
				end
			end
		end
	end
	return candidates
end

function api.find_standing_candidates(work, actor, max_down, accept_feet, max_radius)
	return find_standing_candidates_impl(work, actor, max_down, accept_feet, false,
		max_radius)
end

function api.find_standing(work, actor, max_down, accept_feet)
	local candidates, reason = find_standing_candidates_impl(work, actor, max_down,
		accept_feet, true)
	if not candidates then return nil, reason end
	if candidates[1] then return candidates[1] end
	return nil, "no safe standing position"
end

function api.find_reachable_candidate(origin, candidates, max_jump, max_drop)
	if type(candidates) ~= "table" or #candidates == 0 then return nil end
	max_jump, max_drop = max_jump or 1, max_drop or 1
	local first_pending = 1
	if type(core.native_mob_has_ground_paths) == "function" then
		while first_pending <= #candidates do
			local last = math.min(#candidates, first_pending + 15)
			local batch = {}
			for index = first_pending, last do batch[#batch + 1] = candidates[index] end
			local ok, routes = pcall(core.native_mob_has_ground_paths, origin, batch,
				max_jump, max_drop, true, 2)
			if not ok or type(routes) ~= "table" or #routes == 0 or #routes > #batch then
				break
			end
			local valid = true
			for index = 1, #routes do
				if type(routes[index]) ~= "boolean" then valid = false; break end
				if routes[index] then return batch[index] end
			end
			if not valid or #routes ~= #batch then break end
			first_pending = last + 1
		end
	end
	if type(core.native_mob_has_ground_path) ~= "function" then return nil end
	for index = first_pending, #candidates do
		local candidate = candidates[index]
		if core.native_mob_has_ground_path(origin, candidate, max_jump, max_drop, 2) == true then
			return candidate
		end
	end
	return nil
end

function api.find_reachable_origin(starts, goal, max_jump, max_drop)
	if type(starts) ~= "table" or #starts == 0 then return nil end
	max_jump, max_drop = max_jump or 1, max_drop or 1
	local first_pending = 1
	if type(core.native_mob_has_ground_paths_to) == "function" then
		while first_pending <= #starts do
			local last = math.min(#starts, first_pending + 15)
			local batch = {}
			for index = first_pending, last do batch[#batch + 1] = starts[index] end
			local ok, routes = pcall(core.native_mob_has_ground_paths_to, batch, goal,
				max_jump, max_drop, true, 2)
			if not ok or type(routes) ~= "table" or #routes == 0 or #routes > #batch then
				break
			end
			local valid = true
			for index = 1, #routes do
				if type(routes[index]) ~= "boolean" then valid = false; break end
				if routes[index] then return batch[index] end
			end
			if not valid or #routes ~= #batch then break end
			first_pending = last + 1
		end
	end
	if type(core.native_mob_has_ground_path) ~= "function" then return nil end
	for index = first_pending, #starts do
		local start = starts[index]
		if core.native_mob_has_ground_path(start, goal, max_jump, max_drop, 2) == true then
			return start
		end
	end
	return nil
end

function api.find_reachable_standing(origin, work, actor, max_down, accept_feet,
		accept_candidate, max_jump, max_drop, max_radius)
	local candidates, reason = api.find_standing_candidates(work, actor, max_down,
		accept_feet, max_radius)
	if not candidates then return nil, reason end
	if accept_candidate then
		local reachable_candidates = {}
		for _, candidate in ipairs(candidates) do
			if accept_candidate(candidate) then
				reachable_candidates[#reachable_candidates + 1] = candidate
			end
		end
		candidates = reachable_candidates
	end
	return api.find_reachable_candidate(origin, candidates, max_jump, max_drop)
end

function api.validate_template_step(village, job, expected, actor, standing_validator)
	if type(village) ~= "table" or type(job) ~= "table" or not job.work_pos or
			not job.target or type(actor) ~= "string" or not near(job.target, job.work_pos, 2.5) or
			core.is_protected(job.work_pos, actor) or core.is_protected(job.target, actor) or
			core.is_protected(job.work_pos, "") or core.is_protected(job.target, "") or
			not api.inside_village(village, job.work_pos) then return false end
	local node = api.is_safe_node_position(job.work_pos) and core.get_node_or_nil(job.work_pos)
	if not node or node.name == "ignore" or node.name ~= expected.name or
			(node.param2 or 0) ~= (expected.param2 or 0) then return false end
	if api.object_intersects_box and api.object_intersects_box({
			min = {x = job.work_pos.x - 0.5, y = job.work_pos.y - 0.5,
				z = job.work_pos.z - 0.5},
			max = {x = job.work_pos.x + 0.5, y = job.work_pos.y + 2.5,
				z = job.work_pos.z + 0.5},
		}, job.ignore_object) then
		return false
	end
	if standing_validator then
		return standing_validator(village, job, actor) == true
	end
	return api.find_standing(job.work_pos, actor, job.max_down) ~= nil
end

function api.object_intersects_box(box, ignore_object)
	if type(box) ~= "table" or type(box.min) ~= "table" or
			type(box.max) ~= "table" or type(core.get_objects_inside_radius) ~= "function" then
		return true
	end
	local function valid_coordinate(value)
		return type(value) == "number" and value == value and math.abs(value) < 1000000000
	end
	for _, point in ipairs({box.min, box.max}) do
		if not valid_coordinate(point.x) or not valid_coordinate(point.y) or
				not valid_coordinate(point.z) then
			return true
		end
	end
	local center = {
		x = (box.min.x + box.max.x) * 0.5,
		y = (box.min.y + box.max.y) * 0.5,
		z = (box.min.z + box.max.z) * 0.5,
	}
	local dx, dy, dz = box.max.x - box.min.x, box.max.y - box.min.y,
		box.max.z - box.min.z
	local radius = math.sqrt(dx * dx + dy * dy + dz * dz) * 0.5 + 1
	local ok, objects = pcall(core.get_objects_inside_radius, center, radius)
	if not ok or type(objects) ~= "table" or #objects > 64 then return true end
	for _, object in ipairs(objects) do
		if object ~= ignore_object then
			local pos_ok, pos = pcall(function() return object:get_pos() end)
			if not pos_ok then return true end
			if pos then
				if not valid_coordinate(pos.x) or not valid_coordinate(pos.y) or
						not valid_coordinate(pos.z) then
					return true
				end
				local properties_ok, properties = pcall(function()
					return object:get_properties()
				end)
				if not properties_ok then return true end
				local collisionbox = properties and properties.collisionbox
				local min_x, min_y, min_z, max_x, max_y, max_z
				if type(collisionbox) == "table" and #collisionbox >= 6 then
					min_x, min_y, min_z = collisionbox[1], collisionbox[2], collisionbox[3]
					max_x, max_y, max_z = collisionbox[4], collisionbox[5], collisionbox[6]
				end
				if not valid_coordinate(min_x) or not valid_coordinate(min_y) or
						not valid_coordinate(min_z) or not valid_coordinate(max_x) or
						not valid_coordinate(max_y) or not valid_coordinate(max_z) or
						min_x > max_x or min_y > max_y or min_z > max_z then
					min_x, min_y, min_z, max_x, max_y, max_z = -0.25, -0.25, -0.25,
						0.25, 0.25, 0.25
				end
				if pos.x + max_x > box.min.x and pos.x + min_x < box.max.x and
						pos.y + max_y > box.min.y and pos.y + min_y < box.max.y and
						pos.z + max_z > box.min.z and pos.z + min_z < box.max.z then
					return true
				end
			end
		end
	end
	return false
end

function api.get_bed_standing(bed, actor, village)
	local p = {x=bed.x, y=bed.y, z=bed.z}
	local node = api.is_safe_node_position(p) and core.get_node_or_nil(p)
	if not node or node.name == "ignore" or core.get_item_group(node.name, "bed") ~= 1 or
			core.is_protected(p, actor) then return nil, "bed is missing" end
	if node.name=="beds:bed_bottom" then
		local direction=core.facedir_to_dir(node.param2 or 0)
		local head_pos=direction and {x=p.x+direction.x,y=p.y+direction.y,z=p.z+direction.z}
		local head=head_pos and api.is_safe_node_position(head_pos) and core.get_node_or_nil(head_pos)
		if not head or core.get_item_group(head.name,"bed")~=2 or
				(head.param2 or 0)~=(node.param2 or 0) or core.is_protected(head_pos,actor) or
				(village and not api.inside_village(village,head_pos)) then return nil,"bed pair or shelter is incomplete" end
	end
	for _, box in ipairs(core.get_node_boxes("collision_box", p, node)) do
		if box[1] <= 0 and box[3] <= 0 and box[4] >= 0 and box[6] >= 0 then
			local stand = {x=p.x, y=p.y + box[5] + 0.9, z=p.z}
			local above = {x=stand.x, y=math.floor(stand.y+1.8+0.5), z=stand.z}
			local top = api.is_safe_node_position(above) and core.get_node_or_nil(above)
			local def = top and core.registered_nodes[top.name]
			if def and not def.walkable and (top.damage_per_second or 0) == 0 and
					(top.liquidtype or "none") == "none" then return stand end
		end
	end
	return nil, "bed shelter is unusable"
end

function api.inspect_bed(village, resident, actor)
	local bed = resident and (resident.bed or resident.pos)
	if not bed or not api.inside_village(village, bed) or type(actor) ~= "string" then
		return nil, "no authorized bed"
	end
	return api.get_bed_standing(bed, actor, village)
end

function api.find_worksite(village, work, actor)
	if not work or not api.is_safe_node_position(work) or
			(not api.inside_village(village, work) and not api.in_approved_area(village, work)) or
			not core.get_node_or_nil(work) or core.is_protected(work, actor) or
			core.is_protected(work, "") then return nil end
	local standing = api.find_standing(work, actor)
	if not standing then return nil end
	for _, job in ipairs(village.jobs) do
		if job.work_pos and api.near(job.work_pos, work, 0.01) then return nil end
	end
	return standing
end

function api.install_bed(village,pos,phase)
	local previous_beds=village.beds
	local beds=copy(previous_beds or {})
	local count=0
	local id=(phase.bed_id or "bed")..":"..pos.x..":"..pos.y..":"..pos.z
	for key,bed in pairs(beds) do
		count=count+1
		if api.near(bed.pos,pos,.01) then
			local resident = bed.resident and village.residents and
				village.residents[bed.resident]
			local restoring_resident_bed = resident and resident.bed and
				api.near(resident.bed,pos,.01)
			if bed.resident and not restoring_resident_bed then
				return nil,"occupied bed"
			end
			if not restoring_resident_bed and api.guest_bed_reserved_at and
					api.guest_bed_reserved_at(village,pos) then
				return nil,"bed is booked by a visitor"
			end
			if not phase.complete then return true,key end
			if not api.get_bed_standing(pos,phase.actor) then return nil,"bed shelter incomplete" end
			bed.usable=true;village.beds=beds
			if not api._save(village) then
				village.beds=previous_beds
				return nil,"village storage unavailable"
			end
			return true,key
		end
	end
	if count>=32 then return nil,"bed limit reached" end
	if phase.complete and not api.get_bed_standing(pos,phase.actor) then return nil,"bed shelter incomplete" end
	beds[id]={pos=copy(pos),usable=phase.complete==true}
	village.beds=beds
	if not api._save(village) then
		village.beds=previous_beds
		return nil,"village storage unavailable"
	end
	return true,id
end

function api.place_village_node(stack,object,pointed,param2,actor_name)
	local def=core.registered_items[stack:get_name()]
	if stack:get_name() == "doors:door_wood" and def and type(def.on_place) == "function" then
		local direction = core.facedir_to_dir(param2 or 0)
		if not direction then return stack end
		local placer = {
			get_player_name = function() return actor_name or "" end,
			get_look_dir = function() return direction end,
			get_player_control = function() return {sneak=false} end,
			is_player = function() return false end,
		}
		return def.on_place(stack, placer, pointed)
	end
	if (stack:get_name()=="beds:bed_bottom" or stack:get_name()=="default:torch") and
			def and type(def.on_place)=="function" then
		local direction=stack:get_name()=="beds:bed_bottom" and
			core.facedir_to_dir(param2 or 0) or nil
		if stack:get_name()=="beds:bed_bottom" and not direction then return stack end
		-- Beds choose their head direction from the placer; torches use player
		-- controls in item_place. Give both callbacks stable actor semantics.
		local actor={
			get_player_name=function() return actor_name or "" end,
			get_look_dir=function() return direction or {x=0,y=0,z=1} end,
			get_player_control=function() return {sneak=false} end,
			is_player=function() return false end,
		}
		return def.on_place(stack,actor,pointed)
	end
	if def and type(def.on_place)=="function" then return def.on_place(stack,object,pointed,param2) end
	return core.item_place_node(stack,object,pointed,param2)
end
