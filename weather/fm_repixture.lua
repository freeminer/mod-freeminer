-- Repixture controls the sky and rain; use its storm state for snow deposition.
local native = rawget(_G, "weather")
if not native or not native.get_weather or not native.is_node_rainable then return end
core.register_abm({
 label = "Freeminer Repixture snow accumulation",
 nodenames = {"rp_default:dirt_with_grass", "rp_default:dirt", "rp_default:stone"},
 neighbors = {"air"}, interval = 30, chance = 100, catch_up = false,
 action = function(pos)
  if native.get_weather() ~= "storm" or not core.get_heat
   or not core.registered_nodes["freeminer_trees:snow"] then return end
  local above = {x = pos.x, y = pos.y + 1, z = pos.z}
  if core.get_heat(above) > -2 or not native.is_node_rainable(above) then return end
  if core.is_protected(above, "") or core.get_node(above).name ~= "air" then return end
  core.set_node(above, {name = "freeminer_trees:snow"})
 end,
})
