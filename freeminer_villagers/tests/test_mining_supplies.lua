local path = "mods/freeminer/freeminer_villagers/"
local village = {stockpile_start=true, setup_actor="v", meeting={x=0,y=0,z=0},
	resource_areas={{id="quarry",kind="stone"}}, residents={a={}}, jobs={}}
local stock, equipped, busy, result, processed = {}, false, false, nil, nil
ItemStack = function(value)
	local name, count = value:match("^(%S+)%s*(%d*)")
	return {get_name=function() return name or "" end,
		get_count=function() return tonumber(count) or (name and 1 or 0) end,
		is_empty=function() return not name end,
		get_wear=function() return 0 end,
		get_tool_capabilities=function()
			return {speed=name == "default:pick_wood" and 1 or 10}
		end}
end
local object = {get_wielded_item=function() return {is_empty=function() return not equipped end} end}
core = {get_us_time=function() return 100000000 end,
	registered_items={ ["default:pick_wood"]={type="tool"} },
	registered_nodes={ ["default:stone"]={groups={stone=1}} },
	get_item_group=function(name, group)
		return name == "default:pick_wood" and group == "pickaxe" and 1 or 0
	end,
	get_dig_params=function(_, capabilities)
		return {diggable=true,time=capabilities.speed}
	end}
freeminer_villagers = {
	get=function() return village end,
	_copy=function(value) return value end,
	find_unreserved_stockpile_slot=function() return nil end,
	set_stock_targets=function(_, targets) village.stock_targets=targets; return true end,
	get_stock_shortages=function() return {{name="default:cobble",unmet=5}} end,
	unmet_stock_count=function(s) return s.unmet end,
	get_active_resident=function() return object end,
	worker_dig_tool=function() return {available=false} end,
	can_worker_gather=function() return equipped end,
	is_resident_busy=function() return busy end,
	get_stockpile=function() return stock end,
	get_stockpile_slot_locks=function() return {} end,
	queue_tool_pickup=function(_, resident, _, name) result={resident,name}; return 1 end,
	find_processing_recipe=function(inputs, output, count)
		return {inputs=inputs,output=output,count=count}
	end,
	queue_processing=function(_, _, recipe) processed=recipe; return 2 end,
}
dofile(path .. "fm_miner.lua")
local plan = freeminer_villagers.plan_mining_supplies
stock={"default:pick_wood"}
assert(plan("v") == 1 and result[1] == "a" and result[2] == "default:pick_wood")
equipped=true; assert(plan("v") == nil); equipped=false
village.jobs={{id=1,kind="fetch_tool",tool="default:pick_wood"}}
assert(plan("v") == 1); village.jobs={}
stock={"default:wood 4", "default:stick 2"}
assert(plan("v") == 2 and result[2] == "default:pick_wood" and
	processed.output == "default:pick_wood" and
	processed.inputs["default:wood"] == 3 and processed.inputs["default:stick"] == 2)
stock={"default:junglewood 4"}
assert(plan("v") == 2 and processed.output == "default:stick")
busy=true; assert(plan("v") == nil)
print("mining supply planning checks passed")
