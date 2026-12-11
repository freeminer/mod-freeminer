local api = {}
freeminer_villagers = api
core = {registered_nodes={
	soil_custom={}, soil_custom_dry={}, soil_custom_wet={}, soil_custom_base={},
	soil_other={}, soil_other_dry={}, soil_other_wet={}, soil_other_base={},
}}

dofile("mods/freeminer/freeminer_villagers/fm_resources.lua")

local adapter_calls = 0
local definition = {
	soils={soil_custom={base="soil_custom_base", dry="soil_custom_dry",
		wet="soil_custom_wet"}},
	is_irrigated=function(pos, name)
		return pos.x == 7 and name == "soil_custom"
	end,
	prepare=function(tool, object, pointed, actor)
		adapter_calls = adapter_calls + 1
		assert(tool == "hoe" and object == "worker" and actor == "village")
		assert(pointed.under.x == 7)
		return {to_string=function() return "hoe worn" end}
	end,
}
assert(api.register_crop_soil_adapter("custom_game:soil", definition))
local profile = assert(api.get_crop_soil_profile("soil_custom"))
assert(profile.adapter == "custom_game:soil" and profile.base == "soil_custom_base")
assert(api.crop_soil_irrigated({x=7}, "soil_custom", profile.adapter))
assert(not api.crop_soil_irrigated({x=8}, "soil_custom", profile.adapter))
assert(api.prepare_crop_soil(profile.adapter, "hoe", "worker",
	{under={x=7}}, "village"):to_string() == "hoe worn")
assert(adapter_calls == 1)
assert(api.crop_soil_adapter_exists(profile.adapter))
assert(not api.register_crop_soil_adapter("duplicate", {
	soils={soil_custom={base="soil_custom_base", dry="soil_custom_dry",
		wet="soil_custom_wet"}}, prepare=function() end,
}))
assert(not api.register_crop_soil_adapter("bad", {
	soils={soil_other={base="soil_other_base", dry="missing", wet="soil_other_wet"}},
	prepare=function() end,
}))
assert(not api.get_crop_soil_profile("soil_other"))
print("crop soil adapter registration and dispatch tests passed")
