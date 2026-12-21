freeminer_villagers = {}
core = {}
dofile("mods/freeminer/freeminer_villagers/fm_resident_roles.lua")
local api = freeminer_villagers

local village = {
	residents = {first = {role = "farmer"}},
	jobs = {}, alarm = nil,
}
assert(api.select_resident_role(village, 2, {reliable = true, meals = 20}) ==
	"lumberjack", "quota fallback must preserve the existing role order")

local captured
core.native_village_select_role = function(snapshot)
	captured = snapshot
	return {role = "builder"}
end
village.jobs = {
	{role = "builder", priority = 60},
	{role = "builder", effective_priority = 90},
	{role = "builder", priority = 70},
	{role = "farmer", priority = 40},
}
assert(api.select_resident_role(village, 2, {reliable = true, meals = 1}) == "builder")
assert(captured.population == 2 and #captured.roles == 6)
local by_role = {}
for _, role in ipairs(captured.roles) do by_role[role.role] = role end
assert(by_role.builder.demand == 90 and by_role.builder.jobs == 3)
assert(by_role.farmer.demand == 100, "food shortage must add farm demand")

village.alarm = {id = 1}
assert(api.select_resident_role(village, 2, {reliable = true, meals = 20}) == "builder")
assert(captured.threat and captured.roles[3].demand == 100000)

print("resident role selection checks passed")
