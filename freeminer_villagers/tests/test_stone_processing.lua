local stock = {"default:cobble 4", "default:stone 1"}
local requested
ItemStack = function(value)
	local name, count = value:match("^(%S+)%s*(%d*)")
	return {get_name=function() return name or "" end,
		get_count=function() return tonumber(count) or (name and 1 or 0) end,
		is_empty=function() return not name end}
end
core = {get_modpath=function(name)
	return name=="freeminer_villagers" and "mods/freeminer/freeminer_villagers" or "default"
end, registered_items={}}
freeminer_villagers = {
	register_job_handler=function() end,
	_load=function() return {setup_actor="v"} end,
	get_stock_shortages=function() return {} end,
	get_build_bill=function() return {{actor="v",["default:stone"]=2}} end,
	get_stockpile=function() return stock end,
	find_unreserved_stockpile_slot=function(_,_,name)
		for index,value in ipairs(stock) do
			if ItemStack(value):get_name()==name then return index,value end
		end
	end,
	get_stockpile_slot_locks=function() return {} end,
	queue_default_cooking_recipe=function(_, input, output)
		requested={input,output}; return 7
	end,
}
dofile("mods/freeminer/freeminer_villagers/fm_default_production.lua")
assert(freeminer_villagers.plan_material_processing("v") == 7)
assert(requested[1] == "default:cobble" and requested[2] == "default:stone")
requested=nil; stock={"default:cobble 4", "default:stone 2"}
assert(freeminer_villagers.plan_material_processing("v") == nil and not requested)
print("stone processing checks passed")
