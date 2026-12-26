-- The first resident places the settlement's stockpile from its starter cargo.
local api = freeminer_villagers
local function village_view(id, fields)
	if type(core) == "table" and
			type(core.native_village_store_fields) == "function" then
		local view = core.native_village_store_fields(id, fields)
		if view then return view end
	end
	return api._load(id)
end
local NODE = "freeminer_villagers:stockpile"
local TEMPLATE = "bootstrap_stockpile"
local ADAPTER = "bootstrap_stockpile"
local FIRST_RESIDENT = "resident_1"

local definition = {
	version = 1,
	title = "Starter village stockpile",
	steps = {{
		pos = {x=0,y=0,z=0},
		support = {x=0,y=-1,z=0},
		item = NODE,
		node = {name=NODE,param2=0},
	}},
}

api.register_build_template(TEMPLATE, definition)

local function site_candidate(village, pos, ignore_pos, worker_object)
	local site_key = pos and (pos.x .. ":" .. pos.y .. ":" .. pos.z)
	if not pos or not api.is_safe_node_position(pos) or
			(not api.inside_village(village, pos)) or
			(village.bootstrap_stockpile_avoided and
				village.bootstrap_stockpile_avoided[site_key]) or
			(ignore_pos and api.near(pos, ignore_pos, 0.01)) or
			core.is_protected(pos, village.setup_actor) or core.is_protected(pos, "") then
		return nil
	end
	local node = core.get_node_or_nil(pos)
	local def = node and core.registered_nodes[node.name]
	if not node or node.name == "ignore" or not def or
			(node.name ~= "air" and not def.buildable_to) or
			(def.liquidtype and def.liquidtype ~= "none") then
		return nil
	end
	local support = {x=pos.x,y=pos.y-1,z=pos.z}
	if not api.is_safe_node_position(support) or
			core.is_protected(support, village.setup_actor) or core.is_protected(support, "") then
		return nil
	end
	local floor = core.get_node_or_nil(support)
	local floor_def = floor and core.registered_nodes[floor.name]
	if not floor or not floor_def or not api.is_stable_build_support(floor, floor_def, support) then
		return nil
	end
	if api.object_intersects_box and api.object_intersects_box({
		min={x=pos.x-0.5,y=pos.y-0.5,z=pos.z-0.5},
		max={x=pos.x+0.5,y=pos.y+2.5,z=pos.z+0.5},
	}, worker_object) then return nil end
	local standing
	if worker_object and api.find_reachable_standing then
		local worker_pos = worker_object:get_pos()
		if worker_pos then
			standing = api.find_reachable_standing(worker_pos, pos,
				village.setup_actor, 2, nil, nil, 1, 2, 8)
		end
	else
		standing = api.find_standing(pos, village.setup_actor, 2)
	end
	if not standing then return nil end
	local has_project = false
	for _, project in pairs(village.projects or {}) do
		if project.managed_adapter == ADAPTER and not project.complete then
			has_project = true
			break
		end
	end
	if api.check_build_site and not has_project then
		local clear = api.check_build_site(village, TEMPLATE, pos, village.setup_actor, 0)
		if not clear then return nil end
	end
	return {pos=api._copy(pos),standing=standing,node=node,support=support}
end

local function find_site(village, origin, ignore_pos, worker_object)
	local current = site_candidate(village, origin, ignore_pos, worker_object)
	if current then return current end
	-- Keep the starter store close to its settlement anchor while allowing the
	-- first resident to move it away from blocked, occupied, or awkward terrain.
	local vertical_offsets = {0, 1, -1, 2, -2, 4, -4}
	for radius = 1, 16 do
		for dx = -radius, radius do
			for dz = -radius, radius do
				if math.max(math.abs(dx), math.abs(dz)) == radius then
					for _, dy in ipairs(vertical_offsets) do
						local candidate = {x=origin.x+dx,y=origin.y+dy,z=origin.z+dz}
						local result = site_candidate(village, candidate, ignore_pos, worker_object)
						if result then return result end
					end
				end
			end
		end
	end
end

local function apply_site(village, project, job, site)
	village.stockpile = api._copy(site.pos)
	village.bootstrap_home = api._copy(site.pos)
	if project then project.origin = api._copy(site.pos) end
	if job then
		job.work_pos = api._copy(site.pos)
		job.support = api._copy(site.support)
		job.standing = api._copy(site.standing)
		job.expected = {name=site.node.name,param2=site.node.param2 or 0}
		job.build_phase, job.before = nil, nil
		job.target = job.build_item and api._copy(site.standing) or api._copy(site.pos)
	end
