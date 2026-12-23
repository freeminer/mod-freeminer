local resident = {inventory={"default:axe_wood", "", "default:dirt 3", "farming:hoe_wood"}, carried=""}
local village = {residents={farmer=resident}}
freeminer_villagers = {
	_copy=function(value)
		if type(value) ~= "table" then return value end
		local copy = {}
		for key, entry in pairs(value) do copy[key] = freeminer_villagers._copy(entry) end
		return copy
	end,
	_load=function() return village end,
	_save=function() return true end,
	has_job_lease=function() return true end,
	is_resident_busy=function() return false end,
	_get=function() return village end,
}
core = {registered_items={
	["default:axe_wood"]={type="tool"},
	["default:dirt"]={type="node"},
	["default:stone"]={type="node"},
	["farming:hoe_wood"]={type="tool"},
}}
ItemStack = function(value)
	local name, count = (value or ""):match("^(%S+)%s*(%d*)$")
	count = tonumber(count) or (name and 1 or 0)
	return {
		get_name=function() return name or "" end,
		get_count=function() return count end,
		is_empty=function() return not name or count == 0 end,
		to_string=function() return count > 1 and name .. " " .. count or (name or "") end,
		add_item=function(_,other) return other end,
		take_item=function(_,requested)
			local taken=math.min(count,requested or 1)
			count=count-taken
			local item=name
			return {to_string=function()
				return taken>1 and item .. " " .. taken or item
			end}
		end,
	}
end
dofile("mods/freeminer/freeminer_villagers/fm_resident_inventory.lua")
assert(freeminer_villagers.resident_inventory_deliverable_count(resident) == 1)
assert(freeminer_villagers.resident_inventory_has_free_slot(resident))
assert(freeminer_villagers.stage_inventory_delivery("v", "farmer", {job_id=1,token="t"}))
assert(resident.carried == "default:dirt 3")
assert(resident.inventory[1] == "default:axe_wood" and resident.inventory[4] == "farming:hoe_wood")
assert(freeminer_villagers.resident_inventory_deliverable_count(resident) == 0)
assert(freeminer_villagers.resident_inventory_has_free_slot(resident))
resident.carried = ""
local _, staged = freeminer_villagers.stage_inventory_delivery("v", "farmer", {job_id=1,token="t"})
assert(staged == false)
resident.inventory = {"default:dirt 3", "farming:hoe_wood"}
freeminer_villagers._save = function() return false end
assert(not freeminer_villagers.stage_inventory_delivery("v", "farmer", {job_id=1,token="t"}))
assert(resident.carried == "" and resident.inventory[1] == "default:dirt 3" and
	resident.inventory[2] == "farming:hoe_wood", "failed save must restore the staged stack")
freeminer_villagers._save = function() return true end
core.get_gametime = function() return 100 end
village.projects = {p={next_step=1}}
freeminer_villagers._project_template = function()
	return {steps={{item="default:stone"}}}
end
resident.build_batch = {project="p",until_time=120}
resident.inventory = {"default:stone 3", "default:dirt 3"}
assert(freeminer_villagers.resident_inventory_pending_delivery_count(village, resident) == 1)
local ok, mixed_staged = freeminer_villagers.stage_inventory_delivery("v", "farmer", {job_id=1,token="t"})
assert(ok and mixed_staged and resident.carried == "default:dirt 3" and
	resident.inventory[1] == "default:stone 3", "mixed delivery should retain build materials")
resident.carried = ""
assert(freeminer_villagers.resident_inventory_pending_delivery_count(village, resident) == 0,
	"retained materials must not schedule repeated empty deliveries")
local retained_ok, retained_staged = freeminer_villagers.stage_inventory_delivery("v", "farmer", {job_id=1,token="t"})
assert(retained_ok and not retained_staged, "delivery should finish with only build materials left")
village.projects.p.complete = true
assert(freeminer_villagers.stage_inventory_delivery("v", "farmer", {job_id=1,token="t"}) and
	resident.carried == "default:stone 3", "completed projects must release retained materials")
resident.carried = ""
resident.inventory = {"default:stone 3"}
village.projects.p.complete = nil
core.get_gametime = function() return 121 end
assert(freeminer_villagers.resident_inventory_pending_delivery_count(village, resident) == 1)
assert(freeminer_villagers.stage_inventory_delivery("v", "farmer", {job_id=1,token="t"}) and
	resident.carried == "default:stone 3", "expired build materials must return to shared storage")
resident.carried = ""
resident.build_batch = nil
resident.inventory = {
	"default:axe_wood", "default:axe_wood", "default:axe_wood", "default:axe_wood",
	"default:axe_wood", "default:axe_wood", "default:axe_wood", "default:axe_wood",
}
assert(not freeminer_villagers.resident_inventory_has_free_slot(resident))
resident.inventory[8] = ""
assert(freeminer_villagers.resident_inventory_has_free_slot(resident))
freeminer_villagers.quarry_descent_area_id = "quarry"
resident.inventory = {"default:axe_wood", ""}
resident.carried = "default:cobble"
village.jobs = {{id=2,kind="gather",area_id="quarry",harvest_phase="harvested",
	resident="farmer"}}
assert(freeminer_villagers.stow_harvest("v","farmer",{job_id=2,token="t"}))
assert(resident.quarry_cargo and resident.inventory[3]=="default:cobble",
	"mined quarry cargo should remain marked until it is delivered")
resident.inventory={"default:axe_wood",""}
resident.carried="default:cobble 2"
resident.quarry_cargo=nil
village.jobs[1].cargo_collected=nil
freeminer_villagers._save=function() return false end
assert(not freeminer_villagers.stow_harvest("v","farmer",{job_id=2,token="t"}),
	"a failed stow save must not report success")
assert(resident.carried=="default:cobble 2" and resident.inventory[1]=="default:axe_wood" and
	resident.inventory[2]=="" and not resident.quarry_cargo and
	not village.jobs[1].cargo_collected,
	"failed stow saves must restore carry, inventory and job state")
freeminer_villagers._save=function() return true end
resident.inventory={"default:axe_wood",""}
resident.carried="default:cobble"
freeminer_villagers.is_resident_busy=function() return true end
assert(not freeminer_villagers.stow_idle_resident_carry("v","farmer") and
	resident.carried=="default:cobble","do not stow cargo while a resident still owns a job")
freeminer_villagers.is_resident_busy=function() return false end
assert(freeminer_villagers.stow_idle_resident_carry("v","farmer") and
	resident.carried=="" and resident.inventory[2]=="default:cobble",
	"an idle resident should stow cargo when the stockpile cannot be reached")
resident.carried="default:cobble 3"
resident.inventory={"default:axe_wood",""}
assert(freeminer_villagers.stow_idle_resident_carry("v","farmer") and
	resident.carried=="" and resident.inventory[2]=="default:cobble 3",
	"stowing cargo must preserve the complete stack count")
print("resident inventory delivery checks passed")
