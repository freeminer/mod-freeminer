-- Shared native mob items, forage lists, and species helper functions.
return function(core, has_node, mob_texture)
core.register_craftitem(":freeminer_mobs:raw_beef", {
	description = "Raw Beef",
	inventory_image = mob_texture("default_dirt.png") .. "^[colorize:#9b3030:150",
	groups = {food_meat_raw = 1},
	on_use = core.item_eat(3),
})
core.register_craftitem(":freeminer_mobs:raw_mutton", {
	description = "Raw Mutton",
	inventory_image = mob_texture("default_dirt.png") .. "^[colorize:#8c3939:150",
	groups = {food_meat_raw = 1},
	on_use = core.item_eat(3),
})
core.register_craftitem(":freeminer_mobs:raw_fish", {
	description = "Raw Fish",
	inventory_image = mob_texture("default_dirt.png") .. "^[colorize:#8098a0:150",
	groups = {food_meat_raw = 1},
	on_use = core.item_eat(2),
})
core.register_craftitem(":freeminer_mobs:raw_insect", {
	description = "Raw Insect",
	inventory_image = mob_texture("default_dirt.png") .. "^[colorize:#a66a35:170",
	groups = {food_insect_raw = 1},
	on_use = core.item_eat(1),
})
core.register_craftitem(":freeminer_mobs:ambient_meal", {
	description = "Ambient Citizen Meal",
	groups = {not_in_creative_inventory = 1, fm_ambient_meal = 1},
})

local rat_food_items = {"group:food"}
local bird_food_items = {"group:seed", "group:flower"}
local wolf_food_items = {"group:food_meat_raw", "group:food_meat"}
local wolf_lua_prey = {}
local rat_lua_threats = {}
local function has_group(groups, name)
	if type(groups) ~= "table" then return false end
	local value = groups[name]
	return value == true or (tonumber(value) or 0) > 0
end
local function classify_lua_mob(name, definition)
	if type(definition) ~= "table" then return nil end
	local groups = type(definition.groups) == "table" and definition.groups or nil
	local mob_type = definition.type
	local is_animal = mob_type == "animal" or has_group(groups, "animal")
	local mobs_redo = definition._cmi_is_mob == true and name ~= "mobs:_pos"
	local creatura = definition._creatura_mob == true
	-- Mobkit exports these shared callbacks for direct comparison with entities.
	local mobkit = _G.mobkit
	local mobkit_entity = type(mobkit) == "table" and
		type(mobkit.actfunc) == "function" and type(mobkit.stepfunc) == "function" and
		definition.on_activate == mobkit.actfunc and definition.on_step == mobkit.stepfunc
	local living_type = mob_type == "animal" or mob_type == "monster" or mob_type == "npc"
	local living_group = has_group(groups, "animal") or has_group(groups, "mob") or
		has_group(groups, "monster") or has_group(groups, "npc")
	return {
		framework = mobs_redo and "mobs_redo" or creatura and "creatura" or
			mobkit_entity and "mobkit" or nil,
		is_living = living_type or living_group or creatura or mobkit_entity or mobs_redo,
		is_framework_animal = is_animal and (mobs_redo or creatura or mobkit_entity),
	}
