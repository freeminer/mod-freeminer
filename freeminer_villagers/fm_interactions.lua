-- Short-lived native-NPC formspec sessions and exact player stockpile offers.
local api = freeminer_villagers
local sessions = {}
local escorts, escort_owner = {}, {}
local MAX_THREAT_REPORT_CANDIDATES = 64
local function now() return core.get_us_time()/1000000 end
local function player_state(player)
	local ok, is_player, name, position = pcall(function()
		if not player or not player:is_player() then return false end
		return true, player:get_player_name(), player:get_pos()
	end)
	if not ok or not is_player or type(name) ~= "string" or name == "" or
			type(position) ~= "table" then
		return nil
	end
	return name, position
end

local function object_state(object)
	local ok, position, guid = pcall(function()
		if not object then return nil end
		return object:get_pos(), object:get_guid()
	end)
	if not ok or type(position) ~= "table" or type(guid) ~= "string" or
			guid == "" then
		return nil
	end
	return position, guid
end

local function remembered_attacker(object, player_name)
	return type(core.native_mob_remembers_player) == "function" and
		core.native_mob_remembers_player(object, player_name)
end
local function escape(text)
	if core.formspec_escape then return core.formspec_escape(tostring(text)) end
	return (tostring(text):gsub("[%[%],;]", " "))
end

local function find_reportable_threat(village, center, radius, expected_guid)
	if type(center) ~= "table" or type(center.x) ~= "number" or
			type(center.y) ~= "number" or type(center.z) ~= "number" or
		type(core.get_objects_inside_radius) ~= "function" or
			type(api.is_defense_threat) ~= "function" then
		return nil
	end
	local ok, objects = pcall(core.get_objects_inside_radius, center, radius)
	if not ok or type(objects) ~= "table" then return nil end
	local best, best_distance, best_guid
	local examined = 0
	for _, object in ipairs(objects) do
		examined = examined + 1
		if examined > MAX_THREAT_REPORT_CANDIDATES then break end
		if object and type(object.get_guid) == "function" and
				type(object.get_pos) == "function" then
			local guid_ok, guid = pcall(object.get_guid, object)
			local pos_ok, pos = pcall(object.get_pos, object)
			local threat_ok, is_threat = pcall(api.is_defense_threat, village, object)
			if guid_ok and type(guid) == "string" and guid ~= "" and
					(not expected_guid or guid == expected_guid) and pos_ok and pos and
					threat_ok and is_threat and api.near(pos, village.meeting, 64) then
				local dx, dy, dz = pos.x - center.x, pos.y - center.y, pos.z - center.z
				local distance = dx * dx + dy * dy + dz * dz
				if not best_distance or distance < best_distance or
						(distance == best_distance and guid < best_guid) then
					best, best_distance, best_guid = object, distance, guid
				end
			end
		end
	end
	return best, best_guid
end

local function player_delivery_pending(village)
	for _, operation in pairs(village.operations or {}) do
		if type(operation) == "table" and operation.phase == "prepared" and
				(operation.kind == "player_delivery" or
					(operation.kind == nil and type(operation.delivered) == "string" and
						type(operation.slot) == "number")) then
			return true
		end
	end
	return false
end

function api.set_village_request(id,actor,item,quantity,reward)
	local village=village_view(id,{"next_request","operations","request"})
	if not village or type(actor)~="string" or #actor==0 or #actor>64 or type(item)~="string" or
			not core.registered_items[item] then return false,"invalid village request" end
	if type(item)~="string" or not item:match("^[%w_-]+:[%w_-]+$") or type(quantity)~="number" or quantity%1~=0 or
			quantity<1 or quantity>999 then return false,"invalid village request" end
	local reward_stack=ItemStack(reward or "")
	if not reward_stack:is_empty() and (reward_stack:get_count()<1 or reward_stack:get_count()>99 or
			not core.registered_items[reward_stack:get_name()]) then
		return false,"invalid reward"
	end
	local sequence=village.next_request or 1
	if type(sequence) ~= "number" or sequence % 1 ~= 0 or
			sequence < 1 or sequence >= 2147483647 then
		return false, "village request sequence exhausted"
	end
	if player_delivery_pending(village) then
		return false, "a player delivery is still pending recovery"
	end
	local previous_request = api._copy(village.request)
	local previous_next_request = village.next_request
	village.request={version=sequence,actor=actor,item=item,quantity=quantity,contributed=0,
		reward=reward_stack:to_string()}
	village.next_request=sequence+1
	if type(core.native_village_store_set_village_fields) ~= "function" or
			not core.native_village_store_set_village_fields(id, {
				request=village.request, next_request=sequence + 1}) then
		village.request = previous_request
		village.next_request = previous_next_request
		return false, "could not save village request"
	end
	return true,sequence
