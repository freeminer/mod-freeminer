local function copy(value)
	if type(value) ~= "table" then return value end
	local result = {}
	for key, child in pairs(value) do result[key] = copy(child) end
	return result
end
local bed = {x=2,y=3,z=4}
local village = {id="v",setup_actor="village",residents={survivor={bed=copy(bed)}},
	beds={home={pos=copy(bed),usable=true,resident="survivor"}},projects={}}
local node, protected, saves = {name="air"}, false, 0
core = {
	get_node_or_nil=function() return node end,
	is_protected=function() return protected end,
}
freeminer_villagers = {
	_meal_values={},
	_load=function() return copy(village) end,
	_save=function(record) village=copy(record); saves=saves+1; return true end,
	is_safe_node_position=function() return true end,
	near=function(a,b,r)
		return (a.x-b.x)^2+(a.y-b.y)^2+(a.z-b.z)^2 <= r*r
	end,
	get_template_cells=function(id)
		if id == "unknown" then return nil end
		return {{bed=true,pos={x=1,y=1,z=1}}}
	end,
	guest_bed_is_reserved=function() return false end,
}
dofile("mods/freeminer/freeminer_villagers/fm_growth.lua")
local api=freeminer_villagers
village.projects.house={template="house",origin={x=1,y=2,z=3}}
assert(api.assign_homeless_beds("v") == 0 and village.residents.survivor.bed and saves == 0,
	"destroyed bed with a repair project must retain its assignment")
village.projects.house.template="unknown"
assert(api.assign_homeless_beds("v") == 0 and village.residents.survivor.bed and saves == 0,
	"unknown project must not discard a potentially recoverable bed")
village.projects={}
node=nil
assert(api.assign_homeless_beds("v") == 0 and village.residents.survivor.bed and saves == 0,
	"unloaded bed must retain its assignment")
node={name="air"}
protected=true
assert(api.assign_homeless_beds("v") == 0 and village.residents.survivor.bed and saves == 0,
	"protected bed site must retain its assignment")
protected=false
assert(api.assign_homeless_beds("v") == 0 and not village.residents.survivor.bed and
	not village.beds.home.usable and not village.beds.home.resident and saves == 1,
	"destroyed orphan bed must make its survivor eligible for housing")
print("orphaned bed recovery checks passed")
