local globalstep
local query_calls, object_scan_calls, particles = 0, 0, 0
local species = "freeminer:cow"
local position = {x=0, y=0, z=0}
local player = {
	get_pos = function() return {x=0, y=0, z=0} end,
}
local core = {
	get_objects_inside_radius = function()
		object_scan_calls = object_scan_calls + 1
		error("track sampler should use the indexed native query")
	end,
	get_native_mobs_for_tracks = function(centers)
		assert(#centers == 1)
		query_calls = query_calls + 1
		if species == "rat" then
			return {{name=species, guid="mob-guid", home={x=0, y=0, z=0},
				home_is_den=true, goal="return_home"}}
		end
		return {{name=species, guid="mob-guid", position=position}}
	end,
	get_connected_players = function() return {player} end,
	get_gametime = function() return 20 end,
	get_node_or_nil = function() return {name="default:snow"} end,
	registered_nodes = {['default:snow']={}},
	add_particle = function() particles = particles + 1 end,
	register_globalstep = function(callback) globalstep = callback end,
}
vector = {distance = function(a, b)
	local x, y, z = a.x-b.x, a.y-b.y, a.z-b.z
	return math.sqrt(x*x+y*y+z*z)
end}

dofile("mods/freeminer/freeminer_mobs/fm_mob_tracks.lua")(core,
	function(texture) return texture end)
globalstep(1)
assert(query_calls == 1 and object_scan_calls == 0)
position = {x=1, y=0, z=0}
globalstep(1)
assert(query_calls == 2 and object_scan_calls == 0,
	"track sampler should batch indexed nearby-mob discovery")
assert(particles > 0, "snow movement should still emit tracks")
species = "freeminer:rat"
globalstep(1)
assert(query_calls == 3 and object_scan_calls == 0,
	"den tracking should receive the selected rat fields from the native query")
