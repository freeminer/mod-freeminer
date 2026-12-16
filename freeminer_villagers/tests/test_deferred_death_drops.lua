local saved, spawned = nil, 0
local object = {
	get_pos=function() return {x=1,y=2,z=3} end,
	get_wielded_item=function() return ItemStack("default:pick_wood") end,
	set_wielded_item=function() end,
}
local village = {
	setup_actor="tester",
	jobs={},
	residents={worker={inventory={"default:stone 2"},carried="default:stick 3"}},
}
core = {
	get_node_or_nil=function() return {name="air"} end,
	add_item=function()
		spawned = spawned + 1
		return true
	end,
}
vector = {round=function(pos) return pos end}
freeminer_villagers = {
	_copy=function(value) return value end,
	get_active_resident=function() return object end,
	_load=function() return village end,
	_save=function(value) saved = value; return true end,
}
ItemStack = function(value)
	local name = value or ""
	return {
		is_empty=function() return name == "" end,
		to_string=function() return name end,
	}
end

dofile("mods/freeminer/freeminer_villagers/fm_resident_inventory.lua")
freeminer_villagers.drop_resident_inventory({
	village_id="village", resident_id="worker", object=object,
})
assert(saved == village and village.residents.worker.death_drops,
	"death inventory should be persisted for deferred delivery")
assert(spawned == 0,
	"death callback must not spawn item entities inside the active-object scheduler")
freeminer_villagers.flush_resident_death_drops("village")
assert(spawned == 3 and not village.residents.worker.death_drops,
	"the planner tick should deliver and clear all deferred drops")
print("deferred resident death-drop checks passed")
