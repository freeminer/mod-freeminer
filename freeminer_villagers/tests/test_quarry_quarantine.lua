local village={id="v",resource_areas={{id="quarry_-10_4_20",kind="stone",
	min={x=-12,y=1,z=18},max={x=-8,y=7,z=22}}},jobs={}}
core={log=function() end}
freeminer_villagers={
	_load=function() return village end,
	_save=function() return true end,
	_copy=function(value)
		local copy={}
		for key,item in pairs(value) do
			copy[key]=type(item)=="table" and freeminer_villagers._copy(item) or item
		end
		return copy
	end,
	set_resource_areas=function(_,areas) village.resource_areas=areas; return true end,
	get=function() return village end,
}
dofile("mods/freeminer/freeminer_villagers/fm_miner.lua")

assert(freeminer_villagers.note_auto_quarry_exhausted("v","quarry_-10_4_20"),
	"completed no-work survey should quarantine an automatic quarry")
local search=freeminer_villagers._quarry_search_areas(village)
assert(#search==2 and search[2].id=="quarry_-10_4_20" and
	search[2].min.x==-12 and search[2].max.z==22,
	"quarantined quarry bounds must remain excluded from automatic discovery")
assert(not freeminer_villagers.note_auto_quarry_exhausted("v","quarry"),
	"manual quarry IDs must not be quarantined")
print("automatic quarry quarantine checks passed")
