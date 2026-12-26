-- Bounded, nighttime lighting maintenance for approved village roads.
local api = freeminer_villagers
local function village_view(id, fields)
	if type(core) == "table" and
			type(core.native_village_store_fields) == "function" then
		local view = core.native_village_store_fields(id, fields)
		if view then return view end
	end
	return api._load(id)
end
if not core.get_modpath("default") or not core.get_node_light or
		not core.registered_nodes["default:torch"] then return end

local GALLERY_CEILING_TEMPLATE = "gallery_ceiling_light"
local gallery_ceiling_registered = api.register_build_template(GALLERY_CEILING_TEMPLATE, {
	version=1, title="Gallery ceiling torch", steps={{
		pos={x=0,y=0,z=0}, support={x=0,y=1,z=0},
		foundation={x=0,y=-2,z=0}, item="default:torch",
		node={name="default:torch_ceiling",param2=0},
	}},
})
local GALLERY_FLOOR_TEMPLATE = "gallery_floor_light"
local gallery_floor_registered = api.register_build_template(GALLERY_FLOOR_TEMPLATE, {
	version=1, title="Gallery floor torch", steps={{
		pos={x=0,y=0,z=0}, support={x=0,y=-1,z=0},
		item="default:torch", node={name="default:torch",param2=1},
	}},
})
if not gallery_ceiling_registered or not gallery_floor_registered then
	core.log("warning", "[fm_villagers] gallery ceiling light template unavailable")
end

