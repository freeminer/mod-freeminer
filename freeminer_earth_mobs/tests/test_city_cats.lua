local generated, globalstep, notification
local mods_loaded = {}
local stored, objects, spawned = {}, {}, {}
local player_pos = {x=0, y=0, z=0}
local now = 100
local fail_active_marker_once = false
local native_count_queries = 0
DIR_DELIM = "/"

local storage = {
	get_string = function(_, key) return stored[key] or "" end,
	set_string = function(_, key, value)
		if fail_active_marker_once and key:match("^wildlife:") and value == "active" then
			fail_active_marker_once = false
			return
		end
		stored[key] = value
	end,
}
local settings = {
	get = function(_, key)
		if key == "fm_earth_mob_source_revision" then return "test" end
		if key == "fm_earth_mob_max_cats" then return "2" end
		if key == "fm_earth_mob_max_rats" then return "2" end
		if key == "fm_earth_mob_wildlife_respawn_seconds" then return "60" end
		if key == "arnis.mode" then return "geo-terrain" end
		return nil
	end,
	get_bool = function(_, key, default)
		if key == "fm_earth_mob_citizens" then return false end
		if key == "fm_earth_mob_cats" or key == "fm_earth_mob_rats" or
				key == "fm_earth_mob_wildlife" then return true end
		return default
	end,
}

core = {
	registered_nodes = {
		air = {walkable=false}, stone = {walkable=true},
	},
	registered_native_mobs = {
		["freeminer:cat"] = {spawn_min_temperature=-50, spawn_max_temperature=100},
		["freeminer:rat"] = {spawn_min_temperature=-50, spawn_max_temperature=100},
	},
	settings = settings,
	get_game_info = function() return {id="earth"} end,
	parse_json = function() return {projection="flat"} end,
	get_mapgen_setting = function(key)
		if key == "mg_name" then return "earth" end
		return key == "seed" and "1" or "flat"
	end,
	get_mod_storage = function() return storage end,
	get_modpath = function() return "mods/freeminer/freeminer_earth_mobs" end,
	register_on_mods_loaded = function(fn) mods_loaded[#mods_loaded + 1] = fn end,
	register_on_generated = function(fn) generated = fn end,
	register_globalstep = function(fn) globalstep = fn end,
	register_on_native_mob_death = function() end,
	register_on_player_receive_fields = function() end,
	register_chatcommand = function() end,
	set_gen_notify = function() end,
	get_mapgen_object = function() return notification end,
	serialize = function() return "saved" end,
	get_connected_players = function()
		return {{get_pos=function() return player_pos end}}
	end,
	get_objects_inside_radius = function(center, radius)
		local nearby = {}
		for _, object in ipairs(objects) do
			local pos = object:get_pos()
			if pos then
				local dx, dy, dz = pos.x-center.x, pos.y-center.y, pos.z-center.z
				if dx*dx+dy*dy+dz*dz <= radius*radius then
					nearby[#nearby + 1] = object
				end
			end
		end
		return nearby
	end,
	get_node_or_nil = function(pos)
		return {name = pos.y == -1 and "stone" or "air"}
	end,
	get_node_boxes = function() return {{-0.5,-0.5,-0.5,0.5,0.5,0.5}} end,
	get_item_group = function() return 0 end,
	is_protected = function() return false end,
	get_native_mob_heat = function() return 20 end,
	get_native_mob_position_limit = function() return 30000 end,
	get_native_mob_natural_spawning_enabled = function() return true end,
	native_mob_natural_spawning_enabled = function() return true end,
	set_native_mob_spawn_rule_enabled = function() return true end,
	get_gametime = function() return now end,
	get_native_mob_info = function(object) return object.mob_info end,
	get_native_mob_identity = function(object) return object.mob_info end,
	count_native_mob_species_near = function(center, species, radius)
		native_count_queries = native_count_queries + 1
		local count = 0
		for _, object in ipairs(objects) do
			local pos = object:get_pos()
			local info = object.mob_info
			if pos and info and info.name == species then
				local x, y, z = pos.x-center.x, pos.y-center.y, pos.z-center.z
				if x*x+y*y+z*z <= radius*radius then count = count + 1 end
			end
		end
		return count
	end,
	add_native_mob = function(pos, name, options)
		local object = {
			mob_info = {name=name, home=options.home},
			alive = true,
			get_pos = function(self) return self.alive and pos or nil end,
			remove = function(self) self.alive = false end,
			is_player = function() return false end,
		}
		objects[#objects + 1] = object
		spawned[#spawned + 1] = object
		return object
	end,
	pos_to_string = function(pos) return pos.x .. "," .. pos.y .. "," .. pos.z end,
	log = function() end,
}

dofile("mods/freeminer/freeminer_earth_mobs/init.lua")
for _, hook in ipairs(mods_loaded) do hook() end

local anchor = {kind=1, source_type="w", source_id="9001", pos={x=24,y=0,z=0}}
notification = {custom={['freeminer:earth_mob_anchors']={version=1,anchors={anchor}}}}
generated({x=0,y=0,z=0}, {x=31,y=15,z=31})
globalstep(10)
assert(#spawned == 1, "expected one cat from an eligible mapped street anchor")
assert(spawned[1].mob_info.name == "freeminer:cat")
assert(spawned[1].mob_info.home.x == anchor.pos.x)
assert(native_count_queries > 0, "wildlife admission should use indexed native species counts")
globalstep(10)
assert(#spawned == 2 and spawned[2].mob_info.name == "freeminer:rat",
	"street anchor should also admit one rat with its own source marker")
assert(spawned[2]:get_pos().x == anchor.pos.x + 2 and
	spawned[2].mob_info.home.x == anchor.pos.x,
	"street rat should use a nearby clear spawn point while retaining anchor home")
assert(stored["wildlife:freeminer_cat:1:w:9001:24:0:0"] == "active" and
	stored["wildlife:freeminer_rat:1:w:9001:24:0:0"] == "active",
	"each street species should persist its own source marker")
globalstep(10)
assert(#spawned == 2, "active species markers must prevent duplicate wildlife")
spawned[1].alive = false
globalstep(10)
assert(#spawned == 2, "missing cat should start the replacement delay")
now = now + 60
globalstep(10)
assert(#spawned == 3 and spawned[3].mob_info.name == "freeminer:cat",
	"missing cat should return after the configured delay")

spawned[3].alive = false
globalstep(10)
now = now + 60
fail_active_marker_once = true
globalstep(10)
assert(#spawned == 4 and not spawned[4].alive,
	"failed active-marker persistence must remove the uncommitted wildlife mob")
assert(stored["wildlife:freeminer_cat:1:w:9001:24:0:0"] == "",
	"successful cleanup must release the pending source marker")
globalstep(10)
assert(#spawned == 5 and spawned[5].alive and
		spawned[5].mob_info.name == "freeminer:cat",
	"a later pass should safely retry after marker storage recovers")

print("Earth street wildlife spawn, markers and respawn-delay checks passed")
