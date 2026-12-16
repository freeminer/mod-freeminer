-- Citizen and wildlife spawn identity recovery, rollback, and retirement.
return function(deps)
local core = deps.core
local storage = deps.storage
local read_spawn_record = deps.read_spawn_record
local write_spawn_record = deps.write_spawn_record
local find_citizen_record_by_home = deps.find_citizen_record_by_home
local meal_stock = deps.meal_stock
local citizen_death_retries = {}
local citizen_death_retry_count = 0

local function settle_pending_meal_on_retirement(home_key, retiring_guid)
	local pending_key = "meal_pending:" .. home_key
	local raw = read_spawn_record(pending_key)
	if raw == nil then return false end
	if raw == "" then return true end
	if #raw > 2048 then return false end
	local ok, pending = pcall(core.deserialize, raw, true)
	if not ok or type(pending) ~= "table" or pending.version ~= 1 or
			type(pending.guid) ~= "string" or
			(pending.slot ~= "breakfast" and pending.slot ~= "lunch" and
				pending.slot ~= "dinner") then
		return false
	end
	if pending.guid ~= retiring_guid then return true end
	if pending.stock ~= nil then
		local stock = pending.stock
		local item = type(pending.item) == "string" and ItemStack(pending.item) or nil
		if pending.slot ~= "lunch" or type(pending.day) ~= "number" or
				pending.day % 1 ~= 0 or not item or item:is_empty() or
				item:get_count() ~= 1 or type(stock) ~= "table" or
				stock.version ~= 1 or stock.venue_key ~= pending.venue_key or
				type(stock.venue_key) ~= "string" or
				not stock.venue_key:match("^[%d:nwrf]+$") or
				stock.food ~= pending.item or type(stock.list) ~= "string" or
				#stock.list == 0 or #stock.list > 32 or
				type(stock.slot) ~= "number" or stock.slot % 1 ~= 0 or
				stock.slot < 1 or stock.slot > 64 or
				type(stock.before) ~= "string" or #stock.before > 256 or
				type(stock.after) ~= "string" or #stock.after > 256 or
				type(stock.pos) ~= "table" then
			return false
		end
		local meal_key = "meal:" .. home_key
		local previous = read_spawn_record(meal_key)
		if previous == nil then return false end
		local previous_day, slots = previous:match("^(-?%d+):(.*)$")
		if tonumber(previous_day) ~= pending.day then slots = "" end
		slots = slots or ""
		if not slots:find(pending.slot .. ",", 1, true) and
				not write_spawn_record(meal_key,
					tostring(pending.day) .. ":" .. slots .. pending.slot .. ",") then
			return false
		end
	end
	return write_spawn_record(pending_key, "")
end

local citizen_spawn_rollback_retries = {}
local citizen_spawn_rollback_retry_count = 0
local MAX_CITIZEN_SPAWN_ROLLBACK_RETRIES = 512

local function queue_citizen_spawn_rollback(record_key, marker, guid)
	local key = record_key .. "\0" .. (guid or "")
	if citizen_spawn_rollback_retries[key] then return true end
	if citizen_spawn_rollback_retry_count >= MAX_CITIZEN_SPAWN_ROLLBACK_RETRIES then
		return false
	end
	citizen_spawn_rollback_retries[key] = {
		record_key = record_key, marker = marker, guid = guid,
	}
	citizen_spawn_rollback_retry_count = citizen_spawn_rollback_retry_count + 1
	return true
end

local function find_native_mob_at_home(center, species, home, ignore_home_y,
		expected_guid)
	if type(expected_guid) == "string" and #expected_guid > 0 and
			#expected_guid <= 128 and type(core.find_native_mob_by_guid) == "function" then
		local lookup_ok, object = pcall(core.find_native_mob_by_guid, expected_guid)
		if not lookup_ok then return nil end
		if object then
			local info_ok, info = pcall(
				core.get_native_mob_identity or core.get_native_mob_info, object)
			if not info_ok or type(info) ~= "table" or info.guid ~= expected_guid or
					info.name ~= species or type(info.home) ~= "table" or
					info.home.x ~= home.x or
					(not ignore_home_y and info.home.y ~= home.y) or
					info.home.z ~= home.z then
				return nil
			end
			return info
		end
	end
	local query_ok, objects = pcall(core.get_objects_inside_radius, center, 64)
	if not query_ok or type(objects) ~= "table" or #objects > 128 then
		return nil
	end
	for _, object in ipairs(objects) do
		local info_ok, info = pcall(
			core.get_native_mob_identity or core.get_native_mob_info, object)
		if not info_ok or (info ~= nil and type(info) ~= "table") then return nil end
		local saved_home = info and info.home
		if saved_home ~= nil and type(saved_home) ~= "table" then return nil end
		if info and info.name == species and saved_home and
				saved_home.x == home.x and (ignore_home_y or saved_home.y == home.y) and
				saved_home.z == home.z then
			return info
		end
	end
	return false
