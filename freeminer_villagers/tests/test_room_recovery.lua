freeminer_villagers = {}
core = {}
dofile("mods/freeminer/freeminer_villagers/fm_room_extension.lua")
local api = freeminer_villagers
api._room_extension_plank_templates.house_flexible = "room_flexible"
local resolved = api.room_extension_material_template({
	template = "house_flexible_0123456789abcdef01234567",
	base_template = "house_flexible",
})
assert(resolved == "room_flexible", "hashed frozen IDs must use their durable base template")
api._room_extension_plank_templates.legacy_flexible = "legacy_room"
assert(api.room_extension_material_template({template="legacy_flexible_1"})=="legacy_room",
	"legacy numeric IDs must remain compatible")
api.house_layout_alternatives = function(source)
	assert(source=="stair_flexible")
	return {"stair_flexible","compact_flexible"}
end
api.register_room_extension_family("stair_flexible","family_room_flexible")
for _,alias in ipairs({"stair_flexible","stair","compact_flexible","compact"}) do
	assert(api._room_extension_plank_templates[alias]=="family_room_flexible",
		"every family member and raw alias must resolve the room extension")
end
local compact = api.room_extension_material_template({
	template="compact_flexible_0123456789abcdef01234567",
	base_template="compact_flexible",
})
assert(compact=="family_room_flexible",
	"a frozen compact house must use its family's resolved extension")
assert(api.room_extension_material_template({template="unknown"})==nil)
print("room material-family recovery passed")