end

local function ensure_count(inventory, name, wanted)
	if not core.registered_items[name] then return end
	local count = 0
	for _, value in ipairs(inventory:get_list("main") or {}) do
		local stack = ItemStack(value)
		if stack:get_name() == name then count = count + stack:get_count() end
	end
	if count < wanted then inventory:add_item("main", ItemStack(name .. " " .. (wanted-count))) end
end

function api.queue_bootstrap_stockpile(village_id, recovery_resident)
	local village = village_view(village_id, {
		"bootstrap_home", "bootstrap_stockpile_avoided",
		"bootstrap_stockpile_pending", "bootstrap_stockpile_recovery",
		"bootstrap_stockpile_resident", "boundary", "jobs", "meeting",
		"projects", "residents", "resource_areas", "sector_approach_bounds",
		"sectors", "setup_actor", "stockpile"})
	local resident_id = recovery_resident or FIRST_RESIDENT
	local resident = village and village.residents and village.residents[resident_id]
	local actor = village and village.setup_actor
	if not village or not resident or type(actor) ~= "string" or actor == "" or
			not village.stockpile or not core.registered_items[NODE] then
		return nil, "starter stockpile setup is unavailable"
	end
	-- A live placement owns its location and cargo journal. In particular, a
	-- prepared placement may already have consumed the starter item. Repeated
	-- bootstrap retries must neither mint another item nor move its project.
	for _, project in pairs(village.projects or {}) do
		if project.managed_adapter == ADAPTER and not project.complete then
			for _, job in ipairs(village.jobs or {}) do
				if job.kind == "build" and tostring(job.project) == tostring(project.id) then
					return job.id
				end
			end
			-- Admission can be interrupted after saving the project. Its origin
			-- is authoritative until normal build recovery can queue its step.
			if not project.origin or not api.near(village.stockpile, project.origin, 0.01) then
				return nil, "starter stockpile project location is inconsistent"
			end
			return api.queue_build(village_id, tostring(project.id), actor, ADAPTER)
		end
	end
	local inventory = api._copy(resident.inventory or {})
	local has_stockpile = api.resident_inventory_item_count(resident, NODE) > 0 or
		ItemStack(resident.carried or ""):get_name() == NODE
	if not has_stockpile then
		if recovery_resident then return nil, "survivor has no stockpile item" end
		local stored = false
		for index = 1, api.resident_inventory_size or 8 do
			if ItemStack(inventory[index] or ""):is_empty() then
				inventory[index] = ItemStack(NODE):to_string()
				stored = true
				break
			end
		end
		if not stored then return nil, "first resident has no starter inventory slot" end
		resident.inventory = inventory
	end
	local site = recovery_resident and site_candidate(village, village.stockpile) or
		(not recovery_resident and find_site(village, village.stockpile))
	if not site then return nil, "no safe starter stockpile site found within 16 nodes" end
	local previous_stockpile, previous_home = village.stockpile, village.bootstrap_home
	apply_site(village, nil, nil, site)
	village.bootstrap_stockpile_pending = true
	village.bootstrap_stockpile_resident = resident_id
	village.bootstrap_stockpile_recovery = recovery_resident and true or false
	if type(core.native_village_store_set_village_fields) ~= "function" or
			not core.native_village_store_set_village_fields(village_id, {
				stockpile=village.stockpile, bootstrap_home=village.bootstrap_home,
				bootstrap_stockpile_pending=true,
				bootstrap_stockpile_resident=resident_id,
				bootstrap_stockpile_recovery=recovery_resident and true or false}) then
		village.stockpile, village.bootstrap_home = previous_stockpile, previous_home
		return nil, "could not save starter stockpile cargo"
	end

	village = village_view(village_id, {"jobs", "projects", "stockpile"})
	local project_id
	for id, project in pairs(village and village.projects or {}) do
		if project.managed_adapter == ADAPTER and not project.complete then
			project_id = tostring(project.id or id)
			break
		end
	end
	local job_id
	if project_id then
		for _, job in ipairs(village.jobs or {}) do
			if job.kind == "build" and tostring(job.project) == project_id then
				job_id = job.id
				break
			end
		end
		if not job_id then job_id = api.queue_build(village_id, project_id, actor, ADAPTER) end
	else
		job_id = api.add_build_project(village_id, TEMPLATE, village.stockpile, actor, 0,
			nil, ADAPTER, definition, recovery_resident and true or nil)
	end
	if not job_id then return nil, "could not queue starter stockpile placement" end

	local job = core.native_village_store_job_fields(village_id, job_id,
		{"kind", "managed_adapter"})
	if job and job.kind == "build" and
			tostring(job.managed_adapter) == ADAPTER then
		if not core.native_village_store_set_job_fields(village_id, job_id,
					{resident=resident_id, priority=100}) then
			return nil, "could not assign starter stockpile to first resident"
		end
		core.log("action", "[fm_villagers] event=bootstrap_stockpile_queued village=" ..
			tostring(village_id) .. " resident=" .. resident_id ..
			" job=" .. tostring(job_id) .. " pos=" .. core.pos_to_string(village.stockpile))
		return job_id
	end
	return nil, "starter stockpile build job disappeared"
