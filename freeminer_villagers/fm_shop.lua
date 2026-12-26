-- Configured, exact-stack player purchases from a village stockpile.
local api = freeminer_villagers
local function village_view(id, fields)
	if type(core) == "table" and
			type(core.native_village_store_fields) == "function" then
		local view = core.native_village_store_fields(id, fields)
		if view then return view end
	end
	return api._load(id)
end
local MAX_OFFERS = 8
local MAX_SHOP_RECEIPTS = 128
local DAY_TICKS = 24000

local function valid_integer(value, minimum, maximum)
	return type(value) == "number" and value == value and
		value ~= math.huge and value ~= -math.huge and value % 1 == 0 and
		value >= minimum and value <= maximum
end

local function valid_shop_time(value)
	return type(value) == "number" and value % 1 == 0 and
		value >= 0 and value < DAY_TICKS
end

local function normalize_open_days(value)
	if value == nil then return nil, true end
	if type(value) ~= "table" then return nil, false end
	local days, seen, count = {}, {}, 0
	for index, day in pairs(value) do
		if type(index) ~= "number" or index % 1 ~= 0 or index < 1 or index > 7 or
			type(day) ~= "number" or day % 1 ~= 0 or day < 1 or day > 7 or
			seen[day] then
			return nil, false
		end
		seen[day] = true
		count = count + 1
		days[index] = day
	end
	if count == 0 then return nil, false end
	for index = 1, count do
		if days[index] == nil then return nil, false end
	end
	table.sort(days)
	return days, true
end

local function read_schedule_clock(first, second)
	local needs_day, needs_time = false, false
	local function inspect(schedule)
		if type(schedule) == "table" then
			needs_day = needs_day or schedule.open_days ~= nil
			needs_time = needs_time or schedule.open_time ~= nil or
				schedule.close_time ~= nil
		end
	end
	inspect(first)
	inspect(second)
	local clock = {}
	if needs_day then
		if type(core.get_day_count) ~= "function" then return nil end
		local ok, day_count = pcall(core.get_day_count)
		if not ok or type(day_count) ~= "number" or day_count % 1 ~= 0 or
				day_count < 0 or day_count == math.huge or day_count == -math.huge then
			return nil
		end
		clock.day_count = day_count
	end
	if needs_time then
		if type(core.get_timeofday) ~= "function" then return nil end
		local ok, timeofday = pcall(core.get_timeofday)
		if not ok or type(timeofday) ~= "number" or timeofday ~= timeofday or
				timeofday == math.huge or timeofday == -math.huge then
			return nil
		end
		clock.time = math.floor(timeofday * DAY_TICKS) % DAY_TICKS
	end
	return clock
end

local function is_schedule_open(schedule, clock)
	if type(schedule) ~= "table" then return schedule == nil end
	local open_time, close_time = schedule.open_time, schedule.close_time
	local has_hours = open_time ~= nil or close_time ~= nil
	local days, days_valid = normalize_open_days(schedule.open_days)
	if not days_valid then return false end
	if not has_hours and not days then return true end
	local open_day_set, weekday
	if days then
		if not clock or type(clock.day_count) ~= "number" then return false end
		weekday = math.floor(clock.day_count) % 7 + 1
		open_day_set = {}
		for _, day in ipairs(days) do open_day_set[day] = true end
	end
	local function is_open_day(day)
		return not open_day_set or open_day_set[day]
	end
	if has_hours then
		if not valid_shop_time(open_time) or not valid_shop_time(close_time) or
				not clock or type(clock.time) ~= "number" then
			return false
		end
		local now = clock.time
		if open_time == close_time then return false end
		if open_time < close_time then
			return is_open_day(weekday) and now >= open_time and now < close_time
		end
		if now >= open_time then return is_open_day(weekday) end
		if now < close_time then
			local previous_day = (weekday + 5) % 7 + 1
			return is_open_day(previous_day)
		end
		return false
	end
	return is_open_day(weekday)
end

