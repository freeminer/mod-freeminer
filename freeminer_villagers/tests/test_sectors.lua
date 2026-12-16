-- Focused sector admission tests. The durable road and house execution are
-- exercised with real worker fixtures in test_village_work.lua.
local function copy(value)
	if type(value) ~= "table" then return value end
	local result = {}
	for key, entry in pairs(value) do result[key] = copy(entry) end
	return result
end
local function pos(x,y,z) return {x=x,y=y,z=z} end
local function stack(name,count)
	return {get_name=function() return name end,get_count=function() return count end}
end
local function equal(a,b)
	for _,axis in ipairs({"x","y","z"}) do if a[axis] ~= b[axis] then return false end end
	return true
end

local records,stocks = {},{}
local settings,opts = {},{}
local api = {
	_copy=copy,_valid_id=function(id) return type(id)=="string" and id:match("^[%w_%-]+$")~=nil end,
	_position=function(p)
		if type(p)~="table" then return nil end
		for _,axis in ipairs({"x","y","z"}) do
			if type(p[axis])~="number" or p[axis]%1~=0 or math.abs(p[axis])>32766 then return nil end
		end
		return copy(p)
	end,
	_load=function(id)
		local result=copy(records.villages[id])
		if result then result.id=id end
		return result
	end,
	_save=function(village) records.villages[village.id]=copy(village); return true end,
	is_safe_node_position=function(p) return freeminer_villagers._position(p)~=nil end,
	_house_plank_templates={["default:wood"]="starter_house"},
	get_template_materials=function(id)
		return id=="starter_house" and {["default:wood"]=4,["default:cobble"]=8,["beds:bed_bottom"]=1} or nil
	end,
	get_village_destinations=function(village)
		return {{id="stockpile",waypoint=copy(village.meeting)}}
	end,
	find_standing=function(point) return copy(point) end,
	inside_village=function() return true end,
	find_service_road_link=function(village,entrance,actor)
		if opts.no_link then return nil,"path interrupted" end
		return {source_road=copy(village.meeting),cells={copy(entrance)},area={}}
	end,
	get_stockpile=function(id,actor)
		local result={}
		for _,value in ipairs(stocks[id].items or {}) do result[#result+1]=value end
		return result
	end,
	get_stockpile_slot_locks=function(id,actor) return copy(stocks[id].locks or {}) end,
	is_stable_build_support=function(node,def) return node and def and def.walkable end,
	get_food_reserve=function() return {meals=12,reliable=settings.reliable~=false} end,
	is_resident_busy=function() return settings.busy==true end,
	get_active_resident=function() return settings.online~=false and {} or nil end,
	inspect_grade_change=function() return true end,
}
freeminer_villagers=api
core={
	get_gametime=function() return 100 end,
	get_mod_storage=function() return settings.storage end,
	registered_nodes={
		["default:dirt"]={walkable=true},air={walkable=false},
	},
	get_node_or_nil=function(point)
		if opts.unloaded or point.y>6 or point.y < -4 then return nil end
		settings.probes=(settings.probes or 0)+1
		return {name=point.y==0 and "default:dirt" or "air"}
	end,
	is_protected=function(point,actor)
		return settings.protected_point and equal(point,settings.protected_point) or false
	end,
	native_mob_has_ground_path=function() return opts.no_path~=true end,
}
function ItemStack(value)
	if type(value)=="table" then return value end
	local name,count=value:match("^([^ ]+)%s*(%d*)$")
	return stack(name or "",tonumber(count) or 0)
end
local fields = {}
local function reset()
	records.villages={}
	records.villages.one={meeting=pos(1000,1,0),stockpile=pos(1000,1,0),setup_actor="owner",
		residents={builder={role="builder"}},building_wood="default:wood",population_cap=2,
		food={healthy_checks=3},food_checked_at=100,sectors={}}
	records.villages.two={meeting=pos(1200,1,0),stockpile=pos(1200,1,0),setup_actor="other",
		boundary={min=pos(1070,-2,-8),max=pos(1090,6,8)},residents={},sectors={}}
	stocks.one={items={"farming:bread 16","farming:seed_wheat 2","default:wood 4",
		"default:cobble 8","beds:bed_bottom 1","default:gravel 2"},locks={}}
	for key in pairs(fields) do fields[key]=nil end
	for id in pairs(records.villages) do fields["village:"..id]=id end
	settings.storage={to_table=function() return {fields=fields} end}
	local storage=settings.storage
	settings,opts={storage=storage},{}
end
local anchor=pos(1060,1,0)
local function reject(message,id,point,actor)
	local result,reason=api.authorize_sector("one",id or "candidate",point or anchor,actor or "owner")
	assert(not result and reason==message,tostring(reason))
	return reason
end

dofile("mods/freeminer/freeminer_villagers/fm_sectors.lua")

reset()
reject("invalid sector request","owner_check",anchor,"other")
reject("invalid sector request","bad/id",anchor,"owner")
reject("sector is beyond the village expansion range","too_far",pos(1300,1,0))
assert(not records.villages.one.sectors.owner_check)
reset()
records.villages.one.food.healthy_checks=2
reject("sector food reserve is not healthy")
reset()
settings.reliable=false
reject("sector food reserve is not healthy")
reset()
stocks.one.items[2]="farming:seed_wheat 1"
reject("seed reserve is too low")
reset()
stocks.one.locks[5]=true
reject("next house materials are missing")
reset()
settings.busy=true
reject("no available worker or population capacity")
reset()
records.villages.one.residents.second={role="builder"}
reject("seed reserve is too low")
reset()
opts.unloaded=true
reject("sector terrain is not a loaded safe candidate")
reset()
settings.protected_point=pos(1060,0,0)
reject("sector terrain is not a loaded safe candidate")
reset()
opts.no_path=true
reject("sector has no route from the public village road")
reset()
opts.no_link=true
reject("sector access cannot be serviced: path interrupted")
for id in pairs(records.villages.one.sectors or {}) do error("rejected sector was recorded: "..id) end

reset()
local admitted,sector=assert(api.authorize_sector("one","outer",anchor,"owner"))
assert(admitted and sector.source_road.x==1000 and #sector.path.cells==1)
assert(records.villages.one.sectors.outer.anchor.x==1060)
reject("sector already exists","outer")
local offsets=api.sector_house_offsets(records.villages.one)
assert(#offsets==1 and offsets[1].x==60 and offsets[1].z==0)
local id,matched=api.sector_for_origin(records.villages.one,anchor,"outer")
assert(id=="outer" and matched.id=="outer")
assert(api.sector_for_origin(records.villages.one,pos(1060,2,0))=="outer")
assert(not api.sector_for_origin(records.villages.one,anchor,"missing"))
reject("sector overlaps a registered village use","own_overlap",pos(1064,1,0))
reject("sector overlaps another village","neighbor_overlap",pos(1080,1,0))
assert(not records.villages.one.sectors.neighbor_overlap)

reset()
for index=1,31 do records.villages.one.sectors["sector_"..index]={} end
reject("sector limit reached","third")
reset()
for index=3,19 do fields["village:far_"..index]=true end
assert((settings.probes or 0)==0)
reject("too many villages in bounded sector survey","too_many_neighbors")
assert((settings.probes or 0)==0)
print("sector admission boundary checks passed")
