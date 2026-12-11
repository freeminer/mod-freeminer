-- Best-effort conversion of saved entities whose original definitions are absent.
return function(core, modpath)
	if not core.settings:get_bool("fm_mob_convert_legacy", true) then return end
	local mappings = {}
	for _, pack in ipairs({"animal", "animalia", "repixture", "mobs_mc", "mobs", "monster",
			"npc", "bat", "birds",
			"fish", "sharks", "crocs", "horse", "butterfly", "jellyfish",
			"turtles"}) do
		for old_name, species in pairs(dofile(modpath .. "/fm_mob_legacy_" .. pack .. ".lua")) do
			mappings[old_name] = species
		end
	end
	local queue = {}
	local queue_head, queue_tail = 1, 0
	local queued_count = 0
	local MIGRATION_INTERVAL = 0.25
	local MIGRATIONS_PER_INTERVAL = 4
	local MIGRATION_QUEUE_LIMIT = 1024
	local migration_elapsed = 0
	local function get_source_guid(object)
		if not object.get_guid then return nil end
		local ok, guid = pcall(object.get_guid, object)
		if ok and type(guid) == "string" and guid ~= "" and #guid <= 128 then
			return guid
		end
		return nil
	end
	local function find_existing_replacement(pos, source_guid)
		if not source_guid then return nil end
		if type(core.find_native_mob_by_legacy_source_guid) == "function" then
			local ok, object = pcall(core.find_native_mob_by_legacy_source_guid,
				source_guid)
			if ok and object then return object end
		end
		local ok, objects = pcall(core.get_objects_inside_radius, pos, 2)
		if not ok or type(objects) ~= "table" then return nil end
		for _, object in ipairs(objects) do
			local info_ok, info = pcall(core.get_native_mob_info, object)
			if info_ok and type(info) == "table" and
					info.legacy_source_guid == source_guid then
				return object
			end
		end
		return nil
	end
	local function enqueue(self)
		if self.queued then return true end
		if queued_count >= MIGRATION_QUEUE_LIMIT then return false end
		self.queued = true
		queue_tail = queue_tail + 1
		queue[queue_tail] = self
		queued_count = queued_count + 1
		return true
	end
	local function try_convert(self)
		local pos = self.object:get_pos()
		if not pos then return false, "object_position_unavailable" end
		local source_guid = get_source_guid(self.object)
		if find_existing_replacement(pos, source_guid) then
			core.log("action", "[freeminer_mobs] completed interrupted conversion of '" ..
				self.legacy_name .. "' to '" .. self.native_species .. "'")
			self.object:remove()
			return true
		end
		local yaw
		if self.object.get_yaw then
			local yaw_ok, saved_yaw = pcall(self.object.get_yaw, self.object)
			if yaw_ok and type(saved_yaw) == "number" and saved_yaw == saved_yaw and
					saved_yaw ~= math.huge and saved_yaw ~= -math.huge then
				yaw = saved_yaw
			end
		end
		-- Migrated animals and monsters belong to the wild population;
		-- both standalone and village NPCs remain in managed categories.
		local managed_npc = self.native_species == "freeminer:npc" or
			self.native_species == "freeminer_villagers:villager"
		local wild = not managed_npc
		local options = {wild = wild, legacy_migration = true}
		if source_guid then options.legacy_source_guid = source_guid end
		local ok, mob, failure = pcall(core.add_native_mob, pos, self.native_species,
			options)
		if not ok then return false, tostring(mob) end
		if not mob then return false, tostring(failure or "native_spawn_failed") end
		if yaw and mob.set_yaw then pcall(mob.set_yaw, mob, yaw) end
		local decoded, state = pcall(core.deserialize, self.legacy_data or "", true)
		local health = decoded and type(state) == "table" and
			(type(state.health) == "number" and state.health or
				type(state.hp) == "number" and state.hp)
		if type(health) == "number" and health == health and health > 0 then
			pcall(mob.set_hp, mob,
				math.max(1, math.min(65535, math.floor(health))))
		end
		core.log("action", "[freeminer_mobs] converted " .. self.legacy_name ..
			" to " .. self.native_species)
		self.object:remove()
		return true
	end
	core.register_globalstep(function(dtime)
		migration_elapsed = migration_elapsed + dtime
		if migration_elapsed < MIGRATION_INTERVAL then return end
		migration_elapsed = 0
		local attempts = 0
		while attempts < MIGRATIONS_PER_INTERVAL and queue_head <= queue_tail do
			local self = queue[queue_head]
			queue[queue_head] = nil
			queue_head = queue_head + 1
			queued_count = math.max(0, queued_count - 1)
			if queue_head > queue_tail then
				queue = {}
				queue_head, queue_tail = 1, 0
			end
			if self then
				self.queued = false
				attempts = attempts + 1
				local ok, converted, failure = pcall(try_convert, self)
				if not ok then
					failure = tostring(converted)
					converted = false
				end
				if not converted then
					self.retry = 10
					if failure ~= "object_position_unavailable" and
							not self.failure_logged then
						self.failure_logged = true
						core.log("warning", "[freeminer_mobs] could not convert legacy mob '" ..
							self.legacy_name .. "' to '" .. self.native_species .. "': " ..
							failure .. "; retaining the original mob and retrying")
					end
				end
			end
		end
	end)
	core.register_on_mods_loaded(function()
		for old_name, species in pairs(mappings) do
			local old_name, species = old_name, species
			if not core.registered_entities[old_name] and core.registered_native_mobs[species] then
				core.register_entity(":" .. old_name, {
					legacy_name = old_name,
					native_species = species,
					initial_properties = {physical = false, visual = "sprite",
						textures = {"unknown_object.png"}, static_save = true},
					on_activate = function(self, staticdata)
						self.legacy_data = staticdata
						self.retry = enqueue(self) and 0 or 10
					end,
					get_staticdata = function(self) return self.legacy_data or "" end,
					on_step = function(self, dtime)
						if self.queued then return end
						self.retry = self.retry - dtime
						if self.retry > 0 then return end
						if not enqueue(self) then self.retry = 10 end
					end,
				})
			end
		end
	end)
end
