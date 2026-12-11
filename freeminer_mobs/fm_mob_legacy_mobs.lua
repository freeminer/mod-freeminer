local mappings = {
	["mobs:rat"] = "freeminer:rat",
	["mobs:cow"] = "freeminer:cow",
	["mobs:bee"] = "freeminer:cave_beetle",
	["mobs:chicken"] = "freeminer:bird",
	["mobs:bunny"] = "freeminer:rabbit",
	["mobs:kitten"] = "freeminer:cat",
	["mobs:spider"] = "freeminer:crack_spider",
	["mobs:oerkki"] = "freeminer:frost_stalker",
	["mobs:dirt_monster"] = "freeminer:stone_guardian",
	["mobs:stone_monster"] = "freeminer:stone_guardian",
	["mobs:tree_monster"] = "freeminer:stone_guardian",
	["mobs:dungeon_master"] = "freeminer:stone_guardian",
	["mobs:mese_monster"] = "freeminer:stone_guardian",
	["mobs:sand_monster"] = "freeminer:sand_scorpion",
	["mobs:lava_flan"] = "freeminer:magma_elemental",
	["mobs:pumba"] = "freeminer:savanna_grazer",
}
for _, color in ipairs({"grey", "black", "red", "yellow", "green", "cyan", "blue",
		"magenta", "white", "orange", "violet", "brown", "pink", "dark_grey",
		"dark_green"}) do
	mappings["mobs:sheep_" .. color] = "freeminer:sheep"
end
return mappings
