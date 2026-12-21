local ItemMethods = {}
ItemMethods.__index = ItemMethods
function ItemMethods:get_name() return self.name end
function ItemMethods:get_count() return self.count end
function ItemMethods:is_empty() return self.count == 0 end
function ItemMethods:set_count(count) self.count = count end
function ItemMethods:take_item(count)
	count = math.min(count or 1, self.count)
	local taken = ItemStack(self.name .. " " .. count)
	self.count = self.count - count
	return taken
end
function ItemMethods:to_string()
	return self.count > 0 and (self.name .. " " .. self.count) or ""
end
function ItemStack(value)
	if type(value) == "table" then return setmetatable({name=value.name, count=value.count}, ItemMethods) end
	local name, count = tostring(value or ""):match("^(%S+)%s*(%d*)$")
	return setmetatable({name = name or "", count = tonumber(count) or (name and 1 or 0)}, ItemMethods)
end

local object
local receipts, feeds = {}, 0
object = {get_guid = function() return "guid" end}
core = {
	registered_native_mobs = {["freeminer_villagers:villager"] = {
		food_hunger = 35, hunger_max = 100,
	}},
	get_native_mob_summary = function() return {
		name = "freeminer_villagers:villager", guid = "guid", hunger = object.hunger,
	} end,
	get_gametime = function() return 20 end,
	sha256 = function() return string.rep("a", 64) end,
	can_feed_native_mob = function(_, meal)
		return meal:get_name() == "farming:bread" and object.hunger < 100
	end,
	feed_native_mob_once = function(_, _, receipt)
		if receipts[receipt] then return true end
		receipts[receipt] = true
		feeds = feeds + 1
		object.hunger = math.min(100, object.hunger + 35)
		return true
	end,
}
object.hunger = 40
local village = {
	id = "v", next_transfer = 1, residents = {r = {
		inventory = {"farming:bread 2"}, carried = "",
	}}, jobs = {}, food = {meals = 0},
}
freeminer_villagers = {
	resident_inventory_size = 8,
	_load = function() return village end,
	_save = function() return true end,
	get_active_resident = function() return object end,
}
local api = freeminer_villagers
dofile("mods/freeminer/freeminer_villagers/fm_survival_meals.lua")

assert(api.consume_survival_carried_meal("v", "r"))
assert(feeds == 1 and object.hunger == 75)
assert(village.residents.r.inventory[1] == "farming:bread 1")
assert(not village.residents.r.survival_meal and village.food.meals == 1)
assert(village.residents.r.next_meal == 1220 and village.next_transfer == 2)

village.jobs = {{resident = "r"}}
village.residents.r.carried = "farming:bread 1"
village.residents.r.inventory = {}
assert(not api.find_survival_carried_meal(village, "r", object),
	"job-owned carried food must not be eaten")
village.jobs = {}
assert(api.find_survival_carried_meal(village, "r", object).source == "carried")

village.residents.r.survival_meal = {
	id = 2, source = "carried", index = 0, phase = "inventory_committed",
	before = "farming:bread 1", after = "", guid = "guid",
	hunger_before = 40, hunger_after = 75, meal_time = 20,
}
village.residents.r.carried = ""
receipts["fm_village_meal:v:r:2"] = true
local hunger_before, feeds_before = object.hunger, feeds
assert(api.recover_survival_meal("v", "r") == "committed")
assert(object.hunger == hunger_before and feeds == feeds_before,
	"replaying a native receipt must not feed twice")
assert(not village.residents.r.survival_meal and village.food.meals == 2)

village.residents.r.survival_meal = {
	id = 3, source = "carried", index = 0, phase = "inventory_committed",
	before = "farming:bread 1", after = "", guid = "guid",
	hunger_before = 40, hunger_after = 75, meal_time = 20,
}
village.residents.r.carried = "default:stone 1"
assert(not api.recover_survival_meal("v", "r") and village.residents.r.survival_meal,
	"changed cargo must remain journaled for recovery")

village.id = string.rep("v", 64)
local long_resident = string.rep("r", 64)
village.residents[long_resident] = {inventory = {"farming:bread 1"}, carried = ""}
object.hunger = 40
assert(api.consume_survival_carried_meal(village.id, long_resident),
	"maximum-length valid identifiers must not block a meal")
for receipt in pairs(receipts) do
	assert(#receipt <= 128, "native meal receipt exceeded its protocol bound")
end
print("survival meal recovery checks passed")
