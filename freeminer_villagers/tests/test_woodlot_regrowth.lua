local function copy(value)
	if type(value) ~= "table" then return value end
	local result = {}
	for key, child in pairs(value) do result[copy(key)] = copy(child) end
	return result
end

local now = 1000000
core = {get_us_time=function() return now end,log=function() end,
	pos_to_string=function(pos) return ("(%s,%s,%s)"):format(pos.x,pos.y,pos.z) end}
local village = {
	id="village", setup_actor="actor", building_wood="default:wood",
	meeting={x=0,y=100,z=0}, stockpile={x=0,y=100,z=0},
	residents={resident_2={role="lumberjack"}},
	jobs={}, resource_areas={{id="woodlot",kind="wood",actor="actor",
		min={x=-8,y=100,z=-8},max={x=-8,y=102,z=-8}}},
}
local candidate = {id="woodlot",kind="wood",actor="actor",item="default:tree",
	sapling="default:sapling",min={x=-8,y=100,z=-8},max={x=-8,y=103,z=-8}}
local api = {
	_load=function() return village end,
	get_stock_shortages=function()
		return {{name="default:tree",pending_transfers=0,unmet=1}}
	end,
	get_build_bill=function() return {} end,
	inside_village=function() return true end,
	find_auto_woodlot=function() return copy(candidate) end,
	survey_resource_area=function() return {matches={}} end,
	set_resource_areas=function(_, areas) village.resource_areas=copy(areas); return true end,
	find_unreserved_stockpile_slot=function() return 1 end,
	area_for=function() return nil end,
	set_stock_targets=function(_, targets) village.stock_targets=copy(targets); return true end,
	queue_seed_task=function(_, _, pos, sapling, area_id, resident_id)
		village.seed_job={pos=copy(pos),sapling=sapling,area_id=area_id,
			resident=resident_id}
		return 42
	end,
}
local area_cursor=function() return {cursor=0} end
dofile("mods/freeminer/freeminer_villagers/fm_default_wood_processing.lua")(
	api,copy,{["default:tree"]="default:sapling"},
	{["default:wood"]="default:tree"},{},{},area_cursor,
	function(entry) return entry.unmet end)
assert(api.plan_lumber("village"),"empty harvested woodlot should accept its replanted sapling")
assert(village.resource_areas[1].max.y == 103,
	"existing woodlot bounds should grow to include the replanted trunk")

village.resource_areas = {}
candidate.plant_pos = {x=4,y=100,z=2}
now = 12000000
assert(api.plan_lumber("village"),
	"empty village without a tree should establish a sapling woodlot")
assert(village.seed_job and village.seed_job.sapling=="default:sapling" and
	village.seed_job.pos.x==4 and village.seed_job.resident=="resident_2" and
	village.resource_areas[1].kind=="wood" and
	village.stock_targets["default:tree"].base==4,
	"starter forestry should register the woodlot, plant its stocked sapling, and target timber")
print("replanted woodlot expansion checks passed")
