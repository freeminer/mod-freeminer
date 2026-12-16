-- Repixture has no native snow, ice or lava. Provide tree substrates without
-- modifying its mapgen or replacing its water and stone definitions.
local function material(name, def)
 if not core.registered_nodes[name] then core.register_node(":" .. name, def) end
end
local snow_texture = "[fill:16x16:#e8f5ff"
local ice_texture = "[fill:16x16:#aad8ef"
local lava_texture = "[fill:16x16:#ff6414"
material("freeminer_trees:snow", {description = "Snow", tiles = {snow_texture},
 groups = {crumbly = 2, snowy = 1, melt = 1}, melt = "rp_default:water_flowing",
 sounds = rp_sounds.node_sound_snow_defaults()})
material("freeminer_trees:ice", {description = "Ice", drawtype = "glasslike", tiles = {ice_texture},
 paramtype = "light", sunlight_propagates = true,
 groups = {cracky = 3, slippery = 2, melt = 3}, melt = "rp_default:water_source",
 sounds = rp_sounds.node_sound_glass_defaults()})
material("freeminer_trees:lava", {description = "Lava", drawtype = "liquid", tiles = {lava_texture},
 special_tiles = {lava_texture, lava_texture}, paramtype = "light", light_source = 13,
 walkable = false, pointable = false, buildable_to = true, damage_per_second = 8,
 liquidtype = "source", liquid_alternative_source = "freeminer_trees:lava",
 liquid_alternative_flowing = "freeminer_trees:lava", liquid_viscosity = 7,
 liquid_renewable = false, groups = {lava = 3, liquid = 3, hot = 1200}})
return {snow = "freeminer_trees:snow", snowblock = "freeminer_trees:snow",
 ice = "freeminer_trees:ice", cave_ice = "freeminer_trees:ice",
 water_source = "rp_default:water_source", water_flowing = "rp_default:water_flowing",
 stone = "rp_default:stone", obsidian = "rp_default:stone", desert_stone = "rp_default:stone",
 sandstone = "rp_default:sandstone", ore_pattern = "^rp_default:stone_with_",
 snow_texture = snow_texture, ice_texture = ice_texture, stone_texture = "default_stone.png",
 crystal_texture = "default_stone.png", lava_texture = lava_texture,
 sounds = {node_sound_ice_defaults = rp_sounds.node_sound_glass_defaults,
  node_sound_snow_defaults = rp_sounds.node_sound_snow_defaults,
  node_sound_stone_defaults = rp_sounds.node_sound_stone_defaults}}
