-- Bounded purchases from mapped Earth marketplace residents.
return function(core, storage, resolve_seller, nearby_market)
	local PREFIX = "earth_market_stock:"
	local PENDING_PREFIX = "earth_market_pending:"
	local PLAYER_PENDING_PREFIX = "earth_market_player_pending:"
	local MAX_OFFERS = 4
	local MAX_INVENTORY_SLOTS = 64
	local MAX_STOCKED_MARKETS = 256
	local MAX_SESSIONS = 64
	local DEFAULT_SALES = {
		"farming:bread 2", "default:apple 3", "default:glass 4", "default:torch 4",
	}
	local DEFAULT_PRICES = {
		"default:gold_ingot 1", "default:steel_ingot 1",
		"default:copper_ingot 1", "default:tin_ingot 1",
	}
	local DEFAULT_STOCK = {8, 6, 6, 6}
	local sessions = {}
	local session_sequence = 0

	local function escape(value)
		if core.formspec_escape then return core.formspec_escape(tostring(value)) end
		return (tostring(value):gsub("[%[%],;]", " "))
	end

	local function valid_market_key(key)
		return type(key) == "string" and #key > 0 and #key <= 192 and
			key:match("^[%w:_%-]+$") ~= nil
	end

	local function read(key)
		local ok, value = pcall(storage.get_string, storage, key)
		if not ok or type(value) ~= "string" then return nil end
		return value
	end

	local function write(key, value)
		local ok, matches = pcall(function()
			storage:set_string(key, value)
			return storage:get_string(key) == value
		end)
		return ok and matches == true
	end

	local function stock_record_count()
		local ok, data = pcall(storage.to_table, storage)
		if not ok or type(data) ~= "table" or type(data.fields) ~= "table" then
			return MAX_STOCKED_MARKETS
		end
		local count = 0
		for key in pairs(data.fields) do
			if type(key) == "string" and key:sub(1, #PREFIX) == PREFIX then
				count = count + 1
			end
		end
		return count
	end

	local function configured_stack(setting, fallback)
		local raw = core.settings:get(setting)
		if raw == nil then raw = fallback end
		if type(raw) ~= "string" or raw == "" then return nil end
		local ok, stack = pcall(ItemStack, raw)
		if not ok or not stack or stack:is_empty() then return nil end
		local name = stack:get_name()
		if type(name) ~= "string" or not name:match("^[%w_-]+:[%w_-]+$") or
				not core.registered_items[name] or stack:get_count() < 1 or
				stack:get_count() > 99 or stack:get_count() > stack:get_stack_max() or
				#stack:to_string() > 512 then
			return nil
		end
		return stack
	end

	local function get_offers()
		local offers, signature_rows = {}, {}
		for index = 1, MAX_OFFERS do
			local sale = configured_stack(
				"fm_earth_mob_market_offer_" .. index, DEFAULT_SALES[index])
			local price = configured_stack(
				"fm_earth_mob_market_price_" .. index, DEFAULT_PRICES[index])
			local stock_setting = core.settings:get("fm_earth_mob_market_stock_" .. index)
			local initial_stock = stock_setting == nil and DEFAULT_STOCK[index] or
				tonumber(stock_setting) or 0
			if sale and price and initial_stock % 1 == 0 and
					initial_stock >= 0 and initial_stock <= 99 and initial_stock > 0 then
				local offer = {
					id = index,
					sale = sale:to_string(),
					price = price:to_string(),
					initial_stock = initial_stock,
				}
				offers[#offers + 1] = offer
				signature_rows[#signature_rows + 1] = {
					index, offer.sale, offer.price, initial_stock,
				}
			end
		end
		local ok, signature = pcall(core.serialize, signature_rows)
		if not ok or type(signature) ~= "string" or #signature > 4096 then
			return nil, nil, "market offer configuration could not be serialized"
		end
		return offers, signature
	end

	local function initial_counts(offers)
		local counts = {}
		for _, offer in ipairs(offers) do counts[offer.id] = offer.initial_stock end
		return counts
	end

	local function valid_counts(counts, offers)
		if type(counts) ~= "table" then return false end
		local expected = {}
		for _, offer in ipairs(offers) do expected[offer.id] = true end
		for key, value in pairs(counts) do
			if type(key) ~= "number" or key % 1 ~= 0 or not expected[key] or
					type(value) ~= "number" or value % 1 ~= 0 or value < 0 or value > 99 then
				return false
			end
		end
		for id in pairs(expected) do
			if counts[id] == nil then return false end
		end
		return true
	end

	local function valid_count_map(counts)
		if type(counts) ~= "table" then return false end
		local count = 0
		for id, value in pairs(counts) do
			count = count + 1
			if type(id) ~= "number" or id % 1 ~= 0 or id < 1 or id > MAX_OFFERS or
					type(value) ~= "number" or value % 1 ~= 0 or value < 0 or value > 99 then
				return false
			end
		end
		return count > 0 and count <= MAX_OFFERS
	end

	local function decode(raw, limit)
		if type(raw) ~= "string" or raw == "" or #raw > limit then return nil end
		local ok, value = pcall(core.deserialize, raw, true)
		if not ok or type(value) ~= "table" then return nil end
		return value
	end

	local function load_stock(market_key, offers, signature)
		if not valid_market_key(market_key) then return nil, "invalid market identity" end
		local storage_key = PREFIX .. market_key
		local raw = read(storage_key)
		if raw == nil then return nil, "market stock storage is unavailable" end
		if raw ~= "" then
			local record = decode(raw, 8192)
			if not record or record.version ~= 1 or type(record.signature) ~= "string" or
					type(record.counts) ~= "table" then
				return nil, "market stock record is corrupt"
			end
			if record.signature == signature then
				if not valid_counts(record.counts, offers) then
					return nil, "market stock record is corrupt"
				end
				return record.counts
			end
		elseif stock_record_count() >= MAX_STOCKED_MARKETS then
			return nil, "Earth marketplace stock record limit reached"
		end
		local counts = initial_counts(offers)
		local ok, initial = pcall(core.serialize, {
			version = 1,
			signature = signature,
			counts = counts,
		})
		if not ok or type(initial) ~= "string" or #initial > 8192 or
				not write(storage_key, initial) then
			return nil, "could not initialize market stock"
		end
		return counts
	end

	local function write_stock(market_key, signature, counts)
		local ok, raw = pcall(core.serialize, {
			version = 1,
			signature = signature,
			counts = counts,
		})
		if not ok or type(raw) ~= "string" or #raw > 8192 or
				not write(PREFIX .. market_key, raw) then
			return false
		end
		return true
	end

	local function same_counts(first, second)
		if type(first) ~= "table" or type(second) ~= "table" then return false end
		for id, value in pairs(first) do
			if second[id] ~= value then return false end
		end
		for id, value in pairs(second) do
			if first[id] ~= value then return false end
		end
		return true
	end

	local function valid_stock_transition(before, after, offer_id)
		if not valid_count_map(before) or not valid_count_map(after) or
				type(offer_id) ~= "number" or before[offer_id] == nil or
				before[offer_id] < 1 then
			return false
		end
		local expected = {}
		for id, count in pairs(before) do
			expected[id] = id == offer_id and count - 1 or count
		end
		return same_counts(expected, after)
	end

	local function same_stack_type(first, second)
		first = ItemStack(first)
		second = ItemStack(second)
		if first:is_empty() or second:is_empty() then
			return first:is_empty() and second:is_empty()
		end
		first:set_count(1)
		second:set_count(1)
		return first:to_string() == second:to_string()
	end

	local function valid_changes(changes, size)
		if type(changes) ~= "table" then return false end
		local count = 0
		for index, change in pairs(changes) do
			count = count + 1
			if type(index) ~= "number" or index % 1 ~= 0 or index < 1 or index > size or
					type(change) ~= "table" or type(change.before) ~= "string" or
					type(change.after) ~= "string" or #change.before > 1024 or
					#change.after > 1024 then
				return false
			end
			local before_ok, before = pcall(ItemStack, change.before)
			local after_ok, after = pcall(ItemStack, change.after)
			if not before_ok or not after_ok or not before or not after or
					before:to_string() ~= change.before or after:to_string() ~= change.after then
				return false
			end
		end
		return count > 0 and count <= MAX_INVENTORY_SLOTS
	end

	local function clear_pending(market_key, player_name)
		if not write(PENDING_PREFIX .. market_key, "") then return false end
		local player_key = PLAYER_PENDING_PREFIX .. player_name
		local indexed = read(player_key)
		if indexed == market_key and not write(player_key, "") then return false end
		return true
	end

	local function reconcile_pending(market_key, player)
		local raw = read(PENDING_PREFIX .. market_key)
		if raw == nil then return false, "market transaction storage is unavailable" end
		local name = player and player:get_player_name()
		if raw == "" then
			if type(name) == "string" and
					read(PLAYER_PENDING_PREFIX .. name) == market_key then
				write(PLAYER_PENDING_PREFIX .. name, "")
			end
			return true
		end
		local pending = decode(raw, 32768)
		if not pending or pending.version ~= 1 or pending.market_key ~= market_key or
				type(pending.player) ~= "string" or #pending.player == 0 or
				type(pending.signature) ~= "string" or #pending.signature > 4096 or
				type(pending.offer_id) ~= "number" or pending.offer_id % 1 ~= 0 or
				pending.offer_id < 1 or pending.offer_id > MAX_OFFERS or
				not valid_stock_transition(pending.stock_before,
					pending.stock_after, pending.offer_id) or
				pending.player ~= name or
				type(pending.player_size) ~= "number" or pending.player_size % 1 ~= 0 or
				pending.player_size < 1 or pending.player_size > MAX_INVENTORY_SLOTS then
			return false, "a market purchase needs recovery by its original player"
		end
		local stock_raw = read(PREFIX .. market_key)
		local stock_record = decode(stock_raw, 8192)
		if not stock_record or stock_record.version ~= 1 or
				stock_record.signature ~= pending.signature or
				not valid_count_map(stock_record.counts) or
				(not same_counts(stock_record.counts, pending.stock_before) and
					not same_counts(stock_record.counts, pending.stock_after)) then
			return false, "market stock conflicts with a pending purchase; contact an administrator"
		end
		local inventory = player:get_inventory()
		if not inventory or inventory:get_size("main") ~= pending.player_size or
				not valid_changes(pending.player_changes, pending.player_size) then
			return false, "player inventory does not match the pending market purchase"
		end
		for index, change in pairs(pending.player_changes) do
			local current = inventory:get_stack("main", index):to_string()
			if current ~= change.before and current ~= change.after then
				return false, "player inventory changed during purchase recovery; contact an administrator"
			end
		end
		local inventory_applied = pcall(function()
			for index, change in pairs(pending.player_changes) do
				if inventory:get_stack("main", index):to_string() == change.before then
					inventory:set_stack("main", index, ItemStack(change.after))
				end
			end
		end)
		if not inventory_applied then
			return false, "market purchase inventory recovery will retry"
		end
		if same_counts(stock_record.counts, pending.stock_before) and
				not write_stock(market_key, pending.signature, pending.stock_after) then
			return false, "purchase items were applied; market stock recovery will retry"
		end
		if not clear_pending(market_key, name) then
			return false, "purchase was applied; transaction receipt cleanup will retry"
		end
		return true
	end

	local function recover_player(player)
		local name = player and player:get_player_name()
		if type(name) ~= "string" or #name == 0 or #name > 64 then
			return false, "invalid player identity"
		end
		local market_key = read(PLAYER_PENDING_PREFIX .. name)
		if market_key == nil then return false, "market transaction storage is unavailable" end
		if market_key == "" then return true end
		if not valid_market_key(market_key) then
			return false, "player market receipt is corrupt; contact an administrator"
		end
		return reconcile_pending(market_key, player)
	end

	local function make_player_changes(player, sale, price)
		local inventory = player:get_inventory()
		if not inventory then return nil, "Player inventory is unavailable" end
		local size = inventory:get_size("main")
		if type(size) ~= "number" or size < 1 or size > MAX_INVENTORY_SLOTS then
			return nil, "Player inventory size is unsupported"
		end
		local before, after = {}, {}
		for index = 1, size do
			before[index] = inventory:get_stack("main", index):to_string()
			after[index] = ItemStack(before[index])
		end
		local paid = 0
		for _, stack in ipairs(after) do
			if same_stack_type(stack, price) then
				local count = math.min(price:get_count() - paid, stack:get_count())
				stack:take_item(count)
				paid = paid + count
				if paid == price:get_count() then break end
			end
		end
		if paid < price:get_count() then return nil, "You do not have the payment item" end
		local remaining = sale:get_count()
		for _, stack in ipairs(after) do
			if remaining == 0 then break end
			if same_stack_type(stack, sale) then
				local count = math.min(remaining, stack:get_stack_max() - stack:get_count())
				stack:set_count(stack:get_count() + count)
				remaining = remaining - count
			end
		end
		for index, stack in ipairs(after) do
			if remaining == 0 then break end
			if stack:is_empty() then
				local count = math.min(remaining, sale:get_stack_max())
				local inserted = ItemStack(sale)
				inserted:set_count(count)
				after[index] = inserted
				remaining = remaining - count
			end
		end
		if remaining > 0 then return nil, "Make room for the purchase first" end
		local changes = {}
		for index, stack in ipairs(after) do
			local after_string = stack:to_string()
			if before[index] ~= after_string then
				changes[index] = {before = before[index], after = after_string}
			end
		end
		return changes, nil, size, inventory
	end

	local function open(self, clicker)
		if not clicker or not clicker:is_player() then return false end
		local name = clicker:get_player_name()
		if not name or #name > 64 then return false end
		local recovered, recovery_error = recover_player(clicker)
		if not recovered then
			core.chat_send_player(name, recovery_error)
			return true
		end
		local market_key, anchor = resolve_seller(self)
		if not market_key or not anchor then return false end
		local offers, signature, offer_error = get_offers()
		if not offers then
			core.chat_send_player(name, offer_error)
			return true
		end
		if #offers == 0 then
			core.chat_send_player(name, "This marketplace has no configured goods today.")
			return true
		end
		local pending = read(PENDING_PREFIX .. market_key)
		if pending == nil then
			core.chat_send_player(name, "Marketplace transaction storage is unavailable.")
			return true
		end
		if pending ~= "" then
			core.chat_send_player(name,
				"A previous purchase at this market needs recovery by its buyer.")
			return true
		end
		local counts, stock_error = load_stock(market_key, offers, signature)
		if not counts then
			core.chat_send_player(name, stock_error)
			return true
		end
		local now = core.get_us_time() / 1000000
		local active_sessions = 0
		for session_name, existing in pairs(sessions) do
			if existing.expires < now then
				sessions[session_name] = nil
			else
				active_sessions = active_sessions + 1
			end
		end
		if not sessions[name] and active_sessions >= MAX_SESSIONS then
			core.chat_send_player(name, "Too many active marketplace conversations; try again shortly.")
			return true
		end
		session_sequence = session_sequence + 1
		local formname = "freeminer_earth_market:" .. tostring(session_sequence)
		local height = 2.2 + #offers * 0.8
		local form = "formspec_version[4]size[8," .. height .. "]" ..
			"label[0.4,0.35;Marketplace goods]"
		local offer_ids = {}
		for row, offer in ipairs(offers) do
			local sale, price = ItemStack(offer.sale), ItemStack(offer.price)
			local y = 0.9 + (row - 1) * 0.8
			form = form .. "label[0.4," .. y .. ";" .. escape(sale:get_count() .. " " ..
				sale:get_name() .. " for " .. price:get_count() .. " " ..
				price:get_name() .. " (" .. counts[offer.id] .. " left)") .. "]"
			if counts[offer.id] > 0 then
				form = form .. "button[6.1," .. y .. ";1.5,.65;buy_" .. offer.id .. ";Buy]"
			else
				form = form .. "label[6.1," .. y .. ";Sold out]"
			end
			offer_ids[offer.id] = true
		end
		form = form .. "button[6.1," .. (height - 0.9) .. ";1.5,.65;quit;Close]"
		core.show_formspec(name, formname, form)
		sessions[name] = {
			formname = formname,
			object = self.object,
			guid = self.object:get_guid(),
			market_key = market_key,
			signature = signature,
			offers = offers,
			offer_ids = offer_ids,
			expires = core.get_us_time() / 1000000 + 30,
		}
		return true
	end

	local function purchase(session, player, offer_id)
		local name = player:get_player_name()
		local seller_key = resolve_seller({object = session.object})
		if seller_key ~= session.market_key or
				core.get_us_time() / 1000000 > session.expires or
				not session.object or not session.object:get_pos() then
			return false, "This market offer is no longer available"
		end
		local player_pos, seller_pos = player:get_pos(), session.object:get_pos()
		if not player_pos or not seller_pos then return false, "Market approach is unavailable" end
		local dx, dy, dz = player_pos.x-seller_pos.x, player_pos.y-seller_pos.y,
			player_pos.z-seller_pos.z
		if dx*dx+dy*dy+dz*dz > 4*4 then return false, "Move closer to the market seller" end
		if type(session.object.get_guid) ~= "function" or
				session.object:get_guid() ~= session.guid then
			return false, "The market seller changed"
		end
		local offers, signature, offer_error = get_offers()
		if not offers then return false, offer_error end
		if signature ~= session.signature then return false, "Market offers changed; open them again" end
		local offer
		for _, entry in ipairs(offers) do
			if entry.id == offer_id then offer = entry; break end
		end
		if not offer or not session.offer_ids[offer_id] then
			return false, "That market offer is no longer available"
		end
		local counts, stock_error = load_stock(session.market_key, offers, signature)
		if not counts then return false, stock_error end
		if counts[offer_id] < 1 then return false, "That market offer is sold out" end
		local changes, inventory_error, inventory_size, inventory =
			make_player_changes(player, ItemStack(offer.sale), ItemStack(offer.price))
		if not changes then return false, inventory_error end
		if resolve_seller({object = session.object}) ~= session.market_key then
			return false, "The market is now closed"
		end
		local after_counts = {}
		for id, count in pairs(counts) do after_counts[id] = count end
		after_counts[offer_id] = after_counts[offer_id] - 1
		local pending = {
			version = 1,
			player = name,
			market_key = session.market_key,
			signature = signature,
			offer_id = offer_id,
			stock_before = counts,
			stock_after = after_counts,
			player_size = inventory_size,
			player_changes = changes,
		}
		local ok, raw = pcall(core.serialize, pending)
		if not ok or type(raw) ~= "string" or #raw > 32768 then
			return false, "Could not save market purchase intent"
		end
		local pending_key = PENDING_PREFIX .. session.market_key
		local player_key = PLAYER_PENDING_PREFIX .. name
		if read(pending_key) ~= "" or read(player_key) ~= "" then
			return false, "Another market purchase needs recovery first"
		end
		if not write(player_key, session.market_key) then
			return false, "Could not save player purchase receipt"
		end
		if not write(pending_key, raw) then
			local saved = read(pending_key)
			if saved == "" then
				write(player_key, "")
				return false, "Could not save market purchase intent; inventory is unchanged"
			end
			return false, "Market purchase intent is uncertain; inventory is unchanged until recovery"
		end
		local applied = pcall(function()
			for index, change in pairs(changes) do
				inventory:set_stack("main", index, ItemStack(change.after))
			end
		end)
		if not applied then return false, "Purchase is pending recovery; reconnect before trading again" end
		if not write_stock(session.market_key, signature, after_counts) then
			return false, "Items were applied; market stock receipt is pending recovery"
		end
		if not clear_pending(session.market_key, name) then
			return false, "Purchase completed; receipt cleanup is pending recovery"
		end
		return true, "Purchase complete"
	end

	core.register_on_player_receive_fields(function(player, formname, fields)
		local name = player and player:get_player_name()
		local session = name and sessions[name]
		if not session or session.formname ~= formname then return false end
		if fields.quit then sessions[name] = nil; return true end
		if core.get_us_time() / 1000000 > session.expires then
			sessions[name] = nil
			return true
		end
		local offer_id
		for id in pairs(session.offer_ids) do
			if fields["buy_" .. id] then offer_id = id; break end
		end
		if not offer_id then return true end
		local ok, message = purchase(session, player, offer_id)
		core.chat_send_player(name, message)
		sessions[name] = nil
		if core.close_formspec then core.close_formspec(name, formname) end
		return true
	end)

	if core.register_on_leaveplayer then
		core.register_on_leaveplayer(function(player)
			sessions[player:get_player_name()] = nil
		end)
	end
	if core.register_on_joinplayer then
		core.register_on_joinplayer(function(player)
			local name = player:get_player_name()
			core.after(1, function()
				local current = core.get_player_by_name(name)
				if current then
					local recovered, recovery_error = recover_player(current)
					if not recovered then
						core.log("warning", "[freeminer_earth_mobs] market receipt recovery failed: " ..
							tostring(recovery_error))
						core.chat_send_player(name, recovery_error)
					end
				end
			end)
		end)
	end

	core.register_chatcommand("earth_market_restock", {
		description = "Restock a nearby mapped Earth marketplace",
		privs = {server = true},
		func = function(name)
			local player = core.get_player_by_name(name)
			local pos = player and player:get_pos()
			local market_key = pos and nearby_market(pos)
			if not market_key then return false, "Stand within 8 nodes of a mapped marketplace" end
			local raw = read(PENDING_PREFIX .. market_key)
			if raw == nil then return false, "Market transaction storage is unavailable" end
			if raw ~= "" then return false, "A pending purchase must be recovered before restocking" end
			local offers, signature, offer_error = get_offers()
			if not offers then return false, offer_error end
			if #offers == 0 then return false, "No valid market offers are configured" end
			if not write_stock(market_key, signature, initial_counts(offers)) then
				return false, "Could not save marketplace stock"
			end
			return true, "Nearby marketplace restocked"
		end,
	})

	return {open = open}
end
