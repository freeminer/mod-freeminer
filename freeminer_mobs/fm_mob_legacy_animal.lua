local mappings = {
	["mobs_animal:rat"] = "freeminer:rat",
	["mobs_animal:cow"] = "freeminer:cow",
	["mobs_animal:bee"] = "freeminer:cave_beetle",
	["mobs_animal:chicken"] = "freeminer:bird",
	["mobs_animal:penguin"] = "freeminer:bird",
	["mobs_animal:bunny"] = "freeminer:rabbit",
	["mobs_animal:kitten"] = "freeminer:cat",
	["mobs_animal:pumba"] = "freeminer:savanna_grazer",
	["mobs_animal:panda"] = "freeminer:savanna_grazer",
}
for _, color in ipairs({"black", "blue", "brown", "cyan", "dark_green", "dark_grey",
		"green", "grey", "magenta", "orange", "pink", "red", "violet", "white",
		"yellow"}) do
	mappings["mobs_animal:sheep_" .. color] = "freeminer:sheep"
end
return mappings