end

local function wildlife_active_marker(info)
	if type(info) == "table" and type(info.guid) == "string" and
			#info.guid > 0 and #info.guid <= 128 then
		return "active:" .. info.guid
	end
	return "active"
end

local function write_wildlife_active_marker(marker_key, info)
	local previous_marker = read_spawn_record(marker_key)
	local marker = wildlife_active_marker(info)
	local guid_key
	if marker ~= "active" then
		guid_key = "wildlife_guid:" .. info.guid
		local previous_key = read_spawn_record(guid_key)
		if (previous_key ~= "" and previous_key ~= marker_key) or
				not write_spawn_record(guid_key, marker_key) then
			-- GUID tracking improves moved-mob lookup but is not required for the
			-- legacy active marker's bounded home recovery. Never steal an index
			-- that already belongs to a different wildlife anchor.
			marker, guid_key = "active", nil
		end
	end
	if write_spawn_record(marker_key, marker) then
		local previous_guid = type(previous_marker) == "string" and
			previous_marker:match("^active:(.+)$")
		if previous_guid and previous_guid ~= (info and info.guid) and
				#previous_guid <= 128 then
			local previous_guid_key = "wildlife_guid:" .. previous_guid
			if read_spawn_record(previous_guid_key) == marker_key then
				write_spawn_record(previous_guid_key, "")
			end
		end
		return marker
	end
	if guid_key then write_spawn_record(guid_key, "") end
	return nil
end

local wildlife_species = {
	"freeminer:rat", "freeminer:rabbit", "freeminer:snow_hare",
	"freeminer:dune_hare", "freeminer:desert_fox", "freeminer:cliff_goat",
	"freeminer:sheep", "freeminer:cow", "freeminer:cat", "freeminer:bird",
	"freeminer:reed_bird", "freeminer:gull", "freeminer:reed_fish",
	"freeminer:clownfish",
}
core.register_on_mods_loaded(function()
	for _, species in ipairs(wildlife_species) do
		local definition = core.registered_native_mobs and
			core.registered_native_mobs[species]
		if definition then
			local previous_deactivate = definition.on_deactivate
			local warning_logged = false
			definition.on_deactivate = function(self, removal)
				if removal and self.object and
						type(self.object.get_guid) == "function" then
					local guid_ok, guid = pcall(self.object.get_guid, self.object)
					if guid_ok and type(guid) == "string" and
							#guid > 0 and #guid <= 128 then
						local guid_key = "wildlife_guid:" .. guid
						local marker_key = read_spawn_record(guid_key)
						if type(marker_key) == "string" and
								#marker_key <= 512 and
								marker_key:match("^wildlife:[%w_]+:") and
								not marker_key:find("[%c]") and
								read_spawn_record(marker_key) == "active:" .. guid then
							local now = math.floor(core.get_gametime and
								core.get_gametime() or os.time())
							if write_spawn_record(marker_key,
									"missing:" .. tostring(now)) then
								write_spawn_record(guid_key, "")
							elseif not warning_logged then
								warning_logged = true
								core.log("warning", "[freeminer_earth_mobs] could not " ..
									"retire removed wildlife marker for " .. species)
							end
						end
					end
				end
				if previous_deactivate then previous_deactivate(self, removal) end
			end
		end
	end
end)

local function finalize_wildlife_spawn(marker_key, object, species, anchor_key)
	local info_ok, info = pcall(
		core.get_native_mob_identity or core.get_native_mob_info, object)
	if write_wildlife_active_marker(marker_key, info_ok and info or nil) then
		return true
	end
	-- Do not leave an inserted mob behind with only an expiring pending marker:
	-- after it unloads, the anchor could otherwise create a duplicate.
	local remove_ok = pcall(function() object:remove() end)
	local absent = false
	if remove_ok then
		local position_ok, position = pcall(function() return object:get_pos() end)
		absent = position_ok and position == nil
	end
	local marker_cleared = absent and write_spawn_record(marker_key, "") or false
	core.log("error", "[freeminer_earth_mobs] failed to persist active wildlife " ..
		"marker for " .. species .. " at anchor " .. anchor_key ..
		(not absent and "; mob removal was not confirmed, retaining pending marker" or
				(not marker_cleared and
						"; removed the uncommitted mob but could not clear pending marker" or
						"; removed the uncommitted mob and cleared pending marker")))
	return false
