local nodes={}
local function key(p) return p.x..":"..p.y..":"..p.z end
local function set_node(p,name) nodes[key(p)]={name=name} end
local function copy(value)
	if type(value)~="table" then return value end
	local result={}
	for k,v in pairs(value) do result[k]=copy(v) end
	return result
end
local stock={x=0,y=0,z=2}
local work={x=1,y=-1,z=2}
local resident={role="builder",inventory={"default:dirt"},carried=""}
local village={id="v",setup_actor="village",stockpile=stock,resource_areas={},
	projects={},jobs={},residents={worker=resident}}
set_node(stock,"freeminer_villagers:stockpile")
set_node({x=1,y=-2,z=2},"default:dirt")
for _,p in ipairs({{x=0,y=-1,z=2},{x=2,y=-1,z=2},
		{x=1,y=-1,z=1},{x=1,y=-1,z=3},{x=2,y=-1,z=2}}) do
	set_node(p,"default:dirt")
end
core={registered_nodes={air={walkable=false},["default:dirt"]={walkable=true},
	["freeminer_villagers:stockpile"]={walkable=true}},
	registered_items={ ["default:dirt"]={type="node"} },
	get_node_or_nil=function(p) return nodes[key(p)] or {name="air"} end,
	get_item_group=function() return 0 end,is_protected=function() return false end,
	get_us_time=function() return 100000000 end,pos_to_string=function(p) return key(p) end,
	log=function() end}
ItemStack=function(value)
	local name=(value or ""):match("^(%S+)") or ""
	return {get_name=function() return name end,is_empty=function() return name=="" end}
end
local job,handler
local api={MAX_RESOURCE_AREAS=32,_load=function() return village end,
	_save=function() return true end,_copy=copy,is_safe_node_position=function() return true end,
	inside_village=function() return true end,in_approved_area=function() return true end,
	set_resource_areas=function(_,areas) village.resource_areas=areas; return true end,
	area_for=function(v,id) for _,a in ipairs(v.resource_areas) do if a.id==id then return a end end end,
	is_stable_build_support=function(node) return node.name=="default:dirt" end,
	line_to_node_clear=function() return true end,stockpile_target_in_range=function(s,p)
		local dx,dy,dz=s.x-p.x,s.y-p.y,s.z-p.z
		return dx*dx+dy*dy+dz*dz<=2.5*2.5
	end,
	find_stockpile_standing=function() return nil end,
	find_reachable_standing=function(_,_,_,_,_,accept)
		local candidate={x=2,y=0,z=2}
		return accept(candidate) and candidate or nil
	end,
	resident_inventory_item_count=function(r,name)
		local count=0
		for _,value in ipairs(r.inventory or {}) do if value==name then count=count+1 end end
		return count
	end,
	append_job_saved=function(_,value) value.id=1;job=value;village.jobs={value};return 1 end,
	register_job_handler=function(kind,fn) assert(kind=="path_repair_fill");handler=fn end,
	has_job_lease=function() return true end,
	take_resident_inventory_item=function(_,rid,lease,name)
		assert(rid=="worker" and lease.job_id==1 and name=="default:dirt")
		resident.inventory[1]="";resident.carried=name;return true
	end,
	retarget_work=function() return true end}
freeminer_villagers=api
dofile("mods/freeminer/freeminer_villagers/fm_path_repair.lua")
local object={get_pos=function() return {x=2,y=0,z=2} end}
assert(api.plan_stockpile_access_repair("v","worker",object)==1)
assert(job.kind=="path_repair_fill" and job.fill_item=="default:dirt" and
	job.resident=="worker" and job.work_pos.x==work.x,
	"stockpile access should use dirt already carried in a resident inventory")
assert(handler({},object,"v","worker",{job_id=1,token="t"})=="wait")
assert(resident.carried=="default:dirt" and resident.inventory[1]=="",
	"the access repair should retrieve its fill block from resident inventory")
print("stockpile access repair checks passed")
