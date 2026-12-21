-- Default Game gather adapter: trim exposed upper trunks and quarry approved
-- stone faces. The normal node dig path produces the registered drops.
local api = freeminer_villagers
if not core.get_modpath("default") then return end

local trunks = {
	["default:tree"] = true,
	["default:jungletree"] = true,
	["default:pine_tree"] = true,
	["default:acacia_tree"] = true,
	["default:aspen_tree"] = true,
}
-- The Default Game adapter only mines ore exposed to the air inside an
-- explicitly approved stone resource area. The drop item is the stockpile
-- shortage key and is still produced by the node's normal on_dig callback.
local ores = {
	["default:coal_lump"] = "default:stone_with_coal",
	["default:iron_lump"] = "default:stone_with_iron",
	["default:copper_lump"] = "default:stone_with_copper",
	["default:tin_lump"] = "default:stone_with_tin",
	["default:gold_lump"] = "default:stone_with_gold",
	["default:mese_crystal"] = "default:stone_with_mese",
	["default:diamond"] = "default:stone_with_diamond",
}
-- Harvest only explicitly mapped Default Game wild food nodes. Their normal
-- on_dig callbacks preserve the registered drops and any regrowth behavior.
local wild_food_nodes = {
	["default:apple"] = "default:apple",
	["default:blueberries"] = "default:blueberry_bush_leaves_with_berries",
	["flowers:mushroom_brown"] = "flowers:mushroom_brown",
}
local wild_resource_nodes = {}
local wild_resource_drops = {}
local wild_resource_fallback = {}
local function register_wild_resource(node, drop, fallback)
	if core.registered_nodes[node] and core.registered_items[drop] then
		wild_resource_nodes[node] = drop
		wild_resource_drops[node] = drop
		if fallback then wild_resource_fallback[node] = true end
	end
end
if core.registered_nodes["farming:cotton_wild"] and
		core.registered_items["farming:seed_cotton"] then
	register_wild_resource("farming:cotton_wild", "farming:seed_cotton")
	-- Farming also gives junglegrass a rare cotton-seed drop. Keep it as a
	-- fallback so non-savanna villages can bootstrap cotton production.
	register_wild_resource("default:junglegrass", "farming:seed_cotton", true)
end
local wild_food_drops = {}
for drop, node in pairs(wild_food_nodes) do
	if core.registered_nodes[node] and core.registered_items[drop] then
		wild_food_drops[node] = drop
	else
		wild_food_nodes[drop] = nil
	end
