-- Rare settlements are admitted on the server, only in loaded natural terrain.
local api = freeminer_villagers
local storage = core.get_mod_storage()
local actor = "__freeminer_village__"
local interval = 30
local CELL = 512
local MIN_SPACING = 384
local centers = {}
local player_cursor = 0
local retry_cursor = ""

local function save_storage_string(key, value)
	local saved
	local ok, err = pcall(function()
		storage:set_string(key, value)
		saved = storage:get_string(key)
	end)
	if not ok or saved ~= value then
		core.log("error", "[fm_villagers] failed to persist automatic setup key " ..
			tostring(key) .. (ok and "" or ": " .. tostring(err)))
		return false
	end
	return true
end

local function decode_site(value)
	local ok, site = pcall(core.deserialize, value, true)
	if not ok or type(site) ~= "table" then return nil end
	if type(site.pos) == "table" then site = site.pos end
	for _, axis in ipairs({"x", "y", "z"}) do
		if type(site[axis]) ~= "number" or site[axis] ~= math.floor(site[axis]) then
			return nil
		end
	end
	return {x=site.x,y=site.y,z=site.z}
end

local function intent_version(value)
	local ok, intent = pcall(core.deserialize, value, true)
	return ok and type(intent) == "table" and intent.version or nil
end

-- Rebuild the index from durable records, including villages created before
-- automatic placement was installed. Keep subsequent creations in sync.
if storage.to_table then
	local data = storage:to_table()
	for key, value in pairs(data and data.fields or {}) do
		local id = key:match("^village:(.+)$")
		local meeting = id and core.native_village_store_field(id, "meeting")
		if meeting then centers[id] = meeting end
		local auto_id = key:match("^auto_site:(.+)$")
		local site = auto_id and decode_site(value)
		if site then centers[auto_id] = site end
	end
end
api._on_village_created = function(id, pos) centers[id] = {x=pos.x, y=pos.y, z=pos.z} end

local auto_village_search = dofile(core.get_modpath("freeminer_villagers") ..
		"/fm_auto_village_search.lua")(api, actor, MIN_SPACING, centers)
local near_village = auto_village_search.near_village
local cell_id = auto_village_search.cell_id
local spawn_chance = auto_village_search.spawn_chance
local eligible = auto_village_search.eligible
local node_at = auto_village_search.node_at
local find_site = auto_village_search.find_site
local removable_flora = auto_village_search.removable_flora
local site_clear = auto_village_search.site_clear
local find_woodlot = auto_village_search.find_woodlot
local tree_planks = auto_village_search.tree_planks
local find_quarry = auto_village_search.find_quarry

local placement_error
local function place(pos, x, y, z, name, param2)
	local p = {x=pos.x+x, y=pos.y+y, z=pos.z+z}
	if placement_error then return nil end
	if not api.is_safe_node_position(p) or core.is_protected(p, actor) or
			core.is_protected(p, "") then
		placement_error = "protected or out-of-range node " .. core.pos_to_string(p)
		return nil
	end
	local node = core.get_node_or_nil(p)
	if not node or node.name == "ignore" then
		placement_error = "unloaded node " .. core.pos_to_string(p)
		return nil
	end
	local expected_param2 = param2 or 0
	if node.name == name then
		if (node.param2 or 0) ~= expected_param2 then
			placement_error = "changed node " .. core.pos_to_string(p)
			return nil
		end
		return p, false
	end
	local original = y < 0 and "default:dirt_with_grass" or "air"
	if node.name ~= original then
		placement_error = "changed node " .. core.pos_to_string(p)
		return nil
	end
	if #core.get_objects_inside_radius(p, 1.0) > 0 then
		placement_error = "occupied node " .. core.pos_to_string(p)
		return nil
	end
	core.set_node(p, {name=name, param2=expected_param2})
	return p, true
end

local function ensure_inventory_count(inventory, name, wanted)
	if not core.registered_items[name] then return end
	local count = 0
	for _, value in ipairs(inventory:get_list("main") or {}) do
		local stack = ItemStack(value)
		if stack:get_name() == name then count = count + stack:get_count() end
	end
	if count < wanted then
		inventory:add_item("main", ItemStack(name .. " " .. (wanted - count)))
	end
end

local reported_resume_errors = {}
local function stop_placement(id)
	local reason = placement_error or "invalid placed-node metadata"
	if reported_resume_errors[id] ~= reason then
		core.log("warning", "[fm_villagers] automatic village setup stopped in " ..
				id .. ": " .. reason)
		reported_resume_errors[id] = reason
	end
	return false
