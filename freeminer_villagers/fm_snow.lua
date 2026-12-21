-- Bounded maintenance for fresh snow above registered village road cells.
local api = freeminer_villagers
function api.is_fresh_snow_node(name)
	if name == "default:snow" or name == "default:snowblock" then
		return core.registered_nodes[name] ~= nil
	end
	local def = core.registered_nodes[name]
	local groups = def and def.groups
	return type(groups) == "table" and
		((tonumber(groups.fm_snow_fresh) or 0) > 0 or
			(tonumber(groups.snow_layer) or 0) > 0)
end

if not core.get_modpath("default") then return end
local snow_nodes = {}
local function collect_snow_nodes()
	snow_nodes = {}
	for name in pairs(core.registered_nodes) do
		if api.is_fresh_snow_node(name) then snow_nodes[#snow_nodes + 1] = name end
	end
	table.sort(snow_nodes)
end
if core.register_on_mods_loaded then
	core.register_on_mods_loaded(collect_snow_nodes)
else
	collect_snow_nodes()
end

local cursors = {}
local known_villages = {}
local village_ids = {}
local village_cursor = 0

local function remember_village(village_id)
	if type(village_id) ~= "string" or not village_id:match("^[%w_-]+$") or
			known_villages[village_id] then
		return
	end
	known_villages[village_id] = true
	village_ids[#village_ids + 1] = village_id
	table.sort(village_ids)
end

-- Restore manually-created villages as well as villages made during this run.
local stored = core.get_mod_storage():to_table()
for key in pairs(stored.fields or {}) do
	local village_id = key:match("^village:(.+)$")
	if village_id then remember_village(village_id) end
end
api._register_village_created_callback(remember_village)

local function player_near_village(village, players)
	for _, player in ipairs(players) do
		local pos = player:get_pos()
		local dx, dy, dz = pos.x - village.meeting.x, pos.y - village.meeting.y,
			pos.z - village.meeting.z
		if dx * dx + dz * dz <= 96 * 96 and math.abs(dy) <= 48 then
			return true
		end
	end
	return false
end

local function area_cursor(village_id, area)
	local key = village_id .. ":" .. area.id
	local signature = table.concat({area.actor, area.min.x, area.min.y, area.min.z,
		area.max.x, area.max.y, area.max.z}, ":")
	local state = cursors[key]
	if not state or state.signature ~= signature then
		state = {signature = signature, cursor = 0}
		cursors[key] = state
	end
	return state
end

local function standing_position(work, actor)
	local function liquid_hazard(name, def)
		return (def.liquidtype or "none") ~= "none" or
			core.get_item_group(name, "water") > 0 or core.get_item_group(name, "lava") > 0
	end
	for _, offset in ipairs({{1, 0}, {-1, 0}, {0, 1}, {0, -1}}) do
		local feet = {x = work.x + offset[1], y = work.y, z = work.z + offset[2]}
		local floor = {x = feet.x, y = feet.y - 1, z = feet.z}
		local head = {x = feet.x, y = feet.y + 1, z = feet.z}
		if api.is_safe_node_position(feet) and api.is_safe_node_position(floor) and
				api.is_safe_node_position(head) and not core.is_protected(feet, actor) and
				not core.is_protected(floor, actor) then
			local a, b, c = core.get_node_or_nil(feet), core.get_node_or_nil(floor),
				core.get_node_or_nil(head)
			local ad = a and core.registered_nodes[a.name]
			local bd = b and core.registered_nodes[b.name]
			local cd = c and core.registered_nodes[c.name]
			if ad and bd and cd and a.name ~= "ignore" and b.name ~= "ignore" and
					c.name ~= "ignore" and not ad.walkable and bd.walkable and not cd.walkable and
					not liquid_hazard(a.name, ad) and not liquid_hazard(b.name, bd) and
					not liquid_hazard(c.name, cd) and
					(bd.damage_per_second or 0) <= 0 and
					(ad.damage_per_second or 0) <= 0 and
					(cd.damage_per_second or 0) <= 0 and
					api.line_to_node_clear(feet, work) then
				return feet
			end
		end
	end
end

local MAX_PERMANENT_SUPPORTS = 256
local function snow_position_key(pos)
	return pos.x .. ":" .. pos.y .. ":" .. pos.z
end

local function preserved_snow_candidate(village, pos, name)
	return (name == "default:snowblock" and village.snow_preserve_all_snowblocks == true) or
		(type(village.snow_permanent_supports) == "table" and
			village.snow_permanent_supports[snow_position_key(pos)] == true)
end

-- A snowblock directly beneath fresh snow is the registered road surface, not
-- another accumulation eligible for a later clearing pass. Remember that
-- observation durably before any candidate from this survey can be queued.
local function preserve_snow_supports(village, matches)
	local permanent = type(village.snow_permanent_supports) == "table" and
		village.snow_permanent_supports or {}
	local count = 0
	for _ in pairs(permanent) do count = count + 1 end
	local changed = type(village.snow_permanent_supports) ~= "table"
	village.snow_permanent_supports = permanent
	for _, match in ipairs(matches) do
		local road_pos = {x=match.pos.x,y=match.pos.y-1,z=match.pos.z}
		local road = api.is_safe_node_position(road_pos) and core.get_node_or_nil(road_pos)
		local key = road and snow_position_key(road_pos)
		if road and road.name == "default:snowblock" and not permanent[key] then
			if count < MAX_PERMANENT_SUPPORTS then
				permanent[key] = true
				count = count + 1
			else
				village.snow_preserve_all_snowblocks = true
			end
			changed = true
		end
	end
	if changed and not api._save(village) then
		return nil, "could not save permanent snow-road supports"
	end
	return village
end

function api.plan_default_snow_clear(village_id, scan_budget)
	scan_budget = scan_budget == nil and 128 or scan_budget
	if type(scan_budget) ~= "number" or scan_budget ~= scan_budget or
			scan_budget % 1 ~= 0 or scan_budget < 1 then
		return nil, "invalid snow survey budget", 0
	end
	scan_budget = math.min(scan_budget, 256)
	if #snow_nodes == 0 then return nil, "no fresh snow nodes are registered", 0 end
	local village = api.get(village_id)
	if not village or village.alarm then return nil, "village unavailable", 0 end
	for _, job in ipairs(village.jobs or {}) do
		if job.managed_adapter == "snow" then
			return nil, "snow clearing already queued", 0
		end
	end
	local examined_total = 0
	for _, area in ipairs(village.resource_areas or {}) do
		if area.kind == "road" then
			local state = area_cursor(village_id, area)
			local survey, err = api.survey_resource_area(village_id, area.id,
				snow_nodes, state.cursor, math.min(32, scan_budget - examined_total))
			if not survey then return nil, err, examined_total end
			examined_total = examined_total + (survey.examined or 0)
			state.cursor = survey.next_cursor or 0
			local preserved, preserve_error = preserve_snow_supports(village, survey.matches)
			if not preserved then return nil, preserve_error, examined_total end
			village = preserved
			for _, match in ipairs(survey.matches) do
				if not preserved_snow_candidate(village, match.pos, match.name) then
					local road_pos = {x = match.pos.x, y = match.pos.y - 1, z = match.pos.z}
					local road = api.is_safe_node_position(road_pos) and
						core.get_node_or_nil(road_pos)
					local standing = road and api.is_safe_road_surface(road) and
						standing_position(match.pos, area.actor)
					if standing and not api.is_gather_site_avoided(village_id, match.pos) then
						local job_id = api.queue_gather(village_id, area.id, match.pos,
							standing, match.name, true, match.name, {
								adapter = "snow", role = "farmer",
								fields = {road_pos = road_pos, road_expected = road.param2 or 0},
							})
						if job_id then
							return job_id, nil, examined_total
						end
					end
				end
			end
			if examined_total >= scan_budget then break end
		end
	end
	return nil, "no fresh snow on approved roads", examined_total
end

-- Visit a small deterministic slice of known villages every 30 seconds. This
-- keeps inspection near active players and lets manually-authored road areas
-- use the same bounded snow planner as automatic starter villages.
local function maintain_village_snow()
	if #village_ids == 0 then return end
	local players = core.get_connected_players()
	if #players == 0 then return end
	local visits = math.min(8, #village_ids)
	local remaining_budget = 128
	for visit = 1, visits do
		local visits_left = visits - visit + 1
		local visit_budget = math.max(1, math.floor(remaining_budget / visits_left))
		village_cursor = village_cursor % #village_ids + 1
		local village_id = village_ids[village_cursor]
		local village = api.get(village_id)
		if village and player_near_village(village, players) then
			api.plan_default_snow_clear(village_id, visit_budget)
		end
		remaining_budget = math.max(0, remaining_budget - visit_budget)
		if remaining_budget == 0 then break end
	end
end
local periodic = type(core.register_native_periodic_step) == "function" and
	core.register_native_periodic_step(30, maintain_village_snow, 30) == true
if not periodic then
	local maintenance_elapsed = 0
	core.register_globalstep(function(dtime)
		maintenance_elapsed = maintenance_elapsed + math.min(dtime, 30)
		if maintenance_elapsed < 30 then return end
		maintenance_elapsed = 0
		maintain_village_snow()
	end)
end
