freeminer_villagers = {
	find_processing_recipe = function(inputs, output, count)
		if output == "default:furnace" and inputs["default:cobble"] == 8 and
				count == 1 then
			return {output=output,inputs=inputs}
		end
		if output == "default:wood" and count == 1 and
				(inputs == "default:tree" or type(inputs)=="table" and
				(inputs["default:tree"] == 1 or inputs["stairs:slab_wood"] == 2)) then
			return {output=output,inputs=inputs}
		end
	end,
}
core = {
	registered_items = {
		["default:furnace"]={type="node"},
		["default:cobble"]={type="node"},
		["default:wood"]={type="node"},
		["default:tree"]={type="node"},
		["stairs:slab_wood"]={type="node"},
	},
	get_all_craft_recipes = function(name)
		if name == "default:furnace" then
			return {{method="normal",items={
				"default:cobble","default:cobble","default:cobble",
				"default:cobble","","default:cobble",
				"default:cobble","default:cobble","default:cobble",
			}}}
		end
		assert(name == "default:wood")
		-- The recycling recipe is deliberately first; sustainable lumber must
		-- remain the selected source for a wood shortage.
		return {{method="normal",items={"stairs:slab_wood","stairs:slab_wood"}},
			{method="normal",items={"default:tree"}}}
	end,
	get_item_group = function() return 0 end,
}

local tools = dofile("mods/freeminer/freeminer_villagers/fm_default_tools.lua")(
	freeminer_villagers, {}, { ["default:wood"]="default:tree" },
	function(value) return value end)
local options = assert(tools.recipes_for_output("default:furnace", {}),
	"node outputs with a game-defined normal recipe should enter production planning")
assert(#options == 1 and options[1]["default:cobble"] == 8)
local wood_options=assert(tools.recipes_for_output("default:wood",{}))
assert(#wood_options==1 and wood_options[1]["default:tree"]==1,
	"wood production must prefer logs over a recycled plank/slab cycle")
return true