end

function api.clear_village_request(id)
	local village=village_view(id,{"operations","request"})
	if not village then return false, "unknown village" end
	if player_delivery_pending(village) then
		return false, "a player delivery is still pending recovery"
	end
	if village.request == nil then return false, "no active village request" end
	local previous = village.request
	if type(core.native_village_store_clear_fields) ~= "function" or
			not core.native_village_store_clear_fields(id, {"request"}) then
		village.request = previous
		return false, "could not save request removal"
	end
	return true
end

local function current_work(village_id, resident_id)
	local job=api.get_resident_job(village_id,resident_id)
	return job and job.kind:gsub("_"," ") or "ready to help"
end

local function resident_greeting(resident, village_id, resident_id, name, familiarity)
	local greeting = familiarity >= 5 and ("It is always good to see you, " .. name .. ".") or
		familiarity >= 2 and ("Good to see you again, " .. name .. ".") or
		("Hello " .. name .. ".")
	return greeting .. " My name is " .. (resident.name or resident_id) ..
		". I am a " .. resident.role .. ", " ..
		current_work(village_id, resident_id) .. "."
end

local function resident_needs(village, village_id, resident_id, resident)
	local request = village.request
	if request and request.contributed < request.quantity then
		return "The village needs " .. (request.quantity - request.contributed) ..
			" " .. request.item .. ". Deliver one while holding it; supplies go to the stockpile."
	end
	local work = current_work(village_id, resident_id)
	if resident.role == "builder" and type(api.get_build_bill) == "function" then
		local bills = api.get_build_bill(village_id)
		if type(bills) == "table" and #bills > 0 then
			local needed, order = {}, {}
			for _, bill in ipairs(bills) do
				for item, count in pairs(bill) do
					if item ~= "actor" and item ~= "project" and
						type(item) == "string" and type(count) == "number" and
						count > 0 then
						if needed[item] == nil then
							needed[item] = 0
							order[#order + 1] = item
						end
						needed[item] = needed[item] + count
					end
				end
			end
			table.sort(order)
			local materials = {}
			for index = 1, math.min(4, #order) do
				local item = order[index]
				materials[#materials + 1] = needed[item] .. " " .. item
			end
			if #materials > 0 then
				return "I am working on village construction. The next steps need " ..
					table.concat(materials, ", ") .. ". Current work: " .. work .. "."
			end
		end
	end
	local role_message = {
		farmer = "I tend the village field and keep seed available for the next planting.",
		lumberjack = "I gather wood and replant the trees we harvest.",
		miner = "I gather stone from the village quarry and stop at its approved boundary.",
		guard = "I watch for hostile creatures and help residents reach shelter.",
		builder = "I work on approved village repairs and building projects.",
	}
	return (role_message[resident.role] or ("I am working as a " .. resident.role .. ".")) ..
		" Current work: " .. work .. "."
end

local function guard_road_warning(village)
	local surfaces = village.road_surfaces
	if type(surfaces) ~= "table" or #surfaces == 0 then return nil end
	local unavailable, area_cache = false, {}
	for index = 1, math.min(#surfaces, 256) do
		local surface = surfaces[index]
		if type(surface) ~= "table" or type(surface.area_id) ~= "string" or
				type(surface.actor) ~= "string" or type(surface.node) ~= "string" or
				type(surface.param2) ~= "number" or not api._position(surface.pos) then
			unavailable = true
		else
			local area = area_cache[surface.area_id]
			if area == nil then
				area = api.area_for(village, surface.area_id) or false
				area_cache[surface.area_id] = area
			end
			if not area or area.kind ~= "road" or area.actor ~= surface.actor then
				return "An approved road section lost its authorization; ask the builder to inspect it."
			end
			if not api._position(area.min) or not api._position(area.max) or
					surface.pos.x < area.min.x or surface.pos.x > area.max.x or
					surface.pos.z < area.min.z or surface.pos.z > area.max.z or
					surface.pos.y < area.min.y - 1 or surface.pos.y > area.max.y then
				return "An approved road surface is now outside its authorized area; ask the builder to inspect it."
			end
			local node = api.is_safe_node_position(surface.pos) and
				core.get_node_or_nil(surface.pos)
			if not node or node.name == "ignore" then
				unavailable = true
			elseif node.name ~= surface.node or
					(node.param2 or 0) ~= surface.param2 or
					not api.is_safe_road_surface(node) then
				return string.format("An approved road surface changed near %d, %d, %d; ask the builder to inspect it.",
					surface.pos.x, surface.pos.y, surface.pos.z)
			else
				local support_pos = {x=surface.pos.x, y=surface.pos.y - 1,
					z=surface.pos.z}
				local head_pos = {x=surface.pos.x, y=surface.pos.y + 1,
					z=surface.pos.z}
				local head_top_pos = {x=surface.pos.x, y=surface.pos.y + 2,
					z=surface.pos.z}
				local support = api.is_safe_node_position(support_pos) and
					core.get_node_or_nil(support_pos)
				local head = api.is_safe_node_position(head_pos) and
					core.get_node_or_nil(head_pos)
				local head_top = api.is_safe_node_position(head_top_pos) and
					core.get_node_or_nil(head_top_pos)
				if not support or support.name == "ignore" or not head or
						head.name == "ignore" or not head_top or head_top.name == "ignore" then
					unavailable = true
				else
					local head_def = core.registered_nodes[head.name]
					local head_top_def = core.registered_nodes[head_top.name]
					local clear_head = head_def and not head_def.walkable and
						(head_def.liquidtype or "none") == "none" and
						(head_def.damage_per_second or 0) <= 0 and
						core.get_item_group(head.name, "water") <= 0 and
						core.get_item_group(head.name, "lava") <= 0
					local clear_top = head_top_def and not head_top_def.walkable and
						(head_top_def.liquidtype or "none") == "none" and
						(head_top_def.damage_per_second or 0) <= 0 and
						core.get_item_group(head_top.name, "water") <= 0 and
						core.get_item_group(head_top.name, "lava") <= 0
					if not api.is_safe_road_surface(support) or
							core.get_item_group(support.name, "falling_node") > 0 or
							not clear_head or not clear_top then
						return string.format("An approved road surface lacks safe footing or clearance near %d, %d, %d; ask the builder to inspect it.",
							surface.pos.x, surface.pos.y, surface.pos.z)
					end
				end
			end
		end
	end
	if unavailable then
		return "Some approved road surfaces are unavailable, so I cannot verify their current condition."
	end
	if #surfaces > 256 then
		return "There are more approved road surfaces than I can inspect at once; ask a builder to check the route."
	end
	return nil
end

local function find_guest_bed(village, player_name)
	if type(village) ~= "table" or type(village.beds) ~= "table" then return nil end
	local bed_ids = {}
	for bed_id, bed in pairs(village.beds) do
		if type(bed_id) == "string" and type(bed) == "table" and bed.usable and
				not bed.resident and type(bed.pos) == "table" and
				not api.guest_bed_is_reserved(village, bed_id, player_name) then
			bed_ids[#bed_ids + 1] = bed_id
		end
	end
	table.sort(bed_ids)
	if type(player_name) == "string" then
		for index, bed_id in ipairs(bed_ids) do
			local reservation = village.guest_bed_reservations and
					village.guest_bed_reservations[bed_id]
			if type(reservation) == "table" and reservation.player == player_name and
					api.guest_bed_is_reserved(village, bed_id) then
				table.remove(bed_ids, index)
				table.insert(bed_ids, 1, bed_id)
				break
			end
		end
	end
	for _, bed_id in ipairs(bed_ids) do
		local bed = village.beds[bed_id]
		local claimed = false
		for _, resident in pairs(village.residents or {}) do
			if type(resident) == "table" and resident.bed and
					api.near(resident.bed, bed.pos, 0.01) then
				claimed = true
				break
			end
		end
		if not claimed then
			local standing = api.get_bed_standing(bed.pos, "", village)
			local actor = village.setup_actor or ""
			if standing and not core.is_protected(standing, actor) and
					not core.is_protected(standing, "") then
				return bed_id, standing
			end
		end
	end
	return nil
end

local function clear_escort(name, message, cancel_task)
	local escort = escorts[name]
	if not escort then return end
	escorts[name] = nil
	escort_owner[escort.guid] = nil
	if escort.worker then escort.worker.pause_until = now() end
	if cancel_task and object_state(escort.object) then
		pcall(core.set_native_mob_task_target, escort.object, nil)
	end
	local player = core.get_player_by_name(name)
	if message and player then core.chat_send_player(name, message) end
end

local function start_guard_escort(name, session, player, village, destination_id)
	local resident = village and village.residents[session.resident]
	if not village or not resident or resident.role ~= "guard" then
		return false, "Only a village guard can escort you"
	end
	local destination = api.get_village_destination(village, destination_id or "stockpile")
	if not destination then return false, "That public destination is no longer available" end
	local object = session.object
	local guid = session.guid
	if escort_owner[guid] then return false, "This guard is already escorting someone" end
	local object_pos = object:get_pos()
	local player_pos = player:get_pos()
	local target = destination.waypoint
	if not object_pos or not player_pos or not api.near(object_pos, target, 32) or
			not api.near(player_pos, object_pos, 4) then
		return false, destination.label .. " is not reachable for a short escort"
	end
	local origin = {
		x = math.floor(object_pos.x + 0.5),
		y = math.floor(object_pos.y + 0.5),
		z = math.floor(object_pos.z + 0.5),
	}
	local actor = village.setup_actor or ""
	if not api.line_to_node_clear(origin, target) then
		return false, destination.label .. " is not visible along a safe escort route"
	end
	local dx, dy, dz = target.x - origin.x, target.y - origin.y, target.z - origin.z
	local samples = math.ceil(math.sqrt(dx * dx + dy * dy + dz * dz) * 2)
	for i = 0, samples do
		local fraction = samples > 0 and i / samples or 0
		local pos = {
			x = math.floor(origin.x + dx * fraction + 0.5),
			y = math.floor(origin.y + dy * fraction + 0.5),
			z = math.floor(origin.z + dz * fraction + 0.5),
		}
		if core.is_protected(pos, actor) or core.is_protected(pos, "") then
			return false, "A protected area blocks the escort route"
		end
	end
	if not core.native_mob_has_ground_path(origin, target, 1, 2) then
		return false, "There is no clear walking route to " .. destination.label
	end
	local worker
	for _, candidate in ipairs(api._active_workers) do
		if candidate.object == object then
			worker = candidate
			break
		end
	end
	if worker then
		api.interrupt_worker(worker)
		worker.pause_until = now() + 95
	end
	core.set_native_mob_task_target(object, nil)
	if not core.set_native_mob_task_target(object, target, 1.5) then
		if worker then worker.pause_until = now() end
		return false, "The guard could not start the escort"
	end
	escorts[name] = {
		object = object,
		guid = guid,
		village = session.village,
		resident = session.resident,
		worker = worker, deadline = now() + 90,
		destination_id = destination.id, label = destination.label,
		target = api._copy(target),
	}
	escort_owner[guid] = name
	return true, "Your guard is leading you to " .. destination.label .. ". Follow along."
end

function api.open_villager(self,clicker)
	local name, pos = player_state(clicker)
	local object_pos, object_guid
	if self then object_pos, object_guid = object_state(self.object) end
	if not name or not object_pos or not self.village_id or not self.resident_id then
		return false
	end
	local village=api._load(self.village_id)
	local resident=village and village.residents[self.resident_id]
	if not resident or not api.near(pos,object_pos,4) then return false end
	if remembered_attacker(self.object,name) then
		core.chat_send_player(name,"I need some space before we can talk again.")
		return false
	end
	if village.alarm then
		core.chat_send_player(name,"It is not safe to talk right now.")
		return false
	end
	if api.reconcile_shop_purchases then
		local recovered, recovery_error = api.reconcile_shop_purchases(self.village_id, clicker)
		if not recovered then
			core.chat_send_player(name, recovery_error or "A previous purchase needs review.")
		end
	end
	if api.reconcile_player_deliveries then
		local recovered, recovery_error = api.reconcile_player_deliveries(
				self.village_id, clicker)
		if not recovered then
			core.chat_send_player(name, recovery_error or "A previous delivery needs review.")
			return false
		end
	end
	-- Purchase or delivery recovery may have committed a newer village record.
	-- Reload before saving the conversation counter so it cannot overwrite that
	-- recovered transaction with the snapshot loaded at function entry.
	village = api._load(self.village_id)
	resident = village and village.residents[self.resident_id]
	if not resident then return false end
	local previous_visits = api._copy(resident.visits)
	local previous_next_offer = village.next_offer
	resident.visits=resident.visits or {}
	local familiarity = 1
	for i=#resident.visits,1,-1 do
		if resident.visits[i].name==name then
			local previous = tonumber(resident.visits[i].familiarity) or 1
			familiarity = math.max(1, math.min(5, math.floor(previous) + 1))
			table.remove(resident.visits,i)
		end
	end
	table.insert(resident.visits,1,{name=name,seen=now(),familiarity=familiarity})
	if #resident.visits>8 then table.remove(resident.visits) end
	local offer_sequence = village.next_offer or 0
	if type(offer_sequence) ~= "number" or offer_sequence % 1 ~= 0 or
			offer_sequence < 0 or offer_sequence >= 9007199254740000 then
		return false
	end
	village.next_offer=offer_sequence+1
	if not api._save(village) then
		resident.visits = previous_visits
		village.next_offer = previous_next_offer
		core.chat_send_player(name, "Village conversation could not be saved; try again")
		return false
	end
	local request=village.request
	local shop_offers,shop_version=api.get_village_shop_offers(self.village_id,self.resident_id)
	shop_offers=shop_offers or {}
	local shop_offer_ids, shop_buyback_ids = {}, {}
	local reportable_threat, reportable_threat_guid
	if resident.role == "guard" then
		reportable_threat, reportable_threat_guid =
			find_reportable_threat(village, pos, 16)
	end
	local form_height=math.max(6.3, 4.5 + math.max(0, #shop_offers-1)*0.75 + 1.0)
	local escort_y=4.5 + #shop_offers*0.75
	local destinations = api.get_village_destinations(village)
	if resident.role == "guard" then form_height=math.max(form_height,escort_y+1.0) end
	if #destinations > 0 then
		form_height=math.max(form_height,escort_y+(#destinations-1)*0.85+1.3)
	end
	local threat_report_y = escort_y + #destinations * 0.85
	if reportable_threat then
		form_height = math.max(form_height, threat_report_y + 1.0)
	end
	local message=resident_greeting(resident,self.village_id,self.resident_id,name,familiarity)
	local inn_action = ""
	if resident.role == "innkeeper" then
		local service_open = api.is_shop_offer_open and api.is_shop_offer_open({},
				village.shop_schedules and village.shop_schedules[self.resident_id])
		local bed_id = service_open and find_guest_bed(village, name)
		local booking_id = api.get_guest_bed_booking(village, name)
		if not service_open then
			inn_action = "label[0.4,3.6;Inn service closed]"
		elseif not bed_id then
			inn_action = "label[0.4,3.6;No usable bed is available]"
		elseif booking_id and api.guest_bed_can_renew(village, name) then
			inn_action = "button[0.4,3.5;3.3,.8;renew_bed;Renew bed booking]"
		elseif booking_id then
			inn_action = "label[0.4,3.6;Booking reached its renewal limit]"
		else
			inn_action = "button[0.4,3.5;3.3,.8;find_bed;Book a vacant bed]"
		end
	end
	local form="formspec_version[4]size[8,"..form_height.."]label[0.4,0.5;"..
		escape((resident.name or self.resident_id).." — "..resident.role).."]"..
		"textarea[0.3,1;7.4,1.1;;"..escape(message).."]"..
		"button[0.4,2.5;3.3,.8;talk;What do you need?]button[4.0,2.5;3.3,.8;directions;Directions]"..
		(resident.role == "innkeeper" and inn_action or
				"button[0.4,3.5;3.3,.8;quit;Goodbye]")
	if request and request.contributed<request.quantity then
		local remaining=request.quantity-request.contributed
		form=form.."button[4.0,3.5;3.3,.8;deliver;Deliver 1]" ..
			"label[4.0,4.1;"..escape(request.item.." needed: "..remaining).."]"
	end
	for index,shop in ipairs(shop_offers) do
		local sale, price = ItemStack(shop.stock), ItemStack(shop.price)
		local y = 4.5 + (index-1)*0.75
		local offer_text = "For sale: " .. sale:get_count() .. " " .. sale:get_name() ..
			" for " .. price:get_count() .. " " .. price:get_name()
		if shop.buy and shop.buy_price then
			local buy, buy_price = ItemStack(shop.buy), ItemStack(shop.buy_price)
			offer_text = offer_text .. "; buys " .. buy:get_count() .. " " .. buy:get_name() ..
				" for " .. buy_price:get_count() .. " " .. buy_price:get_name()
		end
		form=form.."label[.4,"..y..";"..escape(offer_text).."]"
		if api.is_shop_offer_open and api.is_shop_offer_open(
				shop, shop.service_schedule) then
			form=form.."button[6.0,"..y..";1.6,.65;buy_"..index..";Buy]"
			if shop.buy and shop.buy_price then
				form = form .. "button[4.2," .. y .. ";1.6,.65;sell_" .. index .. ";Sell]"
			end
		else
			form=form.."label[6.0,"..y..";Closed]"
		end
		shop_offer_ids[index]=shop.id
		shop_buyback_ids[index] = shop.buy and shop.buy_price and shop.id or false
	end
	for index, destination in ipairs(destinations) do
		local y=escort_y+(index-1)*0.85
		form=form.."button[.4,"..y..";3.3,.8;directions_"..destination.id..
			";Directions: "..escape(destination.label).."]"
		if resident.role == "guard" then
			form=form.."button[4.0,"..y..";3.3,.8;escort_"..destination.id..
				";Escort: "..escape(destination.label).."]"
		end
	end
	if reportable_threat then
		form = form .. "button[.4," .. threat_report_y ..
			";7.2,.8;report_threat;Report nearby hostile to guard]"
	end
	local formname = "freeminer_villagers:" .. self.village_id .. ":" ..
		self.resident_id .. ":" .. name .. ":" .. village.next_offer
	core.show_formspec(name,formname,form)
	for _,worker in ipairs(api._active_workers) do
		if worker.object==self.object then api.interrupt_worker(worker);worker.pause_until=now()+20 end
	end
	sessions[name]={village=self.village_id,resident=self.resident_id,object=self.object,
		guid=object_guid,offer=village.next_offer,
		request_version=request and request.version or 0,
		shop_version=shop_version or 0,
		service_version=village.shop_offer_version or 0,
		shop_offer_ids=shop_offer_ids,
		shop_buyback_ids=shop_buyback_ids,
		threat_guid=reportable_threat_guid,
		expires=now()+30}
	return true
end

local function active_session(player)
	local name, player_pos = player_state(player)
	local session=name and sessions[name]
	local object_pos, object_guid
	if session then object_pos, object_guid = object_state(session.object) end
	if not session or not object_pos or session.expires<now() or
			not api.near(player_pos,object_pos,4) or object_guid~=session.guid then
		if name then sessions[name]=nil end
		return nil
	end
	return session
end

local function destination_request(fields, prefix)
	if fields[prefix] then return true, "stockpile" end -- legacy stockpile buttons
	for key, value in pairs(fields or {}) do
		if value then
			local id = key:match("^"..prefix.."_([%w_-]+)$")
			if id then return true, id end
		end
	end
	return false, nil
end

if core.register_on_player_receive_fields then core.register_on_player_receive_fields(function(player,formname,fields)
	local name = player_state(player)
	if not name or type(formname) ~= "string" or type(fields) ~= "table" then
		return false
	end
	local village_id,resident_id,owner,offer=formname:match(
		"^freeminer_villagers:([%w_-]+):([%w_-]+):([%w_-]+):(%d+)$")
	if not village_id or owner~=name or not sessions[name] or
			sessions[name].offer ~= tonumber(offer) then return false end
	local session=sessions[name]
	if session.village~=village_id or session.resident~=resident_id then return true end
	if fields.quit then sessions[name]=nil;return true end
	session=active_session(player)
	if session and remembered_attacker(session.object,name) then
		core.chat_send_player(name,"The villager needs some space before continuing.")
		if core.close_formspec then core.close_formspec(name,formname) end
		sessions[name]=nil
		return true
	end
	if not session then return true end
	local village=api._load(village_id)
	if not village or village.alarm then
		core.chat_send_player(name,"A threat interrupted the conversation.")
		if core.close_formspec then core.close_formspec(name,formname) end
		sessions[name]=nil
		return true
	end
	session.expires=now()+30
	local directions_requested, direction_id = destination_request(fields, "directions")
	local escort_requested, escort_id = destination_request(fields, "escort")
	if fields.report_threat then
		local resident = village.residents[resident_id]
		local threat = resident and resident.role == "guard" and
				session.threat_guid and
				find_reportable_threat(village, player:get_pos(), 24,
					session.threat_guid)
		if threat and api.raise_village_alarm and
				api.raise_village_alarm(village_id, threat) then
			core.chat_send_player(name, "The guard has been alerted to the nearby threat.")
		else
			core.chat_send_player(name, "That threat is no longer nearby or could not be reported.")
		end
		sessions[name]=nil
		if core.close_formspec then core.close_formspec(name,formname) end
	elseif directions_requested then
		local destination=api.get_village_destination(village,direction_id)
		if not destination then
			core.chat_send_player(name,"That public destination is no longer available")
			return true
		end
		local waypoint=destination.waypoint
		local text=string.format("%s waypoint: %d %d %d; the route is verified only when you walk it.",
			destination.label,waypoint.x,waypoint.y,waypoint.z)
		core.chat_send_player(name,text)
		if player.hud_add then
			local id=player:hud_add({type="waypoint",name=destination.label,text="m",number=0x66cc99,
				world_pos=waypoint})
			core.after(20,function()
				local current=core.get_player_by_name(name)
				if current and id then current:hud_remove(id) end
			end)
		end
	elseif fields.deliver then
		local _,message=api.complete_player_delivery(session,player)
		core.chat_send_player(name,message or "Delivery was not accepted")
		sessions[name]=nil
		if core.close_formspec then core.close_formspec(name,formname) end
	elseif fields.find_bed or fields.renew_bed then
		local resident = village.residents[resident_id]
		local schedule = village.shop_schedules and village.shop_schedules[resident_id]
		local current_service_version = village.shop_offer_version or 0
		if not resident or resident.role ~= "innkeeper" or
				not api.is_shop_offer_open or not api.is_shop_offer_open({}, schedule) then
			core.chat_send_player(name, "The inn service is closed.")
		elseif session.service_version ~= current_service_version then
			core.chat_send_player(name, "Inn hours changed; open the conversation again.")
		else
			local bed_id = find_guest_bed(village, name)
			local existing_bed_id = api.get_guest_bed_booking(village, name)
			local booking, booking_error
			if fields.renew_bed then
				if bed_id and bed_id == existing_bed_id then
					booking, booking_error = api.renew_guest_bed(village_id,
							resident_id, bed_id, name, session.service_version)
				else
					booking_error = "your bed booking is no longer active"
				end
			elseif bed_id then
				booking, booking_error = api.book_guest_bed(village_id,
						resident_id, bed_id, name, session.service_version)
			end
			if booking then
				local standing = booking.standing
				local remaining = api.guest_bed_seconds_remaining(booking.expires)
				if not remaining then
					core.chat_send_player(name,
							"Bed booking time is unavailable; please try again.")
					return true
				end
				remaining = math.ceil(remaining)
				local verb = booking.renewed and "Bed booking renewed" or
						fields.renew_bed and "Bed booking at its maximum" or "Bed booked"
				core.chat_send_player(name, string.format(
						"%s for about %d minute(s), at %d %d %d.", verb,
						math.max(1, math.ceil(remaining / 60)), standing.x, standing.y,
						standing.z))
				if player.hud_add then
					local waypoint = player:hud_add({type="waypoint",
						name="vacant village bed", text="m", number=0x66cc99,
						world_pos=standing})
					core.after(20, function()
						local current = core.get_player_by_name(name)
						if current and waypoint then current:hud_remove(waypoint) end
					end)
				end
			else
				core.chat_send_player(name, booking_error or
						"The inn has no currently usable vacant bed.")
			end
		end
	else
		local index, selling
		for offer_index = 1, #session.shop_buyback_ids do
			if fields["sell_" .. offer_index] then
				index = offer_index
				selling = true
				break
			end
		end
		for offer_index = 1, #session.shop_offer_ids do
			if not index and fields["buy_" .. offer_index] then
				index = offer_index
				break
			end
		end
		if index then
			local offer_id
			if selling then
				offer_id = session.shop_buyback_ids[index]
			else
				offer_id = session.shop_offer_ids[index]
			end
			local message
			if offer_id then
				local complete
				if selling then
					complete = api.complete_shop_sale
				else
					complete = api.complete_shop_purchase
				end
				if type(complete) == "function" then
					local _, result = complete(session, player, offer_id)
					message = result
				else
					message = "Shop transaction service is unavailable"
				end
			else
				message = selling and "This buyback offer is no longer available" or
					"This shop offer is no longer available"
			end
			core.chat_send_player(name,message or "The shop transaction was not completed")
			sessions[name]=nil
			if core.close_formspec then core.close_formspec(name,formname) end
		elseif escort_requested then
			local ok,message=start_guard_escort(name,session,player,village,escort_id)
			core.chat_send_player(name,message)
			sessions[name]=nil
			if core.close_formspec then core.close_formspec(name,formname) end
		elseif fields.talk then
			local resident=village.residents[resident_id]
			if not resident then
				core.chat_send_player(name, "This resident is no longer registered.")
				sessions[name] = nil
				if core.close_formspec then core.close_formspec(name, formname) end
				return true
			end
			local nearby_threat = resident and resident.role == "guard" and
					session.threat_guid and find_reportable_threat(village,
					player:get_pos(), 24, session.threat_guid)
			if nearby_threat then
				core.chat_send_player(name,
					"There is a hostile nearby. Keep clear of the area while I respond.")
			else
				local road_warning = resident.role == "guard" and
					guard_road_warning(village)
				core.chat_send_player(name, road_warning or
					resident_needs(village,village_id,resident_id,resident))
			end
		end
	end
	return true
end)
end

if core.register_on_leaveplayer then core.register_on_leaveplayer(function(player)
	local name = player_state(player)
	if name then sessions[name]=nil end
end) end
local function maintain_interaction_sessions()
	for name,session in pairs(sessions) do
		local player=core.get_player_by_name(name)
		local village=api._load(session.village)
		if not player or active_session(player) ~= session or not village or village.alarm then
			sessions[name]=nil
			if core.close_formspec then core.close_formspec(name,"freeminer_villagers:"..
				session.village..":"..session.resident..":"..name..":"..session.offer) end
		end
	end
	for name,escort in pairs(escorts) do
		local player = core.get_player_by_name(name)
		local village = api._load(escort.village)
		local player_name, player_pos = player_state(player)
		local object_pos, object_guid = object_state(escort.object)
		local status_ok, status = false, nil
		if object_pos then
			status_ok, status = pcall(core.get_native_mob_task_status, escort.object)
		end
		if not status_ok then status = nil end
		if not player_name or not player_pos or not object_pos or not village or
				object_guid ~= escort.guid then
			clear_escort(name, nil, true)
		elseif village and village.alarm then
			clear_escort(name, "A threat interrupted the escort.", false)
		elseif now() >= escort.deadline then
			clear_escort(name, "The escort ended after its time limit.", true)
		elseif status == "arrived" then
			local destination=api.get_village_destination(village,escort.destination_id)
			if not destination or not api.near(destination.waypoint,escort.target,0.01) then
				clear_escort(name,"The destination changed; the escort has ended.",true)
			elseif api.near(object_pos,escort.target,3) and
					api.near(player:get_pos(),escort.target,6) then
				clear_escort(name,"You have reached " .. escort.label .. ".",true)
			else
				clear_escort(name,"The escort ended before you reached the destination.",true)
			end
		elseif status == "blocked" or status == "interrupted" then
			clear_escort(name, "The route was interrupted; the escort has ended.", false)
		end
	end
end
local periodic = type(core.register_native_periodic_step) == "function" and
	core.register_native_periodic_step(1, maintain_interaction_sessions, 1) == true
if not periodic then
	local elapsed = 0
	core.register_globalstep(function(dtime)
		elapsed = elapsed + dtime
		if elapsed < 1 then return end
		elapsed = 0
		maintain_interaction_sessions()
	end)
end
