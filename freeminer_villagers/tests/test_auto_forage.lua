local time=100
local apple={x=2,y=0,z=0}
local village={stockpile_start=false,setup_actor="v",meeting={x=0,y=0,z=0},
	stockpile={x=0,y=0,z=0},resource_areas={},stock_targets={},jobs={}}
local protected=false
local path_batches, single_path_calls={},0
core={registered_nodes={air={walkable=false},stone={walkable=true},
	["default:apple"]={on_dig=function() end}},registered_items={["default:apple"]={}},
	get_us_time=function() return time*1000000 end,
	find_nodes_in_area=function() return {apple} end,
	get_node_or_nil=function(p)
		if p.x==2 and p.y==0 and p.z==0 then return {name="default:apple"} end
		return {name=p.y<0 and "stone" or "air"}
	end,
	is_protected=function() return protected end,
	native_mob_has_ground_path=function()
		single_path_calls=single_path_calls+1
		return true
	end,
	native_mob_has_ground_paths=function(from,targets,_,_,stop_after_first)
		assert(stop_after_first==true)
		local copy_targets={}
		for i,target in ipairs(targets) do copy_targets[i]={x=target.x,y=target.y,z=target.z} end
		path_batches[#path_batches+1]=copy_targets
		return {false,true}
	end}
freeminer_villagers={_meal_values={},_load=function() return village end,
	_save=function() return true end,
	_copy=function(t) local r={};for k,v in pairs(t) do r[k]=v end;return r end,
	get_food_reserve=function() return {reliable=true,meals=0,residents=3} end,
	inside_village=function() return true end,
	is_stable_build_support=function(_,def) return def and def.walkable end,
	find_standing=function(p) return p end,
	set_stock_targets=function(_,t) village.stock_targets=t;return true end,
	set_resource_areas=function(_,a) village.resource_areas=a;return true end}
dofile("mods/freeminer/freeminer_villagers/fm_auto_forage.lua")
protected=true
assert(not freeminer_villagers.plan_auto_forage("v") and #village.resource_areas==0)
protected=false;time=161
assert(freeminer_villagers.plan_auto_forage("v"))
assert(#path_batches==1 and #path_batches[1]>=2 and single_path_calls==0,
	"forage route candidates were not checked in one ordered batch")
assert(path_batches[1][1].x==3 and path_batches[1][2].x==1,
	"forage batching changed cardinal candidate order")
assert(village.resource_areas[1].kind=="wild_food" and village.stock_targets["default:apple"].base==13)
assert(not freeminer_villagers.plan_auto_forage("v"))
village.resource_areas={}; village.stock_targets={}
core.native_mob_has_ground_paths=nil
time=222
assert(freeminer_villagers.plan_auto_forage("v") and single_path_calls>0,
	"missing batch API did not fall back to ordered single-target checks")
time=283
assert(not freeminer_villagers.plan_auto_forage("v"))
assert(#village.resource_areas==1 and village.resource_areas[1].min.x==0)
village.resource_areas={}; village.stock_targets={}
freeminer_villagers.inside_village=function(_,p) return p.x<=0 end
time=344
assert(freeminer_villagers.plan_auto_forage("v"),
	"nearby food just outside the original village boundary was ignored")
assert(village.resource_areas[1].max.x>=4,
	"forage area did not authorize the reachable outside food source")
village.resource_areas={{id="manual",kind="wild_food"}}
time=405
assert(not freeminer_villagers.plan_auto_forage("v") and village.resource_areas[1].id=="manual")
village.resource_areas={}
for i=1,8 do
	village.resource_areas[i]={id="area_"..i,kind="wood",actor="v",
		min={x=i,y=0,z=0},max={x=i,y=0,z=0}}
end
time=466
assert(freeminer_villagers.plan_auto_forage("v"),
	"the former eight-area cap blocked emergency wild-food discovery")
assert(#village.resource_areas==9 and village.resource_areas[9].kind=="wild_food",
	"foraging did not add its bounded area after the village used eight areas")
print("automatic wild-food discovery checks passed")
