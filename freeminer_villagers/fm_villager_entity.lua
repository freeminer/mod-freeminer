-- Native villager entity registration, activation, and resident binding.
return function(deps)
local api = deps.api
local copy = deps.copy
local load = deps.load
local position = deps.position
local save = deps.save
local travel_by_object = deps.travel_by_object
local valid_id = deps.valid_id

local active_residents = {}
local rejected_resident_spawns = {}
local active_workers = {}
local worker_by_object = {}
local function resident_key(village_id, resident_id)
	return village_id .. ":" .. resident_id
end

core.register_native_mob("freeminer_villagers:villager", {
	initial_properties = {
		hp_max = 20, physical = true, collide_with_objects = true,
		collisionbox = {-0.3, -0.9, -0.3, 0.3, 0.9, 0.3},
		selectionbox = {-0.35, -1.0, -0.35, 0.35, 1.0, 0.35},
		visual_size = {x = 0.9, y = 1.0}, visual = "mesh",
		mesh = "fm_mob_npc.b3d", textures = {"fm_mob_npc.png"},
		static_save = true, automatic_face_movement_dir = 0,
		automatic_face_movement_max_rotation_per_sec = 180,
	},
	behavior = "npc", walk_speed = 0.55, jump_height = 1.25, drop_height = 1,
	food_items = {"farming:bread", "group:food", "group:food_apple",
		"group:food_berry", "group:food_blueberries", "group:food_meat",
		"group:food_bread", "group:food_mushroom"},
	food_hunger = 35,
	hunger_max = 100, hunger_initial = 80, hunger_drain = 0.025,
	starvation_damage = 0,
	managed_category = "village_resident",
	managed_max_category_population = 128,
		-- Villagers move only for an assigned job, patrol, or recovery. Random
		-- wandering looks like work when the planner has no eligible task and
		-- can leave workers trapped in holes or away from their work area.
		decision_interval = 0.25, wander = false,
	animation_idle_start = 0, animation_idle_end = 79, animation_idle_fps = 30,
	animation_walk_start = 168, animation_walk_end = 187, animation_walk_fps = 30,
	on_punch = function(self, puncher)
		if api.on_villager_punch then api.on_villager_punch(self, puncher) end
		return false -- report the threat, then apply ordinary native damage
	end,
	on_death = function(self)
		api.drop_resident_inventory(self)
	end,
	on_rightclick = function(self, clicker)
		if api.open_villager then return api.open_villager(self, clicker) end
	end,
	on_activate = function(self, staticdata)
		local ok, state = pcall(core.deserialize, staticdata, true)
		if not ok or type(state) ~= "table" or state.version ~= 1 or
				not valid_id(state.village) or not valid_id(state.resident) then
			return
		end
		local village = load(state.village)
		local resident = village and village.residents[state.resident]
		if not resident then return end
		self.village_id, self.resident_id = state.village, state.resident
		local key_id = resident_key(state.village, state.resident)
		if active_residents[key_id] then
			core.log("warning", "[freeminer_villagers] duplicate active resident " .. key_id)
			return
		end
		active_residents[key_id] = self.object
		local display_name, name_changed = api.ensure_resident_name(village, state.resident)
		local resident_changed = resident.spawned ~= true or resident.spawn_outcome ~= nil
		-- Successful activation resolves any durable spawn intent. This also
		-- repairs saves where insertion succeeded but its caller did not return.
		if resident_changed then
			resident.spawned = true
			resident.spawn_outcome = nil
		end
		if (name_changed or resident_changed) and not save(village) then
			core.log("warning", "[freeminer_villagers] could not persist activated resident " .. key_id)
		end
		local worker = {village = state.village, resident = state.resident, object = self.object}
		active_workers[#active_workers + 1] = worker
		worker_by_object[self.object] = worker
		self.object:set_properties({nametag = display_name or state.resident})
	end,
	get_staticdata = function(self)
		if not self.village_id or not self.resident_id then return "" end
		return core.serialize({version = 1, village = self.village_id, resident = self.resident_id})
	end,
	on_deactivate = function(self)
		if not self.village_id or not self.resident_id then return end
		api.cancel_route_queries_for_object(self.object)
		local key_id = resident_key(self.village_id, self.resident_id)
		if active_residents[key_id] == self.object then
			active_residents[key_id] = nil
		end
		local worker = worker_by_object[self.object]
		if worker then
			worker_by_object[self.object] = nil
			for i, entry in ipairs(active_workers) do
				if entry == worker then table.remove(active_workers, i); break end
			end
		end
		local travel = travel_by_object[self.object]
		if travel then
			api.release(travel.village, travel.resident, travel.job.id, travel.token)
			travel_by_object[self.object] = nil
		end
	end,
})

function api.get_active_resident(village_id, resident_id)
	if not valid_id(village_id) or not valid_id(resident_id) then return nil end
	return active_residents[resident_key(village_id, resident_id)]
end

-- Resolve a confirmed insertion rejection before retrying. The rejected
-- outcome is persisted separately so a failed spawned-marker clear cannot
-- strand a resident or cause a duplicate after an uncertain insertion.
function api.resident_spawn_rejected(village_id, resident_id, resident)
	if type(resident) == "table" and resident.spawn_outcome == "rejected" then return true end
	return rejected_resident_spawns[resident_key(village_id, resident_id)] == true
end

function api.retry_rejected_resident(village_id, resident_id, spawn_pos)
	local village, err = load(village_id)
	if not village then return nil, err end
	local resident = village.residents[resident_id]
	if not resident then return nil, "unknown resident" end
	if api.get_active_resident(village_id, resident_id) then return nil, "resident already active" end
	local key_id = resident_key(village_id, resident_id)
	if not api.resident_spawn_rejected(village_id, resident_id, resident) then
		return nil, "resident spawn is not confirmed rejected"
	end
	resident.spawned = nil
	resident.spawn_outcome = "rejected"
	if not save(village) then return nil, "could not persist rejected spawn retry" end
	rejected_resident_spawns[key_id] = nil
	return api.spawn_resident(village_id, resident_id, spawn_pos)
end

-- The caller prepares the bed and spawn site. The durable spawned marker is
-- written before insertion so a retry cannot casually create a second copy.
function api.spawn_resident(village_id, resident_id, spawn_pos)
	local village, err = load(village_id)
	if not village then return nil, err end
	local resident = village.residents[resident_id]
	if not resident then return nil, "unknown resident" end
	if resident.spawned or api.get_active_resident(village_id, resident_id) then
		return nil, "resident already spawned"
	end
	local pos = position(spawn_pos, true)
	if not pos then return nil, "invalid spawn position" end
	resident.spawned = true
	resident.spawn_outcome = nil
	if not save(village) then
		resident.spawned = nil
		return nil, "could not save resident spawn intent"
	end
	local state = core.serialize({version = 1, village = village_id, resident = resident_id})
	local ok, object = pcall(core.add_native_mob, pos, "freeminer_villagers:villager",
		{staticdata = state})
	if not ok then
		return nil, "spawn outcome uncertain: " .. tostring(object)
	end
	if not object then
		resident.spawned = nil
		resident.spawn_outcome = "rejected"
		rejected_resident_spawns[resident_key(village_id, resident_id)] = true
		if not save(village) then return nil, "spawn rejected; retry outcome could not be persisted" end
		return nil, "spawn rejected"
	end
	return object
end

function api.start_resident_travel(village_id, resident_id, duration, reach)
	local object = api.get_active_resident(village_id, resident_id)
	if not object then return nil, "resident is not active" end
	return api.start_travel(village_id, resident_id, object, duration, reach)
end

-- Adapters may register server-thread actions. They must recheck the world,
-- protection, and inventory immediately before committing any changes.
return {active_workers = active_workers}
end
