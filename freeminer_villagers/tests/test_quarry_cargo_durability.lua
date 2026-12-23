local resident={id="r"}
local village={id="v",residents={r=resident},jobs={}}
local saves_ok=false
freeminer_villagers={
	_copy=function(value) return value end,
	_load=function() return village end,
	get=function() return village end,
	_save=function() return saves_ok end,
	resident_inventory_summary=function()
		return {deliverable_count=resident.quarry_cargo and 0 or 1}
	end,
}
core={log=function() end}
dofile("mods/freeminer/freeminer_villagers/fm_quarry_descent.lua")
freeminer_villagers.resident_is_in_quarry=function() return true end
local object={get_pos=function() return {x=0,y=0,z=0} end}
core.native_mob_quarry_cargo_decision=function(_,summary,in_quarry)
	local action=summary.deliverable_count>0 and "set" or "clear"
	return {action=action,return_needed=action=="set"}
end
local api=freeminer_villagers

assert(not api.quarry_cargo_return_needed("v","r",object),
	"failed quarry cargo saves must not report a durable return state")
assert(resident.quarry_cargo==nil,
	"failed set save must not leave a transient quarry cargo marker")

saves_ok=true
assert(api.quarry_cargo_return_needed("v","r",object) and resident.quarry_cargo==true,
	"successful quarry cargo marking must persist")

saves_ok=false
resident.quarry_cargo=true
assert(not api.quarry_cargo_return_needed("v","r",object) and resident.quarry_cargo==true,
	"failed clear save must retain the durable cargo return marker")

saves_ok=true
assert(not api.quarry_cargo_return_needed("v","r",object) and resident.quarry_cargo==nil,
	"successful clear must retire the quarry cargo marker")
print("quarry cargo durability checks passed")