end

-- Convert a carried trunk using its actual registered hand-crafting recipe.
-- Both inputs and outputs live in the village record, so one save commits
-- the conversion without crossing a map or stockpile inventory boundary.
local function craft_survivor_planks(village, resident, resident_id)
	if type(core.get_craft_result) ~= "function" or type(core.get_item_group) ~= "function" then
		return false
	end
	local inventory = api._copy(resident.inventory or {})
	for index=0,api.resident_inventory_size or 8 do
		local source = ItemStack(index == 0 and (resident.carried or "") or inventory[index] or "")
		if not source:is_empty() and core.get_item_group(source:get_name(), "tree") > 0 then
			local input = source:take_item(1)
			local result, remaining = core.get_craft_result({method="normal",width=1,items={input}})
			local output = result and ItemStack(result.item or "")
			local clean = remaining and type(remaining.items) == "table"
			for _, stack in ipairs(clean and remaining.items or {}) do
				if not ItemStack(stack):is_empty() then clean = false; break end
			end
			if clean and output and not output:is_empty() and
					core.get_item_group(output:get_name(), "wood") > 0 then
				if index > 0 then inventory[index] = source:to_string() end
				for slot=1,api.resident_inventory_size or 8 do
					local stack = ItemStack(inventory[slot] or "")
					if not stack:is_empty() then
						output = stack:add_item(output)
						inventory[slot] = stack:to_string()
					end
					if output:is_empty() then break end
				end
				if not output:is_empty() then
					for slot=1,api.resident_inventory_size or 8 do
						if ItemStack(inventory[slot] or ""):is_empty() then
							inventory[slot] = output:to_string()
							output = ItemStack("")
							break
						end
					end
				end
				local recovery_wood = ItemStack(resident.bootstrap_recovery_wood or "")
				if not output:is_empty() and recovery_wood:is_empty() then
					recovery_wood, output = output, ItemStack("")
				elseif not output:is_empty() and recovery_wood:get_name() == output:get_name() then
					output = recovery_wood:add_item(output)
				end
				if not output:is_empty() then return false end
				local old, old_carry = resident.inventory, resident.carried
				local old_recovery_wood = resident.bootstrap_recovery_wood
				resident.inventory = inventory
				if recovery_wood:is_empty() then
					resident.bootstrap_recovery_wood = nil
				else
					resident.bootstrap_recovery_wood = recovery_wood:to_string()
				end
				if index == 0 then resident.carried = source:to_string() end
				if type(core.native_village_store_set_resident_fields) ~= "function" or
						not core.native_village_store_set_resident_fields(village.id,
							resident_id, {inventory=resident.inventory,
								carried=resident.carried,
								bootstrap_recovery_wood=resident.bootstrap_recovery_wood or false}) then
					resident.inventory, resident.carried = old, old_carry
					resident.bootstrap_recovery_wood = old_recovery_wood
					return false
				end
				return true
			end
		end
	end
	return false
end

