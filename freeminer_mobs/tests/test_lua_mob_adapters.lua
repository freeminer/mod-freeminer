local function has_value(values, expected)
	for _, value in ipairs(values) do
		if value == expected then return true end
	end
	return false
end

core = {
	registered_items = { ["mobs:meat_raw"] = {}, ["default:apple"] = {} },
	registered_nodes = {},
	registered_entities = {
		["mobs_animal:sheep_white"] = {type = "animal", _cmi_is_mob = true},
		["mobs_animal:sheep_black"] = {type = "animal", _cmi_is_mob = true},
		["mobs_animal:bee"] = {type = "animal"},
		["mobs_animal:cow"] = {type = "animal", _cmi_is_mob = true},
		["mobs_monster:spider"] = {type = "monster", _cmi_is_mob = true},
		["mobs_npc:npc"] = {type = "npc", _cmi_is_mob = true},
		["mobs_birds:gull"] = {type = "animal", _cmi_is_mob = true},
		["mob_horse:horse"] = {type = "animal", _cmi_is_mob = true},
		["mobs:_pos"] = {_cmi_is_mob = true,
			initial_properties = {static_save = false, physical = false}},
		["creatura:deer"] = {_creatura_mob = true, type = "animal",
			groups = {animal = 1}},
		["mobkit:boar"] = {groups = {animal = 1}},
		["example:pet"] = {type = "animal"},
		["example:helper"] = {},
	},
	register_craftitem = function() end,
	item_eat = function() return function() end end,
	get_item_group = function() return 0 end,
	can_feed_native_mob = function() return false end,
	feed_native_mob = function() return false end,
}

core.registered_entities["mobkit:boar"].on_activate = function() end
core.registered_entities["mobkit:boar"].on_step = function() end
mobkit = {}

local adapters = dofile("mods/freeminer/freeminer_mobs/fm_mob_shared.lua")(
	core, function() return false end, function(texture) return texture end)
mobkit.actfunc = core.registered_entities["mobkit:boar"].on_activate
mobkit.stepfunc = core.registered_entities["mobkit:boar"].on_step
adapters.refresh_lua_mob_adapters()
assert(has_value(adapters.wolf_lua_prey, "mobs_animal:sheep_white"))
assert(has_value(adapters.wolf_lua_prey, "mobs_animal:sheep_black"))
assert(has_value(adapters.wolf_lua_prey, "mobs_animal:cow"))
assert(not has_value(adapters.wolf_lua_prey, "example:pet"))
assert(has_value(adapters.wolf_lua_prey, "mob_horse:horse"))
assert(has_value(adapters.wolf_lua_prey, "creatura:deer"))
assert(has_value(adapters.wolf_lua_prey, "mobkit:boar"))
assert(not has_value(adapters.wolf_lua_prey, "mobs:_pos"))
assert(has_value(adapters.rat_lua_threats, "mobs_animal:bee"))
assert(has_value(adapters.rat_lua_threats, "mobs_monster:spider"))
assert(has_value(adapters.rat_lua_threats, "mobs_npc:npc"))
assert(has_value(adapters.rat_lua_threats, "mobs_birds:gull"))
assert(has_value(adapters.rat_lua_threats, "creatura:deer"))
assert(has_value(adapters.rat_lua_threats, "mobkit:boar"))
assert(not has_value(adapters.rat_lua_threats, "mobs:_pos"))
assert(adapters.classify_lua_mob("mobs_animal:cow",
	core.registered_entities["mobs_animal:cow"]).framework == "mobs_redo")
assert(adapters.classify_lua_mob("creatura:deer",
	core.registered_entities["creatura:deer"]).framework == "creatura")
assert(adapters.classify_lua_mob("mobkit:boar",
	core.registered_entities["mobkit:boar"]).framework == "mobkit")
assert(not adapters.classify_lua_mob("mobs:_pos",
	core.registered_entities["mobs:_pos"]).is_living)
assert(not has_value(adapters.rat_lua_threats, "example:helper"))
assert(has_value(adapters.wolf_food_items, "mobs:meat_raw"))

core.registered_entities["example:late_animal"] = {type = "animal"}
adapters.refresh_lua_mob_adapters()
assert(has_value(adapters.rat_lua_threats, "example:late_animal"))

mobkit.actfunc = nil
mobkit.stepfunc = nil
core.registered_entities["example:callbackless"] = {}
adapters.refresh_lua_mob_adapters()
assert(not has_value(adapters.rat_lua_threats, "example:callbackless"))

print("Lua mob selector compatibility checks passed")
