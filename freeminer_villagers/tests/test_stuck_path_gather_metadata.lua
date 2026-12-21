local api = {}
local village = {next_job=1,jobs={}}
local function position(value)
	if type(value) ~= "table" or type(value.x) ~= "number" or
		type(value.y) ~= "number" or type(value.z) ~= "number" then
		return nil
	end
	return {x=value.x,y=value.y,z=value.z}
end
dofile("mods/freeminer/freeminer_villagers/fm_gather_jobs.lua")({
	api=api,
	copy=function(value) return value end,
	expire=function() return 0 end,
	load=function() return village end,
	position=position,
	same_position=function(a,b)
		return a and b and a.x==b.x and a.y==b.y and a.z==b.z
	end,
	save=function() return true end,
	valid_id=function(value) return type(value)=="string" and value:match("^[%w_-]+$")~=nil end,
	MAX_JOBS=512,
})
api.QUARRY_DESCENT_CLEARANCE_REACH = 2
api.inspect_resource_site=function(_,_,work,standing)
	return {name="default:dirt",param2=0,actor="test"}
end
api.is_safe_node_position=function() return true end
api.is_safe_road_surface=function() return true end
core={get_node_or_nil=function() return {name="air"} end,
	is_protected=function() return false end}
local stuck_from={x=4,y=5,z=6}
local stuck_target={x=9,y=5,z=6}
local id=assert(api.queue_gather("village","path_repair",
	{x=1,y=2,z=3},{x=2,y=2,z=3},"default:dirt",true,"default:dirt",
	{adapter="stuck_path_cut",role="builder",priority=100,
		fields={stuck_from=stuck_from,stuck_target=stuck_target,
			stuck_detour=true,stuck_depth=2}}))
assert(village.jobs[1].id==id and village.jobs[1].stuck_from.x==4 and
	village.jobs[1].stuck_from.y==5 and village.jobs[1].stuck_from.z==6 and
	village.jobs[1].stuck_target.x==9 and village.jobs[1].stuck_target.y==5 and
	village.jobs[1].stuck_target.z==6 and village.jobs[1].stuck_detour==true and
	village.jobs[1].stuck_depth==2,
	"path-cut route, detour and bounded depth metadata must be validated and persisted")
local rejected,reason=api.queue_gather("village","path_repair",
	{x=3,y=2,z=3},{x=2,y=2,z=3},"default:dirt",true,"default:dirt",
	{adapter="stuck_path_cut",role="builder",priority=100,
		fields={stuck_from=stuck_from}})
assert(not rejected and reason=="invalid stuck-path metadata",
	"path-cut work without a valid origin must be rejected")
rejected,reason=api.queue_gather("village","path_repair",
	{x=3,y=2,z=3},{x=2,y=2,z=3},"default:dirt",true,"default:dirt",
	{adapter="stuck_path_cut",role="builder",priority=100,
		fields={stuck_from=stuck_from,stuck_target=stuck_target,stuck_depth=5}})
assert(not rejected and reason=="invalid stuck-path depth metadata",
	"path-cut dependency depth must remain bounded")
print("stuck-path gather metadata checks passed")
