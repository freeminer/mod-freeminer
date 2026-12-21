local handler, created, delivered = nil, nil, false
local nodes = {["0:0:0"]={name="default:water_flowing"},
	["1:0:0"]={name="default:water_source",param2=0}}
local function key(p) return p.x..":"..p.y..":"..p.z end
local function stack(value)
	local name = type(value)=="table" and value.name or tostring(value or ""):match("^%S+") or ""
	return {get_name=function() return name end,get_count=function() return name=="" and 0 or 1 end,
		is_empty=function() return name=="" end,to_string=function() return name end}
end
ItemStack=stack
local village={stockpile_start=false,setup_actor="v",stockpile={x=-3,y=0,z=0},
	jobs={{id=1,kind="build",priority=75,work_pos={x=0,y=0,z=0},expected={name="air"}}},
	residents={a={carried=""}},projects={}}
core={registered_items={ ["bucket:bucket_empty"]={} },
	get_node_or_nil=function(p) return nodes[key(p)] or {name="air"} end,
	is_protected=function() return false end,log=function() end}
bucket={liquids={["default:water_source"]={itemname="bucket:bucket_water"}}}
local api={_copy=function(t) local r={};for k,v in pairs(t) do r[k]=v end;return r end,
	_load=function() return village end,_save=function() return true end,
	_valid_id=function() return true end,is_safe_node_position=function() return true end,
	inside_village=function() return true end,near=function(a,b,r)
		return (a.x-b.x)^2+(a.y-b.y)^2+(a.z-b.z)^2<=r*r end,
	job_dependencies_satisfied=function(j) return not j.depends_on or #j.depends_on==0 end,
	find_standing=function(p) return {x=p.x,y=p.y+1,z=p.z} end,
	find_unreserved_stockpile_slot=function() return 1 end,
	add_job_prerequisite=function(_, parent, child) assert(parent==1);created=child;return 2 end,
	register_job_handler=function(name,fn) assert(name=="clear_water");handler=fn end,
	has_job_lease=function() return true end,
	line_to_node_clear=function() return true end,
	queue_delivery=function() delivered=true;return 3 end,
	_release_stock_reservation=function() end,
}
freeminer_villagers=api
dofile("mods/freeminer/freeminer_villagers/fm_water_cleanup.lua")
assert(api.plan_water_cleanup("v")==2 and created.work_pos.x==1 and created.expected.name=="default:water_source")
nodes["2:0:0"]={name="default:water_source"};created=nil
assert(not api.plan_water_cleanup("v") and not created)
nodes["2:0:0"]=nil
core.is_protected=function(p) return p.x==1 end
assert(not api.plan_water_cleanup("v"))
core.is_protected=function() return false end
local job=created or {kind="clear_water",id=2,resident="a",actor="v",target={x=1,y=1,z=0},
	work_pos={x=1,y=0,z=0},field_target={x=1,y=1,z=0},
	expected={name="default:water_source",param2=0},bucket_before="bucket:bucket_empty"}
job.id=2; job.resident="a"; job.bucket_before="bucket:bucket_empty"
village.jobs[2]=job; village.residents.a.carried="bucket:bucket_empty"
core.registered_items["bucket:bucket_empty"].on_use=function(_,user,pointed)
	assert(user:get_player_name()=="v" and pointed.under.x==1)
	nodes["1:0:0"]={name="air"};return ItemStack("bucket:bucket_water")
end
local worker={get_pos=function() return {x=1,y=1,z=0} end}
local lease={job_id=2,token=1}
assert(handler({},worker,"v","a",lease)=="wait" and job.cleanup_phase=="committed")
assert(village.residents.a.carried=="bucket:bucket_water")
assert(handler({},worker,"v","a",lease)=="done" and delivered)
-- Recover a pre-cleanup job whose saved assignment says the resident has a
-- pad, while the resident inventory says the pad was lost during recovery.
nodes["1:0:0"]={name="default:water_source",param2=0}
village.residents.a.carried=""
local lost_tool={id=3,kind="clear_water",resident="a",actor="v",target={x=1,y=1,z=0},
	work_pos={x=1,y=0,z=0},field_target={x=1,y=1,z=0},
	expected={name="default:water_source",param2=0},
	tool_item="freeminer_villagers:absorbent_pad",
	bucket_before="freeminer_villagers:absorbent_pad"}
village.jobs[3]=lost_tool
assert(handler({},worker,"v","a",{job_id=3,token=2})=="retry")
assert(lost_tool.bucket_before==nil and lost_tool.resident==nil and
	lost_tool.target.x==-3,"lost water-cleanup tool must release its assignment for another worker")
village.jobs[3]=nil
nodes["1:0:0"]={name="air"}
local retired
api.retire_job_prerequisite=function(_,id,kind) retired={id,kind}; return true end
job.cleanup_phase=nil;job.bucket_before=nil;job.bucket_after=nil;job.resident=nil
village.residents.a.carried=""
assert(api.plan_water_cleanup("v") and retired[1]==2 and retired[2]=="clear_water")
retired=nil;job.cleanup_phase="prepared"
assert(not api.plan_water_cleanup("v") and not retired)
village.jobs={}
village.bootstrap_clearance={origin={x=0,y=0,z=0},
	bounds={min_x=0,max_x=0,min_y=0,max_y=0,min_z=0,max_z=0}}
nodes["1:0:0"]={name="default:water_source",param2=0}
created=nil
api.append_job_saved=function(_, child) created=child; return 4 end
assert(api.plan_water_cleanup("v")==4 and created.kind=="clear_water" and
	created.work_pos.x==1 and created.field_target)
village.bootstrap_clearance=nil
created=nil
assert(not api.plan_water_cleanup("v") and not created)
local refresh_job={id=9,kind="clear_water",resident="a",actor="v",
	target={x=2,y=1,z=0},field_target={x=1,y=1,z=0},
	work_pos={x=1,y=0,z=0},expected={name="default:water_source",param2=0},
	bucket_before="bucket:bucket_empty"}
village.jobs={refresh_job}
api.has_job_lease=function() return true end
api.find_reachable_standing=function(origin,work,actor,down,feet,accept,jump,drop)
	assert(origin.x==0 and work.x==1 and actor=="v" and down==1 and
		feet==nil and jump==1 and drop==1 and accept({x=0,y=1,z=0}))
	return {x=0,y=1,z=0}
end
api.retarget_work=function() return true end
assert(api.refresh_water_standing({village="v",resident="a",token=1,
	job={id=9,kind="clear_water"}}, {get_pos=function() return {x=0,y=1,z=0} end}))
assert(refresh_job.target.x==0 and refresh_job.field_target.x==0)

-- A flowing cell already accepted by a pending build step should be filled
-- directly. Retire a stale cleanup prerequisite instead of racing that job.
nodes["0:0:0"]={name="default:water_flowing",param2=0}
local build={id=20,kind="build",work_pos={x=0,y=0,z=0},
	expected={name="default:water_flowing",param2=0},depends_on={21}}
local cleanup={id=21,kind="clear_water",work_pos={x=0,y=0,z=0},
	expected={name="default:water_flowing",param2=0}}
village.jobs={build,cleanup}
api.retire_job_prerequisite=function(_,id,kind)
	assert(id==21 and kind=="clear_water")
	table.remove(village.jobs,2)
	build.depends_on={}
	return true
end
created=nil
assert(api.plan_water_cleanup("v") and #village.jobs==1 and #build.depends_on==0)
assert(not api.plan_water_cleanup("v") and not created,
	"water cleanup must leave a flowing cell for its owning build step")
print("water cleanup checks passed")
