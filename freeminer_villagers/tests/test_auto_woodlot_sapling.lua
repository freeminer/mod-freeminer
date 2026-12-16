local planted = {x=2,y=100,z=0}
core = {
	settings={get=function() return "32" end},
	registered_items={
		["default:sapling"]={}, ["default:tree"]={},
	},
	registered_nodes={
		air={walkable=false,buildable_to=true},
		["default:dirt"]={walkable=true},
		["default:sapling"]={walkable=false,buildable_to=true},
	},
	get_node_or_nil=function(pos)
		if pos.x == planted.x and pos.z == planted.z and pos.y == planted.y then
			return {name="default:sapling"}
		end
		if pos.x == planted.x and pos.z == planted.z and pos.y == planted.y-1 then
			return {name="default:dirt"}
		end
		if pos.y == 99 then return {name="default:dirt"} end
		return {name="air"}
	end,
	is_protected=function() return false end,
}
local api = {
	find_standing=function(pos) return {x=pos.x+1,y=pos.y,z=pos.z} end,
	set_resource_areas=function() return true end,
}
dofile("mods/freeminer/freeminer_villagers/fm_auto_village_search.lua")(
	api,"",16,{})
local woodlot = api.find_auto_woodlot({x=0,y=100,z=0},"","default:tree",false)
assert(woodlot and woodlot.item == "default:tree",
	"survey should register a reachable planted sapling as future timber")
assert(woodlot.sapling == "default:sapling" and woodlot.min.x == planted.x and
	woodlot.min.y == planted.y and woodlot.max.y == planted.y+3,
	"planted sapling woodlot should reserve its expected trunk growth column")
planted.x=30
local distant_woodlot
for _=1,5 do
	distant_woodlot=api.find_auto_woodlot({x=0,y=100,z=0},"",
		"default:tree",true)
	if distant_woodlot then break end
end
assert(distant_woodlot and distant_woodlot.min.x==planted.x,
	"incremental woodlot survey should search the full 48-node lumber radius")

planted = {x=1000,y=100,z=1000}
local planting_site
for _=1,8 do
	planting_site=api.find_auto_woodlot({x=0,y=100,z=0},"",
		"default:tree",true)
	if planting_site and planting_site.plant_pos then break end
end
assert(planting_site and planting_site.plant_pos and
	planting_site.sapling=="default:sapling" and
	planting_site.max.y==planting_site.min.y+3,
	"bounded empty-area survey should offer a reachable starter-sapling site")
planted = planting_site.plant_pos
local replanted_woodlot = api.find_auto_woodlot({x=0,y=100,z=0},"",
	"default:tree",true)
assert(replanted_woodlot and not replanted_woodlot.plant_pos and
	replanted_woodlot.min.x==planted.x and replanted_woodlot.min.z==planted.z,
	"incremental search should revisit and register the planted starter sapling")
print("planted sapling woodlot discovery checks passed")