local function craft_survivor_stockpile(village, resident, resident_id)
	if type(core.get_craft_result) ~= "function" or type(core.get_item_group) ~= "function" then
		return false
	end
	local inventory = api._copy(resident.inventory or {})
	local ingredients, cells = {}, {1,2,3,4,6,7,8,9}
	local recovery_wood = ItemStack(resident.bootstrap_recovery_wood or "")
	for i=1,9 do ingredients[i] = ItemStack("") end
	local selected = 0
	for slot=1,api.resident_inventory_size or 8 do
		local stack = ItemStack(inventory[slot] or "")
		if core.get_item_group(stack:get_name(), "wood") > 0 then
			while selected < 8 and not stack:is_empty() do
				selected = selected + 1
				ingredients[cells[selected]] = stack:take_item(1)
			end
			inventory[slot] = stack:to_string()
		end
		if selected == 8 then break end
	end
	while selected < 8 and not recovery_wood:is_empty() do
		selected = selected + 1
		ingredients[cells[selected]] = recovery_wood:take_item(1)
	end
	if selected ~= 8 then return false end
	local result, remaining = core.get_craft_result({method="normal",width=3,items=ingredients})
	local output = result and ItemStack(result.item or "")
	if not output or output:get_name() ~= NODE or output:get_count() ~= 1 or
			not remaining or type(remaining.items) ~= "table" then return false end
	for _, value in ipairs(remaining.items) do
		if not ItemStack(value):is_empty() then return false end
	end
	local slot
	for i=1,api.resident_inventory_size or 8 do
		if ItemStack(inventory[i] or ""):is_empty() then slot = i; break end
	end
	local old_inventory, old_carry = resident.inventory, resident.carried
	local old_recovery_wood = resident.bootstrap_recovery_wood
	if slot then
		inventory[slot] = output:to_string()
		resident.inventory = inventory
	elseif ItemStack(resident.carried or ""):is_empty() then
		-- The eight-slot resident inventory can stay full when wood stacks have
		-- spare capacity. Keep the crafted bootstrap block in the separate carry
		-- slot so a survivor never waits for a slot that crafting cannot free.
		resident.inventory = inventory
		resident.carried = output:to_string()
	else
		return false
	end
	if recovery_wood:is_empty() then
		resident.bootstrap_recovery_wood = nil
	else
		resident.bootstrap_recovery_wood = recovery_wood:to_string()
	end
	if not core.native_village_store_set_resident_fields(village.id, resident_id,
				{inventory=resident.inventory, carried=resident.carried,
					bootstrap_recovery_wood=resident.bootstrap_recovery_wood or false}) then
		resident.inventory, resident.carried = old_inventory, old_carry
		resident.bootstrap_recovery_wood = old_recovery_wood
		return false
	end
	return true
end

local function stash_carried_recovery_wood(village, resident, resident_id)
	if type(core.get_item_group) ~= "function" then return false end
	local carried = ItemStack(resident.carried or "")
	if carried:is_empty() or core.get_item_group(carried:get_name(), "wood") <= 0 then
		return false
	end
	local stored = ItemStack(resident.bootstrap_recovery_wood or "")
	if not stored:is_empty() and stored:get_name() ~= carried:get_name() then return false end
	local leftover
	if stored:is_empty() then
		stored, leftover = carried, ItemStack("")
	else
		leftover = stored:add_item(carried)
	end
	if not leftover:is_empty() then return false end
	local old_carried, old_stored = resident.carried, resident.bootstrap_recovery_wood
	resident.carried = ""
	resident.bootstrap_recovery_wood = stored:to_string()
	if not core.native_village_store_set_resident_fields(village.id, resident_id,
				{carried="", bootstrap_recovery_wood=stored:to_string()}) then
		resident.carried, resident.bootstrap_recovery_wood = old_carried, old_stored
		return false
	end
	return true
end

