local village={id="v",setup_actor="v",stock_targets={
	["default:cobble"]={base=38,per_resident=0}},job_stock_targets={},
	resource_areas={},residents={},projects={},jobs={}}
local stock={"default:cobble 20","stairs:slab_cobble 2"}
local queued_outputs={}

ItemStack=function(value)
	local name,count=(value or ""):match("^(%S+)%s*(%d*)$")
	return {get_name=function() return name or "" end,
		get_count=function() return tonumber(count) or (name and 1 or 0) end,
		is_empty=function() return name==nil end}
end
core={registered_items={},get_all_craft_recipes=function() return {} end}

local api={
	_load=function(id) assert(id=="v");return village end,
	_save=function(record) assert(record==village);return true end,
	get_build_bill=function() return {} end,
	get_stockpile=function() return stock end,
	get_stockpile_slot_locks=function() return {} end,
	find_unreserved_stockpile_slot=function() return nil end,
	get_stock_shortages=function()
		local counts={}
		for _,value in ipairs(stock) do
			local stack=ItemStack(value)
			counts[stack:get_name()]=(counts[stack:get_name()] or 0)+stack:get_count()
		end
		local shortages={}
		for name,target in pairs(village.stock_targets or {}) do
			local desired=target.base or 0
			shortages[#shortages+1]={name=name,unmet=math.max(0,desired-(counts[name] or 0)),
				pending_transfers=0}
		end
		table.sort(shortages,function(a,b) return a.name<b.name end)
		return shortages
	end,
	unmet_stock_count=function(shortage) return shortage.unmet end,
	find_processing_recipe=function(inputs,output)
		if output=="default:cobble" and inputs["stairs:slab_cobble"]==2 then
			return {inputs=inputs,output=output}
		end
		if output=="stairs:slab_cobble" and inputs["default:cobble"]==3 then
			return {inputs=inputs,output=output}
		end
	end,
	queue_processing=function(_,_,recipe)
		queued_outputs[#queued_outputs+1]=recipe.output
		for _,job in ipairs(village.jobs) do
			if job.kind=="process" and job.output==recipe.output then return nil end
		end
		local id=#village.jobs+1
		village.jobs[#village.jobs+1]={id=id,kind="process",output=recipe.output}
		return id
	end,
}
local production_tools={
	recipes_for_output=function(name)
		if name=="default:cobble" then return {{["stairs:slab_cobble"]=2}} end
		if name=="stairs:slab_cobble" then return {{["default:cobble"]=3}} end
	end,
	furnace_outputs={},
}

dofile("mods/freeminer/freeminer_villagers/fm_default_wood_processing.lua")(
	api,function(value) return value end,{}, {},production_tools,{},
	function() return {} end,function(shortage) return shortage.unmet end)

assert(api.plan_material_processing("v"),"available slabs may be converted to needed cobble")
assert(village.job_stock_targets["stairs:slab_cobble"]==nil,
	"cyclic recipe inputs must not become independent village shortages")
for _,output in ipairs(queued_outputs) do
	assert(output~="stairs:slab_cobble",
		"cobble must not be converted back into slabs to satisfy its own recipe cycle")
end
print("cyclic processing dependency checks passed")
