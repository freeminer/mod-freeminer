local PAD="freeminer_villagers:absorbent_pad"
local WET="freeminer_villagers:wet_absorbent_pad"
local handler,added,stock,removed
local path_batches={}
local single_path_calls=0
local source={name="default:water_source",param2=0}
local function key(p) return p.x..":"..p.y..":"..p.z end
local nodes={["0:0:0"]=source}
local function stack(s)
	local name,count=tostring(s or ""):match("^(%S+)%s*(%d*)$")
	name=name or ""; count=tonumber(count) or (name=="" and 0 or 1)
	return {get_name=function() return name end,get_count=function() return count end,
		is_empty=function() return count==0 end,to_string=function() return name end}
end
ItemStack=stack
core={registered_items={["bucket:bucket_empty"]={}},registered_nodes={
	air={walkable=false,liquidtype="none"},stone={walkable=true,liquidtype="none"},
	["default:water_source"]={walkable=false,liquidtype="source"}},
	register_craftitem=function(n,d) core.registered_items[n]=d end,register_craft=function() end,
	get_node_or_nil=function(p) return nodes[key(p)] or {name=p.y<0 and "stone" or "air"} end,
	remove_node=function(p) nodes[key(p)]={name="air"}; removed=true end,
	is_protected=function() return false end,get_item_group=function(n,g)
		return n=="default:junglewood" and g=="wood" and 1 or 0 end,
	native_mob_has_ground_path=function() single_path_calls=single_path_calls+1; return true end,
	native_mob_has_ground_paths=function(from,targets,_,_,stop_after_first)
		assert(stop_after_first==true)
		local copy_targets={}
		for i,target in ipairs(targets) do copy_targets[i]={x=target.x,y=target.y,z=target.z} end
		path_batches[#path_batches+1]=copy_targets
		return {true}
	end}
local village={stockpile_start=true,setup_actor="v",stockpile={x=-3,y=0,z=0},
	jobs={{id=1,kind="build",priority=75,work_pos={x=0,y=0,z=0},expected={name="air"}}},
	residents={a={carried=""}},projects={}}
stock={"default:junglewood 4"}
local api={_copy=function(t) local r={};for k,v in pairs(t) do r[k]=v end;return r end,
	_load=function() return village end,_save=function() return true end,
	is_safe_node_position=function() return true end,inside_village=function() return true end,
	near=function(a,b,r) return (a.x-b.x)^2+(a.y-b.y)^2+(a.z-b.z)^2<=r*r end,
	job_dependencies_satisfied=function() return true end,
	is_stable_build_support=function(node,def) return node and def and def.walkable end,
	find_standing=function(p) if p.x==-3 then return p end end,
	find_unreserved_stockpile_slot=function(_,_,n) if stock[1]==n then return 1 end end,
	get_stockpile=function() return stock end,get_stockpile_slot_locks=function() return {} end,
	find_processing_recipe=function(inputs,out) if inputs["default:junglewood"]==4 and out==PAD then return {output=PAD} end end,
	add_job_prerequisite=function(_,_,job) added=job; return 2 end,
	register_job_handler=function(_,fn) handler=fn end,has_job_lease=function() return true end,
	line_to_node_clear=function() return false end,queue_delivery=function() return 3 end,
	retarget_work=function() return true end}
freeminer_villagers=api
dofile("mods/freeminer/freeminer_villagers/fm_water_cleanup.lua")
assert(api.plan_water_cleanup("v")==2 and added.kind=="process" and added.output==PAD)
stock={PAD}; added=nil
core.is_protected=function(p) return p.x==0 and p.y==0 and p.z==0 end
assert(not api.plan_water_cleanup("v") and not added)
core.is_protected=function() return false end
assert(api.plan_water_cleanup("v")==2 and added.kind=="clear_water" and added.tool_item==PAD)
added.id=2; added.resident="a"; added.bucket_before=PAD
village.jobs[2]=added; village.residents.a.carried=PAD
local first=added.field_target
local object={get_pos=function() return first end}
path_batches={}
assert(api.refresh_water_standing({job=added,village="v",resident="a",token=1},object))
assert(key(added.field_target)~=key(first))
assert(#path_batches>0 and #path_batches[1]>1 and #path_batches[1]<=16)
assert(key(added.field_target)==key(path_batches[1][1]),
	"pad approach did not select the first reachable candidate in batch order")
core.native_mob_has_ground_paths=nil
local calls_before_fallback=single_path_calls
object.get_pos=function() return first end
assert(api.refresh_water_standing({job=added,village="v",resident="a",token=1},object))
assert(single_path_calls>calls_before_fallback,
	"missing batch API did not fall back to single-target route checks")
object.get_pos=function() return added.field_target end
assert(handler({},object,"v","a",{job_id=2,token=1})=="wait")
assert(removed and village.residents.a.carried==WET and added.cleanup_phase=="committed")
assert(handler({},object,"v","a",{job_id=2,token=1})=="done")
added.cleanup_phase="prepared"; added.bucket_after=nil; village.residents.a.carried=PAD
assert(handler({},object,"v","a",{job_id=2,token=1})=="wait")
assert(village.residents.a.carried==WET and added.cleanup_phase=="committed")
print("water pad crafting and cleanup checks passed")
