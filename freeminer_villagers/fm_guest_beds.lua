-- Short-lived, saved guest bed bookings that coexist with resident assignment.
local api = freeminer_villagers
local RESERVATION_SECONDS = 300
local MAX_RESERVATION_SECONDS = 900
local booking_index = core.get_mod_storage()

local function finite_number(value)
	return type(value) == "number" and value == value and
			value ~= math.huge and value ~= -math.huge
end

local function game_time()
	local ok, value
	if type(core.get_gametime) == "function" then
		ok, value = pcall(core.get_gametime)
	else
		ok, value = pcall(os.time)
	end
	if not ok then return nil end
	if not finite_number(value) or value < 0 then
		return nil
	end
	return value
end

local function reservation_is_active(reservation, current_time)
	return type(reservation) == "table" and
			type(reservation.player) == "string" and reservation.player ~= "" and
			finite_number(reservation.id) and reservation.id % 1 == 0 and
			finite_number(reservation.expires) and
			reservation.expires > current_time
end

function api.guest_bed_seconds_remaining(expires)
	local current_time = game_time()
	if not current_time or not finite_number(expires) then return nil end
	return math.max(0, expires - current_time)
end

local function index_key(position)
	if type(position) ~= "table" or not api.is_safe_node_position(position) then
		return nil
	end
	return "guest_bed_index:" .. position.x .. ":" .. position.y .. ":" ..
			position.z
end

local function write_index(village_id, bed_id, reservation, position)
	local key = index_key(position)
	if not key then return false end
	local serialized_ok, serialized = pcall(core.serialize, {
		village=village_id, bed=bed_id, id=reservation.id,
		player=reservation.player, position=api._copy(position),
	})
	if not serialized_ok or type(serialized) ~= "string" then return false end
	local ok = pcall(booking_index.set_string, booking_index, key, serialized)
	if not ok then return false end
	local read_ok, readback = pcall(booking_index.get_string, booking_index, key)
	return read_ok and readback == serialized
end

local function clear_index(position)
	local key = index_key(position)
	if key then pcall(booking_index.set_string, booking_index, key, "") end
end

local function clear_index_key(key)
	pcall(booking_index.set_string, booking_index, key, "")
end

function api.guest_bed_is_reserved(village, bed_id, except_player)
	local current_time = game_time()
	local reservation = village and village.guest_bed_reservations and
			village.guest_bed_reservations[bed_id]
	if type(reservation) ~= "table" then
		return false
	end
	if not current_time then return reservation.player ~= except_player end
	if not reservation_is_active(reservation, current_time) then
		clear_index(reservation.position)
		return false
	end
	return reservation.player ~= except_player
end

function api.guest_bed_reserved_at(village, position)
	if type(village) ~= "table" or type(village.beds) ~= "table" then return false end
	for bed_id, bed in pairs(village.beds) do
		if type(bed) == "table" and bed.pos and api.near(bed.pos, position, 0.01) and
				api.guest_bed_is_reserved(village, bed_id) then
			return true
		end
	end
	return false
end

function api.guest_bed_reservation_at(position)
	local key = index_key(position)
	if not key then return nil end
	local ok, raw = pcall(booking_index.get_string, booking_index, key)
	if not ok then return nil, "booking_index_unavailable" end
	if type(raw) ~= "string" then return nil, "booking_index_unavailable" end
	if raw == "" then return nil end
	local decoded_ok, entry = pcall(core.deserialize, raw, true)
	if not decoded_ok or type(entry) ~= "table" or
			type(entry.village) ~= "string" or type(entry.bed) ~= "string" then
		clear_index_key(key)
		return nil
	end
	local load_ok, village, load_error = pcall(api._load, entry.village)
	if not load_ok then return nil, "village_record_unavailable" end
	if not village and load_error == "unknown village" then
		clear_index_key(key)
		return nil
	end
	if not village then
		return nil, "village_record_unavailable"
	end
	local bed = village and village.beds and village.beds[entry.bed]
	local reservation = village and village.guest_bed_reservations and
			village.guest_bed_reservations[entry.bed]
	local current_time = game_time()
	if village and not current_time then return nil, "game_time_unavailable" end
	if not api.is_safe_node_position(entry.position) or
			not finite_number(entry.id) or type(entry.player) ~= "string" or
			not api.near(entry.position, position, 0.01) or
			not bed or not bed.pos or not api.near(bed.pos, position, 0.01) or
			not reservation_is_active(reservation, current_time) or
			reservation.id ~= entry.id or reservation.player ~= entry.player then
		clear_index_key(key)
		return nil
	end
	return api._copy(reservation)
