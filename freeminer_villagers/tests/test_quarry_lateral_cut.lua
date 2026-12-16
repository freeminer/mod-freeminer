local area = {id="quarry_descent", kind="stone", actor="alice",
	min={x=0,y=990,z=-10}, max={x=12,y=1012,z=2}}
local village = {
	id="v", setup_actor="alice", resource_areas={area},
	quarry_descent={entry={x=4,y=1009,z=-3},dx=1,dz=0,steps=4,actor="alice"},
}
local function key(pos)
	return pos.x .. ":" .. pos.y .. ":" .. pos.z
end
local nodes = {
	[key({x=7,y=1008,z=-3})]={name="default:dirt",param2=0},
	[key({x=6,y=1008,z=-4})]={name="air"},
	[key({x=6,y=1009,z=-4})]={name="air"},
	[key({x=6,y=1007,z=-4})]={name="default:stone"},
}

core = {
	registered_nodes={
		air={walkable=false},
		["default:dirt"]={walkable=true},
		["default:stone"]={walkable=true},
	},
	node_dig=function() end,
	get_node_or_nil=function(pos) return nodes[key(pos)] or {name="default:stone"} end,
	get_item_group=function() return 0 end,
	is_protected=function() return false end,
	pos_to_string=function(pos) return key(pos) end,
	get_us_time=function() return 0 end,
	log=function() end,
}
freeminer_villagers = {
	quarry_descent_area_id="quarry_descent",
	gallery_ore_drops={ ["default:stone_with_iron"]="default:iron_lump" },
	_load=function(id) assert(id=="v"); return village end,
	_position=function(pos) return type(pos)=="table" and pos.x and pos.y and pos.z end,
	near=function(a,b,r)
		local x,y,z=a.x-b.x,a.y-b.y,a.z-b.z
		return x*x+y*y+z*z <= r*r
	end,
	is_safe_node_position=function() return true end,
	inside_village=function() return true end,
	area_for=function(_,id) return id==area.id and area end,
	in_approved_area=function(_,pos,id)
		return id==area.id and pos.x>=area.min.x and pos.x<=area.max.x and
			pos.y>=area.min.y and pos.y<=area.max.y and
			pos.z>=area.min.z and pos.z<=area.max.z
	end,
	find_reachable_candidate=function() return true end,
	line_to_node_clear=function() return false end,
	register_job_handler=function() end,
}
dofile("mods/freeminer/freeminer_villagers/fm_quarry_descent.lua")
assert(freeminer_villagers._quarry_descent_drop_name("default:stone") ==
	"default:cobble", "stone cuts must enter stock as the game's cobble drop")
assert(freeminer_villagers._quarry_descent_drop_name("default:stone_with_iron") ==
	"default:iron_lump", "ore cuts must retain their game's registered drop")

local valid = freeminer_villagers.validate_quarry_descent_cut("v", {
	id=1, kind="gather", area_id=area.id, actor="alice",
	managed_adapter="quarry_descent", expected={name="default:dirt",param2=0},
	work_pos={x=7,y=1008,z=-3}, target={x=6,y=1008,z=-4},
})
assert(valid,
	"a valid lateral landing on the preceding tread should allow the next stair cut")
print("quarry lateral cut route validation passed")
