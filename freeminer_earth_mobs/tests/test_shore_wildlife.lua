local water_available = true
local adjacent_water = true
local floor_name = "default:dirt_with_grass"
local floor_loaded = true
local stored = {}
local spawned = {}
local water_probes = {}
local aquatic_probes = {}

core = {
	registered_nodes = {
		["default:dirt_with_grass"] = {walkable=true},
		["default:sand"] = {walkable=true},
	},
	registered_native_mobs = {
		["freeminer:reed_bird"] = {
			spawn_min_temperature=5, spawn_max_temperature=70,
			spawn_min_humidity=50, spawn_max_humidity=100,
		},
		["freeminer:gull"] = {
			spawn_min_temperature=-5, spawn_max_temperature=70,
		},
		["freeminer:reed_fish"] = {
			spawn_min_temperature=8, spawn_max_temperature=36,
			spawn_min_humidity=55, spawn_max_humidity=100,
		},
		["freeminer:clownfish"] = {
			spawn_min_temperature=50, spawn_max_temperature=100,
		},
	},
	settings = {get = function() return nil end},
	get_native_mob_heat = function() return 20 end,
	get_native_mob_humidity = function() return 80 end,
	get_item_group = function(name, group)
		if name == "default:dirt_with_grass" and group == "soil" then return 1 end
		if name == "default:sand" and group == "sand" then return 1 end
		return 0
	end,
	get_node_or_nil = function(pos)
		if pos.y == 0 then return floor_loaded and {name=floor_name} or nil end
		return {name="air"}
	end,
	native_mob_spawn_geometry = function(pos, ground, check_water, check_stone,
			chamber_radius, chamber_height)
		if not water_available then error("water geometry unavailable") end
		water_probes[#water_probes + 1] = {
			pos=pos, ground=ground, check_water=check_water, check_stone=check_stone,
			chamber_radius=chamber_radius, chamber_height=chamber_height,
		}
		return adjacent_water, false, true
	end,
	get_gametime = function() return 100 end,
	pos_to_string = function(pos) return pos.x .. "," .. pos.y .. "," .. pos.z end,
	log = function() end,
	add_native_mob = function(pos, name, options)
		spawned[#spawned + 1] = {pos=pos, name=name, options=options}
		return {}
	end,
}
freeminer_earth_mobs = {check_site = function() return true end}

local wildlife = dofile(
	"mods/freeminer/freeminer_earth_mobs/fm_wildlife_spawn.lua")({
	MOB_ANCHOR_POSITION_LIMIT = 30000,
	POPULATION_RADIUS = 64,
	WILDLIFE_MARKER_RETRY_SECONDS = 30,
	bounded_integer_setting = function(_, default) return default end,
	aquatic_habitat_reason = function(species, pos)
		aquatic_probes[#aquatic_probes + 1] = {species=species, pos=pos}
		return nil
	end,
	finalize_wildlife_spawn = function(marker_key)
		stored[marker_key] = "active:test-guid"
		return true
	end,
	find_native_mob_at_home = function() return false end,
	nearby_anchors = function() return {} end,
	read_spawn_record = function(key) return stored[key] or "" end,
	write_spawn_record = function(key, value)
		stored[key] = value
		return true
	end,
	write_wildlife_active_marker = function() return true end,
})

local pos = {x=4, y=1, z=4}
assert(wildlife.shore_habitat_reason(pos, "freeminer:reed_bird") == nil)
assert(#water_probes == 1 and water_probes[1].check_water == true and
	water_probes[1].check_stone == false and water_probes[1].ground.y == 0 and
	water_probes[1].chamber_radius == 0 and water_probes[1].chamber_height == 0)

floor_name = "default:sand"
assert(wildlife.shore_habitat_reason(pos, "freeminer:reed_bird") ==
	"unsuitable_reed_shore_soil")
assert(wildlife.shore_habitat_reason(pos, "freeminer:gull") == nil)
floor_name = "default:dirt_with_grass"
assert(wildlife.shore_habitat_reason(pos, "freeminer:gull") ==
	"unsuitable_gull_shore_substrate")
adjacent_water = false
assert(wildlife.shore_habitat_reason(pos, "freeminer:reed_bird") ==
	"no_adjacent_shore_water")
adjacent_water = true
water_available = false
assert(wildlife.shore_habitat_reason(pos, "freeminer:reed_bird") ==
	"shore_water_probe_unavailable")
water_available = true
floor_loaded = false
assert(wildlife.shore_habitat_reason(pos, "freeminer:reed_bird") ==
	"shore_floor_unloaded")
floor_loaded = true

local anchor = {kind=8, source_type="n", source_id="700", pos=pos}
local entry = {anchor=anchor, key="8:n:700", distance2=16*16}
assert(not wildlife.spawn_anchor_wildlife(entry, "freeminer:gull"),
	"a gull must not spawn at a freshwater wetland anchor")
assert(wildlife.spawn_anchor_wildlife(entry, "freeminer:reed_bird"))
assert(#spawned == 1 and spawned[1].name == "freeminer:reed_bird" and
	spawned[1].options.wild == true and spawned[1].options.home == anchor.pos)
assert(stored["wildlife:freeminer_reed_bird:8:n:700"] == "active:test-guid")

assert(not wildlife.spawn_anchor_wildlife(entry, "freeminer:clownfish"),
	"a clownfish must not spawn at a freshwater wetland anchor")
assert(wildlife.spawn_anchor_wildlife(entry, "freeminer:reed_fish"))
assert(#aquatic_probes == 27,
	"fish admission should probe nine horizontal positions at three depths")
for _, probe in ipairs(aquatic_probes) do
	assert(probe.species == "freeminer:reed_fish" and probe.pos.y >= pos.y-2 and
		probe.pos.y <= pos.y)
end
assert(#spawned == 2 and spawned[2].name == "freeminer:reed_fish" and
	spawned[2].options.home == anchor.pos)
assert(stored["wildlife:freeminer_reed_fish:8:n:700"] == "active:test-guid" and
	stored["wildlife:freeminer_reed_bird:8:n:700"] == "active:test-guid")

print("Earth wetland, coast, substrate, water-probe, and source checks passed")