end

function api.get_guest_bed_booking(village, player_name)
	if type(village) ~= "table" or type(player_name) ~= "string" then return nil end
	local current_time = game_time()
	if not current_time then return nil end
	for bed_id, reservation in pairs(village.guest_bed_reservations or {}) do
		if type(bed_id) == "string" and type(reservation) == "table" and
				reservation.player == player_name and
				reservation_is_active(reservation, current_time) then
			return bed_id, api._copy(reservation)
		end
	end
	return nil
end

function api.guest_bed_can_renew(village, player_name)
	local _, reservation = api.get_guest_bed_booking(village, player_name)
	local current_time = game_time()
	if not reservation or not current_time then return false end
	local created = reservation.created
	if not finite_number(created) or created < 0 or created > current_time then
		created = math.max(0, reservation.expires - RESERVATION_SECONDS)
	end
	return reservation.expires < created + MAX_RESERVATION_SECONDS
end

local function remove_expired(village, current_time)
	local reservations = village.guest_bed_reservations
	if type(reservations) ~= "table" then
		village.guest_bed_reservations = {}
		return
	end
	for bed_id, reservation in pairs(reservations) do
		if type(bed_id) ~= "string" or
				not reservation_is_active(reservation, current_time) or
				not village.beds or not village.beds[bed_id] then
			if type(reservation) == "table" then clear_index(reservation.position) end
			reservations[bed_id] = nil
		end
	end
end

local function resident_claims_bed(village, bed)
	for _, resident in pairs(village.residents or {}) do
		if type(resident) == "table" and resident.bed and
				api.near(resident.bed, bed.pos, 0.01) then
			return true
		end
	end
	return false
end

local function checked_standing(village, bed)
	if not bed or bed.usable ~= true or bed.resident or
			resident_claims_bed(village, bed) then
		return nil
	end
	local standing = api.get_bed_standing(bed.pos, "", village)
	local actor = village.setup_actor or ""
	if not standing or core.is_protected(standing, actor) or
			core.is_protected(standing, "") then
		return nil
	end
	return standing
end