end
local function refresh_lua_mob_adapters()
	for i = #wolf_lua_prey, 1, -1 do wolf_lua_prey[i] = nil end
	for i = #rat_lua_threats, 1, -1 do rat_lua_threats[i] = nil end
	local has_redo_meat = false
	for _, item in ipairs(wolf_food_items) do
		if item == "mobs:meat_raw" then
			has_redo_meat = true
			break
		end
	end
	if not has_redo_meat and core.registered_items["mobs:meat_raw"] then
		wolf_food_items[#wolf_food_items + 1] = "mobs:meat_raw"
	end
	for name, definition in pairs(core.registered_entities) do
		local classification = classify_lua_mob(name, definition)
		local framework_animal = classification and classification.is_framework_animal
		if name:match("^mobs_animal:sheep_[%w_]+$") or name == "mobs:sheep" or
				name:match("^mobs:sheep_[%w_]+$") or framework_animal then
			wolf_lua_prey[#wolf_lua_prey + 1] = name
		end
		if classification and classification.is_living then
			rat_lua_threats[#rat_lua_threats + 1] = name
		end
	end
	table.sort(wolf_lua_prey)
	table.sort(rat_lua_threats)
end
refresh_lua_mob_adapters()
if core.register_on_mods_loaded then
	core.register_on_mods_loaded(refresh_lua_mob_adapters)
end
if core.registered_items["default:apple"] then
	rat_food_items[#rat_food_items + 1] = "default:apple"
	bird_food_items[#bird_food_items + 1] = "default:apple"
end

-- Keep foliage extensible: any game or mod can opt in through the leaves group.
local cow_food_nodes = {"group:mob_forage", "group:mob_cactus", "group:flower", "group:leaves"}
local grazer_food_items = {"group:food", "group:flower"}
local fish_food_nodes, fish_food_regrowth = {"group:flower"},
{
}
local fish_food_node_set = {}
local aquatic_forage_nodes = {
	"default:sand_with_kelp",
	"marinara:sand_with_kelp",
	"marinara:sand_with_seagrass",
	"marinara:sand_with_seagrass2",
}
for _, name in ipairs(aquatic_forage_nodes) do
	if has_node(name) and has_node("default:sand") then
		fish_food_nodes[#fish_food_nodes + 1] = name
		fish_food_regrowth[name] = "default:sand"
		fish_food_node_set[name] = true
	end
end
-- Other games and mods can opt in registered seabed plants and specify the
-- node that should remain after grazing. This avoids removing their seabed.
for name, definition in pairs(core.registered_nodes) do
	if #fish_food_nodes < 65 and not fish_food_node_set[name] and
			core.get_item_group(name, "mob_aquatic_forage") > 0 and
			type(definition.fm_mob_regrowth) == "string" and
			has_node(definition.fm_mob_regrowth) then
		fish_food_nodes[#fish_food_nodes + 1] = name
		fish_food_regrowth[name] = definition.fm_mob_regrowth
		fish_food_node_set[name] = true
	end
end
for _, name in ipairs({"default:grass_1", "default:grass_2", "default:grass_3",
		"default:grass_4", "default:grass_5", "default:leaves", "default:jungleleaves",
		"default:pine_needles", "default:acacia_leaves", "default:aspen_leaves",
		"default:bush_leaves", "default:blueberry_bush_leaves",
		"default:blueberry_bush_leaves_with_berries", "default:acacia_bush_leaves"}) do
	if has_node(name) then
		cow_food_nodes[#cow_food_nodes + 1] = name
	end
end
for i = 1, 5 do
	local dry_grass = "default:dry_grass_" .. i
	if has_node(dry_grass) then
		cow_food_nodes[#cow_food_nodes + 1] = dry_grass
	end
end

local cow_food_regrowth = {}
-- Mods can opt into both the grazer diet and safe top-of-column handling by
-- assigning the mob_cactus group to their cactus segments.
local cow_food_top_only = {"group:mob_cactus"}
if has_node("default:cactus") then
	cow_food_nodes[#cow_food_nodes + 1] = "default:cactus"
	cow_food_top_only[#cow_food_top_only + 1] = "default:cactus"
end
if has_node("default:dirt_with_grass") and has_node("default:dirt") then
	cow_food_nodes[#cow_food_nodes + 1] = "default:dirt_with_grass"
	cow_food_regrowth["default:dirt_with_grass"] = "default:dirt"
end
if has_node("default:dirt_with_dry_grass") and has_node("default:dirt") then
	cow_food_nodes[#cow_food_nodes + 1] = "default:dirt_with_dry_grass"
	cow_food_regrowth["default:dirt_with_dry_grass"] = "default:dirt"
end
if has_node("default:dry_dirt_with_dry_grass") and has_node("default:dry_dirt") then
	cow_food_nodes[#cow_food_nodes + 1] = "default:dry_dirt_with_dry_grass"
	cow_food_regrowth["default:dry_dirt_with_dry_grass"] = "default:dry_dirt"
end
for i = 2, 5 do
	local source = "default:grass_" .. i
	if has_node(source) and has_node("default:grass_1") then
		cow_food_regrowth[source] = "default:grass_1"
	end
end
for i = 2, 5 do
	local source = "default:dry_grass_" .. i
	if has_node(source) and has_node("default:dry_grass_1") then
		cow_food_regrowth[source] = "default:dry_grass_1"
	end
end

-- Keep explicit per-mesh movement-heading corrections. Most imported meshes
-- use the native heading directly; the rat's authored forward axis is opposite.
local model_yaw_offsets =
		{
				["fm_mob_rat.b3d"] = 270,
				["fm_mob_cow.b3d"] = 270,
				["fm_mob_bird.b3d"] = 270,
				["fm_mob_bat.b3d"] = 270,
				["fm_mob_gull.b3d"] = 270,
				["fm_mob_rabbit.b3d"] = 270,
				["fm_mob_sheep.b3d"] = 270,
				["fm_mob_fish.b3d"] = 270,
				["fm_mob_clownfish.b3d"] = 270,
				["fm_mob_shark.b3d"] = 270,
				["fm_mob_spider.b3d"] = 270,
				["fm_mob_bramble_prowler.b3d"] = 270,
				["fm_mob_npc.b3d"] = 90,
				["fm_mob_cat.b3d"] = 270,
				["fm_mob_fox.b3d"] = 270,
				["fm_mob_bee.b3d"] = 270,
				["fm_mob_stone_guardian.b3d"] = 270,
			    ["fm_mob_cliff_raptor.b3d"] = 270,
				["fm_mob_magma_elemental.b3d"] = 270,
				["fm_mob_cave_salamander.b3d"] = 270,
				["fm_mob_rock_hyrax.b3d"] = 270,
				["fm_mob_wolf.b3d"] = 270,
				["fm_mob_horse.x"] = 270,
				["fm_mob_butterfly.x"] = 270,
				["fm_mob_jellyfish.b3d"] = 270,
				["fm_mob_turtle.x"] = 270,
}

		local function
		common_properties(properties) properties.visual =
				properties.visual or "sprite" properties.static_save =
						true if properties.visual ==
						"mesh" then local
								model_offset = model_yaw_offsets[properties.mesh] assert(
								model_offset ~= nil,
								"missing native mob mesh yaw: "..tostring(
										properties.mesh)) properties
													   .automatic_face_movement_dir =
								model_offset elseif properties.automatic_face_movement_dir
								== nil then properties.automatic_face_movement_dir =
										true end properties
												.automatic_face_movement_max_rotation_per_sec =
												180 return properties end

												local function feed_from_player(
														self, clicker) if not clicker
												or not clicker
		: is_player() then
		  return false end local wielded = clicker : get_wielded_item() if wielded
		: is_empty() or
		  not core.can_feed_native_mob(self.object, wielded) then
			  return false end local consumed = ItemStack(wielded) consumed
		: set_count(1) local remaining = ItemStack(wielded) remaining
		: take_item(1) clicker
		: set_wielded_item(remaining) if core.feed_native_mob(self.object, consumed) then
		  return true end clicker
		: set_wielded_item(wielded) return false end

		  	return {
		rat_food_items = rat_food_items,
		bird_food_items = bird_food_items,
		wolf_food_items = wolf_food_items,
		wolf_lua_prey = wolf_lua_prey,
		rat_lua_threats = rat_lua_threats,
		classify_lua_mob = classify_lua_mob,
		cow_food_nodes = cow_food_nodes,
		grazer_food_items = grazer_food_items,
		fish_food_nodes = fish_food_nodes,
		fish_food_regrowth = fish_food_regrowth,
		cow_food_top_only = cow_food_top_only,
		cow_food_regrowth = cow_food_regrowth,
		model_yaw_offsets = model_yaw_offsets,
		common_properties = common_properties,
		feed_from_player = feed_from_player,
		refresh_lua_mob_adapters = refresh_lua_mob_adapters,
	}
end
