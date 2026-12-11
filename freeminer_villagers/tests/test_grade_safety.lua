-- Run from the repository root with lua.
local world = {}
local protected_below = false
local function key(pos) return pos.x..":"..pos.y..":"..pos.z end
local function set(pos, name) world[key(pos)] = {name=name,param2=0} end
local function pos(x, y, z) return {x=x,y=y,z=z} end

core = {
	get_node_or_nil=function(p) return world[key(p)] end,
	registered_nodes={
		air={walkable=false}, ["default:dirt"]={walkable=true},
		["default:cobble"]={walkable=true},
		["default:water_source"]={walkable=false,liquidtype="source"},
		["test:grouped_water"]={walkable=false},
		["default:lava_source"]={walkable=false},
	},
	get_item_group=function(name, group)
		if group=="water" and name=="test:grouped_water" then return 1 end
		if group=="lava" and name=="default:lava_source" then return 1 end
		return 0
	end,
	is_protected=function(_, actor)
		return actor=="alice" and protected_below
	end,
}
freeminer_villagers = {
	is_safe_node_position=function(p)
		return p and p.x~=nil and p.y~=nil and p.z~=nil and p.y < 100
	end,
	_position=function(p)
		if type(p)~="table" then return nil end
		for _,axis in ipairs({"x","y","z"}) do
			if type(p[axis])~="number" or p[axis]%1~=0 then return nil end
		end
		return p
	end,
}
dofile("mods/freeminer/freeminer_villagers/fm_grade_safety.lua")
local inspect=freeminer_villagers.inspect_grade_change
local cut=pos(10,1,10)
for dx=-2,2 do for dz=-2,2 do
	set(pos(10+dx,0,10+dz),"default:dirt")
	for y=1,2 do set(pos(10+dx,y,10+dz),"air") end
end end
set(pos(10,1,10),"default:dirt")
assert(inspect(cut,"alice","keep"))
assert(inspect(cut,"alice","cut"))
set(pos(10,0,10),"air")
assert(not inspect(cut,"alice","cut"))
set(pos(10,0,10),"default:cobble")
assert(inspect(cut,"alice","cut"))
set(pos(11,1,10),"default:water_source")
assert(not inspect(cut,"alice","cut"))
set(pos(11,1,10),"air")
set(pos(11,1,11),"test:grouped_water")
assert(not inspect(cut,"alice","cut"),"diagonal liquid groups must block grade work")
set(pos(11,1,11),"air")
set(pos(9,1,9),"default:lava_source")
assert(not inspect(cut,"alice","cut"))
set(pos(9,1,9),"air")
protected_below=true
assert(not inspect(cut,"alice","cut"))
protected_below=false
assert(not inspect(pos(10,100,10),"alice","cut"))
set(pos(10,2,10),"ignore")
assert(not inspect(pos(10,2,10),"alice","fill"))
set(pos(10,2,10),"air")
local fill=pos(10,2,10)
assert(inspect(fill,"alice","fill"))
set(pos(10,1,10),"default:lava_source")
assert(not inspect(fill,"alice","fill"))
set(pos(10,1,10),"default:dirt")
assert(not inspect(cut,1,"cut"))
assert(not inspect({x=1.5,y=1,z=1},"alice","cut"))
assert(not inspect(fill,"alice",false))
print("grade support, drainage and protection checks passed")
