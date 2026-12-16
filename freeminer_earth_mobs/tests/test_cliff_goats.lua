local slope_available = true
local slope_suitable = true
local rock_present = true
local rock_loaded = true
local rock_protected = false
local slope_probes = {}

core = {
	registered_nodes = {
		air = {walkable=false},
		["default:dirt_with_grass"] = {walkable=true},
		["default:stone"] = {walkable=true},
	},
	registered_native_mobs = {
		["freeminer:cliff_goat"] = {
			spawn_min_temperature=-15, spawn_max_temperature=25,
		},
	},
	settings = {get = function() return nil end},
	get_native_mob_heat = function() return 10 end,
	get_native_mob_humidity = function() return 50 end,
	get_item_group = function(name, group)
		if name == "default:dirt_with_grass" and group == "mob_forage" then return 1 end
		if name == "default:stone" and group == "stone" then return 1 end
		return 0
	end,
	get_node_or_nil = function(pos)
		if pos.x == 1 and pos.y == 64 and pos.z == 0 then
			if not rock_loaded then return nil end
			return rock_present and {name="default:stone"} or {name="air"}
		end
		if pos.y == 63 then return {name="default:dirt_with_grass"} end
		return {name="air"}
	end,
	is_protected = function() return rock_protected end,
	native_mob_spawn_surface_slope = function(pos, minimum, maximum)
		if not slope_available then error("probe unavailable") end
		slope_probes[#slope_probes + 1] = {pos=pos, minimum=minimum, maximum=maximum}
		return slope_suitable
	end,
}

local wildlife = dofile(
	"mods/freeminer/freeminer_earth_mobs/fm_wildlife_spawn.lua")({
	MOB_ANCHOR_POSITION_LIMIT = 30000,
	POPULATION_RADIUS = 64,
	WILDLIFE_MARKER_RETRY_SECONDS = 30,
	bounded_integer_setting = function(_, default) return default end,
	finalize_wildlife_spawn = function() return true end,
	find_native_mob_at_home = function() return false end,
	nearby_anchors = function() return {} end,
	read_spawn_record = function() return "" end,
	write_spawn_record = function() return true end,
	write_wildlife_active_marker = function() return true end,
})
freeminer_earth_mobs = {check_site = function() return true end}

local anchor = {kind=5, source_type="w", source_id="42",
	pos={x=0, y=64, z=0}, latitude=46, longitude=8}
local species = "freeminer:cliff_goat"
assert(wildlife.wildlife_latitude_reason(anchor, species) == nil)
assert(wildlife.wildlife_latitude_reason({latitude=46}, species) ==
	"geographic_coordinates_unavailable")
assert(wildlife.cliff_habitat_reason({x=0, y=46, z=0}) ==
	"below_cliff_goat_minimum_elevation")
assert(wildlife.cliff_habitat_reason(anchor.pos) == nil)
assert(#slope_probes == 1 and slope_probes[1].minimum == 1 and
	slope_probes[1].maximum == 3)

slope_suitable = false
assert(wildlife.cliff_habitat_reason(anchor.pos) == "unsuitable_cliff_surface_slope")
slope_available = false
assert(wildlife.cliff_habitat_reason(anchor.pos) == "cliff_slope_probe_unavailable")
slope_available, slope_suitable = true, true

rock_present = false
assert(wildlife.cliff_habitat_reason(anchor.pos) == "no_exposed_cliff_rock")
rock_present = true
rock_loaded = false
assert(wildlife.cliff_habitat_reason(anchor.pos) == "cliff_rock_unloaded")
rock_loaded = true
rock_protected = true
assert(wildlife.cliff_habitat_reason(anchor.pos) == "no_exposed_cliff_rock")
rock_protected = false

local climate = assert(wildlife.spawn_climate_bounds(species))
local candidates, rejected = wildlife.pasture_spawn_candidate(anchor, species, climate)
assert(candidates and #candidates == 2 and candidates[1].x == 0 and
	candidates[2].x == 2,
	"both candidates beside exposed rock should pass valid cliff habitat")
assert(rejected == nil)

slope_suitable = false
candidates, rejected = wildlife.pasture_spawn_candidate(anchor, species, climate)
assert(not candidates and rejected.saw_site and rejected.saw_pasture and
	rejected.habitat_reason == "unsuitable_cliff_surface_slope",
	"diagnostics must retain the shared candidate habitat refusal")

print("Earth cliff-goat geography, slope, rock, and pasture admission checks passed")