end

local function persist_citizen_identity(record_key, guid)
	if type(record_key) ~= "string" or type(guid) ~= "string" or
#guid == 0 or #guid> 128 then
		return false
	end
	local mapping_key = "citizen_guid:" .. guid
	local previous_mapping = read_spawn_record(mapping_key)
	if previous_mapping == nil then return false end
	if previous_mapping ~= "" and previous_mapping ~= record_key then return false end
	-- Persist the spawn-blocking identity before its reverse lookup. If the
	-- second write fails, the actor remains protected from duplicate spawning
	-- and the global citizen scan can rebuild the missing GUID index.
	if not write_spawn_record(record_key, "citizen:v1:" .. guid) then return false end
	if previous_mapping == record_key then return true end
	return write_spawn_record(mapping_key, record_key)
end

local function rollback_citizen_spawn(record_key, pending_marker, guid, object)
	local current = read_spawn_record(record_key)
	local committed = type(guid) == "string" and "citizen:v1:" .. guid or nil
	if current ~= pending_marker and (not committed or current ~= committed) then
		core.log("error", "[freeminer_earth_mobs] cannot establish rollback ownership for " ..
			record_key .. "; retaining citizen and current marker")
		return false
	end
	local rollback_marker = "rollback:v1:" .. (guid or "-")
	if not write_spawn_record(record_key, rollback_marker) then
		core.log("error", "[freeminer_earth_mobs] could not persist rollback intent for " ..
			record_key .. "; retaining citizen")
		return false
	end
	local remove_ok, remove_error = pcall(function() object:remove() end)
	if not remove_ok then
		core.log("error", "[freeminer_earth_mobs] could not remove uncommitted citizen " ..
			record_key .. "; retaining rollback intent: " .. tostring(remove_error))
		return false
	end
	local position_ok, position = pcall(function() return object:get_pos() end)
	if not position_ok or position ~= nil then
		core.log("error", "[freeminer_earth_mobs] removal of uncommitted citizen " ..
			record_key .. " was not confirmed; retaining rollback intent and GUID index")
		return false
	end
	local cleanup_complete = true
	if committed then
		local mapping_key = "citizen_guid:" .. guid
		local mapping = read_spawn_record(mapping_key)
		if mapping == record_key and not write_spawn_record(mapping_key, "") then
			cleanup_complete = false
			core.log("error", "[freeminer_earth_mobs] removed uncommitted citizen " ..
				record_key .. " but could not clear GUID index " .. guid)
		elseif mapping == nil then
			cleanup_complete = false
			core.log("error", "[freeminer_earth_mobs] removed uncommitted citizen " ..
				record_key .. " but could not read GUID index " .. guid)
		end
	end
	if cleanup_complete and not write_spawn_record(record_key, "") then
		cleanup_complete = false
		core.log("error", "[freeminer_earth_mobs] removed uncommitted citizen " ..
			record_key .. " but could not clear its rollback intent")
	end
	if not cleanup_complete and
			not queue_citizen_spawn_rollback(record_key, rollback_marker, guid) then
		core.log("error", "[freeminer_earth_mobs] citizen rollback retry queue is full for " ..
			record_key)
	end
	return cleanup_complete
end

local function retry_citizen_spawn_rollbacks()
	local processed = 0
	for key, retry in pairs(citizen_spawn_rollback_retries) do
		if processed >= 64 then break end
		processed = processed + 1
		local current = read_spawn_record(retry.record_key)
		if current ~= nil then
			local intent_present = current == retry.marker
			local cleanup_ready = intent_present or current == ""
			if not cleanup_ready then
				-- Another durable state replaced this rollback intent. Do not edit it
				-- or its possibly reused GUID index from a stale retry.
				citizen_spawn_rollback_retries[key] = nil
				citizen_spawn_rollback_retry_count = citizen_spawn_rollback_retry_count - 1
			end
			local mapping_ready = not retry.guid
			if retry.guid and cleanup_ready then
				local mapping = read_spawn_record("citizen_guid:" .. retry.guid)
				if mapping == "" or mapping ~= retry.record_key then
					mapping_ready = mapping ~= nil
				elseif mapping == retry.record_key then
					mapping_ready = write_spawn_record("citizen_guid:" .. retry.guid, "")
				end
			end
			if intent_present and mapping_ready then
				cleanup_ready = write_spawn_record(retry.record_key, "")
			end
			if cleanup_ready and mapping_ready then
				citizen_spawn_rollback_retries[key] = nil
				citizen_spawn_rollback_retry_count = citizen_spawn_rollback_retry_count - 1
			end
		end
	end