end
-- Mods may opt in additional regrowing or otherwise sustainable forage nodes
-- by assigning fm_villager_wild_food to the node. Accept only registered
-- edible drops and keep using the node's normal dig callback below.
local wild_food_groups = {
	food=true, food_apple=true, food_berry=true, food_blueberries=true,
	food_bread=true, food_meat=true, food_mushroom=true,
}
core.register_on_mods_loaded(function()
	local names = {}
	for name in pairs(core.registered_nodes) do names[#names + 1] = name end
	table.sort(names)
	local added = 0
	for _, node_name in ipairs(names) do
		local definition = core.registered_nodes[node_name]
		if added < 256 and definition and definition.on_dig and
				core.get_item_group(node_name, "fm_villager_wild_food") > 0 then
			local ok, drops = pcall(core.get_node_drops, node_name)
			if ok and type(drops) == "table" and #drops == 1 then
				local item_name = ItemStack(drops[1]):get_name()
				if core.registered_items[item_name] then
					for group in pairs(wild_food_groups) do
						if core.get_item_group(item_name, group) > 0 then
							if not wild_food_nodes[item_name] then
								wild_food_nodes[item_name] = node_name
								wild_food_drops[node_name] = item_name
								added = added + 1
							end
							break
						end
					end
				end
			end
		end
	end
	if added > 0 then
		core.log("info", "[freeminer_villagers] enabled " .. added ..
				" explicitly opted-in wild food nodes")
	end
end)

function api.get_wild_food_nodes()
	local result = {}
	for node, drop in pairs(wild_food_drops) do
		result[#result + 1] = {node=node, drop=drop}
	end
	table.sort(result, function(a, b)
		if a.node ~= b.node then return a.node < b.node end
		return a.drop < b.drop
	end)
	return result
end

function api.get_wild_resource_nodes()
	local result = {}
	for node, drop in pairs(wild_resource_nodes) do
		result[#result + 1] = {node=node, drop=drop,
			fallback=wild_resource_fallback[node] == true}
	end
	table.sort(result, function(a, b)
		if a.node ~= b.node then return a.node < b.node end
		return a.drop < b.drop
	end)
	return result
end
local ore_drops = {}
for drop, node in pairs(ores) do
	if core.registered_nodes[node] and core.registered_items[drop] then
		ore_drops[node] = drop
	else
		ores[drop] = nil
	end
end
api.gallery_ore_drops = ore_drops

local function stable_mining_support(node)
	if not node or node.name == "ignore" then return false end
	if type(node.stable_support) == "boolean" then return node.stable_support end
	local def = core.registered_nodes[node.name]
	return def and def.walkable and (def.damage_per_second or 0) <= 0 and
			(def.liquidtype == nil or def.liquidtype == "none") and
			core.get_item_group(node.name, "falling_node") <= 0 and
			core.get_item_group(node.name, "water") <= 0 and
			core.get_item_group(node.name, "lava") <= 0
end

local function resource_standing_allowed(village, area_id, work, standing)
	if api.resource_standing_allowed then
		return api.resource_standing_allowed(village, area_id, work, standing)
	end
	return api.in_approved_area(village, standing, area_id)
end

local function approved_stone_standing(village, area, work, standing)
	if api.in_approved_area(village, standing, area.id) then return true end
	-- A quarry area often ends at the surface stone. Let a miner stand on that
	-- top face one node above the registered area, while keeping the mined node
	-- and the horizontal stance coordinates inside the approved quarry.
	return area.kind == "stone" and work.y == area.max.y and
		standing.y == area.max.y + 1 and standing.x == work.x and
		standing.z == work.z and work.x >= area.min.x and work.x <= area.max.x and
		work.z >= area.min.z and work.z <= area.max.z
end

local function survey_probe(probes, key, pos)
	if probes then return probes[key] end
	return core.get_node_or_nil(pos)
end

local started = setmetatable({}, {__mode = "k"})
local survey_state = {}
local pending_gather_rankings = {}
local next_gather_ranking = 0

local function build_has_resident_material(village, village_id, job)
	if job.kind ~= "build" or not api.build_material_available then return false end
	for resident_id in pairs(village.residents or {}) do
		if (not job.resident or job.resident == resident_id) and
				(not job.assigned_resident or job.assigned_resident == resident_id) and
				api.build_material_available(job, village_id, resident_id) then return true end
	end
	return false
end

local function connect_gather_prerequisites(village_id, actor, item, gather_id)
	if not api.link_existing_job_prerequisite or type(api._load) ~= "function" or
			type(api.get_stockpile) ~= "function" or
			type(api.get_stockpile_slot_locks) ~= "function" then return end
	local village = api._load(village_id)
	local stock = api.get_stockpile(village_id, actor)
	local locks = stock and api.get_stockpile_slot_locks(village_id, actor)
	if not village or not stock or not locks then return end
	local available = 0
	for index, value in ipairs(stock) do
		if not locks[index] then
			local stack = ItemStack(value)
			if stack:get_name() == item then available = available + stack:get_count() end
		end
	end
	local parents = {}
	for _, job in ipairs(village and village.jobs or {}) do
		if job.id ~= gather_id and job.actor == actor then
			local required = job.kind == "build" and job.item == item and
				not job.build_item and 1 or 0
			if required > 0 and build_has_resident_material(village, village_id, job) then
				required = 0
			end
			if job.kind == "process" or job.kind == "cook" then
				local inputs = type(job.inputs) == "table" and job.inputs or {}
				required = tonumber(inputs[item]) or
					(job.input == item and (tonumber(job.input_count) or 1) or 0)
				if job.processed or job.processing_phase or job.input_item then
					required = 0
				end
			end
			local missing = math.max(0, required - available)
			if missing > 0 then
				local gather_ids = {}
				for _, candidate in ipairs(village.jobs or {}) do
					if candidate.kind == "gather" and candidate.actor == actor and
							candidate.drop_name == item then
						gather_ids[#gather_ids + 1] = candidate.id
					end
				end
				table.sort(gather_ids)
				for index = 1, math.min(missing, #gather_ids) do
					if gather_ids[index] == gather_id then
						parents[#parents + 1] = job.id
						break
					end
				end
			end
		end
	end
	table.sort(parents)
	for _, parent_id in ipairs(parents) do
		api.link_existing_job_prerequisite(village_id, parent_id, gather_id)
	end
end

local function connect_pending_gather_prerequisites(village_id, village)
	for _, job in ipairs(village.jobs or {}) do
		if job.kind == "gather" and job.actor and job.drop_name then
			connect_gather_prerequisites(village_id, job.actor, job.drop_name, job.id)
		end
	end
	if type(api._load) ~= "function" or type(api.get_stockpile) ~= "function" or
			type(api.get_stockpile_slot_locks) ~= "function" then return end
	village = api._load(village_id)
	if not village then return end
	local stock_counts = {}
	local function available_count(actor, item)
		local key = actor .. "\0" .. item
		if stock_counts[key] ~= nil then return stock_counts[key] end
		local stacks = api.get_stockpile(village_id, actor)
		local locks = stacks and api.get_stockpile_slot_locks(village_id, actor)
		if not stacks or not locks then return nil end
		local count = 0
		for index, value in ipairs(stacks) do
			if not locks[index] then
				local stack = ItemStack(value)
				if stack:get_name() == item then count = count + stack:get_count() end
			end
		end
		stock_counts[key] = count
		return count
	end
	local changed = {}
	for _, parent in ipairs(village.jobs or {}) do
		local required = {}
		if parent.kind == "build" and not parent.build_item and
				type(parent.item) == "string" then
			required[parent.item] = 1
		elseif (parent.kind == "process" or parent.kind == "cook") and
				not parent.processed and not parent.processing_phase and
				not parent.input_item then
			if type(parent.inputs) == "table" then
				for item, amount in pairs(parent.inputs) do
					if type(item) == "string" and type(amount) == "number" and amount > 0 then
						required[item] = amount
					end
				end
			elseif type(parent.input) == "string" then
				required[parent.input] = tonumber(parent.input_count) or 1
			end
		end
		if next(required) and type(parent.actor) == "string" and
				type(parent.depends_on) == "table" then
			local clean, removed = {}, false
			for _, child_id in ipairs(parent.depends_on) do
				local child
				for _, candidate in ipairs(village.jobs) do
					if candidate.id == child_id then child = candidate; break end
				end
				local item = child and child.kind == "gather" and
					child.actor == parent.actor and child.drop_name
				local available = item and required[item] and
					available_count(parent.actor, item)
				if item and required[item] and
						build_has_resident_material(village, village_id, parent) then
					available = math.max(available or 0, required[item])
				end
				if item and required[item] and available and available >= required[item] then
					removed = true
				else
					clean[#clean + 1] = child_id
				end
			end
			if removed then
				changed[#changed + 1] = {job=parent, previous=parent.depends_on}
				parent.depends_on = clean
			end
		end
	end
	if #changed > 0 and not api._save(village) then
		for _, entry in ipairs(changed) do entry.job.depends_on = entry.previous end
	end
end

-- One bounded survey per call. Stone, exposed mapped ores, and wood use normal
-- Default Game node drops.
function api.plan_default_gather(village_id)
	local village = api.get(village_id)
	if not village then return nil, "unknown village" end
	connect_pending_gather_prerequisites(village_id, village)
	local current_time = core.get_us_time() / 1000000
	local pending = pending_gather_rankings[village_id]
	if pending then
		if pending.expires > current_time then
			return nil, "gather ranking pending"
		end
		if pending.job and pending.job.cancel then pending.job:cancel() end
		pending_gather_rankings[village_id] = nil
	end
	if village.quarry_gallery then
		if not api.plan_gallery_mining_step then
			return nil, "gallery mining planner unavailable"
		end
		return api.plan_gallery_mining_step(village_id, village)
	end
	local areas = {}
	for _, area in ipairs(village.resource_areas or {}) do
		-- Stockpile-start villages use the managed lumber planner, which
		-- reserves a sapling and journals replanting for the whole tree.
		if (area.kind == "stone" and area.id ~= api.quarry_descent_area_id) or area.kind == "wild_food" or
				(area.kind == "wood" and not village.stockpile_start) then
			areas[#areas + 1] = area
		end
	end
	if #areas == 0 then return nil, "no supported resource area" end
	local state = survey_state[village_id] or {area=1, cursor=0}
	if state.area > #areas then state = {area=1, cursor=0} end
	survey_state[village_id] = state
	local area = areas[state.area]
	local shortages, stock_error = api.get_stock_shortages(village_id, area.actor)
	if type(shortages) ~= "table" then
		state.cursor = 0
		state.area = state.area % #areas + 1
		return nil, stock_error or "stockpile unavailable"
	end
	local wanted = {}
	local urgency = {}
	for _, shortage in ipairs(shortages) do
		if type(shortage) == "table" and type(shortage.name) == "string" then
			local unmet = api.unmet_stock_count(shortage)
			local desired = type(shortage.desired) == "number" and
					shortage.desired == shortage.desired and shortage.desired > 0 and
					shortage.desired ~= math.huge and shortage.desired or math.max(1, unmet)
			local fraction = unmet / desired
			local priority = unmet > 0 and
				math.min(100, 30 + math.ceil(70 * math.min(1, fraction))) or 15
			-- Leave headroom for survival work such as planting and tool pickup;
			-- harvesting with cargo is independently protected at priority 100.
			if not api.is_food_resource(shortage.name) then
				priority = math.min(80, priority)
			end
			urgency[shortage.name] = priority
			local node_name = area.kind == "stone" and
				(shortage.name == "default:cobble" and "default:stone" or
					shortage.name == "default:gravel" and "default:gravel" or
					ores[shortage.name]) or
					(area.kind == "wood" and trunks[shortage.name] and shortage.name) or
					(area.kind == "wild_food" and
					wild_food_nodes[shortage.name])
			if node_name and shortage.pending_transfers == 0 then
				wanted[node_name] = unmet
			end
			if area.kind == "wild_food" and shortage.pending_transfers == 0 then
				for resource_node, drop in pairs(wild_resource_nodes) do
					if drop == shortage.name then wanted[resource_node] = unmet end
				end
			end
		end
	end
	local priorities_ok, priorities_error =
			api.update_gather_priorities(village_id, area.id, urgency)
	if not priorities_ok then
		return nil, priorities_error or "could not refresh gather priorities"
	end
	local gathering = 0
	for _, job in ipairs(village.jobs) do
		if job.kind == "gather" then
			-- Recovery and forage jobs in other areas must not consume this
			-- area's supply budget and prevent stone or food shortages being met.
			if job.area_id == area.id then gathering = gathering + 1 end
			local resident = village.residents and village.residents[job.harvest_resident]
			local carried = resident and not resident.transfer and resident.carried and
					resident.carried ~= "" and ItemStack(resident.carried):get_name()
			local already_carried = job.harvest_phase == "harvested" and
					carried == (job.drop_name or (job.expected and job.expected.name))
			if job.expected and wanted[job.expected.name] and not already_carried then
				wanted[job.expected.name] = math.max(0, wanted[job.expected.name] - 1)
			end
		end
	end
	if gathering >= 4 then return nil, "gather queue full" end
	local names = {}
	for name, count in pairs(wanted) do if count > 0 then names[#names + 1] = name end end
	if #names == 0 then
		state.cursor = 0
		state.area = state.area % #areas + 1
		return nil, "no supported shortage"
	end
	table.sort(names)
	local survey, err = api.survey_resource_area(village_id, area.id, names,
		state.cursor, 32, true)
	if not survey then
		state.cursor = 0
		state.area = state.area % #areas + 1
		return nil, err
	end
	state.cursor = survey.next_cursor or 0
	if not survey.next_cursor then state.area = state.area % #areas + 1 end
	local options = {}
	local stone_surface_reject
	local stone_match_debug = {}
	for _, match in ipairs(survey.matches) do
		local pos = match.pos
		local probes = match.probes
		local above = survey_probe(probes, "above", {x=pos.x,y=pos.y+1,z=pos.z})
		local below = survey_probe(probes, "below", {x=pos.x,y=pos.y-1,z=pos.z})
		local vertical_floor = survey_probe(probes, "vertical_floor",
			{x=pos.x,y=pos.y-2,z=pos.z})
		local is_ore = area.kind == "stone" and ore_drops[match.name] ~= nil
		local is_gravel = area.kind == "stone" and match.name == "default:gravel"
		local vertical_candidate = area.kind == "stone" and
			(match.name == "default:stone" or is_ore) and
			below and below.name == "air" and
			stable_mining_support(vertical_floor)
		-- A fresh quarry can begin on a broad, exposed stone shelf with no
		-- lateral face at the resident's foot level. Allow one adjacent, safe
		-- stance on that shelf so the miner can start gathering immediately;
		-- the managed stair planner remains responsible for deeper cuts.
		local exposed_stone_floor = area.kind == "stone" and
			(match.name == "default:stone" or is_ore) and above and
			above.name == "air" and stable_mining_support(match)
		if area.kind == "stone" and #stone_match_debug < 4 and
				(match.name == "default:stone" or is_ore) then
			stone_match_debug[#stone_match_debug + 1] = core.pos_to_string(pos) ..
				":" .. match.name .. " above=" .. tostring(above and above.name) ..
				" below=" .. tostring(below and below.name) .. " floor=" ..
				tostring(vertical_floor and vertical_floor.name) .. " vertical=" ..
				tostring(vertical_candidate) .. " avoided=" ..
				tostring(api.is_gather_site_avoided(village_id, pos)) .. " approved=" ..
				tostring(api.in_approved_area(village, pos, area.id))
		end
			local wild_drop = area.kind == "wild_food" and
				(wild_food_drops[match.name] or wild_resource_drops[match.name])
		local suitable = above and above.name ~= "ignore" and below and below.name ~= "ignore" and
				((area.kind == "wood" and
				above.name ~= "ignore" and not trunks[above.name] and below.name == match.name) or
				(area.kind == "stone" and (above.name == "air" or is_ore or
						match.name == "default:stone" or is_gravel) and
				(stable_mining_support(below) or vertical_candidate or exposed_stone_floor)) or
			(wild_drop ~= nil and core.registered_nodes[match.name] and
				core.registered_nodes[match.name].on_dig ~= nil))
		if not api.is_gather_site_avoided(village_id, pos) and suitable and
				not core.is_protected(pos, "") then
			-- A surface stone block is a valid floor as well as a harvest
			-- target. On a flat quarry its horizontal neighbors are usually
			-- solid, so only considering same-height side positions rejects
			-- every reachable block even though the miner can stand on top.
			if area.kind == "stone" and above and above.name == "air" and
					stable_mining_support(match) then
				local standing = {x=pos.x,y=pos.y+1,z=pos.z}
				local head = survey_probe(probes, "surface_head",
					{x=standing.x,y=standing.y+1,z=standing.z})
				local floor = match
				local floor_ok = stable_mining_support(match)
				local area_ok = approved_stone_standing(village, area, pos, standing)
				local protection_ok = not core.is_protected(standing, area.actor)
				if head and head.name == "air" and floor_ok and area_ok and protection_ok then
					local drop = match.name == "default:stone" and
						"default:cobble" or ore_drops[match.name]
					options[#options + 1] = {work={x=pos.x,y=pos.y,z=pos.z},
						standing=standing,name=match.name,param2=match.param2 or 0,drop=drop,
						demand=wanted[match.name] or wanted[drop] or 0}
				else
					stone_surface_reject = stone_surface_reject or
						core.pos_to_string(pos) .. " head=" .. tostring(head and head.name) ..
						" floor=" .. tostring(floor and floor.name) ..
						" support=" .. tostring(floor_ok) .. " area=" .. tostring(area_ok) ..
						" protected=" .. tostring(not protection_ok)
				end
			end
			for offset_index, offset in ipairs({{1,0}, {-1,0}, {0,1}, {0,-1}}) do
				local standing = {x=pos.x+offset[1], y=pos.y, z=pos.z+offset[2]}
				local side = probes and probes.sides[offset_index]
				local standing_node = side and side.standing or
					(not probes and core.get_node_or_nil(standing))
				local standing_head = side and side.head or (not probes and
					core.get_node_or_nil({x=standing.x,y=standing.y+1,z=standing.z}))
				local standing_floor = side and side.floor or (not probes and
					core.get_node_or_nil({x=standing.x,y=standing.y-1,z=standing.z}))
				local clear_standing = standing_node and standing_node.name == "air" and
						standing_head and standing_head.name == "air" and
						stable_mining_support(standing_floor) and
						(resource_standing_allowed(village, area.id, pos, standing) or
							(area.kind == "stone" and pos.y == area.max.y and
							standing.x >= area.min.x and standing.x <= area.max.x and
							standing.z >= area.min.z and standing.z <= area.max.z and
							standing.y - 1 == area.max.y))
				local exposed_side = is_ore and above.name ~= "air" and
						clear_standing
				local exposed_stone_side = area.kind == "stone" and
						match.name == "default:stone" and above.name ~= "air" and
						clear_standing
				local wild_food_side = wild_drop ~= nil and above.name ~= "air" and
						api.in_approved_area(village, standing, area.id) and
						standing_node
				if clear_standing and (above.name == "air" or exposed_side or
						exposed_stone_side or
						(wild_food_side and wild_food_side.name == "air")) and
						not core.is_protected(standing, area.actor) then
					local drop = match.name == "default:stone" and "default:cobble" or
						ore_drops[match.name] or wild_drop or match.name
					local demand = wanted[match.name] or wanted[drop] or 0
					if wild_resource_fallback[match.name] then demand = demand * 0.25 end
					options[#options + 1] = {
						work = {x=pos.x,y=pos.y,z=pos.z},
						standing = {x=standing.x,y=standing.y,z=standing.z},
						name = match.name,
						param2 = match.param2 or 0,
						drop = drop,
						demand = demand,
					}
					if #options >= 128 then break end
				end
			end
		end
			-- A miner inside an approved tunnel may safely remove stable stone
			-- or mapped ore directly overhead. This is the vertical cut
			-- primitive used by the bounded gallery planner.
			if vertical_candidate and
					not api.is_gather_site_avoided(village_id, pos) and
					not core.is_protected(pos, area.actor) and
					not core.is_protected(pos, "") then
				local standing = {x=pos.x,y=pos.y-1,z=pos.z}
				local feet = survey_probe(probes, "below", standing)
				local head = match
				local floor = survey_probe(probes, "vertical_floor",
					{x=standing.x,y=standing.y-1,z=standing.z})
				if feet and feet.name == "air" and head and head.name == match.name and
						above and (above.name == "air" or stable_mining_support(above)) and
						stable_mining_support(floor) and
						api.in_approved_area(village, standing, area.id) and
						not core.is_protected(standing, area.actor) then
						local drop = match.name == "default:stone" and "default:cobble" or
							ore_drops[match.name]
						options[#options + 1] = {work={x=pos.x,y=pos.y,z=pos.z},
							standing=standing,name=match.name,param2=match.param2 or 0,drop=drop,
							demand=wanted[match.name] or wanted[drop] or 0}
				end
			end
		if #options >= 128 then break end
	end
	if #options == 0 then
		if area.kind == "stone" and api.try_auto_gallery_mining and
				api.try_auto_gallery_mining(village_id, area, survey.matches, wanted) then
			return nil, "automatic gallery mining plan started"
		end
		if area.kind == "stone" and not survey.next_cursor and
				api.note_auto_quarry_exhausted then
			api.note_auto_quarry_exhausted(village_id, area.id)
		end
		return nil, "no suitable worksite in survey (area=" .. tostring(area.id) ..
			" matches=" .. tostring(#survey.matches) ..
			" examined=" .. tostring(survey.examined) ..
			" next_cursor=" .. tostring(survey.next_cursor) ..
			" stone_surface=" .. tostring(stone_surface_reject) .. " stone_matches=" ..
			table.concat(stone_match_debug, ";") .. ")"
	end
	local workers = {}
	for _, worker in ipairs(api._active_workers or {}) do
		if worker.village == village_id and worker.object and worker.object.get_pos then
			local pos = worker.object:get_pos()
			if pos then
				workers[#workers + 1] = {pos={x=pos.x,y=pos.y,z=pos.z}}
				if #workers >= 128 then break end
			end
		end
	end
	if #workers == 0 and village.meeting then
		workers[1] = {pos={x=village.meeting.x,y=village.meeting.y,z=village.meeting.z}}
	end
	local snapshot = {candidates=options, workers=workers}
	local function validate_ranking(indices)
		if type(indices) ~= "table" then return nil end
		local ordered, seen = {}, {}
		for _, index in ipairs(indices) do
			if type(index) ~= "number" or index % 1 ~= 0 or
					index < 1 or index > #options or seen[index] then
				return nil
			end
			seen[index] = true
			ordered[#ordered + 1] = index
		end
		if #ordered == 0 then return nil end
		return ordered
	end
	local function rank_snapshot(rank_function)
		local ok, indices = pcall(rank_function, snapshot)
		if not ok then
			core.log("warning", "[freeminer_villagers] gather ranking failed: " ..
				tostring(indices))
			return nil
		end
		return validate_ranking(indices)
	end
	local function commit_ranked(indices)
		local current_village = api.get(village_id)
		if not current_village or type(indices) ~= "table" then return nil end
		local reachable_checks = 0
		if current_village.quarry_gallery then return nil end
		local current_area
		for _, candidate_area in ipairs(current_village.resource_areas or {}) do
			if candidate_area.id == area.id and candidate_area.kind == area.kind and
					candidate_area.actor == area.actor then
				current_area = candidate_area
				break
			end
		end
		if not current_area then return nil end
		local gather_count = 0
		for _, job in ipairs(current_village.jobs or {}) do
			if job.kind == "gather" then gather_count = gather_count + 1 end
		end
		if gather_count >= 4 then return nil end
		local current_shortages = api.get_stock_shortages(village_id, current_area.actor)
		if type(current_shortages) ~= "table" then return nil end
		local shortage_by_drop = {}
		for _, shortage in ipairs(current_shortages) do
			if type(shortage) == "table" and type(shortage.name) == "string" and
					shortage.pending_transfers == 0 then
				shortage_by_drop[shortage.name] = api.unmet_stock_count(shortage)
			end
		end
		local function remaining_shortage(option)
			local available = shortage_by_drop[option.drop] or 0
			local assigned = 0
			for _, job in ipairs(current_village.jobs or {}) do
					if job.kind == "gather" and job.expected and
						(job.expected.name == option.name or job.drop_name == option.drop) then
					local resident = current_village.residents and
							current_village.residents[job.harvest_resident]
					local carried = resident and not resident.transfer and resident.carried and
							resident.carried ~= "" and ItemStack(resident.carried):get_name()
					local already_carried = job.harvest_phase == "harvested" and
							carried == (job.drop_name or option.name)
					if not already_carried then assigned = assigned + 1 end
				end
			end
			return available - assigned
		end
		for _, index in ipairs(indices) do
			local option = options[index]
			if option and remaining_shortage(option) > 0 and
					not api.is_gather_site_avoided(village_id, option.work) and
					not core.is_protected(option.work, "") and
					not core.is_protected(option.standing, current_area.actor) then
				local snapshot
				if type(core.native_village_gather_site_snapshot) == "function" then
					local ok, result = pcall(core.native_village_gather_site_snapshot,
						option.work, option.standing)
					if ok and type(result) == "table" then
						local valid = true
					for _, key in ipairs({"work", "above", "below", "standing",
							"standing_head", "standing_floor"}) do
							local node = result[key]
							if node ~= nil and (type(node) ~= "table" or
								type(node.name) ~= "string" or
								type(node.stable_support) ~= "boolean") then
								valid = false
								break
							end
						end
						if valid then snapshot = result end
					end
				end
				local function live_node(key, pos)
					if snapshot then return snapshot[key] end
					return core.get_node_or_nil(pos)
				end
				local node = live_node("work", option.work)
				local above = live_node("above",
					{x=option.work.x,y=option.work.y+1,z=option.work.z})
				local below = live_node("below",
					{x=option.work.x,y=option.work.y-1,z=option.work.z})
				local standing = live_node("standing", option.standing)
				local standing_head = live_node("standing_head",
					{x=option.standing.x,y=option.standing.y+1,z=option.standing.z})
				local standing_floor = live_node("standing_floor",
					{x=option.standing.x,y=option.standing.y-1,z=option.standing.z})
				local clear_standing = standing and standing.name == "air" and
						standing_head and standing_head.name == "air" and
						stable_mining_support(standing_floor) and
						(current_area.kind == "wood" and
							resource_standing_allowed(current_village, current_area.id,
								option.work, option.standing) or
							approved_stone_standing(current_village, current_area,
								option.work, option.standing)) and
						not core.is_protected(option.standing, current_area.actor) and
						not core.is_protected(option.standing, "")
				local is_ore = current_area.kind == "stone" and
						ore_drops[option.name] ~= nil
				local is_side_stone = current_area.kind == "stone" and
					option.name == "default:stone" and above and above.name ~= "air"
				local is_vertical_mine = current_area.kind == "stone" and
					(option.name == "default:stone" or is_ore) and
					option.standing.x == option.work.x and
					option.standing.z == option.work.z and
					option.standing.y + 1 == option.work.y and
					node and node.name == option.name and
					standing and standing.name == "air" and
					above and (above.name == "air" or stable_mining_support(above)) and
					stable_mining_support(standing_floor)
				local wild_drop = current_area.kind == "wild_food" and
					(wild_food_drops[option.name] or wild_resource_drops[option.name])
				local suitable = node and node.name == option.name and above and
						above.name ~= "ignore" and below and below.name ~= "ignore" and
						((current_area.kind == "wood" and not trunks[above.name] and
								below.name == option.name) or
							(current_area.kind == "stone" and
								(above.name == "air" or is_ore or is_side_stone or
									is_vertical_mine) and
								(is_vertical_mine or stable_mining_support(below))) or
						(wild_drop ~= nil and core.registered_nodes[option.name] and
							core.registered_nodes[option.name].on_dig ~= nil))
				local exposed = above and (above.name == "air" or
						(is_ore and clear_standing) or
						(is_side_stone and clear_standing) or is_vertical_mine or
						(wild_drop ~= nil and standing and standing.name == "air" and
							api.in_approved_area(current_village, option.standing,
								current_area.id)))
				if suitable and exposed and standing and standing.name ~= "ignore" then
					-- The async ranking is an estimate based on a terrain snapshot.
					-- Recheck the selected mining stance against the live pathfinder;
					-- a one-node trench can otherwise be ranked as reachable and keep
					-- residents retrying an impossible job forever.
					local reachable_standing
					if api.find_reachable_standing and reachable_checks < 8 then
						reachable_checks = reachable_checks + 1
						local origins = {}
						for _, worker in ipairs(api._active_workers or {}) do
							if worker.village == village_id and worker.object and
									worker.object.get_pos then
								local worker_pos = worker.object:get_pos()
								if worker_pos then origins[#origins + 1] = worker_pos end
							end
						end
						if #origins == 0 and current_village.meeting then
							origins[1] = current_village.meeting
						end
						table.sort(origins, function(a, b)
							local adx, ady, adz = a.x - option.work.x,
								a.y - option.work.y, a.z - option.work.z
							local bdx, bdy, bdz = b.x - option.work.x,
								b.y - option.work.y, b.z - option.work.z
							return adx * adx + ady * ady + adz * adz <
								bdx * bdx + bdy * bdy + bdz * bdz
						end)
					while #origins > 3 do table.remove(origins) end
						for _, origin in ipairs(origins) do
							local candidate = api.find_reachable_standing(origin,
								option.work, current_area.actor, 1, nil, function(pos)
								local site = api.inspect_resource_site(village_id,
									current_area.id, option.work, pos,
										{name=option.name,param2=option.param2 or 0},
										current_area.kind == "stone" and
										(api.QUARRY_DESCENT_CLEARANCE_REACH or 2.5) or nil)
								return site ~= nil and site.actor == current_area.actor
							end, 1, 1, 4)
							if candidate then reachable_standing = candidate; break end
						end
					elseif not api.find_reachable_standing then
						reachable_standing = option.standing
					end
					if reachable_standing then
						local id = api.queue_gather(village_id, current_area.id,
								option.work, reachable_standing, option.name, true, option.drop)
						if id then
							connect_gather_prerequisites(village_id, current_area.actor,
								option.drop, id)
							return id
						end
					end
			end
		end
		end
		return nil
	end
	local rank = freeminer_villagers_async and
			freeminer_villagers_async.rank_gather_sites
	if api.async_jobs_enabled and type(core.handle_async) == "function" and
			type(rank) == "function" then
		next_gather_ranking = next_gather_ranking + 1
		local token = next_gather_ranking
		local request = {token=token, expires=current_time + 30}
		pending_gather_rankings[village_id] = request
		local ok, job = pcall(core.handle_async, rank, function(indices)
			local live = pending_gather_rankings[village_id]
			if not live or live.token ~= token then return end
			pending_gather_rankings[village_id] = nil
			indices = validate_ranking(indices)
			if not indices then
				indices = rank_snapshot(rank)
				core.log("warning", "[freeminer_villagers] async gather ranking returned invalid data")
			end
			if not indices then return end
			local commit_ok, id = pcall(commit_ranked, indices)
			if not commit_ok then
				core.log("error", "[freeminer_villagers] gather ranking commit failed: " ..
					tostring(id))
				return
			end
			core.log("verbose", "[freeminer_villagers] gather ranking completed village=" ..
					village_id .. " queued=" .. tostring(id or "none"))
		end, snapshot)
		if ok and job then
			request.job = job
			core.log("verbose", "[freeminer_villagers] gather ranking submitted village=" ..
					village_id .. " candidates=" .. #options .. " workers=" .. #workers)
			return nil, "gather ranking submitted"
		end
		pending_gather_rankings[village_id] = nil
		core.log("warning", "[freeminer_villagers] async gather ranking rejected or unavailable: " ..
				tostring(job))
	end
	local indices = rank_snapshot(rank)
	if not indices then return nil, "gather ranking failed" end
	return commit_ranked(indices)
end

dofile(core.get_modpath("freeminer_villagers") ..
		"/fm_default_gather_execution.lua")(api, trunks, ore_drops,
		wild_food_drops, wild_resource_drops, started)
