local path = "mods/freeminer/freeminer_villagers/"
local village = {stockpile_start=true, setup_actor="v", meeting={x=0,y=0,z=0},
	resource_areas={{id="quarry",kind="stone"}}, residents={a={}}, jobs={}}
local stock, equipped, busy, result = {}, false, false, nil
ItemStack = function(value)
	local name, count = value:match("^(%S+)%s*(%d*)")
	return {get_name=function() return name or "" end,
		get_count=function() return tonumber(count) or (name and 1 or 0) end,
		is_empty=function() return not name end}
end
local object = {get_wielded_item=function() return {is_empty=function() return not equipped end} end}
core = {get_us_time=function() return 100000000 end}
freeminer_villagers = {
	get=function() return village end,
	get_stock_shortages=function() return {{name="default:cobble",unmet=5}} end,
	unmet_stock_count=function(s) return s.unmet end,
	get_active_resident=function() return object end,
	can_worker_gather=function() return equipped end,
	is_resident_busy=function() return busy end,
	get_stockpile=function() return stock end,
	get_stockpile_slot_locks=function() return {} end,
	queue_tool_pickup=function(_, resident, _, name) result={resident,name}; return 1 end,
	find_processing_recipe=function(inputs, output, count)
		return {inputs=inputs,output=output,count=count}
	end,
	queue_processing=function(_, _, recipe) result=recipe; return 2 end,
}
dofile(path .. "fm_miner.lua")
local plan = freeminer_villagers.plan_mining_supplies
stock={"default:pick_wood"}
assert(plan("v") == 1 and result[1] == "a" and result[2] == "default:pick_wood")
equipped=true; assert(plan("v") == nil); equipped=false
village.jobs={{kind="fetch_tool",tool="default:pick_wood"}}
assert(plan("v") == nil); village.jobs={}
stock={"default:wood 4", "default:stick 2"}
assert(plan("v") == 2 and result.output == "default:pick_wood" and
	result.inputs["default:wood"] == 3 and result.inputs["default:stick"] == 2)
stock={"default:junglewood 4"}
assert(plan("v") == 2 and result.output == "default:stick")
busy=true; assert(plan("v") == nil)
print("mining supply planning checks passed")