function api.book_guest_bed(village_id, resident_id, bed_id, player_name,
		expected_service_version)
	if type(resident_id) ~= "string" or #resident_id == 0 or #resident_id > 64 or
			type(bed_id) ~= "string" or #bed_id == 0 or #bed_id > 96 or
			type(player_name) ~= "string" or #player_name == 0 or
			#player_name > 64 then
		return nil, "invalid bed booking"
	end
	local village = api._load(village_id)
	local current_time = game_time()
	if not village or not current_time then return nil, "village service unavailable" end
	local resident = village.residents and village.residents[resident_id]
	local service_schedule = village.shop_schedules and
			village.shop_schedules[resident_id]
	if not resident or resident.role ~= "innkeeper" or
			type(api.is_shop_offer_open) ~= "function" or
			not api.is_shop_offer_open({}, service_schedule) then
		return nil, "the inn service is closed"
	end
	local service_version = village.shop_offer_version or 0
	if expected_service_version ~= service_version then
		return nil, "inn hours changed; open the conversation again"
	end
	local bed = village.beds and village.beds[bed_id]
	local standing = checked_standing(village, bed)
	if not standing then return nil, "bed is no longer vacant and usable" end
	local superseded_positions = {}
	remove_expired(village, current_time)
	local reservations = village.guest_bed_reservations
	local previous = reservations[bed_id]
	if reservation_is_active(previous, current_time) then
		if previous.player == player_name then
			if not write_index(village_id, bed_id, previous, bed.pos) then
				return nil, "bed booking index could not be verified"
			end
			return {id=previous.id,bed_id=bed_id,expires=previous.expires,
					standing=standing}
		end
		return nil, "bed was just booked by another visitor"
	end
	for other_bed_id, reservation in pairs(reservations) do
		if reservation.player == player_name then
			if other_bed_id ~= bed_id then
				superseded_positions[#superseded_positions + 1] = reservation.position
			end
			reservations[other_bed_id] = nil
		end
	end
	local sequence = village.next_guest_bed_reservation or 1
	if type(sequence) ~= "number" or sequence % 1 ~= 0 or sequence < 1 or
			sequence >= 2147483647 then
		return nil, "bed booking sequence exhausted"
	end
	local reservation = {id=sequence,player=player_name,created=current_time,
			position=api._copy(bed.pos),
			expires=current_time + RESERVATION_SECONDS}
	reservations[bed_id] = reservation
	village.next_guest_bed_reservation = sequence + 1
	if not write_index(village_id, bed_id, reservation, bed.pos) then
		return nil, "bed booking index could not be saved"
	end
	if not api._save(village) then
		local committed = api._load(village_id)
		local saved = committed and committed.guest_bed_reservations and
				committed.guest_bed_reservations[bed_id]
		if committed and (not reservation_is_active(saved, current_time) or saved.id ~= sequence or
				saved.player ~= player_name or saved.created ~= current_time or
				not saved.position or not api.near(saved.position, bed.pos, 0.01)) then
			clear_index(bed.pos)
			return nil, "bed booking could not be saved"
		end
		if not committed then return nil, "bed booking save could not be verified" end
		village = committed
		bed = village.beds and village.beds[bed_id]
		standing = checked_standing(village, bed)
		if not standing then return nil, "booked bed is no longer usable" end
		reservation = saved
	end
	local committed = api._load(village_id)
	local saved = committed and committed.guest_bed_reservations and
			committed.guest_bed_reservations[bed_id]
	if not reservation_is_active(saved, current_time) or saved.id ~= sequence or
			saved.player ~= player_name or saved.created ~= current_time or
			not saved.position or not api.near(saved.position, bed.pos, 0.01) then
		if committed then clear_index(bed.pos) end
		return nil, "bed booking could not be verified"
	end
	for _, position in ipairs(superseded_positions) do clear_index(position) end
	return {id=saved.id,bed_id=bed_id,expires=saved.expires,standing=standing}
end

function api.renew_guest_bed(village_id, resident_id, bed_id, player_name,
		expected_service_version)
	if type(resident_id) ~= "string" or #resident_id == 0 or #resident_id > 64 or
			type(bed_id) ~= "string" or #bed_id == 0 or #bed_id > 96 or
			type(player_name) ~= "string" or #player_name == 0 or #player_name > 64 then
		return nil, "invalid bed renewal"
	end
	local village = api._load(village_id)
	local current_time = game_time()
	if not village or not current_time then return nil, "village service unavailable" end
	local resident = village.residents and village.residents[resident_id]
	local schedule = village.shop_schedules and village.shop_schedules[resident_id]
	if not resident or resident.role ~= "innkeeper" or
			type(api.is_shop_offer_open) ~= "function" or
			not api.is_shop_offer_open({}, schedule) then
		return nil, "the inn service is closed"
	end
	if expected_service_version ~= (village.shop_offer_version or 0) then
		return nil, "inn hours changed; open the conversation again"
	end
	local bed = village.beds and village.beds[bed_id]
	local standing = checked_standing(village, bed)
	local reservations = village.guest_bed_reservations or {}
	local reservation = reservations[bed_id]
	if not standing or not reservation_is_active(reservation, current_time) or
			reservation.player ~= player_name then
		return nil, "your bed booking is no longer active"
	end
	local created = reservation.created
	if not finite_number(created) or created < 0 or created > current_time then
		created = math.max(0, reservation.expires - RESERVATION_SECONDS)
	end
	local max_expires = created + MAX_RESERVATION_SECONDS
	local expires = math.min(max_expires,
			math.max(reservation.expires, current_time + RESERVATION_SECONDS))
	if expires <= reservation.expires then
		return {id=reservation.id,bed_id=bed_id,created=created,
				expires=reservation.expires,standing=standing,renewed=false}
	end
	reservation.created = created
	reservation.position = reservation.position or api._copy(bed.pos)
	reservation.expires = expires
	if not write_index(village_id, bed_id, reservation, bed.pos) then
		return nil, "bed renewal index could not be saved"
	end
	if not api._save(village) then
		local committed = api._load(village_id)
		local saved = committed and committed.guest_bed_reservations and
				committed.guest_bed_reservations[bed_id]
		if not reservation_is_active(saved, current_time) or
				saved.id ~= reservation.id or saved.player ~= player_name or
				saved.expires ~= expires or saved.created ~= created or
				not saved.position or not api.near(saved.position, bed.pos, 0.01) then
			return nil, "bed renewal could not be saved"
		end
		village = committed
		bed = village.beds and village.beds[bed_id]
		standing = checked_standing(village, bed)
		if not standing then return nil, "booked bed is no longer usable" end
	end
	local committed = api._load(village_id)
	local saved = committed and committed.guest_bed_reservations and
			committed.guest_bed_reservations[bed_id]
	if not reservation_is_active(saved, current_time) or saved.id ~= reservation.id or
			saved.player ~= player_name or saved.expires ~= expires or
			saved.created ~= created or not saved.position or
				not api.near(saved.position, bed.pos, 0.01) then
		return nil, "bed renewal could not be verified"
	end
	return {id=saved.id,bed_id=bed_id,created=saved.created,
			expires=saved.expires,standing=standing,renewed=true}
end

if core.register_on_mods_loaded then
	core.register_on_mods_loaded(function()
		local beds = rawget(_G, "beds")
		if type(beds) ~= "table" or type(beds.on_rightclick) ~= "function" or
				beds._freeminer_guest_booking_wrapper then
			return
		end
		local original_on_rightclick = beds.on_rightclick
		beds.on_rightclick = function(position, player)
			if not player or not player:is_player() then
				return original_on_rightclick(position, player)
			end
			local node = core.get_node_or_nil(position)
			local player_name = player:get_player_name()
			if not node or node.name == "ignore" then
				core.chat_send_player(player_name,
						"Bed booking information is unavailable; please try again.")
				return
			end
			local bed_position = position
			local bed_part = core.get_item_group(node.name, "bed")
			if bed_part == 2 then
				local direction = core.facedir_to_dir(node.param2 or 0)
				if not direction then
					core.chat_send_player(player_name,
							"Bed booking information is unavailable; please try again.")
					return
				end
				bed_position = {x=position.x - direction.x,
					y=position.y - direction.y, z=position.z - direction.z}
			elseif bed_part ~= 1 then
				core.chat_send_player(player_name,
						"Bed booking information is unavailable; please try again.")
				return
			end
			if not api.is_safe_node_position(bed_position) then
				core.chat_send_player(player_name,
						"Bed booking information is unavailable; please try again.")
				return
			end
			local reservation, lookup_error =
					api.guest_bed_reservation_at(bed_position)
			if lookup_error then
				core.chat_send_player(player_name,
						"Bed booking information is unavailable; please try again.")
				return
			end
			if reservation and reservation.player ~= player_name then
				core.chat_send_player(player_name,
						"This bed is booked by another village guest.")
				return
			end
			return original_on_rightclick(position, player)
		end
		beds._freeminer_guest_booking_wrapper = true
	end)
end
