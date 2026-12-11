-- Explicit, bounded food stock for mapped Earth meal venues.
return function(core, storage, nearby_food_venues, write_record)
	local PREFIX = "venue_meal_stock:"
	local MAX_STOCKS = 256
	local MAX_INVENTORY_SLOTS = 64
	local MAX_POSITION = 2147483000

	local function valid_key(key)
		return type(key) == "string" and #key > 0 and #key <= 128 and
				key:match("^[%d:nwrf]+$") ~= nil
	end

	local function valid_pos(pos)
		if type(pos) ~= "table" then return false end
		for _, axis in ipairs({"x", "y", "z"}) do
			local value = pos[axis]
			if type(value) ~= "number" or value ~= value or value % 1 ~= 0 or
					math.abs(value) > MAX_POSITION then return false end
		end
		return true
	end

	local function load_stock(venue_key)
		if not valid_key(venue_key) then return nil, "invalid food venue key" end
		local ok, raw = pcall(storage.get_string, storage, PREFIX .. venue_key)
		if not ok or type(raw) ~= "string" then
			return false, "food stock storage is unavailable"
		end
		if raw == "" then return nil end
		if #raw > 512 then return false, "food stock record is oversized" end
		local ok, record = pcall(core.deserialize, raw, true)
		if not ok or type(record) ~= "table" or record.version ~= 1 or
				not valid_pos(record.pos) or type(record.owner) ~= "string" or
				#record.owner == 0 or #record.owner > 64 or
				type(record.list) ~= "string" or #record.list == 0 or
				#record.list > 32 or type(record.node) ~= "string" or
				#record.node == 0 or #record.node > 128 or
				type(record.container_owner) ~= "string" or
				#record.container_owner > 64 then
			return false, "food stock record is invalid"
		end
		return record
	end

	local function inventory_at(pos)
		if not valid_pos(pos) then return nil end
		local node = core.get_node_or_nil(pos)
		if not node or node.name == "ignore" then return nil end
		local meta = core.get_meta(pos)
		local inventory = meta and meta:get_inventory()
		if not inventory or type(inventory.get_size) ~= "function" or
				type(inventory.get_stack) ~= "function" or
				type(inventory.set_stack) ~= "function" or
				type(inventory.get_lists) ~= "function" then return nil end
		local lists = inventory:get_lists()
		if type(lists) ~= "table" then return nil end
		local names = {}
		for name in pairs(lists) do
			if type(name) == "string" and #name > 0 and #name <= 32 then
				local size = inventory:get_size(name)
				if type(size) == "number" and size >= 1 and
						size <= MAX_INVENTORY_SLOTS then
					names[#names + 1] = name
				end
			end
		end
		if #names == 0 then return nil end
		table.sort(names)
		for _, preferred in ipairs({"main", "default:chest", "food"}) do
			for _, name in ipairs(names) do
				if name == preferred then
					return inventory, name, node.name, meta:get_string("owner") or ""
				end
			end
		end
		return inventory, names[1], node.name, meta:get_string("owner") or ""
	end

	local function venue_near(pos, venue_key)
		for _, entry in ipairs(nearby_food_venues(pos)) do
			if entry.key == venue_key and entry.anchor and entry.anchor.kind == 6 then
				local anchor_pos = entry.anchor.pos
				local dx, dy, dz = pos.x - anchor_pos.x, pos.y - anchor_pos.y,
						pos.z - anchor_pos.z
				if dx * dx + dy * dy + dz * dz <= 25 * 25 then
					return true
				end
			end
		end
		return false
	end

	local function count_stocks()
		local ok, data = pcall(storage.to_table, storage)
		if not ok or type(data) ~= "table" or type(data.fields) ~= "table" then
			return MAX_STOCKS
		end
		local count = 0
		for key in pairs(data.fields) do
			if type(key) == "string" and key:sub(1, #PREFIX) == PREFIX then
				count = count + 1
			end
		end
		return count
	end

	local function has_pending_withdrawal(venue_key)
		local ok, data = pcall(storage.to_table, storage)
		if not ok or type(data) ~= "table" or type(data.fields) ~= "table" then
			return true
		end
		for key, raw in pairs(data.fields) do
			if type(key) == "string" and key:sub(1, 13) == "meal_pending:" and
				type(raw) == "string" and raw ~= "" then
				local decoded_ok, pending = pcall(core.deserialize, raw, true)
				if not decoded_ok or type(pending) ~= "table" then return true end
				if pending.venue_key == venue_key and pending.stock ~= nil then return true end
			end
		end
		return false
	end

	local api = {}

	function api.has_stock(venue_key)
		local record = load_stock(venue_key)
		if record == false then return true end -- Fail closed; do not grant ambient meals.
		return record ~= nil
	end

	function api.prepare(venue_key, object)
		local record, err = load_stock(venue_key)
		if not record then return nil, err end
		if type(core.is_protected) == "function" and
				core.is_protected(record.pos, record.owner) then
			return nil, "registered food stock is protected"
		end
		local inventory, list, node_name, container_owner = inventory_at(record.pos)
		if not inventory then return nil, "registered food stock is unloaded or unavailable" end
		if list ~= record.list or node_name ~= record.node or
				container_owner ~= record.container_owner then
			return nil, "registered food container changed"
		end
		for slot = 1, inventory:get_size(list) do
			local current = inventory:get_stack(list, slot)
			if not current:is_empty() then
				local food = ItemStack(current)
				food:set_count(1)
				if core.can_feed_native_mob(object, food) then
					local after = ItemStack(current)
					after:take_item(1)
					return {
						version = 1, venue_key = venue_key,
						pos = {x = record.pos.x, y = record.pos.y, z = record.pos.z},
						list = list, slot = slot,
						before = current:to_string(), after = after:to_string(),
						food = food:to_string(),
					}, food
				end
			end
		end
		return nil, "registered food stock has no food this citizen can eat"
	end

	function api.withdraw(pending)
		if type(pending) ~= "table" or pending.version ~= 1 or
				not valid_key(pending.venue_key) or type(pending.list) ~= "string" or
				#pending.list == 0 or #pending.list > 32 or
				type(pending.slot) ~= "number" or pending.slot % 1 ~= 0 or
				pending.slot < 1 or pending.slot > MAX_INVENTORY_SLOTS or
				type(pending.before) ~= "string" or #pending.before > 256 or
				type(pending.after) ~= "string" or #pending.after > 256 or
				type(pending.food) ~= "string" or #pending.food > 256 or
				not valid_pos(pending.pos) then
			return false, "food withdrawal record is invalid"
		end
		local food = ItemStack(pending.food)
		if food:is_empty() or food:get_count() ~= 1 then
			return false, "food withdrawal item is invalid"
		end
		local before = ItemStack(pending.before)
		local expected_food = ItemStack(before)
		expected_food:set_count(1)
		local expected_after = ItemStack(before)
		if before:is_empty() or before:get_count() < 1 then
			return false, "food withdrawal source stack is invalid"
		end
		expected_after:take_item(1)
		if food:to_string() ~= expected_food:to_string() or
				ItemStack(pending.after):to_string() ~= expected_after:to_string() then
			return false, "food withdrawal does not match its exact stack delta"
		end
		local record, err = load_stock(pending.venue_key)
		if not record then return false, err or "food venue stock is no longer registered" end
		if type(core.is_protected) == "function" and
				core.is_protected(record.pos, record.owner) then
			return false, "registered food stock is protected"
		end
		if not (record.pos.x == pending.pos.x and record.pos.y == pending.pos.y and
				record.pos.z == pending.pos.z and record.list == pending.list) then
			return false, "food stock container changed during withdrawal"
		end
		local inventory, list, node_name, container_owner = inventory_at(pending.pos)
		if not inventory or inventory:get_size(pending.list) < pending.slot then
			return false, "food stock container is unavailable"
		end
		if list ~= pending.list or node_name ~= record.node or
				container_owner ~= record.container_owner then
			return false, "food stock container changed during withdrawal"
		end
		local current = inventory:get_stack(pending.list, pending.slot):to_string()
		if current == pending.before then
			inventory:set_stack(pending.list, pending.slot, ItemStack(pending.after))
			current = inventory:get_stack(pending.list, pending.slot):to_string()
		end
		if current ~= pending.after then
			return false, "food stock changed during pending withdrawal"
		end
		return true
	end

	function api.register_commands()
		core.register_chatcommand("earth_mob_stock_register", {
			description = "Link a nearby mapped food venue to a food stock chest",
			params = "<venue_key> <x> <y> <z>",
			privs = {server = true},
			func = function(name, param)
				local venue_key, x, y, z = param:match(
						"^([%d:nwrf]+)%s+(-?%d+)%s+(-?%d+)%s+(-?%d+)$")
				local pos = {x = tonumber(x), y = tonumber(y), z = tonumber(z)}
				local player = core.get_player_by_name(name)
				local player_pos = player and player:get_pos()
				if not valid_key(venue_key) or not valid_pos(pos) or not player_pos then
					return false, "Usage: /earth_mob_stock_register <venue_key> <x> <y> <z>"
				end
				local dx, dy, dz = pos.x - player_pos.x, pos.y - player_pos.y,
						pos.z - player_pos.z
				if dx * dx + dy * dy + dz * dz > 8 * 8 then
					return false, "Stand within 8 nodes of the stock chest"
				end
				if not venue_near(pos, venue_key) then
					return false, "The venue must be a loaded mapped food venue within 25 nodes"
				end
				if core.is_protected(pos, name) then
					return false, "The food stock chest is protected"
				end
				local inventory, list, node_name, owner = inventory_at(pos)
				if not inventory then
					return false, "Position must contain a loaded node with a 1-64 slot inventory list"
				end
				local meta = core.get_meta(pos)
				owner = meta and meta:get_string("owner") or owner
				if owner ~= "" and owner ~= name then
					return false, "Only the stock chest owner can register its inventory"
				end
				local old = load_stock(venue_key)
				if old == false then return false, "Existing food stock registration is corrupt" end
				if old and has_pending_withdrawal(venue_key) then
					return false, "A meal withdrawal is pending for this venue; retry it before changing stock"
				end
				if not old and count_stocks() >= MAX_STOCKS then
					return false, "Earth food stock registration limit reached"
				end
				local record = {version = 1, pos = pos, owner = name,
					list = list, node = node_name, container_owner = owner}
				local ok, serialized = pcall(core.serialize, record)
				if not ok or type(serialized) ~= "string" or #serialized > 512 then
					return false, "Could not serialize food stock registration"
				end
				if not write_record(PREFIX .. venue_key, serialized) then
					return false, "Could not save food stock registration"
				end
				return true, "Mapped venue now uses this chest's real food inventory"
			end,
		})

		core.register_chatcommand("earth_mob_stock_unlink", {
			description = "Unlink a mapped food venue's stock chest",
			params = "<venue_key>",
			privs = {server = true},
			func = function(_, param)
				local venue_key = param:match("^([%d:nwrf]+)$")
				if not valid_key(venue_key) then
					return false, "Usage: /earth_mob_stock_unlink <venue_key>"
				end
				local record = load_stock(venue_key)
				if record == false then return false, "Food stock registration is corrupt" end
				if not record then return true, "No food stock chest is linked to that venue" end
				if has_pending_withdrawal(venue_key) then
					return false, "A meal withdrawal is pending for this venue; retry it before unlinking"
				end
				if not write_record(PREFIX .. venue_key, "") then
					return false, "Could not save food stock unlink"
				end
				return true, "Food stock chest unlinked"
			end,
		})
	end

	return api
end
