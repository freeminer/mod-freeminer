local village={id="v",setup_actor="v",stock_targets={},job_stock_targets={},
	resource_areas={},residents={},projects={},
	jobs={{id=1,kind="build",actor="v",item="default:furnace",project="p"}}}
local stock={"default:cobble 8"}
local processing,dependency
ItemStack=function(value)
	local name,count=(value or ""):match("^(%S+)%s*(%d*)$")
	return {get_name=function() return name or "" end,
		get_count=function() return tonumber(count) or (name and 1 or 0) end,
		is_empty=function() return name==nil end}
end
core={registered_items={
	["default:furnace"]={type="node"},["default:cobble"]={type="node"}},
	get_all_craft_recipes=function() return {} end,
}
local furnace_recipe={inputs={ ["default:cobble"]=8 },output="default:furnace"}
local stair_recipe={inputs={ ["default:cobble"]=6 },output="stairs:stair_cobble"}
freeminer_villagers={
	_load=function(id) assert(id=="v");return village end,
	_save=function(record) assert(record==village);return true end,
	get_build_bill=function() return {{actor="v",project="p",["default:furnace"]=1}} end,
	get_stockpile=function() return stock end,
	get_stockpile_slot_locks=function() return {} end,
	find_unreserved_stockpile_slot=function() return nil end,
	get_stock_shortages=function()
		return {{name="stairs:stair_cobble",unmet=1,pending_transfers=0},
			{name="default:furnace",unmet=1,pending_transfers=0}}
	end,
	unmet_stock_count=function(shortage) return shortage.unmet end,
	find_processing_recipe=function(inputs,output)
		if output=="default:furnace" and inputs["default:cobble"]==8 then
			return furnace_recipe
		end
		if output=="stairs:stair_cobble" and inputs["default:cobble"]==6 then
			return stair_recipe
		end
	end,
	queue_processing=function(id,actor,recipe)
		assert(recipe==furnace_recipe,
			"partial furnace ingredients must not be spent on optional stairs")
		assert(id=="v" and actor=="v" and recipe==furnace_recipe)
		processing=77
		village.jobs[#village.jobs+1]={id=processing,kind="process",actor="v",
			output="default:furnace"}
		return processing
	end,
	link_existing_job_prerequisite=function(id,build_id,producer_id)
		assert(id=="v");dependency={build_id,producer_id};return true
	end,
}
local production_tools={
	recipes_for_output=function(name)
		if name=="default:furnace" then return {{["default:cobble"]=8}} end
		if name=="stairs:stair_cobble" then return {{["default:cobble"]=6}} end
		return nil
	end,
	furnace_outputs={},
}
dofile("mods/freeminer/freeminer_villagers/fm_default_wood_processing.lua")(
	freeminer_villagers,function(value) return value end,{}, {},production_tools,
	{},function() return {} end,function(shortage) return shortage.unmet end)
stock={"default:cobble 7"}
assert(freeminer_villagers.processing_conflicts_with_build({kind="process",
	inputs={["default:cobble"]=3},output="stairs:slab_cobble"},"v"),
	"an unstarted optional recipe should yield ingredients to the active build bill")
assert(freeminer_villagers.plan_material_processing("v")==nil and not processing,
	"partial furnace materials should stay reserved for the active build dependency")
stock={"default:cobble 8"}
assert(not freeminer_villagers.processing_conflicts_with_build({kind="process",
	inputs={["default:cobble"]=3},output="stairs:slab_cobble"},"v"),
	"completed build ingredients should release optional recipe inputs")
assert(freeminer_villagers.plan_material_processing("v")==processing,
	"eight mined cobble should queue the registered furnace crafting recipe")
assert(dependency and dependency[1]==1 and dependency[2]==77,
	"the furnace construction job should depend on its crafting job")
assert(village.job_stock_targets["default:cobble"]==8,
	"the active furnace project should publish its cobble shortage")
village.residents.builder = {}
freeminer_villagers.get_active_resident = function() return nil end
village.jobs[1].depends_on = {77}
freeminer_villagers.build_material_available = function(job, id, resident)
	return id == "v" and job.id == 1 and resident == "builder"
end
local removed
freeminer_villagers.unlink_existing_job_prerequisite = function(id, parent, child)
	removed = {id, parent, child}
	return true
end
dependency = nil
freeminer_villagers.get_stock_shortages = function() return {} end
freeminer_villagers.plan_material_processing("v")
assert(removed and removed[2] == 1 and removed[3] == 77 and not dependency,
	"carried build materials must release a stale production dependency")
print("construction material processing dependency checks passed")
