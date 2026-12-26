local api = freeminer_villagers
local MAX_PLAYER_DELIVERY_RECEIPTS = 128
local MAX_PLAYER_INVENTORY_SLOTS = 256

local function valid_counter(value, minimum, maximum)
	return type(value) == "number" and value % 1 == 0 and
			value >= minimum and value <= maximum
end

local function valid_request(request)
	return type(request) == "table" and
		valid_counter(request.version, 1, 2147483647) and
		valid_counter(request.quantity, 1, 999) and
		valid_counter(request.contributed, 0, request.quantity)
end

local function same_reward(candidate, reward)
	local stack = ItemStack(candidate)
	if stack:get_name() ~= reward:get_name() or
			stack:get_count() < reward:get_count() then
		return false
	end
	stack:set_count(reward:get_count())
	return stack:equals(reward)
end

local function valid_changes(changes, maximum_index)
	if type(changes) ~= "table" then return false end
	local count = 0
	for index, change in pairs(changes) do
		if type(index) ~= "number" or index % 1 ~= 0 or index < 1 or
				index > maximum_index or type(change) ~= "table" or
				type(change.before) ~= "string" or #change.before > 4096 or
				type(change.after) ~= "string" or #change.after > 4096 then
			return false
		end
		for _, serialized in ipairs({change.before, change.after}) do
			if serialized ~= "" then
				local stack = ItemStack(serialized)
				if stack:is_empty() or stack:to_string() ~= serialized then return false end
			end
		end
		count = count + 1
	end
	return count > 0
end

local function changes_match(changes, inventory)
	for index, change in pairs(changes) do
		local current = inventory:get_stack("main", index):to_string()
		if current ~= change.before and current ~= change.after then return false end
	end
	return true
end

local function apply_changes(changes, inventory)
	for index, change in pairs(changes) do
		if inventory:get_stack("main", index):to_string() == change.before then
			inventory:set_stack("main", index, ItemStack(change.after))
		end
	end
end

