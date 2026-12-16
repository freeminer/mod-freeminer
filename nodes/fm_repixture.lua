-- Repixture node properties; retain its callbacks, textures and liquid formats.
local function update(name, extra, fields)
 local def = core.registered_nodes[name]
 if not def then return end
 local groups = table.copy(def.groups or {})
 for key, value in pairs(extra or {}) do groups[key] = value end
 local changes = {groups = groups}
 for key, value in pairs(fields or {}) do changes[key] = value end
 core.override_item(name, changes)
end
local disabled = tonumber(core.settings:get("flowing_sand_disable") or 0) or 0
for name, weight in pairs({sand = 2000, gravel = 2000}) do
 local fields = {drowning = 1}
 if disabled ~= 1 then fields.leveled = 1; fields.liquidtype = "source"; fields.paramtype2 = "leveled" end
 update("rp_default:" .. name, {weight = weight, liquid_drop = disabled >= 1 and 0 or 1}, fields)
end
update("rp_default:dirt", {weight = 2000, fall_damage_add_percent = -20})
for _, name in ipairs({"water", "river_water", "swamp_water"}) do
 for _, kind in ipairs({"source", "flowing"}) do
  update("rp_default:" .. name .. "_" .. kind, {weight = 1000, liquid_drop = 1, pressure = 64})
 end
end
update("rp_fire:bonfire_burning", {hot = 200, wield_light = 13})
update("rp_default:apple", {fruit = 1})
