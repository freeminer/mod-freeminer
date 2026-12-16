local node_name = "default:water_source"
local loaded = true
local protected = false
local water_available = true
local depth_suitable = true
local nearby = {}
local depth_probes = {}

core = {
	get_native_mob_position_limit = function() return 30000 end,
	registered_native_mobs = {
		["freeminer:reed_fish"] = {
			swims=true,
			initial_properties={collisionbox={-.25,-.25,-.25,.25,.25,.25}},
		},
		["freeminer:clownfish"] = {
			swims=true,
			initial_properties={collisionbox={-.25,-.25,-.25,.25,.25,.25}},
		},
		["freeminer:bird"] = {swims=false},
	},
	registered_nodes = {
		air = {walkable=false},
		["default:water_source"] = {walkable=false, liquidtype="source"},
		["default:lava_source"] = {walkable=false, liquidtype="source"},
		["default:damaging_water"] = {
			walkable=false, liquidtype="source", damage_per_second=1,
		},
	},
	get_node_or_nil = function() return loaded and {name=node_name} or nil end,
	get_item_group = function(name, group)
		if name == "default:water_source" or name == "default:damaging_water" then
			return group == "water" and 1 or 0
		end
		if name == "default:lava_source" then
			return (group == "water" or group == "lava") and 1 or 0
		end
		return 0
	end,
	is_protected = function() return protected end,
	get_objects_inside_radius = function() return nearby end,
	native_mob_spawn_water_depth = function(pos, minimum, maximum, cache)
		assert(type(cache) == "table")
		if not water_available then error("depth unavailable") end
		depth_probes[#depth_probes + 1] = {pos=pos, minimum=minimum, maximum=maximum}
		return depth_suitable
	end,
}
local aquatic = dofile(
	"mods/freeminer/freeminer_earth_mobs/fm_aquatic_spawn.lua")(core)
local pos = {x=0, y=8, z=0}
assert(aquatic.habitat_reason("freeminer:reed_fish", pos) == nil)
assert(depth_probes[1].minimum == 1 and depth_probes[1].maximum == 5)
assert(aquatic.habitat_reason("freeminer:clownfish", pos) == nil)
assert(depth_probes[2].maximum == 8)
assert(aquatic.habitat_reason("freeminer:bird", pos) ==
	"aquatic_species_unavailable")

local checks = 0
local function rejection(name, expected)
	node_name = name
	assert(aquatic.habitat_reason("freeminer:reed_fish", pos) == expected)
	checks = checks + 1
end
rejection("air", "body_not_in_safe_water")
rejection("default:lava_source", "body_not_in_safe_water")
rejection("default:damaging_water", "body_not_in_safe_water")
assert(#depth_probes == 2,
	"depth probes must not bypass collision-body failures")
node_name = "default:water_source"
protected = true
assert(aquatic.habitat_reason("freeminer:reed_fish", pos) == "protected")
protected = false
loaded = false
assert(aquatic.habitat_reason("freeminer:reed_fish", pos) == "unloaded")
loaded = true

nearby = {{
	get_pos = function() return pos end,
	get_properties = function()
		return {physical=true, collisionbox={-.3,-.3,-.3,.3,.3,.3}}
	end,
}}
assert(aquatic.habitat_reason("freeminer:reed_fish", pos) == "occupied")
nearby[1].get_properties = function()
	return {physical=false, collisionbox={-.3,-.3,-.3,.3,.3,.3}}
end
assert(aquatic.habitat_reason("freeminer:reed_fish", pos) == nil)
nearby = {}

depth_suitable = false
assert(aquatic.habitat_reason("freeminer:reed_fish", pos) ==
	"unsuitable_water_depth_or_floor")
depth_suitable = true
water_available = false
assert(aquatic.habitat_reason("freeminer:reed_fish", pos) ==
	"water_depth_probe_unavailable")
water_available = true
assert(aquatic.habitat_reason("freeminer:reed_fish", {x=0,y=30000,z=0}) ==
	"outside mob range")

core.native_mob_spawn_water_depth = nil
assert(aquatic.habitat_reason("freeminer:reed_fish", pos) ==
	"water_depth_probe_unavailable")

print("Earth aquatic collision, depth, hazard, and occupancy checks passed")
