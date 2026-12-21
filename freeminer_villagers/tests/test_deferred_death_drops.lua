local saved, spawned = nil, 0
local save_ok, wielded_name = true, "default:pick_wood"
local drop_area_loaded = true
local object = {
	get_pos=function() return {x=1,y=2,z=3} end,
	get_wielded_item=function() return ItemStack(wielded_name) end,
	set_wielded_item=function(_,value) wielded_name=value:to_string() end,
}
local village = {
	setup_actor="tester",
	jobs={},
	beds={bed={pos={x=1,y=1,z=3},resident="worker"}},
	residents={worker={bed={x=1,y=1,z=3},inventory={"default:stone 2"},
		carried="default:stick 3",bootstrap_recovery_wood="default:wood 4"}},
}
core = {
	get_node_or_nil=function() return {name=drop_area_loaded and "air" or "ignore"} end,
	add_item=function()
		spawned = spawned + 1
		return true
	end,
}
vector = {round=function(pos) return pos end}
freeminer_villagers = {
	_copy=function(value)
		if type(value) ~= "table" then return value end
		local result = {}
		for key, child in pairs(value) do result[key] = freeminer_villagers._copy(child) end
		return result
	end,
	get_active_resident=function() return object end,
	_load=function() return village end,
	_save=function(value) saved = value; return save_ok end,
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
assert(saved == village and not village.residents.worker and
	#village.death_drops == 1 and #village.death_drops[1].items == 4 and
	village.death_drops[1].items[2] == "default:wood 4",
	"death should persist its drops and remove the deceased resident")
assert(village.beds.bed.resident == nil,
	"death should free the resident's assigned bed")
assert(spawned == 0,
	"death callback must not spawn item entities inside the active-object scheduler")
freeminer_villagers.flush_resident_death_drops("village")
assert(spawned == 4 and #village.death_drops == 0,
	"the planner tick should deliver and clear all deferred drops")
assert(wielded_name == "",
	"the wielded tool should clear only after the death journal saves")

village = {setup_actor="tester",jobs={},beds={bed={pos={x=1,y=1,z=3},resident="worker"}},
	residents={worker={bed={x=1,y=1,z=3},inventory={"default:stone 2"},carried=""}}}
save_ok = false
wielded_name = "default:pick_wood"
freeminer_villagers.drop_resident_inventory({
	village_id="village",resident_id="worker",object=object,
})
assert(not village.residents.worker and village.beds.bed.resident==nil and
	#village.death_drops==1 and wielded_name=="",
	"a failed save must retain a retryable drop journal and release the dead worker")
freeminer_villagers.flush_resident_death_drops("village")
assert(#village.death_drops==1 and #village.death_drops[1].items==2 and spawned==4,
	"a failed flush save must keep every death item queued")
save_ok = true
freeminer_villagers.flush_resident_death_drops("village")
assert(spawned==6 and #village.death_drops==0,
	"deferred cleanup should persist and deliver after storage recovers")
village = {jobs={},beds={legacy_bed={pos={x=4,y=1,z=5},resident="legacy"}},
	residents={legacy={bed={x=4,y=1,z=5},death_drops={
		pos={x=4,y=2,z=5},items={"default:stick"},
	}}}}
drop_area_loaded = false
freeminer_villagers.flush_resident_death_drops("village")
assert(spawned==6 and not village.residents.legacy and
	village.beds.legacy_bed.resident==nil and #village.death_drops==1,
	"legacy records should free the resident and bed while retaining unloaded drops")
drop_area_loaded = true
freeminer_villagers.flush_resident_death_drops("village")
assert(spawned==7 and #village.death_drops==0,
	"migrated legacy drops should deliver after their position loads")
print("deferred resident death-drop checks passed")