local function queue_survivor_wood(village, resident_id, object)
	if type(api.find_auto_woodlot) ~= "function" or
			type(api.find_reachable_standing) ~= "function" or
		type(api.queue_gather) ~= "function" then
		return nil, "wood gathering helpers are unavailable"
	end
	for _, job in ipairs(village.jobs or {}) do
		if job.stockpile_recovery_wood then return job.id end
	end
	local origin = object:get_pos()
	if not origin then return nil, "survivor position is unavailable" end
	-- Keep using the exposed trunk of the same tree after a dig. Starting the
	-- incremental survey after its previous cursor can otherwise leave the
	-- survivor waiting for an entire distant search before finding it again.
	local area
	for _, current in ipairs(village.resource_areas or {}) do
		if current.id == "stockpile_recovery_wood" and current.kind == "wood" and
				type(current.item) == "string" and current.min and current.max then
			for y=current.max.y,current.min.y+1,-1 do
				local p = {x=current.min.x,y=y,z=current.min.z}
				local node = core.get_node_or_nil(p)
				local below = core.get_node_or_nil({x=p.x,y=y-1,z=p.z})
				if node and below and node.name == current.item and below.name == current.item then
					area = api._copy(current)
					area.max.y = y
					break
				end
			end
			break
		end
	end
	area = area or api.find_auto_woodlot(village.meeting, village.setup_actor, nil, true)
	if not area or not area.min or not area.max or not area.item then
		return nil, "no reachable woodlot was found"
	end
	local work = {x=area.min.x,y=area.max.y,z=area.min.z}
	local node = core.get_node_or_nil(work)
	local below = core.get_node_or_nil({x=work.x,y=work.y-1,z=work.z})
	if not node or node.name ~= area.item or not below or below.name ~= node.name or
			core.is_protected(work, village.setup_actor) or core.is_protected(work, "") then
		return nil, "selected woodlot has no exposed safe trunk node"
	end
	area.id = "stockpile_recovery_wood"
	local areas = {}
	for _, current in ipairs(village.resource_areas or {}) do
		if current.id ~= area.id then areas[#areas+1] = api._copy(current) end
	end
	if #areas >= (api.MAX_RESOURCE_AREAS or 32) then
		return nil, "resource area limit prevents wood recovery"
	end
	areas[#areas+1] = area
	if not api.set_resource_areas(village.id, areas) then
		return nil, "wood recovery area could not be saved"
	end
	-- The worker can stop short of its path target. A diagonal or two-node
	-- standing position may pass site validation but leave the exposed trunk
	-- outside the actual digging reach when the movement task completes.
	local function reachable_wood_stance(candidate)
		-- The worker can stop short of its path target. Leave room inside the
		-- shared worksite's larger interaction radius so this remains reachable
		-- from the resident's actual collision-box position after movement.
		local dx, dy, dz = work.x-candidate.x, work.y-candidate.y, work.z-candidate.z
		if dy > 0 then dy = math.max(0, dy-1) end
		return dx*dx+dy*dy+dz*dz <= 2.25 and
			(candidate.x ~= work.x or candidate.z ~= work.z) and
			api.inspect_resource_site(village.id, area.id, work, candidate,
				{name=node.name,param2=node.param2 or 0}) ~= nil
	end
	local candidates = api.find_standing_candidates and
		api.find_standing_candidates(work, village.setup_actor, 2,
			reachable_wood_stance, 2)
	if candidates then
		table.sort(candidates, function(a, b)
			return (a.x-origin.x)^2+(a.y-origin.y)^2+(a.z-origin.z)^2 <
				(b.x-origin.x)^2+(b.y-origin.y)^2+(b.z-origin.z)^2
		end)
	end
	local standing = candidates and api.find_reachable_candidate and
		api.find_reachable_candidate(origin, candidates, 1, 2) or
		api.find_reachable_standing(origin, work, village.setup_actor, 2,
			nil, reachable_wood_stance, 1, 2, 1)
	if not standing then
		return nil, "no reachable standing cell is close enough to the trunk"
	end
	local job_id = api.queue_gather(village.id, area.id, work, standing, node.name, true, node.name)
	if not job_id then return nil, "wood recovery job was rejected" end
	local job = core.native_village_store_job_fields(village.id, job_id,
		{"kind", "managed_adapter"})
	if job then
		if core.native_village_store_set_job_fields(village.id, job_id, {
					resident=resident_id, priority=100,
					stockpile_recovery_wood=true}) then
			return job_id
		end
		return nil, "wood recovery job ownership could not be saved"
	end
	return nil, "wood recovery job disappeared after queueing"
end

-- Recover a destroyed store when a surviving resident holds or can craft its item.
-- Preserve the old location, since other jobs and transfer journals refer to it.
function api.plan_destroyed_stockpile_recovery(village_id)
	local village = core.native_village_store_fields(village_id, {
		"alarm", "bootstrap_home", "bootstrap_stockpile_avoided",
		"bootstrap_stockpile_pending", "bootstrap_stockpile_recovery",
		"bootstrap_stockpile_resident", "boundary", "jobs", "meeting",
		"projects", "resource_areas", "residents", "sector_approach_bounds",
		"sectors", "setup_actor", "stockpile"})
	if not village or not village.stockpile or not village.setup_actor then return end
	if village.bootstrap_stockpile_pending then
		if village.bootstrap_stockpile_recovery then
			return api.queue_bootstrap_stockpile(village_id, village.bootstrap_stockpile_resident)
		end
		return
	end
	local node = api.is_safe_node_position(village.stockpile) and
		core.get_node_or_nil(village.stockpile)
	if not node or node.name == "ignore" then return end
	if node.name == NODE then
		for resident_id, resident in pairs(village.residents or {}) do
			local recovery_wood = ItemStack(resident.bootstrap_recovery_wood or "")
			if not recovery_wood:is_empty() and not resident.transfer and
					(resident.carried or "") == "" then
				local old_carried, old_recovery_wood = resident.carried,
					resident.bootstrap_recovery_wood
				resident.carried = recovery_wood:to_string()
				resident.bootstrap_recovery_wood = nil
				if not core.native_village_store_set_resident_fields(village_id,
							resident_id, {carried=resident.carried,
								bootstrap_recovery_wood=false}) then
					resident.carried, resident.bootstrap_recovery_wood = old_carried,
						old_recovery_wood
					return nil, "could not release recovery wood for delivery"
				end
				return nil, "recovery wood is ready for stockpile delivery"
			end
		end
		return
	end
	for _, resident in pairs(village.residents or {}) do
		if resident.transfer then return nil, "stockpile transfer needs reconciliation" end
	end
	for resident_id, resident in pairs(village.residents or {}) do
		local object = api.get_active_resident(village_id, resident_id)
		local carry = ItemStack(resident.carried or "")
		if object and not api.is_resident_busy(village_id, resident_id) then
			local has_item = carry:get_name() == NODE or
				api.resident_inventory_item_count(resident, NODE) > 0
			if not has_item and core.get_item_group(carry:get_name(), "wood") > 0 and
					stash_carried_recovery_wood(village, resident, resident_id) then
				-- Move recovery-only wood into its saved buffer so the worker can
				-- gather another trunk even when every inventory slot is occupied.
				carry = ItemStack(resident.carried or "")
			end
			if not has_item and (carry:is_empty() or
					core.get_item_group(carry:get_name(), "tree") > 0) then
				has_item = craft_survivor_stockpile(village, resident, resident_id)
				if not has_item and craft_survivor_planks(village, resident, resident_id) then
					-- Reload on the next pass before crafting the stockpile itself.
					return nil, "survivor crafted planks for stockpile recovery"
				end
				if not has_item and (resident.carried or "") == "" then
					local wood_job, wood_reason = queue_survivor_wood(village, resident_id, object)
					if wood_job then return wood_job end
					if wood_reason then
						return nil, "stockpile wood recovery: " .. wood_reason
					end
				end
			end
			if has_item then return api.queue_bootstrap_stockpile(village_id, resident_id) end
		end
	end
	return nil, "destroyed stockpile requires a stockpile item or eight wood in a survivor inventory"
end

function api.retarget_bootstrap_stockpile(village_id, resident_id, lease, object)
	local village = api._load(village_id)
	local job
	if not village or not village.bootstrap_stockpile_pending or
			resident_id ~= (village.bootstrap_stockpile_resident or FIRST_RESIDENT) or
			type(lease) ~= "table" or not api.has_job_lease(village_id, resident_id,
				lease.job_id, lease.token) then return false end
	for _, candidate in ipairs(village.jobs or {}) do
		if candidate.id == lease.job_id and candidate.kind == "build" and
				candidate.managed_adapter == ADAPTER then job = candidate; break end
	end
	local project = job and village.projects and village.projects[job.project]
	if not project or project.complete then return false end
	if village.bootstrap_stockpile_recovery then return false end
	local old_village, old_job = api._copy(village), api._copy(job)
	village.bootstrap_stockpile_avoided = village.bootstrap_stockpile_avoided or {}
	local failed_site = job.work_pos
	village.bootstrap_stockpile_avoided[failed_site.x .. ":" .. failed_site.y .. ":" ..
		failed_site.z] = true
	local site = find_site(village, village.meeting or village.stockpile, nil, object)
	if not site then
		api._save(village)
		core.log("warning", "[fm_villagers] event=bootstrap_stockpile_site_unavailable village=" ..
			tostring(village_id) .. " job=" .. tostring(job.id))
		return false
	end
	apply_site(village, project, job, site)
	if job.goal_key and api.attach_build_job_goal then
		project.template_version = (project.template_version or 1) + 1
		job.goal_key, job.goal_step = nil, nil
		job.goal_revision, job.goal_step_revision = nil, nil
		local linked = api.attach_build_job_goal(village, job)
		if not linked then
			api._save(old_village)
			return false
		end
	end
	if not api._save(village) then return false end
	local target = api._copy(job.target)
	if object and api.retarget_build and not api.retarget_build(object, target,
			village_id, resident_id) then
		api._save(old_village)
		return false
	end
	for _, worker in ipairs(api._active_workers or {}) do
		local travel = worker.travel
		if travel and travel.village == village_id and travel.job and
				travel.job.id == job.id then
			travel.job = api._copy(job)
			travel.job.target = api._copy(target)
		end
	end
	core.log("action", "[fm_villagers] event=bootstrap_stockpile_retargeted village=" ..
		tostring(village_id) .. " resident=" .. tostring(resident_id) ..
		" from=" .. core.pos_to_string(old_job.work_pos) ..
		" to=" .. core.pos_to_string(site.pos))
	return true
end

function api.complete_bootstrap_stockpile(village, project, job)
	if not village or not project or project.managed_adapter ~= ADAPTER then return true end
	if not job or not job.work_pos or not api.near(job.work_pos, village.stockpile, 0.01) then
		return false, "starter stockpile placement does not match the village site"
	end
	local node = api.is_safe_node_position(village.stockpile) and
		core.get_node_or_nil(village.stockpile)
	if not node or node.name ~= NODE then return false, "resident stockpile placement is missing" end
	local actor = village.setup_actor
	local stock_def = core.registered_nodes[NODE]
	if not stock_def then return false, "stockpile node definition is unavailable" end
	local inventory = core.get_meta(village.stockpile):get_inventory()
	if inventory:get_size("main") == 0 and stock_def.on_construct then
		stock_def.on_construct(village.stockpile)
	end
	if inventory:get_size("main") ~= 32 then return false, "placed stockpile inventory is invalid" end
	local bound, bind_error = api.bind_stockpile(village.id, actor)
	if not bound then return false, bind_error or "placed stockpile could not be bound" end

	if village.bootstrap_stockpile_recovery then
		local still_used = false
		for _, pending in ipairs(village.jobs or {}) do
			if pending.area_id == "stockpile_recovery_wood" then still_used = true; break end
		end
		if not still_used then
			for index = #(village.resource_areas or {}), 1, -1 do
				if village.resource_areas[index].id == "stockpile_recovery_wood" then
					table.remove(village.resource_areas, index)
				end
			end
		end
		village.bootstrap_stockpile_pending = nil
		village.bootstrap_stockpile_resident = nil
		village.bootstrap_stockpile_recovery = nil
		village.bootstrap_stockpile_avoided = nil
		return true
	end
	local wood = village.building_wood or "default:wood"
	local house = api._house_plank_templates and api._house_plank_templates[wood]
	local materials = house and api.get_template_materials(house)
	if not materials then return false, "starter house materials are unavailable" end
	for name, count in pairs(materials) do ensure_count(inventory, name, count * 3) end
	for _, supply in ipairs({{"farming:bread",18}, {"farming:seed_wheat",6},
		{"farming:hoe_wood",1}, {"default:pick_wood",1},
		{"default:axe_wood",1}, {"default:torch",4},
		{"default:furnace",1}, {"default:coal_lump",4}, {"default:water_source",1},
		{"default:gravel",4}, {"default:stone",4}, {"default:sapling",2}}) do
		ensure_count(inventory, supply[1], supply[2])
	end
	for _, area in ipairs(village.resource_areas or {}) do
		if area.kind == "wood" and area.sapling then ensure_count(inventory, area.sapling, 2) end
	end
	village.bootstrap_stockpile_pending = nil
	village.bootstrap_stockpile_resident = nil
	village.bootstrap_stockpile_ready = true
	village.bootstrap_stockpile_avoided = nil
	core.log("action", "[fm_villagers] event=bootstrap_stockpile_placed village=" ..
		tostring(village.id) .. " resident=" .. tostring(job.resident) ..
		" pos=" .. core.pos_to_string(village.stockpile))
	return true
end
