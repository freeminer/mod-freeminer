local transfer = {kind="meal", phase="mob_committed", index=1, before="bread 18",
	after="bread 17", guid="resident", hunger_before=56.176799774169922,
	hunger_after=91.176799774169922, meal_time=100}
local village = {residents={a={transfer=transfer}}, food={meals=0}}
local hunger, slot = 80, "bread 17"
local object = {}
core = {get_gametime=function() return 200 end,
	get_native_mob_info=function() return {guid="resident",hunger=hunger} end}
freeminer_villagers = {_load=function() return village end, _save=function() return true end,
	get_stockpile=function() return {slot} end, get_active_resident=function() return object end}
dofile("mods/freeminer/freeminer_villagers/fm_growth.lua")
local recover = freeminer_villagers.reconcile_household_meal
assert(recover("v","a", "") == "committed")
assert(not village.residents.a.transfer and village.food.meals == 1 and
	village.residents.a.next_meal == 1300)
transfer.phase="prepared"; transfer.meal_counted=nil
village.residents.a.transfer=transfer; hunger=91.176803588867
assert(recover("v","a", "") == "committed")
transfer.phase="mob_committed"; transfer.meal_counted=nil
village.residents.a.transfer=transfer; slot="bread 16"
assert(recover("v","a", "") == nil and village.residents.a.transfer == transfer)
print("meal recovery checks passed")