local function prune_player_delivery_receipts(village)
	local receipts = {}
	for nonce, operation in pairs(village.operations or {}) do
		if type(nonce) == "string" and type(operation) == "table" and
				operation.phase == "committed" and
				(operation.kind == "player_delivery" or
					(operation.kind == nil and type(operation.delivered) == "string")) then
			local _, offer, version = nonce:match("^([%w_-]+):(%d+):(%d+)$")
			offer, version = tonumber(offer), tonumber(version)
			if offer and version then
				receipts[#receipts + 1] = {nonce = nonce, offer = offer, version = version}
			end
		end
	end
	if #receipts <= MAX_PLAYER_DELIVERY_RECEIPTS then return end
	table.sort(receipts, function(first, second)
		if first.version ~= second.version then return first.version > second.version end
		if first.offer ~= second.offer then return first.offer > second.offer end
		return first.nonce > second.nonce
	end)
	for index = MAX_PLAYER_DELIVERY_RECEIPTS + 1, #receipts do
		village.operations[receipts[index].nonce] = nil
	end
end

local function open_stockpile(village)
	local position = village.stockpile
	if type(position) ~= "table" or type(position.x) ~= "number" or
			type(position.y) ~= "number" or type(position.z) ~= "number" then
		return nil, "saved delivery needs operator review: invalid stockpile position"
	end
	local node = core.get_node_or_nil(position)
	if not node or node.name ~= "freeminer_villagers:stockpile" then
		return nil, "village stockpile is unavailable for delivery recovery"
	end
	local meta = core.get_meta(position)
	if meta:get_string("village_id") ~= village.id then
		return nil, "village stockpile identity changed; contact an administrator"
	end
	local inventory = meta:get_inventory()
	if inventory:get_size("main") ~= 32 then
		return nil, "village stockpile inventory changed; contact an administrator"
	end
	return inventory
end

-- Prepared player deliveries use exact player and stockpile slot snapshots.
-- Replaying them is safe after a crash because every slot must still match its
-- recorded before or after value before any side is changed.
function api.reconcile_player_deliveries(village_id, player)
	local village = core.native_village_store_fields(village_id,
		{"id", "operations", "request", "stockpile"})
	if not village then return false, "unknown village" end
	local player_ok, is_player = pcall(function()
		return player and player:is_player()
	end)
	if not player_ok or not is_player then return false, "player unavailable" end
	local player_name = player:get_player_name()
	local player_inventory = player:get_inventory()
	local stock_inventory
	for _, operation in pairs(village.operations or {}) do
		if type(operation) == "table" and operation.phase == "prepared" and
				(operation.kind == "player_delivery" or
					(operation.kind == nil and type(operation.delivered) == "string" and
						type(operation.slot) == "number")) and
				operation.player == player_name then
			if operation.kind ~= "player_delivery" or
					type(operation.player_size) ~= "number" or
					operation.player_size % 1 ~= 0 or operation.player_size < 1 or
					operation.player_size > MAX_PLAYER_INVENTORY_SLOTS or
					player_inventory:get_size("main") ~= operation.player_size or
					not valid_changes(operation.player_changes,
						player_inventory:get_size("main")) or
					not valid_changes(operation.stock_changes, 32) or
					not valid_counter(operation.request_version, 1, 2147483647) or
					not valid_counter(operation.request_before, 0, 999) or
					operation.request_after ~= operation.request_before + 1 or
					type(operation.finishing) ~= "boolean" then
				return false, "a saved player delivery needs operator review"
			end
			local request = village.request
			if not valid_request(request) or
					operation.request_after > request.quantity or
					operation.finishing ~= (operation.request_after == request.quantity) or
					request.version ~= operation.request_version or
					(request.contributed ~= operation.request_before and
						request.contributed ~= operation.request_after) then
				return false, "delivery request changed; contact an administrator"
			end
			if not stock_inventory then
				local stock_error
				stock_inventory, stock_error = open_stockpile(village)
				if not stock_inventory then return false, stock_error end
			end
			if not changes_match(operation.player_changes, player_inventory) or
					not changes_match(operation.stock_changes, stock_inventory) then
				return false, "a saved player delivery conflicts with changed inventory; contact an administrator"
			end
			apply_changes(operation.player_changes, player_inventory)
			apply_changes(operation.stock_changes, stock_inventory)
			if request.contributed == operation.request_before then
				request.contributed = operation.request_after
			end
			if operation.finishing then request.rewarded_to = operation.player end
			operation.phase = "committed"
			prune_player_delivery_receipts(village)
			if type(core.native_village_store_set_village_fields) ~= "function" or
					not core.native_village_store_set_village_fields(village_id, {
						operations=village.operations, request=village.request}) then
				return false, "delivery was applied but its recovery record could not be saved"
			end
			return true, "recovered"
		end
	end
	return true
end

local function build_player_changes(player, delivered, reward)
	local inventory = player:get_inventory()
	local size = inventory:get_size("main")
	if size < 1 or size > MAX_PLAYER_INVENTORY_SLOTS then
		return nil, "Player inventory is outside the delivery limit"
	end
	local before, after = {}, {}
	for index = 1, size do
		before[index] = inventory:get_stack("main", index):to_string()
		after[index] = ItemStack(before[index])
	end
	local wield_index = player:get_wield_index()
	if type(wield_index) ~= "number" or wield_index % 1 ~= 0 or
			wield_index < 1 or wield_index > size then
		return nil, "Invalid wielded item slot"
	end
	local held = after[wield_index]
	if held:is_empty() or held:get_name() ~= delivered:get_name() then
		return nil, "Hold the exact requested item"
	end
	held:take_item(delivered:get_count())
	if not reward:is_empty() then
		local remaining = ItemStack(reward)
		for index, stack in ipairs(after) do
			if not stack:is_empty() and stack:item_fits(remaining) then
				remaining = stack:add_item(remaining)
				if remaining:is_empty() then break end
			end
		end
		for index, stack in ipairs(after) do
			if remaining:is_empty() then break end
			if stack:is_empty() then remaining = stack:add_item(remaining) end
		end
		if not remaining:is_empty() then return nil, "Make room for the reward first" end
	end
	local changes = {}
	for index, stack in ipairs(after) do
		local after_string = stack:to_string()
		if after_string ~= before[index] then
			changes[index] = {before = before[index], after = after_string}
		end
	end
	return changes, size
end

function api.complete_player_delivery(session, player)
	if type(session) ~= "table" or type(session.village) ~= "string" or
			type(session.guid) ~= "string" or session.guid == "" or
			not valid_counter(session.request_version, 0, 2147483647) or
			not valid_counter(session.offer, 1, 9007199254740000) then
		return false, "This offer is no longer open"
	end
	local player_ok, is_player = pcall(function()
		return player and player:is_player()
	end)
	local object = session.object
	if not player_ok or not is_player or not object then
		return false, "This offer is no longer open"
	end
	local object_ok, has_object_methods = pcall(function()
		return type(object.get_pos) == "function" and
				type(object.get_guid) == "function"
	end)
	if not object_ok or not has_object_methods then
		return false, "This offer is no longer open"
	end
	local recovered, recovery_result = api.reconcile_player_deliveries(
			session.village, player)
	if not recovered then return nil, recovery_result end
	if recovery_result == "recovered" then
		return true, "Your previous delivery was recovered; open a new offer"
	end
	local village = core.native_village_store_fields(session.village,
		{"id", "operations", "request", "stockpile"})
	local request = village and village.request
	local target_ok, is_current_target = pcall(function()
		return object:get_guid() == session.guid and
				api.near(player:get_pos(), object:get_pos(), 4)
	end)
	if not valid_request(request) or request.contributed >= request.quantity or
			session.request_version ~= request.version or
			not target_ok or not is_current_target then
		return false, "This offer is no longer open"
	end
	local nonce = session.village .. ":" .. session.offer .. ":" .. request.version
	village.operations = village.operations or {}
	if village.operations[nonce] then return nil, "already committed" end
	local pending_count = 0
	for _, operation in pairs(village.operations) do
		if type(operation) == "table" and operation.phase == "prepared" and
				(operation.kind == "player_delivery" or
					(operation.kind == nil and type(operation.delivered) == "string" and
						type(operation.slot) == "number")) then
			pending_count = pending_count + 1
		end
	end
	if pending_count > 0 then
		return nil, "A player delivery is awaiting recovery"
	end
	local held = player:get_wielded_item()
	if held:is_empty() or held:get_name() ~= request.item then
		return nil, "Hold the exact requested item"
	end
	local actor = request.actor
	local slots, locks = api.get_stockpile(session.village, actor),
		api.get_stockpile_slot_locks(session.village, actor)
	if not slots or not locks then return nil, "Stockpile unavailable or protected" end
	local delivered = ItemStack(held)
	delivered:set_count(1)
	local destination
	for index, value in ipairs(slots) do
		local candidate = ItemStack(value)
		if not locks[index] and candidate:item_fits(delivered) then
			destination = index
			break
		end
	end
	if not destination then
		return nil, "Stockpile has no unlocked space; your item was not taken"
	end
	local stock_before, stock_after = {}, {}
	for index, value in ipairs(slots) do
		stock_before[index] = ItemStack(value)
		stock_after[index] = ItemStack(value)
	end
	stock_after[destination]:add_item(delivered)
	local finishing = request.contributed + 1 == request.quantity
	local reward = finishing and ItemStack(request.reward) or ItemStack("")
	local reward_slot
	if not reward:is_empty() then
		for index, candidate in ipairs(stock_after) do
			if not locks[index] and candidate:get_name() == reward:get_name() and
					same_reward(candidate, reward) then
				reward_slot = index
				break
			end
		end
		if not reward_slot then
			return nil, "The promised reward is sold out; your item was not taken"
		end
		stock_after[reward_slot]:take_item(reward:get_count())
	end
	local stock_changes = {}
	for index, after in ipairs(stock_after) do
		local before_string = stock_before[index]:to_string()
		local after_string = after:to_string()
		if before_string ~= after_string then
			stock_changes[index] = {before = before_string, after = after_string}
		end
	end
	local player_changes, player_size = build_player_changes(player, delivered, reward)
	if not player_changes then return nil, player_size end
	if next(player_changes) == nil then
		return nil, "The delivery reward matches the item being offered"
	end
	local inventory = core.get_meta(village.stockpile):get_inventory()
	for index, change in pairs(stock_changes) do
		if inventory:get_stack("main", index):to_string() ~= change.before or locks[index] then
			return nil, "Stockpile changed; inspect the village stockpile"
		end
	end
	if not changes_match(player_changes, player:get_inventory()) then
		return nil, "Player inventory changed; open the offer again"
	end
	local operation = {
		kind = "player_delivery",
		phase = "prepared",
		player = player:get_player_name(),
		player_size = player_size,
		player_changes = player_changes,
		stock_changes = stock_changes,
		request_version = request.version,
		request_before = request.contributed,
		request_after = request.contributed + 1,
		finishing = finishing,
	}
	village.operations[nonce] = operation
	if type(core.native_village_store_set_village_fields) ~= "function" or
			not core.native_village_store_set_village_fields(session.village,
				{operations=village.operations, request=village.request}) then
		local verified, verify_error = api._verify_operation(
				village.id, nonce, operation)
		if verified == false then
			village.operations[nonce] = nil
			return nil, "Could not save delivery intent; nothing was changed"
		elseif verified ~= true then
			return nil, "Delivery intent could not be verified; retry after storage recovers" ..
				(verify_error and (": " .. tostring(verify_error)) or "")
		end
	end
	local committed, commit_error = api.reconcile_player_deliveries(
			session.village, player)
	if not committed then return nil, commit_error end
	return true, finishing and "Delivery complete" or "Thank you for helping the village"
end