end

local function queue_citizen_death_retry(guid, record_key, missing_marker)
	if citizen_death_retries[guid] then return true end
	if citizen_death_retry_count >= 512 then return false end
	citizen_death_retries[guid] = {
		record_key = record_key,
		missing_marker = missing_marker,
	}
	citizen_death_retry_count = citizen_death_retry_count + 1
	return true
end


local function retry_citizen_death_records()
	local processed = 0
	for guid, retry in pairs(citizen_death_retries) do
		if processed >= 64 then break end
		processed = processed + 1
		local current = read_spawn_record(retry.record_key)
		if current ~= nil then
			local record_ready = false
			if current == "citizen:v1:" .. guid then
				record_ready = write_spawn_record(retry.record_key, retry.missing_marker)
			elseif current == retry.missing_marker then
				record_ready = true
			else
				citizen_death_retries[guid] = nil
				citizen_death_retry_count = citizen_death_retry_count - 1
			end
			if record_ready then
				local index_cleared = write_spawn_record("citizen_guid:" .. guid, "")
				local meal_cleared = settle_pending_meal_on_retirement(
					retry.record_key:sub(#"citizen:" + 1), guid)
				if index_cleared and meal_cleared then
					citizen_death_retries[guid] = nil
					citizen_death_retry_count = citizen_death_retry_count - 1
				end
			end
		end
	end
end

function freeminer_earth_mobs.on_citizen_death(object)
	local info = object and (core.get_native_mob_identity or
		core.get_native_mob_info)(object)
	if not info or info.name ~= "freeminer:npc" then return end
	local guid = info and info.guid
	if type(guid) ~= "string" or #guid == 0 or #guid > 128 then return end
	local mapping_key = "citizen_guid:" .. guid
	local record_key = read_spawn_record(mapping_key)
	if (record_key == nil or record_key == "") and type(info.home) == "table" and
			find_citizen_record_by_home then
		record_key = find_citizen_record_by_home(info.home, guid)
		if record_key then persist_citizen_identity(record_key, guid) end
	end
	if record_key == nil then return end
	if #record_key == 0 or #record_key > 256 or
			not record_key:match("^citizen:[%d%w:_%-]+$") then
		return
	end
	if read_spawn_record(record_key) ~= "citizen:v1:" .. guid then return end
	local now = math.floor(core.get_gametime and core.get_gametime() or os.time())
	local missing_marker = "missing:" .. tostring(now)
	if not write_spawn_record(record_key, missing_marker) then
		if not queue_citizen_death_retry(guid, record_key, missing_marker) then
			core.log("error", "[freeminer_earth_mobs] death record retry queue is full")
		end
		return
	end
	if not write_spawn_record(mapping_key, "") or not
			settle_pending_meal_on_retirement(record_key:sub(#"citizen:" + 1), guid) then
		if not queue_citizen_death_retry(guid, record_key, missing_marker) then
			core.log("error", "[freeminer_earth_mobs] death cleanup retry queue is full")
		end
	end
	core.log("action", "[freeminer_earth_mobs] retired citizen " .. guid ..
		" after death; source=" .. record_key:sub(#"citizen:" + 1))
end
core.register_on_native_mob_death(freeminer_earth_mobs.on_citizen_death)

-- Earth routines use local solar time derived from the mapped home longitude.
-- The configured reference longitude is the place whose local noon matches
-- the world's current time of day; worlds without geographic anchors keep the
-- ordinary global clock.

return {
	settle_pending_meal_on_retirement = settle_pending_meal_on_retirement,
	find_native_mob_at_home = find_native_mob_at_home,
	write_wildlife_active_marker = write_wildlife_active_marker,
	finalize_wildlife_spawn = finalize_wildlife_spawn,
	persist_citizen_identity = persist_citizen_identity,
	rollback_citizen_spawn = rollback_citizen_spawn,
	retry_citizen_spawn_rollbacks = retry_citizen_spawn_rollbacks,
	retry_citizen_death_records = retry_citizen_death_records,
}
end
