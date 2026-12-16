local levels = {}
local function key(pos) return pos.x .. ":" .. pos.y .. ":" .. pos.z end

core = {
	registered_nodes = {
		water = {paramtype2="leveled", liquidtype="flowing", walkable=false},
		source = {liquidtype="source", walkable=false},
		floor = {liquidtype="none", walkable=true},
		air = {liquidtype="none", walkable=false},
	},
	get_item_group = function(name, group)
		return group == "water" and (name == "water" or name == "source") and 1 or 0
	end,
	get_node_level = function(pos) return levels[key(pos)] end,
}
freeminer_villagers = {_copy=function(value) return value end}
dofile("mods/freeminer/freeminer_villagers/fm_village_rules.lua")

local pos = {x=1,y=2,z=3}
local floor, head = {name="floor"}, {name="air"}
local flowing = {name="water",param2=8}
levels[key(pos)] = 8
assert(freeminer_villagers.is_shallow_standing_water(flowing,floor,head,pos),
	"level 8 rainwater should be walkable")
levels[key(pos)] = 9
assert(not freeminer_villagers.is_shallow_standing_water(flowing,floor,head,pos),
	"water above level 8 must remain blocked")

local source = {name="source",param2=0}
levels[key(pos)] = 8
assert(freeminer_villagers.is_shallow_standing_water(source,floor,head,pos),
	"source water should use its engine-reported level")
assert(not freeminer_villagers.is_shallow_standing_water(flowing,
	{name="air"},head,pos), "water without a solid floor must remain blocked")
assert(not freeminer_villagers.is_shallow_standing_water(flowing,floor,
	{name="water"},pos), "water in the head space must remain blocked")

print("shallow water traversal checks passed")