function api.is_shop_offer_open(offer, service_schedule)
	if type(offer) ~= "table" then
		return false
	end
	local clock = read_schedule_clock(offer, service_schedule)
	if not clock or not is_schedule_open(service_schedule, clock) or
			not is_schedule_open(offer, clock) then
		return false
	end
	return true
end

local function prune_shop_receipts(village)
	local receipts = {}
	for nonce, operation in pairs(village.operations or {}) do
		if type(nonce) == "string" and type(operation) == "table" and
				(operation.kind == "shop_purchase" or operation.kind == "shop_sale") and
				operation.phase == "committed" then
			local sequence = tonumber(nonce:match("^shop[^:]*:(%d+):"))
			if sequence then receipts[#receipts + 1] = {nonce = nonce, sequence = sequence} end
		end
	end
	if #receipts <= MAX_SHOP_RECEIPTS then return end
	table.sort(receipts, function(first, second)
		if first.sequence == second.sequence then return first.nonce > second.nonce end
		return first.sequence > second.sequence
	end)
	for index = MAX_SHOP_RECEIPTS + 1, #receipts do
		village.operations[receipts[index].nonce] = nil
	end
end

local function same_stack_type(first, second)
	first = ItemStack(first)
	second = ItemStack(second)
	if first:is_empty() or second:is_empty() then return first:is_empty() and second:is_empty() end
	first:set_count(1)
	second:set_count(1)
	return first:to_string() == second:to_string()
end

local function current_offers(village)
	if type(village.shop_offers) == "table" then
		return village.shop_offers, village.shop_offer_version or 0
	end
	if type(village.shop_offer) == "table" then
		local legacy = village.shop_offer
		return {{
			id = "default",
			version = legacy.version or village.shop_offer_version or 0,
			resident = legacy.resident,
			actor = legacy.actor,
			stock = legacy.stock,
			price = legacy.price,
		}}, village.shop_offer_version or legacy.version or 0
	end
	return {}, village.shop_offer_version or 0
end

local function validated_stack(value)
	if type(value) ~= "string" or #value == 0 or #value > 4096 then return nil end
	local stack = ItemStack(value)
	if stack:is_empty() or stack:get_count() > stack:get_stack_max() or
			not core.registered_items[stack:get_name()] then
		return nil
	end
	return stack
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

-- Finish an interrupted shop transaction only when every touched slot still
-- contains one of the exact before/after stacks recorded by its durable intent.
function api.reconcile_shop_purchases(village_id, player)
	local village = core.native_village_store_fields(village_id,
		{"id", "operations", "stockpile"})
	if not village then return false, "unknown village" end
	local player_ok, is_player = pcall(function()
		return player and player:is_player()
	end)
	if not player_ok or not is_player then return false, "player unavailable" end
	local player_name = player:get_player_name()
	local player_inventory = player:get_inventory()
	local stock_inventory
	for _, operation in pairs(village.operations or {}) do
		if type(operation) == "table" and
				(operation.kind == "shop_purchase" or operation.kind == "shop_sale") and
				operation.phase == "prepared" and operation.player == player_name then
			if type(village.stockpile) ~= "table" or
					type(village.stockpile.x) ~= "number" or
					type(village.stockpile.y) ~= "number" or
					type(village.stockpile.z) ~= "number" then
				return false, "a saved shop transaction needs operator review"
			end
			if not valid_changes(operation.player_changes,
					player_inventory:get_size("main")) or
					not valid_changes(operation.stock_changes, 32) or
					type(operation.player_size) ~= "number" or
					player_inventory:get_size("main") ~= operation.player_size then
				return false, "a saved shop transaction needs operator review"
			end
			if not stock_inventory then
				local node = core.get_node_or_nil(village.stockpile)
				if not node or node.name ~= "freeminer_villagers:stockpile" then
					return false, "the village stockpile is unavailable for purchase recovery"
				end
				local meta = core.get_meta(village.stockpile)
				if meta:get_string("village_id") ~= village.id then
					return false, "the village stockpile identity changed; contact an administrator"
				end
				stock_inventory = meta:get_inventory()
				if stock_inventory:get_size("main") ~= 32 then
					return false, "the village stockpile inventory changed; contact an administrator"
				end
			end
			local can_finish = true
			for index, change in pairs(operation.player_changes) do
				local current = player_inventory:get_stack("main", index):to_string()
				if current ~= change.before and current ~= change.after then
					can_finish = false
					break
				end
			end
			if can_finish then
				for index, change in pairs(operation.stock_changes) do
					local current = stock_inventory:get_stack("main", index):to_string()
					if current ~= change.before and current ~= change.after then
						can_finish = false
						break
					end
				end
			end
			if not can_finish then
				return false, "a saved shop transaction conflicts with changed inventory; contact an administrator"
			end
			for index, change in pairs(operation.player_changes) do
				if player_inventory:get_stack("main", index):to_string() == change.before then
					player_inventory:set_stack("main", index, ItemStack(change.after))
				end
			end
			for index, change in pairs(operation.stock_changes) do
				if stock_inventory:get_stack("main", index):to_string() == change.before then
					stock_inventory:set_stack("main", index, ItemStack(change.after))
				end
			end
			operation.phase = "committed"
			prune_shop_receipts(village)
			if type(core.native_village_store_set_village_fields) ~= "function" or
					not core.native_village_store_set_village_fields(village_id,
						{operations=village.operations}) then
				return false, "shop transaction was applied but its recovery record could not be saved"
			end
		end
	end
	return true
end

function api.set_village_shop_offers(village_id, resident_id, actor, offers)
	local village = village_view(village_id,
		{"residents", "shop_offer", "shop_offer_version", "shop_offers"})
	local resident = village and village.residents[resident_id]
	if not village or not resident or resident.role ~= "shopkeeper" or
			type(actor) ~= "string" or #actor == 0 or #actor > 64 then
		return false, "invalid shopkeeper or actor"
	end
	local version = village.shop_offer_version or 0
	if type(version) ~= "number" or version % 1 ~= 0 or version < 0 or
			version >= 2147483647 then
		return false, "shop offer version exhausted"
	end
	if offers ~= nil then
		if type(offers) ~= "table" then return false, "offers must be a list" end
		local count = 0
		for key in pairs(offers) do
			if type(key) ~= "number" or key % 1 ~= 0 or key < 1 or key > MAX_OFFERS then
				return false, "offers must contain at most eight ordered entries"
			end
			count = count + 1
		end
		if count > MAX_OFFERS then return false, "too many shop offers" end
		if #offers ~= count then return false, "offers must be a contiguous list" end
	end
	local prepared = {}
	for index = 1, offers and #offers or 0 do
		local entry = offers[index]
		if type(entry) ~= "table" or type(entry.id) ~= "string" or
				#entry.id == 0 or #entry.id > 32 or not entry.id:match("^[%w_-]+$") then
			return false, "invalid shop offer id"
		end
		for _, previous in ipairs(prepared) do
			if previous.id == entry.id then return false, "duplicate shop offer id" end
		end
		local stock = validated_stack(entry.stock)
		local price = validated_stack(entry.price)
		if not stock or not price then return false, "invalid sale or payment stack" end
		local buy, buy_price
		if entry.buy ~= nil or entry.buy_price ~= nil then
			buy, buy_price = validated_stack(entry.buy), validated_stack(entry.buy_price)
			if not buy or not buy_price then
				return false, "buyback requires valid buy and buy_price stacks"
			end
		end
		local open_time, close_time = entry.open_time, entry.close_time
		local open_days, days_valid = normalize_open_days(entry.open_days)
		if (open_time == nil) ~= (close_time == nil) or
				(open_time ~= nil and
						(not valid_shop_time(open_time) or not valid_shop_time(close_time))) or
				not days_valid then
			return false, "invalid shop hours or weekly opening days"
		end
		prepared[index] = {
			id = entry.id,
			version = version + 1,
			resident = resident_id,
			actor = actor,
			stock = stock:to_string(),
			price = price:to_string(),
			buy = buy and buy:to_string() or nil,
			buy_price = buy_price and buy_price:to_string() or nil,
			open_time = open_time,
			close_time = close_time,
			open_days = open_days,
		}
	end
	if #prepared > 0 then
		local _, stock_error = api.get_stockpile(village_id, actor)
		if stock_error then return false, stock_error end
	end
	local previous_version = village.shop_offer_version
	local previous_offers = api._copy(village.shop_offers)
	local previous_offer = api._copy(village.shop_offer)
	local updates={shop_offer_version=version + 1}
	if #prepared > 0 then updates.shop_offers=prepared end
	if type(core.native_village_store_set_village_fields) ~= "function" or
			not core.native_village_store_set_village_fields(village_id, updates) then
		return false, "could not save shop offers"
	end
	if #prepared == 0 and
			not core.native_village_store_clear_fields(village_id, {"shop_offers"}) then
		return false, "could not clear shop offers"
	end
	if not core.native_village_store_clear_fields(village_id, {"shop_offer"}) then
		return false, "could not clear legacy shop offer"
	end
	return true, version + 1
end

function api.set_village_shop_schedule(village_id, resident_id, actor, schedule)
	local village = village_view(village_id,
		{"residents", "shop_offer_version", "shop_schedules"})
	local resident = village and village.residents[resident_id]
	if not village or not resident or
			(resident.role ~= "shopkeeper" and resident.role ~= "innkeeper") or
			type(actor) ~= "string" or #actor == 0 or #actor > 64 then
		return false, "invalid service resident or actor"
	end
	local version = village.shop_offer_version or 0
	if type(version) ~= "number" or version % 1 ~= 0 or version < 0 or
			version >= 2147483647 then
		return false, "service version exhausted"
	end
	local prepared
	if schedule ~= nil then
		if type(schedule) ~= "table" then return false, "schedule must be a table or nil" end
		local open_time, close_time = schedule.open_time, schedule.close_time
		local open_days, days_valid = normalize_open_days(schedule.open_days)
		if (open_time == nil) ~= (close_time == nil) or
				(open_time ~= nil and
						(not valid_shop_time(open_time) or not valid_shop_time(close_time))) or
				not days_valid then
			return false, "invalid service hours or weekly opening days"
		end
		prepared = {open_time=open_time, close_time=close_time,
			open_days=open_days}
	end
	local schedules = village.shop_schedules or {}
	local previous_schedules = api._copy(schedules)
	local previous_version = village.shop_offer_version
	schedules = api._copy(schedules)
	if prepared then schedules[resident_id] = prepared else schedules[resident_id] = nil end
	local updates={shop_offer_version=version + 1}
	if next(schedules) then updates.shop_schedules=schedules end
	if type(core.native_village_store_set_village_fields) ~= "function" or
			not core.native_village_store_set_village_fields(village_id, updates) then
		return false, "could not save service schedule"
	end
	if not next(schedules) and
			not core.native_village_store_clear_fields(village_id, {"shop_schedules"}) then
		return false, "could not clear service schedule"
	end
	return true, version + 1
end

api.set_village_service_schedule = api.set_village_shop_schedule

-- Keep the original single-offer API as a compact way to configure one item.
function api.set_village_shop_offer(village_id, resident_id, actor, stock, price,
		buy, buy_price)
	if stock == nil and price == nil then
		return api.set_village_shop_offers(village_id, resident_id, actor, nil)
	end
	return api.set_village_shop_offers(village_id, resident_id, actor, {{
		id = "default", stock = stock, price = price, buy = buy,
		buy_price = buy_price,
	}})
end

function api.get_village_shop_offers(village_id, resident_id)
	local village = api.get(village_id)
	if not village then return nil end
	local offers, version = current_offers(village)
	local result = {}
	local service_schedule = village.shop_schedules and
			village.shop_schedules[resident_id]
	for _, offer in ipairs(offers) do
		if offer.resident == resident_id then
			local copy = api._copy(offer)
			copy.service_schedule = api._copy(service_schedule)
			result[#result + 1] = copy
		end
	end
	return result, version
end

function api.complete_shop_purchase(session, player, offer_id)
	if type(session) ~= "table" or type(session.village) ~= "string" or
			type(session.resident) ~= "string" or type(session.guid) ~= "string" or
			session.guid == "" or
				not valid_integer(session.offer, 1, 9007199254740000) or
				not valid_integer(session.shop_version, 0, 2147483647) or
				not valid_integer(session.service_version, 0, 2147483647) or
			type(offer_id) ~= "string" or #offer_id == 0 or #offer_id > 32 or
			not offer_id:match("^[%w_-]+$") then
		return false, "This shop offer is no longer available"
	end
	local player_ok, is_player = pcall(function()
		return player and player:is_player()
	end)
	local object = session.object
	if not player_ok or not is_player or not object then
		return false, "This shop offer is no longer available"
	end
	local object_ok, has_object_methods = pcall(function()
		return type(object.get_pos) == "function" and
				type(object.get_guid) == "function"
	end)
	if not object_ok or not has_object_methods then
		return false, "This shop offer is no longer available"
	end
	local recovered, recovery_error = api.reconcile_shop_purchases(
			session.village, player)
	if not recovered then return nil, recovery_error or "A previous purchase is still pending" end
	if recovery_error == "recovered" then
		return true, "Your previous shop transaction was recovered; open a new offer"
	end
	local village = core.native_village_store_fields(session.village, {
		"id", "operations", "residents", "shop_offer_version", "shop_offers",
		"shop_schedule", "shop_schedules", "stockpile"})
	local offers, version
	if village then offers, version = current_offers(village) end
	local resident = village and village.residents[session.resident]
	local target_ok, is_current_target = pcall(function()
		return object:get_guid() == session.guid and
				api.near(player:get_pos(), object:get_pos(), 4)
	end)
	if not offers or not resident or resident.role ~= "shopkeeper" or
			version ~= session.shop_version or not target_ok or not is_current_target then
		return false, "This shop offer is no longer available"
	end
	local offer
	for _, entry in ipairs(offers) do
		if entry.id == offer_id and entry.resident == session.resident then offer = entry; break end
	end
	if not offer or not api.is_shop_offer_open(offer,
			village.shop_schedules and village.shop_schedules[session.resident]) then
		return false, "This shop offer is closed or no longer available"
	end
	local nonce = "shop:" .. session.offer .. ":" .. version .. ":" .. offer.id
	village.operations = village.operations or {}
	if village.operations[nonce] then return nil, "This purchase was already processed" end

	local sale, price = ItemStack(offer.stock), ItemStack(offer.price)
	local stock, err = api.get_stockpile(session.village, offer.actor)
	if not stock then return nil, err or "Stockpile unavailable" end
	local locks, lock_error = api.get_stockpile_slot_locks(session.village, offer.actor)
	if not locks then return nil, lock_error or "Stockpile unavailable" end
	local inventory = core.get_meta(village.stockpile):get_inventory()
	local stock_changes, remaining = {}, sale:get_count()
	for index, value in ipairs(stock) do
		local stack = ItemStack(value)
		if not locks[index] and same_stack_type(stack, sale) then
			local count = math.min(remaining, stack:get_count())
			local after = ItemStack(stack)
			after:take_item(count)
			stock_changes[index] = {before = value, after = after:to_string()}
			remaining = remaining - count
			if remaining == 0 then break end
		end
	end
	if remaining > 0 then return nil, "The advertised item is out of stock" end

	local player_inventory = player:get_inventory()
	local player_before, player_after = {}, {}
	for index = 1, player_inventory:get_size("main") do
		player_before[index] = player_inventory:get_stack("main", index):to_string()
		player_after[index] = ItemStack(player_before[index])
	end
	local paid = 0
	for _, stack in ipairs(player_after) do
		if same_stack_type(stack, price) then
			local count = math.min(price:get_count() - paid, stack:get_count())
			stack:take_item(count)
			paid = paid + count
			if paid == price:get_count() then break end
		end
	end
	if paid < price:get_count() then return nil, "You do not have the exact payment item" end

	local to_add = sale:get_count()
	for _, stack in ipairs(player_after) do
		if to_add == 0 then break end
		if same_stack_type(stack, sale) then
			local count = math.min(to_add, stack:get_stack_max() - stack:get_count())
			stack:set_count(stack:get_count() + count)
			to_add = to_add - count
		end
	end
	for index, stack in ipairs(player_after) do
		if to_add == 0 then break end
		if stack:is_empty() then
			local count = math.min(to_add, sale:get_stack_max())
			local inserted = ItemStack(sale)
			inserted:set_count(count)
			player_after[index] = inserted
			to_add = to_add - count
		end
	end
	if to_add > 0 then return nil, "Make room for the purchase first" end

	local player_changes = {}
	for index, after in ipairs(player_after) do
		local after_string = after:to_string()
		if after_string ~= player_before[index] then
			player_changes[index] = {before = player_before[index], after = after_string}
		end
	end
	prune_shop_receipts(village)

	local fresh_stock, fresh_error = api.get_stockpile(session.village, offer.actor)
	local fresh_locks = fresh_stock and
		api.get_stockpile_slot_locks(session.village, offer.actor)
	if not fresh_stock or not fresh_locks then return nil, fresh_error or "Stockpile unavailable" end
	for index, change in pairs(stock_changes) do
		if fresh_stock[index] ~= change.before or fresh_locks[index] or
				inventory:get_stack("main", index):to_string() ~= change.before then
			return nil, "Stock changed; inspect the village stockpile"
		end
	end
	for index, change in pairs(player_changes) do
		if player_inventory:get_stack("main", index):to_string() ~= change.before then
			return nil, "Player inventory changed; open the offer again"
		end
	end
	if not api.is_shop_offer_open(offer,
			village.shop_schedules and village.shop_schedules[session.resident]) then
		return nil, "This shop offer closed before the purchase could be saved"
	end
	local operation = {
		kind = "shop_purchase",
		phase = "prepared",
		player = player:get_player_name(),
		player_size = player_inventory:get_size("main"),
		stock_changes = stock_changes,
		player_changes = player_changes,
		sale = sale:to_string(),
		price = price:to_string(),
	}
	village.operations[nonce] = operation
	if type(core.native_village_store_set_village_fields) ~= "function" or
			not core.native_village_store_set_village_fields(session.village,
				{operations=village.operations}) then
		local verified, verify_error = api._verify_operation(
				village.id, nonce, operation)
		if verified == false then
			village.operations[nonce] = nil
			return nil, "Could not save purchase intent; nothing was changed"
		elseif verified ~= true then
			return nil, "Purchase intent could not be verified; retry after storage recovers" ..
				(verify_error and (": " .. tostring(verify_error)) or "")
		end
	end
	for index, change in pairs(player_changes) do
		player_inventory:set_stack("main", index, ItemStack(change.after))
	end
	for index, change in pairs(stock_changes) do
		inventory:set_stack("main", index, ItemStack(change.after))
	end
	village.operations[nonce].phase = "committed"
	prune_shop_receipts(village)
	if type(core.native_village_store_set_village_fields) ~= "function" or
			not core.native_village_store_set_village_fields(session.village,
				{operations=village.operations}) then
		local verified = api._verify_operation(village.id, nonce,
			village.operations[nonce])
		if verified ~= true then
			village.operations[nonce].phase = "prepared"
			return nil, "Purchase was applied but its recovery record could not be saved"
		end
	end
	return true, "Purchase complete"
end

function api.complete_shop_sale(session, player, offer_id)
	if type(session) ~= "table" or type(session.village) ~= "string" or
			type(session.resident) ~= "string" or type(session.guid) ~= "string" or
			session.guid == "" or not valid_integer(session.offer, 1, 9007199254740000) or
			not valid_integer(session.shop_version, 0, 2147483647) or
			not valid_integer(session.service_version, 0, 2147483647) or
			type(offer_id) ~= "string" or #offer_id == 0 or #offer_id > 32 or
			 not offer_id:match("^[%w_-]+$") then
		return false, "This shop offer is no longer available"
	end
	local player_ok, is_player = pcall(function() return player and player:is_player() end)
	local object = session.object
	if not player_ok or not is_player or not object then
		return false, "This shop offer is no longer available"
	end
	local object_ok, has_methods = pcall(function()
		return type(object.get_pos) == "function" and type(object.get_guid) == "function"
	end)
	if not object_ok or not has_methods then return false, "This shop offer is no longer available" end
	local recovered, recovery_error = api.reconcile_shop_purchases(session.village, player)
	if not recovered then return nil, recovery_error or "A previous shop transaction is pending" end
	if recovery_error == "recovered" then
		return true, "Your previous shop transaction was recovered; open a new offer"
	end
	local village = core.native_village_store_fields(session.village, {
		"id", "operations", "residents", "shop_offer_version", "shop_offers",
		"shop_schedule", "shop_schedules", "stockpile"})
	local offers, version
	if village then offers, version = current_offers(village) end
	local resident = village and village.residents[session.resident]
	local target_ok, target_current = pcall(function()
		return object:get_guid() == session.guid and
				api.near(player:get_pos(), object:get_pos(), 4)
	end)
	if not offers or not resident or resident.role ~= "shopkeeper" or
			version ~= session.shop_version or not target_ok or not target_current then
		return false, "This shop offer is no longer available"
	end
	local offer
	for _, entry in ipairs(offers) do
		if entry.id == offer_id and entry.resident == session.resident then offer = entry; break end
	end
	if not offer or not offer.buy or not offer.buy_price or
			not api.is_shop_offer_open(offer,
				village.shop_schedules and village.shop_schedules[session.resident]) then
		return false, "This buyback offer is closed or no longer available"
	end
	local nonce = "shop-sale:" .. session.offer .. ":" .. version .. ":" .. offer.id
	village.operations = village.operations or {}
	if village.operations[nonce] then return nil, "This sale was already processed" end
	local incoming, payout = validated_stack(offer.buy), validated_stack(offer.buy_price)
	if not incoming or not payout then return false, "The saved buyback offer is invalid" end
	if same_stack_type(incoming, payout) then
		return nil, "Buyback and payment must be different items"
	end
	local stock, stock_error = api.get_stockpile(session.village, offer.actor)
	local locks, lock_error = api.get_stockpile_slot_locks(session.village, offer.actor)
	if not stock or not locks then return nil, stock_error or lock_error or "Stockpile unavailable" end
	local meta = core.get_meta(village.stockpile)
	local stock_inventory = meta:get_inventory()
	local stock_before, stock_after = {}, {}
	for index, value in ipairs(stock) do
		stock_before[index] = ItemStack(value)
		stock_after[index] = ItemStack(value)
	end
	local remaining_payment = payout:get_count()
	for index, stack in ipairs(stock_after) do
		if not locks[index] and same_stack_type(stack, payout) then
			local count = math.min(remaining_payment, stack:get_count())
			stack:take_item(count)
			remaining_payment = remaining_payment - count
			if remaining_payment == 0 then break end
		end
	end
	if remaining_payment > 0 then return nil, "The shop cannot afford this buyback" end
	local remaining_goods = incoming:get_count()
	for index, stack in ipairs(stock_after) do
		if remaining_goods > 0 and not locks[index] and not stack:is_empty() and
				stack:item_fits(incoming) then
			local inserted = math.min(remaining_goods, stack:get_stack_max() - stack:get_count())
			stack:set_count(stack:get_count() + inserted)
			remaining_goods = remaining_goods - inserted
		end
	end
	for index, stack in ipairs(stock_after) do
		if remaining_goods > 0 and not locks[index] and stack:is_empty() then
			local inserted = math.min(remaining_goods, incoming:get_stack_max())
			local added = ItemStack(incoming)
			added:set_count(inserted)
			stock_after[index] = added
			remaining_goods = remaining_goods - inserted
		end
	end
	if remaining_goods > 0 then return nil, "The stockpile has no unlocked space for these goods" end
	local player = player
	local inventory = player:get_inventory()
	local size = inventory:get_size("main")
	if size < 1 or size > 256 then return nil, "Player inventory is outside the sale limit" end
	local player_before, player_after = {}, {}
	for index = 1, size do
		player_before[index] = inventory:get_stack("main", index):to_string()
		player_after[index] = ItemStack(player_before[index])
	end
	local goods_left = incoming:get_count()
	for _, stack in ipairs(player_after) do
		if goods_left > 0 and same_stack_type(stack, incoming) then
			local count = math.min(goods_left, stack:get_count())
			stack:take_item(count)
			goods_left = goods_left - count
		end
	end
	if goods_left > 0 then return nil, "You do not have the exact goods requested" end
	local payment_left = ItemStack(payout)
	for _, stack in ipairs(player_after) do
		if not payment_left:is_empty() and not stack:is_empty() and stack:item_fits(payment_left) then
			payment_left = stack:add_item(payment_left)
		end
	end
	for index, stack in ipairs(player_after) do
		if payment_left:is_empty() then break end
		if stack:is_empty() then payment_left = stack:add_item(payment_left) end
	end
	if not payment_left:is_empty() then return nil, "Make room for the payment first" end
	local stock_changes, player_changes = {}, {}
	for index, after in ipairs(stock_after) do
		local before_string, after_string = stock_before[index]:to_string(), after:to_string()
		if before_string ~= after_string then
			if locks[index] then return nil, "Stockpile changed; inspect the village stockpile" end
			stock_changes[index] = {before=before_string, after=after_string}
		end
	end
	for index, after in ipairs(player_after) do
		local after_string = after:to_string()
		if after_string ~= player_before[index] then
			player_changes[index] = {before=player_before[index], after=after_string}
		end
	end
	local fresh_stock, fresh_error = api.get_stockpile(session.village, offer.actor)
	local fresh_locks = fresh_stock and api.get_stockpile_slot_locks(session.village, offer.actor)
	if not fresh_stock or not fresh_locks then return nil, fresh_error or "Stockpile unavailable" end
	for index, change in pairs(stock_changes) do
		if fresh_stock[index] ~= change.before or fresh_locks[index] or
				stock_inventory:get_stack("main", index):to_string() ~= change.before then
			return nil, "Stockpile changed; inspect the village stockpile"
		end
	end
	for index, change in pairs(player_changes) do
		if inventory:get_stack("main", index):to_string() ~= change.before then
			return nil, "Player inventory changed; open the offer again"
		end
	end
	if not api.is_shop_offer_open(offer,
			village.shop_schedules and village.shop_schedules[session.resident]) then
		return nil, "This buyback offer closed before the sale could be saved"
	end
	local operation = {kind="shop_sale", phase="prepared",
		player=player:get_player_name(), player_size=size,
		stock_changes=stock_changes, player_changes=player_changes,
		buy=incoming:to_string(), buy_price=payout:to_string()}
	village.operations[nonce] = operation
	if type(core.native_village_store_set_village_fields) ~= "function" or not core.native_village_store_set_village_fields(session.village, {operations=village.operations}) then
		local verified = api._verify_operation(village.id, nonce, operation)
		if verified == false then
			village.operations[nonce] = nil
			return nil, "Could not save sale intent; nothing was changed"
		elseif verified ~= true then
			return nil, "Sale intent could not be verified; retry after storage recovers"
		end
	end
	for index, change in pairs(player_changes) do
		inventory:set_stack("main", index, ItemStack(change.after))
	end
	for index, change in pairs(stock_changes) do
		stock_inventory:set_stack("main", index, ItemStack(change.after))
	end
	village.operations[nonce].phase = "committed"
	prune_shop_receipts(village)
	if type(core.native_village_store_set_village_fields) ~= "function" or not core.native_village_store_set_village_fields(session.village, {operations=village.operations}) then
		local verified = api._verify_operation(village.id, nonce,
			village.operations[nonce])
		if verified ~= true then
			village.operations[nonce].phase = "prepared"
			return nil, "Sale was applied but its recovery record could not be saved"
		end
	end
	return true, "Sale complete"
end
