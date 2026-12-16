-- Run from the repository root with lua.
local function copy(value)
	if type(value) ~= "table" then return value end
	local result = {}
	for key, child in pairs(value) do result[key] = copy(child) end
	return result
end

core = {
	registered_nodes = {},
	get_modpath = function() return "mods/freeminer/freeminer_villagers" end,
}
freeminer_villagers = {
	_copy = copy,
	register_job_handler = function() end,
}

dofile("mods/freeminer/freeminer_villagers/fm_build.lua")
local api = freeminer_villagers
assert(api._build_cell_matches({node={name="default:water_source"}},
	{name="default:water_flowing",param2=3}, {x=0,y=0,z=0}),
	"a flowing water node should preserve a completed source-water step")
assert(not api._build_cell_matches({node={name="default:water_source"}},
	{name="default:lava_flowing",param2=3}, {x=0,y=0,z=0}),
	"flowing lava must not satisfy an irrigation water step")

print("build water flow completion checks passed")
