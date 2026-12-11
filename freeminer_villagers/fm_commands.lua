local api = freeminer_villagers

local function words(param)
	local result = {}
	for part in param:gmatch("%S+") do result[#result + 1] = part end
	return result
end
local function coords(args, index)
	local pos = {}
	for offset, axis in ipairs({"x", "y", "z"}) do
		local part = args[index + offset - 1]
		if not part or not part:match("^%-?%d+$") then return nil end
		local value = tonumber(part)
		if not value or value < -32767 or value > 32766 then return nil end
		pos[axis] = value
	end
	return pos
end

core.register_chatcommand("village_furnace", {
	params = "<village> <x> <y> <z>|<village> remove|<village>",
	description = "Configure or inspect a village cooking furnace",
	privs = {server = true},
	func = function(name, param)
		local args = words(param)
		if #args == 1 then
			local site, err = api.get_default_furnace(args[1])
			if not site then return false, err end
			return true, string.format("Furnace at %d,%d,%d", site.pos.x, site.pos.y, site.pos.z)
		end
		local pos = #args == 4 and coords(args, 2) or nil
		if not pos and not (#args == 2 and args[2] == "remove") then
			return false, "Usage: /village_furnace <village> [<x> <y> <z>|remove]"
		end
		local ok, err = api.set_default_furnace(args[1], pos, name)
		if not ok then return false, err end
		return true, pos and "Village furnace configured" or "Village furnace removed"
	end,
})

core.register_chatcommand("village_field", {
	params = "<village> <field> [cursor]",
	description = "Inspect a page of a village wheat field",
	privs = {server = true},
	func = function(name, param)
		local args = words(param)
		if (#args ~= 2 and #args ~= 3) or (args[3] and not args[3]:match("^%d+$")) then
			return false, "Usage: /village_field <village> <field> [cursor]"
		end
		local survey, err = api.survey_default_wheat_field(args[1], args[2],
				args[3] and tonumber(args[3]) or 0, 64)
		if not survey then return false, err end
		return true, string.format("examined=%d empty=%d growing=%d mature=%d unavailable=%d dry=%d plantable=%d low_light=%d unknown_light=%d protected=%d next=%s",
				survey.examined, #survey.empty, #survey.growing, #survey.mature,
				survey.unavailable, survey.dry, #survey.plantable, survey.low_light,
				survey.unknown_light, survey.protected, survey.next_cursor or "end")
	end,
})

core.register_chatcommand("village_stock", {
	params = "<village> [<item> <base> <per_resident>|<item> remove]",
	description = "Inspect shortages or configure a village stock target",
	privs = {server = true},
	func = function(name, param)
		local args = words(param)
		if #args ~= 1 and #args ~= 3 and #args ~= 4 then
			return false, "Usage: /village_stock <village> [<item> <base> <per_resident>|<item> remove]"
		end
		local village, err = api.get(args[1])
		if not village then return false, err end
		local shortage, stock_error = api.get_stock_shortages(args[1], name)
		if not shortage then return false, stock_error end
		if #args == 1 then
			local lines = {}
			for _, entry in ipairs(shortage) do
				lines[#lines + 1] = string.format("%s desired=%d available=%d carried=%d reserved=%d shortage=%d unmet=%d pending_transfers=%d",
						entry.name, entry.desired, entry.available, entry.carried,
						entry.reserved, entry.shortage, entry.unmet, entry.pending_transfers)
			end
			return true, #lines > 0 and table.concat(lines, "\n") or "No stock targets configured"
		end
		local targets = village.stock_targets or {}
		if #args == 3 and args[3] == "remove" then
			if not targets[args[2]] then return false, "Stock target not found" end
			targets[args[2]] = nil
		elseif #args == 4 and args[3]:match("^%d+$") and args[4]:match("^%d+$") then
			targets[args[2]] = {base = tonumber(args[3]), per_resident = tonumber(args[4])}
		else
			return false, "Invalid stock target"
		end
		local ok, failure = api.set_stock_targets(args[1], targets)
		if not ok then return false, failure end
		core.log("action", "[fm_villagers] event=stock_target actor=" .. name ..
				" village=" .. args[1] .. " item=" .. args[2])
		return true, "Updated stock target for " .. args[2]
	end,
})

core.register_chatcommand("village_request", {
	params = "<village> <item> <quantity> [reward_item [reward_count]]|<village> <status|remove>",
	description = "Inspect, create or remove a player delivery request",
	privs = {server = true},
	func = function(name, param)
		local args = words(param)
		if #args == 2 and args[2] == "status" then
			local village, err = api.get(args[1])
			if not village then return false, err end
			local request = village.request
			if request == nil then return true, "No active village delivery request" end
			if type(request) ~= "table" or type(request.item) ~= "string" or
					not request.item:match("^[%w_-]+:[%w_-]+$") or
					not core.registered_items[request.item] or
					type(request.quantity) ~= "number" or
					type(request.contributed) ~= "number" or
					request.quantity ~= request.quantity or
					request.contributed ~= request.contributed or
					request.quantity == math.huge or request.quantity == -math.huge or
					request.contributed == math.huge or request.contributed == -math.huge or
					request.quantity % 1 ~= 0 or request.contributed % 1 ~= 0 or
					request.quantity < 1 or request.quantity > 999 or
					request.contributed < 0 or request.contributed > request.quantity then
				return false, "Saved village request needs operator review"
			end
			local reward = ItemStack(request.reward or "")
			local message = string.format("Request %s: %d/%d delivered; %d remaining",
				request.item, request.contributed, request.quantity,
				request.quantity - request.contributed)
			if not reward:is_empty() then
				message = message .. "; final reward: " .. reward:to_string()
			end
			return true, message
		end
		if #args == 2 and args[2] == "remove" then
			local ok, failure = api.clear_village_request(args[1])
			if not ok then return false, failure end
			core.log("action", "[fm_villagers] event=player_delivery_request_removed actor=" ..
				name .. " village=" .. args[1])
			return true, "Village delivery request removed"
		end
		if #args < 3 or #args > 5 then
			return false, "Usage: /village_request <village> <item> <quantity> " ..
				"[reward_item [reward_count]], or /village_request <village> <status|remove>"
		end
		local reward = ""
		if args[4] then
			local reward_count = args[5] or "1"
			local count = reward_count:match("^%d+$") and tonumber(reward_count)
			if not core.registered_items[args[4]] or
				not count or count < 1 or count > 99 then
				return false, "Reward must be a registered item with a count from 1 to 99"
			end
			reward = args[4] .. " " .. reward_count
		end
		local ok, version_or_error = api.set_village_request(args[1], name,
			args[2], tonumber(args[3]), reward)
		if not ok then return false, version_or_error end
		core.log("action", "[fm_villagers] event=player_delivery_request actor=" ..
			name .. " village=" .. args[1] .. " item=" .. args[2] ..
			" quantity=" .. args[3] .. " version=" .. version_or_error)
		return true, "Village delivery request " .. version_or_error ..
			" is active; residents can accept the requested item at conversation."
	end,
})

core.register_chatcommand("village_create", {
	params = "<id> <stockpile_x> <stockpile_y> <stockpile_z>",
	description = "Create a village at your position and bind an existing stockpile",
	privs = {server = true},
	func = function(name, param)
		local args = words(param)
		local stockpile = coords(args, 2)
		local player = core.get_player_by_name(name)
		if #args ~= 4 or not stockpile or not player then return false, "Invalid arguments or player" end
		local node = core.get_node_or_nil(stockpile)
		if not node or node.name ~= "freeminer_villagers:stockpile" then
			return false, "Place a loaded village stockpile at those coordinates first"
		end
		if core.is_protected(stockpile, name) then return false, "Stockpile is protected" end
		local meta = core.get_meta(stockpile)
		if meta:get_string("village_id") ~= "" then return false, "Stockpile already bound" end
		if meta:get_inventory():get_size("main") ~= 32 then return false, "Invalid stockpile inventory" end
		local p = player:get_pos()
		local meeting = {x=math.floor(p.x+0.5), y=math.floor(p.y+0.5), z=math.floor(p.z+0.5)}
		local ok, err = api.create(args[1], meeting, stockpile)
		if not ok then return false, err end
		local bound, bind_error = api.bind_stockpile(args[1], name)
		if not bound then return false, "Village created; stockpile binding failed: " .. bind_error end
		core.log("action", "[fm_villagers] event=village_create actor=" .. name .. " village=" .. args[1])
		return true, "Created village " .. args[1]
	end,
})

core.register_chatcommand("village_spawn_auto", {
	params = "<id> [<x> <y> <z>]",
	description = "Force an automatic village near you or at a selected site",
	privs = {server = true},
	func = function(name, param)
		local args = words(param)
		if #args ~= 1 and #args ~= 4 then
			return false, "Usage: /village_spawn_auto <id> [<x> <y> <z>]"
		end
		local target
		if #args == 4 then
			target = coords(args, 2)
			if not target then return false, "Coordinates must be whole nodes within the supported range" end
			target.exact = true
		else
			local player = core.get_player_by_name(name)
			if not player then return false, "Run this command in-game" end
			local pos = player:get_pos()
			target = {x=math.floor(pos.x + 0.5), y=math.floor(pos.y + 0.5),
				z=math.floor(pos.z + 0.5)}
		end
		if not api.force_auto_village then return false, "Automatic village placement is unavailable" end
		local pos, err = api.force_auto_village(args[1], target)
		if not pos then return false, err end
		core.log("action", "[fm_villagers] event=forced_village_spawn actor=" .. name ..
				" village=" .. args[1] .. " pos=" .. core.pos_to_string(pos))
		return true, "Spawned village " .. args[1] .. " at " .. core.pos_to_string(pos)
	end,
})

core.register_chatcommand("village_add_resident", {
	params = "<village> <resident> <role> <bed_x> <bed_y> <bed_z>",
	description = "Register a resident and assign an existing bed",
	privs = {server = true},
	func = function(name, param)
		local args = words(param)
		local bed = coords(args, 4)
		if #args ~= 6 or not bed then return false, "Invalid arguments" end
		local node = core.get_node_or_nil(bed)
		if not node or core.get_item_group(node.name, "bed") ~= 1 then
			return false, "Select a loaded bed foot node"
		end
		if core.is_protected(bed, name) then return false, "Bed is protected" end
		local ok, err = api.add_resident(args[1], args[2], bed, args[3])
		if not ok then return false, err end
		core.log("action", "[fm_villagers] event=resident_add actor=" .. name .. " village=" .. args[1] .. " resident=" .. args[2])
		return true, "Registered resident " .. args[2] .. "; use /village_spawn_resident to spawn"
	end,
})

core.register_chatcommand("village_spawn_resident", {
	params = "<village> <resident>",
	description = "Spawn a registered resident on safe ground in front of you",
	privs = {server = true},
	func = function(name, param)
		local args, player = words(param), core.get_player_by_name(name)
		if #args ~= 2 or not player then return false, "Invalid arguments or player" end
		local p, dir = player:get_pos(), player:get_look_dir()
		local length = math.sqrt(dir.x * dir.x + dir.z * dir.z)
		local dx, dz = 1, 0
		if length > 0.001 then dx, dz = dir.x / length, dir.z / length end
		local x, z = math.floor(p.x + dx * 2 + 0.5), math.floor(p.z + dz * 2 + 0.5)
		local y = math.floor(p.y + 0.5)
		for _, offset in ipairs({-1, 0, -2, 1, -3, 2, -4, 3}) do
			local ground_pos = {x=x, y=y+offset, z=z}
			local node = api.is_safe_node_position(ground_pos) and core.get_node_or_nil(ground_pos)
			local def = node and core.registered_nodes[node.name]
			if def and def.walkable and (def.damage_per_second or 0) <= 0 and
					not core.is_protected(ground_pos, name) then
				for _, box in ipairs(core.get_node_boxes("collision_box", ground_pos, node)) do
					if box[1] <= 0 and box[3] <= 0 and box[4] >= 0 and box[6] >= 0 then
						local spawn = {x=x, y=ground_pos.y + box[5] + 0.9, z=z}
						if not core.is_protected(spawn, name) then
							local object, err = api.spawn_resident(args[1], args[2], spawn)
							if object then
								core.log("action", "[fm_villagers] event=resident_spawn actor=" .. name .. " village=" .. args[1] .. " resident=" .. args[2])
								return true, "Spawned resident " .. args[2]
							end
							if err ~= "spawn rejected" then return false, err end
						end
					end
				end
			end
		end
		return false, "No usable loaded spawn position or mob limit reached"
	end,
})

core.register_chatcommand("village_fetch_tool", {
	params = "<village> <resident> <tool>",
	description = "Queue a resident to fetch a tool from the stockpile",
	privs = {server = true},
	func = function(name, param)
		local args = words(param)
		if #args ~= 3 then return false, "Usage: /village_fetch_tool <village> <resident> <tool>" end
		local stacks, err = api.get_stockpile(args[1], name)
		if not stacks then return false, err end
		local id, failure = api.queue_tool_pickup(args[1], args[2], name, args[3])
		if not id then return false, failure end
		return true, "Queued tool pickup " .. id .. "; transfers require reconciliation"
	end,
})

core.register_chatcommand("village_fetch_seed", {
	params = "<village> <resident>",
	description = "Queue a resident to fetch one wheat seed",
	privs = {server = true},
	func = function(name, param)
		local args = words(param)
		if #args ~= 2 then return false, "Usage: /village_fetch_seed <village> <resident>" end
		local stacks, err = api.get_stockpile(args[1], name)
		if not stacks then return false, err end
		local id, failure = api.queue_wheat_seed_pickup(args[1], args[2], name)
		if not id then return false, failure end
		return true, "Queued seed pickup " .. id .. "; transfer requires reconciliation"
	end,
})

core.register_chatcommand("village_equip", {
	params = "<village> <resident>",
	description = "Equip a tool already carried by a resident",
	privs = {server = true},
	func = function(name, param)
		local args = words(param)
		if #args ~= 2 then return false, "Usage: /village_equip <village> <resident>" end
		local ok, result = api.equip_carried_tool(args[1], args[2], name)
		if not ok then return false, result end
		return true, "Tool transfer " .. result .. " committed; inspect and acknowledge it with /village_transfer"
	end,
})

core.register_chatcommand("village_transfer", {
	params = "<village> <resident> <status|reconcile|ack|ack_missing> [transfer_id]",
	description = "Inspect or reconcile a resident's stockpile transfer",
	privs = {server = true},
	func = function(name, param)
		local args = words(param)
		if (args[3] == "ack_missing" and (#args ~= 4 or not args[4]:match("^%d+$"))) or
				(args[3] ~= "ack_missing" and (#args ~= 3 or
				(args[3] ~= "status" and args[3] ~= "reconcile" and args[3] ~= "ack"))) then
			return false, "Usage: /village_transfer <village> <resident> <status|reconcile|ack|ack_missing> [transfer_id]"
		end
		local carry, err = api.get_resident_carry(args[1], args[2])
		if not carry then return false, err end
		if not carry.transfer then return false, "No transfer to inspect" end
		if args[3] == "ack_missing" then
			local ok, failure = api.acknowledge_missing_dropped_transfer(args[1], args[2], name, tonumber(args[4]))
			if not ok then return false, failure end
			core.log("action", "[fm_villagers] event=missing_transfer_ack actor=" .. name ..
					" village=" .. args[1] .. " resident=" .. args[2] .. " transfer=" .. args[4])
			return true, "Acknowledged missing-source transfer " .. args[4]
		end
		if args[3] == "status" then
			local transfer = carry.transfer
			local before, after = ItemStack(transfer.before), ItemStack(transfer.after)
			local held_before, held_after = ItemStack(transfer.carried_before), ItemStack(transfer.carried_after)
			local source = transfer.kind == "dropped" and (" item_guid=" .. transfer.guid) or
					(transfer.kind == "wield" and " wield_slot" or (" slot=" .. transfer.index))
			return true, "Transfer " .. transfer.id .. " phase=" .. transfer.phase ..
					source .. " source=" .. before:get_name() .. " " .. before:get_count() ..
					" -> " .. after:get_name() .. " " .. after:get_count() ..
					" carry=" .. held_before:get_name() .. " " .. held_before:get_count() ..
					" -> " .. held_after:get_name() .. " " .. held_after:get_count()
		end
		local result, error_message
		if carry.transfer.kind == "wield" then
			result, error_message = api.reconcile_wield_transfer(args[1], args[2], name, args[3] == "ack")
		elseif carry.transfer.kind == "dropped" then
			local village = api.get(args[1])
			local source_pos
			for _, job in ipairs(village.jobs) do
				if job.id == carry.transfer.job_id then source_pos = job.work_pos; break end
			end
			if not source_pos then return false, "Gather worksite unavailable" end
			local objects = core.get_objects_inside_radius(source_pos, 2.5)
			if #objects > 64 then return false, "Too many nearby objects to inspect" end
			local source
			for _, object in ipairs(objects) do
				if object:get_guid() == carry.transfer.guid then source = object; break end
			end
			result, error_message = api.reconcile_dropped_transfer(args[1], args[2], name, source, args[3] == "ack")
		else
			result, error_message = api.reconcile_carry_transfer(args[1], args[2], name, args[3] == "ack")
		end
		if not result then return false, error_message end
		return true, "Transfer " .. result ..
				(args[3] == "ack" and result == "committed" and " and acknowledged" or "")
	end,
})

core.register_chatcommand("village_area", {
	params = "<village> <area> <kind> <x1> <y1> <z1> <x2> <y2> <z2>",
	description = "Add a bounded village resource area",
	privs = {server = true},
	func = function(name, param)
		local args = words(param)
		local a, b = coords(args, 4), coords(args, 7)
		if #args ~= 9 or not a or not b then return false, "Invalid arguments" end
		local village, err = api.get(args[1])
		if not village then return false, err end
		local areas = village.resource_areas or {}
		for _, area in ipairs(areas) do
			if area.id == args[2] then return false, "Area already exists" end
		end
		local minp = {x=math.min(a.x,b.x), y=math.min(a.y,b.y), z=math.min(a.z,b.z)}
		local maxp = {x=math.max(a.x,b.x), y=math.max(a.y,b.y), z=math.max(a.z,b.z)}
		areas[#areas + 1] = {id=args[2], kind=args[3], actor=name, min=minp, max=maxp}
		local ok, failure = api.set_resource_areas(args[1], areas)
		if not ok then return false, failure end
		core.log("action", "[fm_villagers] event=area_add actor=" .. name .. " village=" .. args[1] .. " area=" .. args[2])
		return true, "Added resource area " .. args[2] .. "; individual work sites still require protection checks"
	end,
})

core.register_chatcommand("village_road_surface", {
	params = "<village> <road_area> <x> <y> <z> [remove]",
	description = "Declare or forget an exact road surface for automatic repairs",
	privs = {server = true},
	func = function(name, param)
		local args = words(param)
		local pos = coords(args, 3)
		local remove = args[6] == "remove"
		if not pos or (#args ~= 5 and not (remove and #args == 6)) then
			return false, "Usage: /village_road_surface <village> <road_area> <x> <y> <z> [remove]"
		end
		local ok, failure = api.set_road_surface(args[1], args[2], pos, name, remove)
		if not ok then return false, failure end
		core.log("action", "[fm_villagers] event=road_surface_" ..
			(remove and "remove" or "register") .. " actor=" .. name ..
			" village=" .. args[1] .. " area=" .. args[2])
		return true, remove and "Road surface removed from repair tracking" or
			"Current safe node and orientation saved as the expected road surface"
	end,
})

core.register_chatcommand("village_gather", {
	params = "<village> <area> <work_x> <work_y> <work_z> <stand_x> <stand_y> <stand_z>",
	description = "Queue a resource-gathering worksite",
	privs = {server = true},
	func = function(name, param)
		local args = words(param)
		local work, standing = coords(args, 3), coords(args, 6)
		if #args ~= 8 or not work or not standing then return false, "Invalid arguments" end
		local node = core.get_node_or_nil(work)
		if not node or node.name == "ignore" then return false, "Resource is not loaded" end
		local below = {x=standing.x, y=standing.y-1, z=standing.z}
		if core.is_protected(work, name) or core.is_protected(standing, name) or
				core.is_protected(below, name) then return false, "Worksite is protected" end
		local id, err = api.queue_gather(args[1], args[2], work, standing, node.name)
		if not id then return false, err end
		core.log("action", "[fm_villagers] event=gather_queue actor=" .. name .. " village=" .. args[1] .. " job=" .. id)
		return true, "Queued gather job " .. id .. " for " .. node.name
	end,
})

core.register_chatcommand("village_info", {
	params = "<village>",
	description = "Summarize village residents, resource areas and queued jobs",
	privs = {server = true},
	func = function(_, param)
		local args = words(param)
		if #args ~= 1 then return false, "Usage: /village_info <village>" end
		local village, err = api.get(args[1])
		if not village then return false, err end
		local residents, active = 0, 0
		for id in pairs(village.residents) do
			residents = residents + 1
			if api.get_active_resident(args[1], id) then active = active + 1 end
		end
		local kinds = {}
		for _, job in ipairs(village.jobs) do kinds[job.kind] = (kinds[job.kind] or 0) + 1 end
		local summary = {}
		for kind, count in pairs(kinds) do summary[#summary + 1] = kind .. "=" .. count end
		table.sort(summary)
		return true, "Village " .. args[1] .. ": residents=" .. residents ..
				" active=" .. active .. " areas=" .. #(village.resource_areas or {}) ..
				" jobs=" .. #village.jobs .. " (" .. (#summary > 0 and table.concat(summary, ", ") or "none") .. ")"
	end,
})

core.register_chatcommand("village_plant", {
	params = "<village> <job_id> <status|retry|accept|ack>",
	description = "Inspect or retry a prepared wheat planting",
	privs = {server = true},
	func = function(name, param)
		local args = words(param)
		if #args ~= 3 or not args[2]:match("^%d+$") or
				(args[3] ~= "status" and args[3] ~= "retry" and args[3] ~= "accept" and args[3] ~= "ack") then
			return false, "Usage: /village_plant <village> <job_id> <status|retry|accept|ack>"
		end
		local village, err = api.get(args[1])
		if not village then return false, err end
		local job
		for _, candidate in ipairs(village.jobs) do
			if candidate.id == tonumber(args[2]) and candidate.kind == "plant_wheat" then
				job = candidate; break
			end
		end
		if not job or (job.actor ~= name and job.actor ~= "__freeminer_village__") then
			return false, "Plant job unavailable"
		end
		if not api.is_safe_node_position(job.work_pos) then return false, "Worksite outside node API range" end
		local crop = {x=job.work_pos.x, y=job.work_pos.y+1, z=job.work_pos.z}
		if not api.is_safe_node_position(crop) or core.is_protected(job.work_pos, name) or
				core.is_protected(crop, name) or core.is_protected(job.work_pos, job.actor) or
				core.is_protected(crop, job.actor) then
			return false, "Worksite unavailable or protected"
		end
		if args[3] == "retry" then
			local ok, failure = api.retry_wheat_plant(args[1], job.id, job.actor)
			if not ok then return false, failure end
			core.log("action", "[fm_villagers] event=plant_retry actor=" .. name ..
					" village=" .. args[1] .. " job=" .. job.id)
			return true, "Plant job " .. job.id .. " reset"
		end
		if args[3] == "ack" or args[3] == "accept" then
			local action = args[3] == "ack" and api.acknowledge_wheat_plant or api.accept_wheat_plant
			local ok, failure = action(args[1], job.id, job.actor)
			if not ok then return false, failure end
			core.log("action", "[fm_villagers] event=plant_" .. args[3] .. " actor=" .. name ..
					" village=" .. args[1] .. " job=" .. job.id)
			return true, "Plant job " .. job.id .. (args[3] == "ack" and " acknowledged" or " accepted")
		end
		local soil, node = core.get_node_or_nil(job.work_pos), core.get_node_or_nil(crop)
		local resident = job.resident and village.residents[job.resident]
		local carry = resident and (resident.carried or "") or ""
		local carry_state = resident and (resident.transfer and "transfer_pending" or
				(job.seed_before and carry == job.seed_before and "matches_seed" or
				(carry == "" and "empty" or "different"))) or "unavailable"
		return true, "Job " .. job.id .. " phase=" .. (job.plant_phase or "queued") ..
				" resident=" .. (job.resident or "none") .. " soil=" .. (soil and soil.name or "unloaded") ..
				" crop=" .. (node and node.name or "unloaded") .. " carry=" .. carry_state
	end,
})

core.register_chatcommand("village_crop_plant", {
	params = "<village> <job_id> <status|retry|accept|ack>",
	description = "Inspect or recover a registered-crop planting",
	privs = {server = true},
	func = function(name, param)
		local args = words(param)
		if #args ~= 3 or not args[2]:match("^%d+$") or
				(args[3] ~= "status" and args[3] ~= "retry" and
						args[3] ~= "accept" and args[3] ~= "ack") then
			return false, "Usage: /village_crop_plant <village> <job_id> <status|retry|accept|ack>"
		end
		local village, err = api.get(args[1])
		if not village then return false, err end
		local job
		for _, candidate in ipairs(village.jobs) do
			if candidate.id == tonumber(args[2]) and candidate.kind == "plant_crop" then
				job = candidate
				break
			end
		end
		if not job or (job.actor ~= name and job.actor ~= "__freeminer_village__") then
			return false, "Registered-crop plant job unavailable"
		end
		if args[3] ~= "status" then
			local ok, failure = api.reconcile_registered_crop_plant(
				args[1], job.id, job.actor, args[3])
			if not ok then return false, failure end
			core.log("action", "[fm_villagers] event=crop_plant_" .. args[3] ..
				" actor=" .. name .. " village=" .. args[1] .. " job=" .. job.id)
			return true, "Registered-crop plant job " .. job.id .. " " .. args[3] .. " complete"
		end
		local crop = {x=job.work_pos.x,y=job.work_pos.y+1,z=job.work_pos.z}
		local soil, node = core.get_node_or_nil(job.work_pos), core.get_node_or_nil(crop)
		local resident = job.resident and village.residents[job.resident]
		local carry = resident and (resident.carried or "") or ""
		local carry_state = resident and (resident.transfer and "transfer_pending" or
			(job.seed_before and carry == job.seed_before and "matches_seed" or
			(carry == "" and "empty" or "different"))) or "unavailable"
		return true, "Job " .. job.id .. " phase=" .. (job.plant_phase or "queued") ..
			" seed=" .. (job.seed_name or "unknown") .. " soil=" ..
			(soil and soil.name or "unloaded") .. " crop=" ..
			(node and node.name or "unloaded") .. " carry=" .. carry_state
	end,
})

core.register_chatcommand("village_queue_plant", {
	params = "<village> <field> <soil_x> <soil_y> <soil_z> <stand_x> <stand_y> <stand_z>",
	description = "Queue a wheat planting site",
	privs = {server = true},
	func = function(name, param)
		local args = words(param)
		local soil, standing = coords(args, 3), coords(args, 6)
		if #args ~= 8 or not soil or not standing then return false, "Invalid planting site" end
		local village, err = api.get(args[1])
		if not village then return false, err end
		local area
		for _, candidate in ipairs(village.resource_areas or {}) do
			if candidate.id == args[2] and candidate.kind == "field" then area = candidate; break end
		end
		if not area or area.actor ~= name then return false, "Field unavailable" end
		local id, failure = api.queue_wheat_plant(args[1], args[2], soil, standing)
		if not id then return false, failure end
		return true, "Queued wheat planting " .. id
	end,
})

core.register_chatcommand("village_harvest", {
	params = "<village> <job_id> <status|retry|accept> [source_guid]",
	description = "Inspect or explicitly recover an interrupted harvest",
	privs = {server = true},
	func = function(name, param)
		local args = words(param)
		if not args[2] or not args[2]:match("^%d+$") or
				(args[3] == "accept" and #args ~= 4) or
				(args[3] ~= "accept" and (#args ~= 3 or (args[3] ~= "status" and args[3] ~= "retry"))) then
			return false, "Usage: /village_harvest <village> <job_id> <status|retry|accept> [source_guid]"
		end
		local village, err = api.get(args[1])
		if not village then return false, err end
		local job
		for _, candidate in ipairs(village.jobs) do
			if candidate.id == tonumber(args[2]) and candidate.kind == "gather" then job = candidate; break end
		end
		if not job then return false, "Gather job unavailable" end
		if not api.is_safe_node_position(job.work_pos) then return false, "Worksite outside node API range" end
		if job.actor ~= name or core.is_protected(job.work_pos, name) then
			return false, "Worksite is protected or belongs to another actor"
		end
		if args[3] == "status" then
			local node = core.get_node_or_nil(job.work_pos)
			local objects = core.get_objects_inside_radius(job.work_pos, 2.5)
			if #objects > 64 then return false, "Too many nearby objects to inspect" end
			local candidates = {}
			for _, object in ipairs(objects) do
				local entity = object:get_luaentity()
				if entity and entity.name == "__builtin:item" and
						ItemStack(entity.itemstring):get_name() == (job.drop_name or job.expected.name) then
					candidates[#candidates + 1] = object:get_guid()
				end
			end
			table.sort(candidates)
			return true, "Job " .. job.id .. " phase=" .. (job.harvest_phase or "queued") ..
					" expected=" .. job.expected.name .. " current=" .. (node and node.name or "unloaded") ..
					" matching_item_guids=" .. (#candidates > 0 and table.concat(candidates, ",") or "none")
		end
		local ok, failure = api.recover_gather_harvest(args[1], job.id, name, args[3], args[4])
		if not ok then return false, failure end
		core.log("action", "[fm_villagers] event=harvest_recovery actor=" .. name ..
				" village=" .. args[1] .. " job=" .. job.id .. " action=" .. args[3])
		return true, "Harvest job " .. job.id .. " recovered with " .. args[3]
	end,
})
