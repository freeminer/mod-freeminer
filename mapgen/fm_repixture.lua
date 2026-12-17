-- Add Freeminer water and sediment pockets without introducing lava into Repixture.
local low, high = core.get_mapgen_edges()
for _, ore in ipairs({
 {name = "water_source", scarcity = 25 * 25 * 25, count = 12, size = 3, ymin = -10000, ymax = 7, param2 = 128},
 {name = "sand", scarcity = 20 * 20 * 20, count = 100, size = 6},
 {name = "gravel", scarcity = 25 * 25 * 25, count = 100, size = 5},
 {name = "dirt", scarcity = 30 * 30 * 30, count = 125, size = 5},
}) do
 local target = "rp_default:" .. ore.name
 local ymin, ymax = math.max(low.y, ore.ymin or low.y), math.min(high.y, ore.ymax or high.y)
 if core.registered_nodes[target] and ymin <= ymax then
  core.register_ore({ore_type = "scatter", ore = target, wherein = "rp_default:stone",
   ore_param2 = ore.param2, clust_scarcity = ore.scarcity, clust_num_ores = ore.count,
   clust_size = ore.size, y_min = ymin, y_max = ymax})
 end
end