local storage = core.get_mod_storage()
local known, village_ids, cursors = {}, {}, {}
local village_cursor = 0
local function remember(id)
	if type(id) ~= "string" or not id:match("^[%w_-]+$") or known[id] then return end
	known[id] = true
	village_ids[#village_ids + 1] = id
	table.sort(village_ids)
end

local stored = storage:to_table() or {}
for key in pairs(stored.fields or {}) do
	local id = key:match("^village:(.+)$")
	if id then remember(id) end
end
api._register_village_created_callback(remember)

local function near_player(village, players)
	for _, player in ipairs(players) do
		local pos = player:get_pos()
		local dx, dy, dz = pos.x-village.meeting.x, pos.y-village.meeting.y,
			pos.z-village.meeting.z
		if dx*dx+dz*dz <= 96*96 and math.abs(dy) <= 48 then return true end
	end
	return false
end

local function night_target()
	local value = tonumber(core.settings:get("fm_village_night_light_target")) or 8
	if value ~= math.floor(value) then return 8 end
	return math.max(0, math.min(14, value))
end
api.get_village_night_light_target = night_target

local function signature(area)
	return table.concat({area.actor, area.min.x, area.min.y, area.min.z,
		area.max.x, area.max.y, area.max.z}, ":")
end

local function state_for(village_id, area)
	local key = village_id .. ":" .. area.id
	local sig = signature(area)
	local state = cursors[key]
	if not state or state.signature ~= sig then
		state = {signature=sig, cursor=0}
		cursors[key] = state
	end
	return state
end

local function has_light_project(village, pos)
	for _, project in pairs(village.projects or {}) do
		if project.template == "road_light" and project.origin and
				project.origin.x == pos.x and project.origin.y == pos.y and
				project.origin.z == pos.z then return true end
	end
	return false
end

local function add_torch(village_id, village, surface, actor, perimeter_area)
	for _, offset in ipairs({{1,0},{-1,0},{0,1},{0,-1}}) do
		local pos = {x=surface.x+offset[1], y=surface.y+1, z=surface.z+offset[2]}
		local support = {x=pos.x, y=surface.y, z=pos.z}
		if api.is_safe_node_position(pos) and api.is_safe_node_position(support) and
				not core.is_protected(pos, actor) and not core.is_protected(support, actor) and
				not has_light_project(village, pos) then
			local node, below = core.get_node_or_nil(pos), core.get_node_or_nil(support)
			local def = below and core.registered_nodes[below.name]
			local node_def = node and core.registered_nodes[node.name]
			if node and node.name ~= "ignore" and node_def and node_def.buildable_to and
					below and below.name ~= "ignore" and def and def.walkable and
					(def.damage_per_second or 0) <= 0 and
					(def.liquidtype or "none") == "none" and not def.on_rightclick then
				local on_create
				if perimeter_area then
					on_create = function(record, id)
						local project = record.projects[id]
						if not project then return false end
						project.perimeter_area = perimeter_area
						project.perimeter_owner = actor
					end
				end
				local job = api.add_build_project(village_id, "road_light", pos, actor, 0,
					on_create, "lighting")
				if job then return job end
			end
		end
	end
end

function api.queue_gallery_torch(village_id, plan, sample)
	if type(api.gallery_plan_return_position) ~= "function" then
		return nil, "gallery lighting unavailable"
	end
	local village = village_view(village_id, {
		"boundary", "jobs", "meeting", "projects", "resource_areas",
		"sector_approach_bounds", "sectors", "stockpile"})
	if not village or not api.gallery_plan_return_position(village, plan) then
		return nil, "gallery plan unavailable"
	end
	local area = api.area_for(village, plan.area_id)
	if not area or area.kind ~= "stone" or area.actor ~= plan.actor then
		return nil, "approved gallery area changed"
	end
	-- Mining plans can be added to manually created villages that do not have
	-- the torch target installed by automatic-village bootstrap. Raise the
	-- target here so the ordinary material planner can produce a torch from
	-- registered recipes before the build project retries.
	if core.registered_items["default:torch"] then
		if type(core.native_village_store_ensure_stock_target) ~= "function" then
			return nil, "native village storage unavailable"
		end
		local ok, saved, save_error = pcall(
			core.native_village_store_ensure_stock_target,
			village_id, "default:torch", 1)
		if not ok or not saved then
			return nil, save_error or "torch stock target could not be saved"
		end
	end
	local dark = api._position(sample)
	if not dark then return nil, "invalid dark gallery position" end
	-- Face samples can be at the miner's feet. Move those to the same column's
	-- head space so the ceiling torch is attached to the stable gallery roof.
	local along = (dark.x-plan.start.x)*plan.direction_x +
		(dark.z-plan.start.z)*plan.direction_z
	local cross = (dark.x-plan.start.x)*plan.direction_z -
		(dark.z-plan.start.z)*plan.direction_x
	if cross == 0 and along >= 0 and along < plan.column and
			dark.y >= plan.start.y+1 and dark.y <= plan.start.y+2 then
		dark.y = plan.start.y+2
	end
	local options = {
		{template=GALLERY_CEILING_TEMPLATE, registered=gallery_ceiling_registered,
			pos=dark, support_offset=1, foundation_offset=-2},
		{template=GALLERY_FLOOR_TEMPLATE, registered=gallery_floor_registered,
			pos={x=dark.x,y=dark.y-1,z=dark.z}, support_offset=-1},
	}
	local selected
	for _, option in ipairs(options) do
		if option.registered then
			local support = {x=option.pos.x,y=option.pos.y+option.support_offset,z=option.pos.z}
			local foundation = option.foundation_offset and
				{x=option.pos.x,y=option.pos.y+option.foundation_offset,z=option.pos.z} or support
			local allowed = true
			for _, check in ipairs({option.pos,support,foundation}) do
				if not api.is_safe_node_position(check) or not api.inside_village(village, check) or
						not api.in_approved_area(village, check, area.id) or
						core.is_protected(check, plan.actor) or core.is_protected(check, "") then
					allowed = false
					break
				end
			end
			local node = allowed and core.get_node_or_nil(option.pos)
			local def = node and core.registered_nodes[node.name]
			local support_node = allowed and core.get_node_or_nil(support)
			local support_def = support_node and core.registered_nodes[support_node.name]
			local foundation_node = allowed and core.get_node_or_nil(foundation)
			local foundation_def = foundation_node and core.registered_nodes[foundation_node.name]
			if node and node.name ~= "ignore" and def and def.buildable_to and
					api.is_stable_build_support(support_node, support_def, support) and
					api.is_stable_build_support(foundation_node, foundation_def, foundation) then
				selected = {template=option.template, pos=option.pos}
				break
			end
		end
	end
	if not selected then return nil, "gallery light needs clear space and stable support" end
	local pos = selected.pos
	for id, project in pairs(village.projects or {}) do
		if (project.template == GALLERY_CEILING_TEMPLATE or
				project.template == GALLERY_FLOOR_TEMPLATE) and project.origin and
				project.origin.x == pos.x and project.origin.y == pos.y and
				project.origin.z == pos.z and project.gallery_area == area.id and
				project.gallery_plan_id == plan.id then
			if project.complete then
				local repaired, repair_error = api.repair_build(village_id, id)
				return repaired and id or nil, repair_error or "gallery light already exists"
			end
			return nil, "gallery light is already queued"
		end
	end
	for _, job in ipairs(village.jobs or {}) do
		if job.managed_adapter == "lighting" then return nil, "another lighting job is in progress" end
	end
	local function on_create(record, id)
		local current = record.quarry_gallery
		local project = record.projects[id]
		local current_area = api.area_for(record, area.id)
		if not current or current.id ~= plan.id or not project or
				not current_area or current_area.kind ~= "stone" or
				current_area.actor ~= plan.actor or
				not api.in_approved_area(record, pos, area.id) then return false end
		project.gallery_area = area.id
		project.gallery_plan_id = plan.id
		return true
	end
	return api.add_build_project(village_id, selected.template, pos,
		plan.actor, 0, on_create, "lighting")
end

function api.plan_default_village_lighting(village_id)
	local target = night_target()
	if target == 0 then return nil, "night lighting disabled" end
	local village = api.get(village_id)
	if not village or village.alarm then return nil, "village unavailable" end
	for _, job in ipairs(village.jobs or {}) do
		if job.managed_adapter == "lighting" then return nil, "road light already queued" end
	end
	for _, area in ipairs(village.resource_areas or {}) do
		if area.kind == "road" or area.kind == "square" or area.kind == "perimeter" then
			local size_x = area.max.x-area.min.x+1
			local size_y = area.max.y-area.min.y+1
			local size_z = area.max.z-area.min.z+1
			local volume = size_x*size_y*size_z
			if size_x > 0 and size_y > 0 and size_z > 0 and volume <= 8192 then
				local state = state_for(village_id, area)
				local count = math.min(32, volume)
				for _ = 1, count do
					local index = state.cursor % volume
					state.cursor = (state.cursor+1) % volume
					local x = index % size_x
					local y = math.floor(index/size_x) % size_y
					local z = math.floor(index/(size_x*size_y))
					local sample = {x=area.min.x+x,y=area.min.y+y,z=area.min.z+z}
					local surface, light_sample
					if api.is_safe_node_position(sample) then
						if area.kind == "perimeter" then
							local node = core.get_node_or_nil(sample)
							if node and api.is_safe_road_surface(node) and
								core.get_item_group(node.name, "fence") > 0 then
								surface = sample
								light_sample = {x=sample.x, y=sample.y+1, z=sample.z}
							end
						else
							local ground = {x=sample.x,y=sample.y-1,z=sample.z}
							local node = api.is_safe_node_position(ground) and core.get_node_or_nil(ground)
							if api.is_safe_road_surface(node) then
								surface, light_sample = ground, sample
							end
						end
					end
					if surface and api.is_safe_node_position(light_sample) then
						local light = core.get_node_light(light_sample, 0)
						if type(light) == "number" and light < target then
							local job = add_torch(village_id, village, surface,
								area.actor, area.kind == "perimeter" and area.id or nil)
							if job then return job end
						end
					end
				end
			end
		end
	end
	for _, bed in pairs(village.beds or {}) do
		if bed.resident and api.inspect_bed(village, bed, village.setup_actor or "") then
			local pos = bed.pos
			local sample = {x=pos.x,y=pos.y+1,z=pos.z}
			local light = api.is_safe_node_position(sample) and core.get_node_light(sample, 0)
			if type(light) == "number" and light < target then
				local surface = {x=pos.x,y=pos.y-1,z=pos.z}
				local job = add_torch(village_id, village, surface, village.setup_actor or "")
				if job then return job end
			end
		end
	end
	return nil, "village lighting meets target or no supported site"
end

local function maintain_village_lighting()
	if #village_ids == 0 then return end
	local players = core.get_connected_players()
	if #players == 0 then return end
	for _ = 1, math.min(8, #village_ids) do
		village_cursor = village_cursor % #village_ids + 1
		local id = village_ids[village_cursor]
		local village = api.get(id)
		if village and near_player(village, players) then
			api.plan_default_village_lighting(id)
		end
	end
end
local periodic = type(core.register_native_periodic_step) == "function" and
	core.register_native_periodic_step(30, maintain_village_lighting, 30) == true
if not periodic then
	local elapsed = 0
	core.register_globalstep(function(dtime)
		elapsed = elapsed + math.min(dtime, 30)
		if elapsed < 30 then return end
		elapsed = 0
		maintain_village_lighting()
	end)
end