end

local function ensure_auto_project(id, template_id, origin, actor, inventory)
	local materials = api.get_template_materials and api.get_template_materials(template_id)
	if not materials then return false, "construction template is unavailable" end
	local village = api._load(id)
	local project
	for _, entry in pairs((village and village.projects) or {}) do
		if entry.template == template_id and entry.origin and entry.origin.x == origin.x and
				entry.origin.y == origin.y and entry.origin.z == origin.z then
			project = entry
			break
		end
	end
	if project and project.complete then return true end
	for name, count in pairs(materials) do
		ensure_inventory_count(inventory, name, count)
	end
	if not project then
		local job, err = api.add_build_project(id, template_id, origin, actor, 0)
		return job ~= nil, err
	end
	for _, job in ipairs(village.jobs or {}) do
		if job.project == project.id then return true end
	end
	local job, err = api.queue_build(id, project.id, actor)
	return job ~= nil, err
end

local function create_village(id, pos)
	local village = api.get(id)
	local intent_key = "auto_site:" .. id
	local intent = storage:get_string(intent_key)
	if village then
		if not village.meeting or village.meeting.x ~= pos.x or
				village.meeting.y ~= pos.y or village.meeting.z ~= pos.z then
			return false
		end
	elseif intent == "" then
		if near_village(pos) or not site_clear(pos) then return false end
	else
		local recorded = decode_site(intent)
		if not recorded or recorded.x ~= pos.x or recorded.y ~= pos.y or recorded.z ~= pos.z then
			return false
		end
	end
	for _, name in ipairs({"default:wood", "beds:bed_bottom", "beds:bed_top",
			"freeminer_villagers:stockpile"}) do
		if not core.registered_nodes[name] then return false end
	end
	-- Keep an intent so interrupted sites can resume after validating each edit.
	if intent == "" then
		if not save_storage_string(intent_key, core.serialize({version=1,pos=pos})) then
			return false
		end
		centers[id] = {x=pos.x,y=pos.y,z=pos.z}
	end
	placement_error = nil
	-- Clear only replaceable natural flora, with the same protection and
	-- occupancy checks on retries as on the initial site inspection.
	for x = -4, 4 do
		for z = -6, 4 do
			for y = 0, 4 do
				local p = {x=pos.x+x, y=pos.y+y, z=pos.z+z}
				local node = core.get_node_or_nil(p)
				if removable_flora(node) then
					if not api.is_safe_node_position(p) or core.is_protected(p, actor) or
							core.is_protected(p, "") or #core.get_objects_inside_radius(p, 1) > 0 then
						placement_error = "protected or occupied flora " .. core.pos_to_string(p)
						return stop_placement(id)
					end
					core.remove_node(p)
				end
			end
		end
	end
	for x = -3, 3 do
		for z = -3, 3 do
			for y = 0, 3 do
				if (math.abs(x) == 3 or math.abs(z) == 3) and
						not (x == 0 and z == -3 and y < 3) then
					place(pos, x, y, z, "default:wood")
				end
			end
			place(pos, x, 4, z, "default:wood")
		end
	end
	-- Keep the work stockpile outside beside the field, so the farmer does not
	-- need to negotiate the shelter doorway for every seed pickup.
	local stock = place(pos, 4, 0, -4, "freeminer_villagers:stockpile")
	if not stock then return stop_placement(id) end
	local stock_def = core.registered_nodes["freeminer_villagers:stockpile"]
	local stock_inventory = core.get_meta(stock):get_inventory()
	if stock_inventory:get_size("main") == 0 and stock_def.on_construct then
		stock_def.on_construct(stock)
	elseif stock_inventory:get_size("main") ~= 32 then
		return stop_placement(id)
	end
	local furnace
	local furnace_def = core.registered_nodes["default:furnace"]
	if furnace_def then
		furnace = place(pos, 4, 0, -3, "default:furnace")
		if not furnace then return stop_placement(id) end
		local furnace_inventory = core.get_meta(furnace):get_inventory()
		if furnace_inventory:get_size("src") == 0 and
				furnace_inventory:get_size("fuel") == 0 and
				furnace_inventory:get_size("dst") == 0 and furnace_def.on_construct then
			furnace_def.on_construct(furnace)
		elseif furnace_inventory:get_size("src") ~= 1 or
				furnace_inventory:get_size("fuel") ~= 1 or
				furnace_inventory:get_size("dst") ~= 4 then
			return stop_placement(id)
		end
	end
	local d = core.facedir_to_dir(0)
	local residents = {
		{id="resident_1", role="farmer", bed={x=pos.x-1,y=pos.y,z=pos.z}},
		{id="resident_2", role="lumberjack", bed={x=pos.x+1,y=pos.y,z=pos.z}},
		{id="resident_3", role="guard", bed={x=pos.x,y=pos.y,z=pos.z+1}},
	}
	for _, resident in ipairs(residents) do
		place(pos, resident.bed.x-pos.x, 0, resident.bed.z-pos.z, "beds:bed_bottom", 0)
		place(pos, resident.bed.x-pos.x+d.x, d.y, resident.bed.z-pos.z+d.z,
			"beds:bed_top", 0)
	end
	local has_field = core.registered_nodes["farming:soil_wet"] and
			core.registered_nodes["default:water_source"] and
			core.registered_items["farming:seed_wheat"]
	local woodlot = find_woodlot(pos, actor)
	local quarry = find_quarry(pos, actor)
	if has_field then
		-- Keep irrigation below the shelter corner rather than beneath the
		-- farmer's approach along the east side of the field.
		place(pos, 3, -1, 2, "default:water_source")
		for z = -1, 1 do place(pos, 4, -1, z, "farming:soil_wet") end
	end
	if placement_error then
		return stop_placement(id)
	end
	if not village then
		local ok = api.create(id, pos, stock)
		if not ok then return false end
	else
		if village.stockpile.x ~= stock.x or village.stockpile.y ~= stock.y or
				village.stockpile.z ~= stock.z then return false end
	end
	if not api.configure_village(id, actor, nil, 4) or not api.bind_stockpile(id, actor) then
		core.log("error", "[fm_villagers] automatic village needs inspection: " .. id)
		return false
	end
	for _, resident in ipairs(residents) do
		local village = api._load(id)
		local registered = village.residents[resident.id]
		if registered then
			if registered.role ~= resident.role or registered.bed.x ~= resident.bed.x or
					registered.bed.y ~= resident.bed.y or registered.bed.z ~= resident.bed.z then
				return false
			end
		elseif not api.add_resident(id, resident.id, resident.bed, resident.role) then
			core.log("error", "[fm_villagers] automatic village resident setup failed: " .. id)
			return false
		end
		village = api._load(id)
		local bed_id, bed
		for key, entry in pairs(village.beds or {}) do
			if api.near(entry.pos, resident.bed, 0.01) then
				bed_id, bed = key, entry
				break
			end
		end
		if bed and bed.resident and bed.resident ~= resident.id then return false end
		if not bed or not bed.resident then
			local bed_ok
			bed_ok, bed_id = api.install_bed(village, resident.bed,
				{actor=actor, bed_id=resident.id, complete=true})
			if not bed_ok then
				core.log("error", "[fm_villagers] automatic village bed setup failed: " .. id)
				return false
			end
			village = api._load(id)
			village.beds[bed_id].resident = resident.id
			if not api._save(village) then
				core.log("error", "[fm_villagers] automatic village bed assignment was not saved: " .. id)
				return false
			end
		end
	end
	local inv = core.get_meta(stock):get_inventory()
	if furnace and (not api.set_default_furnace or not api.set_default_furnace(id, furnace, actor)) then
		core.log("warning", "[fm_villagers] automatic furnace setup deferred in " .. id)
		return false
	end
	ensure_inventory_count(inv, "farming:bread", 18)
	ensure_inventory_count(inv, "farming:seed_wheat", 6)
	ensure_inventory_count(inv, "farming:hoe_wood", 1)
	ensure_inventory_count(inv, "default:axe_wood", 1)
	ensure_inventory_count(inv, "default:stone", 8)
	ensure_inventory_count(inv, "default:wood", 8)
	local forestry_sapling = woodlot and woodlot.sapling or "default:sapling"
	if core.registered_items[forestry_sapling] then
		ensure_inventory_count(inv, forestry_sapling, 2)
	end
	ensure_inventory_count(inv, "beds:bed_bottom", 1)
	ensure_inventory_count(inv, "default:torch", 4)
	ensure_inventory_count(inv, "default:coal_lump", 4)
	local areas = {}
	if woodlot then areas[#areas+1] = woodlot end
	if quarry then areas[#areas+1] = quarry end
	if has_field then
		areas[#areas+1] = {id="field", kind="field", actor=actor,
			min={x=pos.x+4,y=pos.y-1,z=pos.z-1},
			max={x=pos.x+4,y=pos.y-1,z=pos.z+4}}
	end
	if core.registered_nodes["default:gravel"] then
		areas[#areas+1] = {id="starter_road", kind="road", actor=actor,
			min={x=pos.x,y=pos.y+1,z=pos.z-4},
			-- Include the one-node drop settlement envelope for harvested snow.
			-- The z=-3 row is the doorway approach; snowfall can leave
			-- dirt_with_snow beneath its fresh layer.
			max={x=pos.x+3,y=pos.y+2,z=pos.z-3}}
	end
	if #areas > 0 then
		if not api.set_resource_areas(id, areas) then return false end
	end
	local village_record=api._load(id)
	local building_wood = woodlot and tree_planks[woodlot.item] or "default:wood"
	if village_record and type(village_record.building_wood)=="string" then
		for _,plank in pairs(tree_planks) do
			if village_record.building_wood==plank then building_wood=plank;break end
		end
	end
	local targets = {
		["default:stone"]={base=8,per_resident=0},
		["default:cobble"]={base=38,per_resident=0},
		["default:torch"]={base=2,per_resident=0},
		["farming:bread"]={base=6,per_resident=3},
		["farming:seed_wheat"]={base=2,per_resident=1},
	}
	if core.registered_items["stairs:stair_cobble"] then
		targets["stairs:stair_cobble"]={base=1,per_resident=0}
	end
	if core.registered_items["doors:door_wood"] then
		targets["doors:door_wood"]={base=1,per_resident=0}
	end
	if core.registered_items["default:stick"] then
		targets["default:stick"]={base=4,per_resident=0}
	end
	if core.registered_items[building_wood] then
		targets[building_wood]={base=16,per_resident=0}
	end
	-- Keep a small reserve of common and rare materials. The gather adapter
	-- only mines these from the village's explicitly assigned stone area.
	for _, ore in ipairs({
		{"default:coal_lump", 4}, {"default:iron_lump", 2},
		{"default:copper_lump", 2}, {"default:tin_lump", 2},
		{"default:gold_lump", 1}, {"default:mese_crystal", 1},
		{"default:diamond", 1},
	}) do
		if core.registered_items[ore[1]] then
			targets[ore[1]] = {base=ore[2], per_resident=0}
		end
	end
	for _, ingot in ipairs({
		{"default:steel_ingot", 2}, {"default:copper_ingot", 2},
		{"default:tin_ingot", 2}, {"default:gold_ingot", 1},
	}) do
		if core.registered_items[ingot[1]] then
			targets[ingot[1]] = {base=ingot[2], per_resident=0}
		end
	end
	if woodlot then
		targets[woodlot.item]={base=4,per_resident=0}
		targets[woodlot.sapling]={base=2,per_resident=0}
		ensure_inventory_count(inv, woodlot.sapling, 2)
	elseif core.registered_items[forestry_sapling] then
		targets[forestry_sapling]={base=2,per_resident=0}
	end
	if not api.set_stock_targets(id, targets) then return false end
	village_record=api._load(id)
	if village_record then
		if not village_record.building_wood then
			village_record.building_wood=building_wood
			api._save(village_record)
		end
	end
	local path_ok, path_error = ensure_auto_project(id, "starter_path",
		{x=pos.x,y=pos.y,z=pos.z-4}, actor, inv)
	if not path_ok then
		core.log("warning", "[fm_villagers] automatic path project deferred in " ..
				id .. ": " .. tostring(path_error))
		return false
	end
	local entrance_ok, entrance_error = api.set_village_entrance(id,
		{x=pos.x+3,y=pos.y,z=pos.z-4}, actor)
	if not entrance_ok then
		core.log("warning", "[fm_villagers] automatic arrival entrance deferred in " ..
				id .. ": " .. tostring(entrance_error))
		return false
	end
	local lighting_ok, lighting_error = ensure_auto_project(id, "starter_lighting",
		{x=pos.x,y=pos.y,z=pos.z-5}, actor, inv)
	if not lighting_ok then
		core.log("warning", "[fm_villagers] automatic lighting project deferred in " ..
				id .. ": " .. tostring(lighting_error))
		return false
	end
	if quarry and core.registered_items["default:pick_wood"] then
		ensure_inventory_count(inv, "default:pick_wood", 1)
		local village = api._load(id)
		local queued = false
		for _, job in ipairs(village.jobs or {}) do
			if job.kind == "fetch_tool" and job.resident == "resident_2" and
					job.tool == "default:pick_wood" then queued = true; break end
		end
		if not queued then
			local tool_job, tool_error = api.queue_tool_pickup(id, "resident_2", actor,
				"default:pick_wood")
			if not tool_job then
				core.log("warning", "[fm_villagers] automatic miner tool was not queued in " ..
						id .. ": " .. tostring(tool_error))
			end
		end
	end
	if not save_storage_string("auto_complete:" .. id, "1") then return false end
	reported_resume_errors[id] = nil
	-- Spawn at separated points on the public approach; the house remains the
	-- home and bed owner even while actors are temporarily outside.
	for index, resident in ipairs(residents) do
		local spawn = {x=pos.x+index-2, y=pos.y+0.4, z=pos.z-6}
		local object, err = api.spawn_resident(id, resident.id, spawn)
		if not object then
			core.log("warning", "[fm_villagers] resident spawn deferred in " .. id ..
				": " .. resident.id .. ": " .. tostring(err))
		end
	end
	core.log("action", "[fm_villagers] automatic village " .. id .. " at " .. core.pos_to_string(pos))
	return true
end

api._auto_village_candidate = create_village

-- New settlements begin with resident_1 tasked to place the stockpile.
-- Version 1 intents remain with the old setup so interrupted sites can resume.
local function bootstrap_anchor_safe(pos)
	local floor = {x=pos.x, y=pos.y-1, z=pos.z}
	if not api.is_safe_node_position(pos) or not api.is_safe_node_position(floor) or
			core.is_protected(pos, "") or core.is_protected(pos, actor) or
			core.is_protected(floor, "") or core.is_protected(floor, actor) then
		return false
	end
	local node = core.get_node_or_nil(floor)
	local def = node and core.registered_nodes[node.name]
	if not node or node.name == "ignore" or not def or
			(api.is_stable_build_support and not api.is_stable_build_support(node, def, floor)) or
			(not api.is_stable_build_support and (not def.walkable or
				(def.damage_per_second or 0) > 0 or (def.liquidtype or "none") ~= "none")) then
		return false
	end
	-- This is only the settlement anchor. Resident 1 selects an actual,
	-- supported stockpile placement site independently after the village exists.
	local above = core.get_node_or_nil(pos)
	return above ~= nil and above.name ~= "ignore"
end

local function create_bootstrap(id, pos, allow_near_village)
	local intent_key = "auto_site:" .. id
	local intent = storage:get_string(intent_key)
	local village = api.get(id)
	if intent == "" then
		if village or (not allow_near_village and near_village(pos)) or
				not bootstrap_anchor_safe(pos) then return false end
	elseif intent_version(intent) ~= 2 then
		return false
	else
		local recorded = decode_site(intent)
		if not recorded or recorded.x ~= pos.x or recorded.y ~= pos.y or recorded.z ~= pos.z then return false end
		if storage:get_string("auto_complete:" .. id) == "1" and
				(not village or not village.bootstrap_stockpile_pending) then
			return village ~= nil
		end
	end
	local stock_def = core.registered_nodes["freeminer_villagers:stockpile"]
	local woodlot = find_woodlot(pos, actor)
	local wood = woodlot and tree_planks[woodlot.item] or "default:wood"
	if intent ~= "" then
		local ok, recorded = pcall(core.deserialize, intent, true)
		if not ok or type(recorded) ~= "table" then return false end
		wood = recorded.building_wood or "default:wood"
	end
	local house = api._house_plank_templates and api._house_plank_templates[wood]
	local materials = house and api.get_template_materials(house)
	if not stock_def or not materials then
		core.log("warning", "[fm_villagers] event=bootstrap_prerequisite_missing village=" ..
			tostring(id) .. " stockpile=" .. tostring(stock_def ~= nil) ..
			" wood=" .. tostring(wood) .. " house=" .. tostring(house) ..
			" materials=" .. tostring(materials ~= nil))
		return false, "starter stockpile or house template is unavailable"
	end
	if intent == "" then
		if not save_storage_string(intent_key,
				core.serialize({version=2,pos=pos,building_wood=wood})) then
			return false
		end
		centers[id] = {x=pos.x,y=pos.y,z=pos.z}
	end
	if not api.is_safe_node_position(pos) or core.is_protected(pos, "") or
			core.is_protected(pos, actor) then return false end
	local node = core.get_node_or_nil(pos)
	if not node or node.name == "ignore" then return false end
	if not village then
		if not api.create(id, pos, pos) then return false end
	elseif not village.meeting or not village.stockpile or not api.near(village.meeting, pos, 0.01) or
			not api.near(village.stockpile, pos, 0.01) then return false end
	if not api.configure_village(id, actor, nil, 4) then return false end
	village = api._load(id)
	village.stockpile_start = true
	if village.building_wood and village.building_wood ~= wood then return false end
	village.building_wood = wood
	if not api._save(village) then
		core.log("error", "[fm_villagers] automatic village material choice was not saved: " .. id)
		return false
	end
	local roles = {"builder", "lumberjack", "farmer"}
	for index, role in ipairs(roles) do
		local resident_id = "resident_" .. index
		local current = api.get(id).residents[resident_id]
		if current then
			if current.role ~= role then return false end
		elseif not api.add_homeless_resident(id, resident_id, role) then return false end
	end
	local areas = {}
	local quarry = find_quarry(pos, actor)
	if woodlot then areas[#areas+1] = woodlot end
	if quarry then areas[#areas+1] = quarry end
	if #areas > 0 and not api.set_resource_areas(id, areas) then return false end
	local targets = { [wood]={base=16,per_resident=0},
			["default:cobble"]={base=38,per_resident=0},
			["farming:bread"]={base=6,per_resident=3},
			["farming:seed_wheat"]={base=2,per_resident=1} }
	if core.registered_items["default:sapling"] then
		targets["default:sapling"]={base=2,per_resident=0}
	end
	if core.registered_items["stairs:stair_cobble"] then
		targets["stairs:stair_cobble"]={base=1,per_resident=0}
	end
	if core.registered_items["doors:door_wood"] then
		targets["doors:door_wood"]={base=1,per_resident=0}
	end
	if woodlot then
		targets[woodlot.item] = {base=4,per_resident=0}
		targets[woodlot.sapling] = {base=2,per_resident=0}
	end
	if not api.set_stock_targets(id, targets) then return false end
	if node.name ~= "freeminer_villagers:stockpile" then
		local job_id = api.queue_bootstrap_stockpile(id)
		if not job_id then return false end
	else
		-- Resume a site where an earlier attempt already placed the stockpile.
		local inventory = core.get_meta(pos):get_inventory()
		if inventory:get_size("main") == 0 and stock_def.on_construct then stock_def.on_construct(pos) end
		if inventory:get_size("main") ~= 32 or not api.bind_stockpile(id, actor) then return false end
		for name, count in pairs(materials) do ensure_inventory_count(inventory, name, count * #roles) end
		for _, supply in ipairs({{"farming:bread",18}, {"farming:seed_wheat",6},
				{"farming:hoe_wood",1}, {"default:pick_wood",1},
				{"default:axe_wood",1}, {"default:torch",4},
				{"default:furnace",1}, {"default:coal_lump",4}, {"default:water_source",1},
				{"default:gravel",4}, {"default:stone",4}, {"default:sapling",2}}) do
			ensure_inventory_count(inventory, supply[1], supply[2])
		end
		if woodlot then ensure_inventory_count(inventory, woodlot.sapling, 2) end
	end
	if quarry and api.queue_tool_pickup and core.registered_items["default:pick_wood"] then
		local queued = false
		for _, job in ipairs(api.get(id).jobs or {}) do
			if job.kind == "fetch_tool" and job.resident == "resident_2" and
					job.tool == "default:pick_wood" then queued = true; break end
		end
		if not queued then api.queue_tool_pickup(id, "resident_2", actor, "default:pick_wood") end
	end
	if not save_storage_string("auto_complete:" .. id, "1") then return false end
	for index = 1, #roles do
		local resident_id = "resident_" .. index
		local resident = api.get(id).residents[resident_id]
		if api.get(id).bootstrap_stockpile_pending and index > 1 then break end
		if not resident.spawned and not api.get_active_resident(id, resident_id) then
			local spawn = {x=pos.x+index-2, y=pos.y+0.4, z=pos.z-2}
			if api.get(id).bootstrap_stockpile_pending then
				for _, job in ipairs(api.get(id).jobs or {}) do
					if job.kind == "build" and job.managed_adapter == "bootstrap_stockpile" and job.standing then
						spawn = {x=job.standing.x,y=job.standing.y+0.4,z=job.standing.z}
						break
					end
				end
			end
			local object, err = api.spawn_resident(id, resident_id, spawn)
			if not object then core.log("warning", "[fm_villagers] resident spawn deferred in " ..
					id .. ": " .. resident_id .. ": " .. tostring(err)) end
		end
	end
	return true
end
api._bootstrap_village_candidate = create_bootstrap

-- Explicit administrator placement may be close to another village. Natural
-- automatic spawning keeps its own spacing rule in the globalstep planner.
local function forced_site(id, x, z, near_y)
	local pos = find_site(x, z, near_y, function(candidate)
		return bootstrap_anchor_safe(candidate)
	end)
	if not pos then return nil, "no loaded, unprotected stable ground in this column" end
	local created, reason = create_bootstrap(id, pos, true)
	if not created then return nil, reason or "village setup rejected the selected anchor" end
	return pos
end

api.force_auto_village = function(id, target)
	if type(id) ~= "string" or not id:match("^[%w_-]+$") or #id > 64 then
		return nil, "invalid village id"
	end
	if core.get_mapgen_setting and core.get_mapgen_setting("mg_name") == "earth" then
		return nil, "procedural villages are disabled for Earth mapgen"
	end
	if api.get(id) or storage:get_string("auto_site:" .. id) ~= "" then
		return nil, "village id already exists or needs inspection"
	end
	if type(target) ~= "table" or not api.is_safe_node_position(target) then
		return nil, "invalid or out-of-range target"
	end
	if target.x % 1 ~= 0 or target.y % 1 ~= 0 or target.z % 1 ~= 0 then
		return nil, "target must use whole node coordinates"
	end
	if target.exact then
		local result = forced_site(id, target.x, target.z, target.y)
		if result then return result end
		if storage:get_string("auto_site:" .. id) ~= "" then
			return nil, "village setup started but did not complete; inspect the server log"
		end
		return nil, "no safe, loaded site at those coordinates"
	end
	-- Check close by loaded ground before widening the search. Keep angular
	-- spacing no larger than six nodes so small clear patches are less likely
	-- to fall between probes.
	local last_setup_error
	for _, radius in ipairs({0, 5, 8, 12, 16, 20, 24, 28, 32, 36, 40, 44}) do
		local steps = math.max(8, math.ceil(2 * math.pi * radius / 6))
		for step = 0, steps - 1 do
			local angle = step * 2 * math.pi / steps
			local x = math.floor(target.x + math.cos(angle) * radius + 0.5)
			local z = math.floor(target.z + math.sin(angle) * radius + 0.5)
			local result, reason = forced_site(id, x, z, target.y)
			if result then return result end
			if reason ~= "no loaded, unprotected stable ground in this column" then
				last_setup_error = reason
				break
			end
			if storage:get_string("auto_site:" .. id) ~= "" then
				return nil, "village setup started but did not complete; inspect the server log"
			end
		end
		if last_setup_error then break end
	end
	core.log("warning", "[fm_villagers] event=forced_village_spawn_failed village=" .. id ..
		" target=" .. core.pos_to_string(target) .. " reason=" ..
		tostring(last_setup_error or "no loaded, unprotected stable ground within 44 nodes"))
	return nil, last_setup_error or "no loaded, unprotected stable ground within 44 nodes"
end

local function retry_resident(id, center, resident_id)
	local village = api.get(id)
	local resident = village and village.residents and village.residents[resident_id]
	if village and village.bootstrap_stockpile_pending and
			resident_id ~= (village.bootstrap_stockpile_resident or "resident_1") then
		return false
	end
	if not resident or (resident.spawned and not api.resident_spawn_rejected(id,resident_id,resident)) or
			api.get_active_resident(id, resident_id) then
		return false
	end
	local index = tonumber(resident_id:match("^resident_(%d+)$"))
	if not index or index < 1 or index > 3 then return false end
	local offset_z = intent_version(storage:get_string("auto_site:" .. id)) == 2 and -2 or -6
	local spawn_center = village.bootstrap_home or center
	local feet = {x=spawn_center.x+index-2, y=spawn_center.y, z=spawn_center.z+offset_z}
	if village.bootstrap_stockpile_pending then
		for _, job in ipairs(village.jobs or {}) do
			if job.kind == "build" and job.managed_adapter == "bootstrap_stockpile" and
					job.standing then
				feet = {x=job.standing.x,y=job.standing.y,z=job.standing.z}
				break
			end
		end
	end
	local ground = {x=feet.x, y=feet.y-1, z=feet.z}
	local head = {x=feet.x, y=feet.y+1, z=feet.z}
	for _, p in ipairs({ground, feet, head}) do
		if not api.is_safe_node_position(p) or core.is_protected(p, "") then return false end
	end
	local floor, low, high = core.get_node_or_nil(ground), core.get_node_or_nil(feet),
			core.get_node_or_nil(head)
	local def = floor and core.registered_nodes[floor.name]
	if not def or not def.walkable or (def.damage_per_second or 0) > 0 or
			not low or (low.name ~= "air" and not removable_flora(low)) or
			not high or (high.name ~= "air" and not removable_flora(high)) then
		return false
	end
	local spawn_pos = {x=feet.x, y=feet.y+0.4, z=feet.z}
	for _, object in ipairs(core.get_objects_inside_radius(spawn_pos, 0.75)) do
		if object:get_pos() then return false end
	end
	local spawn = api.resident_spawn_rejected(id,resident_id,resident) and
		api.retry_rejected_resident or api.spawn_resident
	return spawn(id, resident_id, spawn_pos) ~= nil
end
api._retry_auto_village_resident = retry_resident

local function maintain_auto_villages()
	if not core.settings or not core.get_connected_players then return end
	local auto_spawn = core.settings:get_bool("fm_village_auto_spawn", true)
	-- Mapped Earth settlements need mapped anchors, not procedural houses.
	if core.get_mapgen_setting and core.get_mapgen_setting("mg_name") == "earth" then return end
	local players = core.get_connected_players()
	if #players == 0 then return end
	player_cursor = player_cursor % #players + 1
	local p = players[player_cursor]:get_pos()
	local first, next_id
	for id, center in pairs(centers) do
		if storage:get_string("auto_site:" .. id) ~= "" and center.y and
				(p.x-center.x)^2 + (p.z-center.z)^2 <= 96^2 then
			if not first or id < first then first = id end
			if id > retry_cursor and (not next_id or id < next_id) then next_id = id end
		end
	end
	local retry_id = next_id or first
	if retry_id then
		retry_cursor = retry_id
		local current_village = api.get(retry_id)
		if storage:get_string("auto_site:" .. retry_id) ~= "" and
				(storage:get_string("auto_complete:" .. retry_id) ~= "1" or
					(current_village and current_village.bootstrap_stockpile_pending)) then
			local village = api.get(retry_id)
			local version = intent_version(storage:get_string("auto_site:" .. retry_id))
			if version ~= 2 and village and village.stock_targets then
				-- Older completed sites predate the completion marker.
				save_storage_string("auto_complete:" .. retry_id, "1")
			elseif version == 2 then
				create_bootstrap(retry_id, centers[retry_id])
			else
				create_village(retry_id, centers[retry_id])
			end
		end
		if storage:get_string("auto_site:" .. retry_id) ~= "" and
				storage:get_string("auto_complete:" .. retry_id) == "1" then
			for index = 1, 3 do
				retry_resident(retry_id, centers[retry_id], "resident_" .. index)
			end
		end
	end
	local cx, cz = math.floor(p.x/CELL), math.floor(p.z/CELL)
	local id = cell_id(cx, cz)
	local x, z = cx*CELL+CELL/2, cz*CELL+CELL/2
	local distance = (p.x-x)^2 + (p.z-z)^2
	if auto_spawn and distance >= 32^2 and distance <= 96^2 and eligible(cx, cz, spawn_chance()) and
			storage:get_string("auto_site:" .. id) == "" then
		local pos = find_site(x, z, p.y, function(candidate)
			return not near_village(candidate) and bootstrap_anchor_safe(candidate)
		end)
		if pos then create_bootstrap(id, pos) end
	end
end
local periodic = type(core.register_native_periodic_step) == "function" and
	core.register_native_periodic_step(interval, maintain_auto_villages, 30) == true
if not periodic then
	local elapsed = 0
	core.register_globalstep(function(dtime)
		elapsed = elapsed + math.min(dtime, 30)
		if elapsed < interval then return end
		elapsed = 0
		maintain_auto_villages()
	end)
end
