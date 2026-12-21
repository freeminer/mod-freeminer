-- Run from the repository root with lua.
local village={id="v",setup_actor="village",resource_areas={},projects={},
	residents={worker={role="builder",inventory={}}},jobs={}}
local queued
local mine_wall=false
local mine_ice=false
local leaf_canopy=false
local wall_x=1
local wall_z=0
local no_stair_support=false
local linked
local enforce_area_volume=false
local last_log
local now_us=100000000
local function copy(value)
	if type(value)~="table" then return value end
	local result={}
	for key,entry in pairs(value) do result[key]=copy(entry) end
	return result
end
core={registered_nodes={air={walkable=false},["default:dirt"]={walkable=true},
	["default:stone"]={walkable=true},["default:ice"]={walkable=true},
	["default:leaves"]={walkable=true}},
	get_node_or_nil=function(p)
		if mine_wall and p.x==wall_x and p.y==0 and p.z==wall_z then return {name="default:stone"} end
		if mine_ice and p.x==wall_x and p.y==0 and p.z==0 then return {name="default:ice"} end
		if leaf_canopy and p.x==wall_x and p.y==0 and p.z==0 then return {name="default:leaves"} end
		if no_stair_support and p.x==1 and p.y==-2 and p.z==0 then return {name="air"} end
		return {name=p.y<0 and "default:dirt" or "air"}
	end,
	get_item_group=function() return 0 end,is_protected=function() return false end,
	get_us_time=function() return now_us end,pos_to_string=function() return "pos" end,
	log=function(_,message) last_log=message end,
	native_mob_stuck_cut_mining_area=function(v,pos)
		for _,area in ipairs(v.resource_areas or {}) do
			if area.kind=="stone" and pos.x>=area.min.x and pos.x<=area.max.x and
					pos.y>=area.min.y and pos.y<=area.max.y and
					pos.z>=area.min.z and pos.z<=area.max.z then return true end
		end
		return false
	end}
freeminer_villagers={_load=function() return village end,_save=function() return true end,
	_copy=copy,
	register_job_handler=function() end,
	is_safe_node_position=function() return true end,inside_village=function() return true end,
	in_approved_area=function(_,pos,id)
		for _,area in ipairs(village.resource_areas) do
			if area.id==id and area.min and area.max and
					pos.x>=area.min.x and pos.x<=area.max.x and
					pos.y>=area.min.y and pos.y<=area.max.y and
					pos.z>=area.min.z and pos.z<=area.max.z then return true end
		end
		return false
	end,
	set_resource_areas=function(_,areas)
		if enforce_area_volume then
			for _,area in ipairs(areas) do
				local volume=(area.max.x-area.min.x+1)*(area.max.y-area.min.y+1)*
					(area.max.z-area.min.z+1)
				if volume>4096 then return false,"area too large" end
			end
		end
		village.resource_areas=areas; return true
	end,
	is_stable_build_support=function(node) return node.name=="default:dirt" end,
	line_to_node_clear=function() return true end,
	get_template_bounds=function()
		return {min_x=0,max_x=3,min_y=0,max_y=0,min_z=-1,max_z=1}
	end,
	link_existing_job_prerequisite=function(_,parent,child)
		linked={parent,child};return true
	end,
	resident_inventory_has_free_slot=function() return true end,
	queue_gather=function(...) queued={...}; village.jobs={{id=1}}; return 1 end}
dofile("mods/freeminer/freeminer_villagers/fm_path_repair.lua")
local api=freeminer_villagers
local feet={x=0,y=0,z=0}
local worker={village="v",resident="worker",travel={job={id=44,target={x=3,y=0,z=0}}}}
assert(api.link_stuck_path_clearance(worker,55) and linked[1]==44 and linked[2]==55,
	"a queued route cut must become a prerequisite of the work it unblocks")
assert(not api.plan_stuck_path_cut(worker,feet) and not queued,
	"an open path must not cause the adjacent floor to be dug")
assert(last_log:find("failed_job=44",1,true) and last_log:find("target=pos",1,true),
	"a skipped recovery diagnostic should identify the failed job and intended route target")
local carry_stowed=false
api.stow_resident_carry=function(_,resident_id,lease)
	assert(resident_id=="worker" and lease.job_id==44 and lease.token=="lease-token",
		"path clearance must stow cargo under the interrupted job lease")
	village.residents.worker.inventory[1]=village.residents.worker.carried
	village.residents.worker.carried=""
	carry_stowed=true
	return true
end
worker.travel.token="lease-token"
village.residents.worker.carried="default:cobble"
mine_wall=true
village.resource_areas={{id="quarry",kind="stone",actor="village",
	min={x=1,y=0,z=0},max={x=1,y=0,z=0}}}
worker.travel.job.area_id="quarry"
assert(api.plan_stuck_path_cut(worker,feet) and carry_stowed and queued and
	village.residents.worker.carried=="" and
	village.residents.worker.inventory[1]=="default:cobble",
	"a blocked worker should stow carried material and queue a safe route cut")
queued=nil
village.jobs={}
village.residents.worker.inventory={}
village.resource_areas={}
worker.travel.job.area_id=nil
mine_wall=false
mine_wall=true
village.resource_areas={{id="quarry",kind="stone",actor="village",
	min={x=1,y=0,z=0},max={x=1,y=0,z=0}}}
worker.travel.job.area_id="quarry"
assert(api.plan_stuck_path_cut(worker,feet) and queued and queued[2]=="path_repair",
	"a natural obstacle inside an approved quarry can be cleared to escape")
assert(api.stuck_path_cut_valid("v",{area_id="path_repair",actor="village",
	target=feet,stuck_target={x=3,y=0,z=0},stuck_from=feet,
	work_pos={x=1,y=0,z=0},
	expected={name="default:stone",param2=0}}),
	"the queued mining-area cut must retain its failed route target through validation")
queued=nil
mine_wall=false
mine_ice=true
village.resource_areas={}
worker.travel.job.target={x=3,y=0,z=0}
assert(api.plan_stuck_path_cut(worker,feet) and queued and queued[7]=="default:ice",
	"a safe natural ice obstruction should be cut when it blocks a route")
assert(api.stuck_path_cut_valid("v",{area_id="path_repair",actor="village",
	target=feet,stuck_target={x=3,y=0,z=0},stuck_from=feet,
	work_pos={x=1,y=0,z=0},
	expected={name="default:ice",param2=0}}),
	"the ice path cut must remain valid at execution time")
mine_ice=false
leaf_canopy=true
village.resource_areas={}
worker.travel.job.target={x=3,y=0,z=0}
assert(api.plan_stuck_path_cut(worker,feet) and queued and
	queued[5]=="default:leaves" and queued[7]=="default:leaves",
	"a blocking canopy leaf should be removable without cutting its tree trunk")
leaf_canopy=false
queued=nil
mine_wall=true
queued=nil
wall_x=2
village.resource_areas={{id="quarry",kind="stone",actor="village",
	min={x=2,y=0,z=0},max={x=2,y=0,z=0}}}
api.find_reachable_standing=function(_,work,_,_,_,valid)
	local candidate={x=work.x-1,y=0,z=0}
	return valid(candidate) and candidate or nil
end
assert(api.plan_stuck_path_cut(worker,feet) and queued and queued[3].x==2 and
	queued[4].x==1,
	"a safe obstruction two nodes ahead should be cleared from a reachable adjacent stance")
assert(api.stuck_path_cut_valid("v",{area_id="path_repair",actor="village",
	target={x=1,y=0,z=0},stuck_target={x=3,y=0,z=0},stuck_from=feet,
	work_pos={x=2,y=0,z=0},
	expected={name="default:stone",param2=0}}),
	"the forward clearance must pass the same safety checks when executed")
queued=nil
wall_x=3
village.resource_areas={{id="quarry",kind="stone",actor="village",
	min={x=3,y=0,z=0},max={x=3,y=0,z=0}}}
assert(api.plan_stuck_path_cut(worker,feet) and queued and queued[3].x==3 and
	queued[4].x==2,
	"a reachable obstruction three nodes ahead should fit within the bounded repair corridor")
queued=nil
wall_x=5
village.resource_areas={{id="quarry",kind="stone",actor="village",
	min={x=5,y=0,z=0},max={x=5,y=0,z=0}}}
worker.travel.job.target={x=8,y=0,z=0}
assert(api.plan_stuck_path_cut(worker,feet) and queued and queued[3].x==5 and
	queued[4].x==4,
	"a safely reachable obstruction five nodes ahead should be cleared on a long blocked route")
queued=nil
wall_x,wall_z=3,3
worker.travel.job.target={x=6,y=0,z=0}
village.projects={blocked={origin={x=0,y=0,z=0},template="test"}}
api.find_reachable_standing=function(_,work,_,_,_,valid)
	local candidate={x=work.x-1,y=0,z=work.z}
	return valid(candidate) and candidate or nil
end
assert(api.plan_stuck_path_cut(worker,feet) and queued and queued[3].x==3 and
	queued[3].z==3 and queued[8].fields.stuck_detour==true and
	queued[8].fields.stuck_depth==1,
	"route recovery should clear an accessible side corridor around a protected project footprint: " ..
		tostring(last_log) .. " work=" .. tostring(queued and queued[3].x) .. "," ..
		tostring(queued and queued[3].z) .. " detour=" .. tostring(queued and queued[8] and
		queued[8].fields and queued[8].fields.stuck_detour) .. " depth=" ..
		tostring(queued and queued[8] and queued[8].fields and queued[8].fields.stuck_depth))
assert(last_log:match("work=pos") and last_log:match("standing=pos") and
	last_log:match("expected=default:stone") and last_log:match("detour=true"),
	"queued rescue logs should include the work cell, approach, material, and detour status")
assert(api.stuck_path_cut_valid("v",{area_id="path_repair",actor="village",
		target=queued[4],stuck_target={x=6,y=0,z=0},stuck_from=feet,
		stuck_detour=true,stuck_depth=1,work_pos=queued[3],
		expected={name="default:stone",param2=0}}),
	"the side-corridor cut must pass execution-time validation without entering the project footprint")
queued=nil
wall_x,wall_z=2,0
now_us=now_us+30000000
assert(not api.plan_stuck_path_cut(worker,feet) and not queued and
	last_log:find("project_footprint:blocked",1,true),
	"recovery diagnostics should identify the exact project boundary that rejects a cut")
village.projects={}
wall_x,wall_z=1,0
queued=nil
worker.travel.job={id=56,kind="gather",managed_adapter="stuck_path_cut",
	stuck_depth=1,target={x=6,y=0,z=0}}
wall_x,wall_z=3,3
now_us=now_us+30000000
assert(api.plan_stuck_path_cut(worker,feet) and queued and
	queued[8].fields.stuck_depth==2,
	"a failed clearance may add one safe, linked path cut at the next bounded depth")
queued=nil
worker.travel.job={id=57,kind="gather",managed_adapter="stuck_path_cut",
	stuck_depth=4,target={x=6,y=0,z=0}}
now_us=now_us+30000000
assert(not api.plan_stuck_path_cut(worker,feet) and not queued and
	last_log:find("clearance_depth_limit depth=4",1,true),
	"nested path repair must stop at its fixed depth limit")
worker.travel.job={id=44,kind="build",target={x=3,y=0,z=0}}
wall_x,wall_z=1,0
worker.travel.job.target={x=3,y=0,z=0}
queued=nil
core.native_mob_stuck_cut_mining_area=function() return false end
village.resource_areas={{id="wild",kind="wild_food",actor="village",
	min={x=1,y=0,z=0},max={x=1,y=0,z=0}}}
wall_x=1
assert(not api.plan_stuck_path_cut(worker,feet) and not queued,
	"path recovery must not dig through unrelated reserved work areas")
village.resource_areas={{id="auto_forage",kind="wild_food",actor="village",
	min={x=1,y=0,z=-2},max={x=5,y=2,z=2}}}
worker.travel.job.target={x=5,y=0,z=0}
wall_x=2
assert(api.plan_stuck_path_cut(worker,feet) and queued and queued[3].x==2,
	"path recovery may clear safe terrain inside its registered forage approach")
village.resource_areas={{id="idle_gather",kind="wild_food",actor="village",
	min={x=1,y=0,z=-2},max={x=5,y=2,z=2}}}
queued=nil
assert(api.plan_stuck_path_cut(worker,feet) and queued and queued[3].x==2,
	"path recovery may clear safe terrain inside a bounded idle-gather approach")
village.resource_areas={{id="path_repair",kind="path_repair",actor="village",
	min={x=-5,y=-5,z=-5},max={x=5,y=5,z=5}}}
no_stair_support=true
assert(not api.stuck_path_cut_valid("v",{area_id="path_repair",actor="village",
	target=feet,stuck_target={x=3,y=-2,z=0},stuck_from=feet,
	work_pos={x=1,y=-1,z=0},expected={name="default:dirt",param2=0}}),
	"a floor cut without a stable next step must not be executed")
assert(last_log and last_log:match("reason=invalid_standing_height"),
	"a rejected rescue cut should identify its failed validation rule")
village.resource_areas={}
mine_wall=false
no_stair_support=false
worker.travel.job.target={x=3,y=-2,z=0}
assert(api.plan_stuck_path_cut(worker,feet) and queued and queued[3].y==-1,
	"a downhill route may cut one supported step below the worker's feet")
assert(api.stuck_path_cut_valid("v",{area_id="path_repair",actor="village",
	target=queued[4],stuck_target={x=3,y=-2,z=0},stuck_from=feet,
	work_pos=queued[3],expected={name="default:dirt",param2=0}}),
	"a supported downhill step must pass execution-time validation")
queued=nil
wall_x=1
mine_wall=true
enforce_area_volume=true
village.resource_areas={
	{id="path_repair",kind="path_repair",actor="village",
		min={x=2,y=-3,z=-3},max={x=19,y=4,z=24}},
	{id="quarry",kind="stone",actor="village",
		min={x=1,y=0,z=0},max={x=1,y=0,z=0}},
}
worker.travel.job.target={x=3,y=0,z=0}
core.native_mob_stuck_cut_mining_area=function() return true end
api.find_reachable_standing=nil
core.log=function() end
local full_area_cut=api.plan_stuck_path_cut(worker,feet)
assert(full_area_cut and queued and
	queued[2]=="path_repair_0_0_0",
	"a full village repair area must fall back to a compact local repair area")
assert(api.stuck_path_cut_valid("v",{area_id=queued[2],actor="village",
	target=feet,stuck_target={x=3,y=0,z=0},stuck_from=feet,work_pos=queued[3],
	expected={name="default:stone",param2=0}}),
	"local repair cuts must remain valid at execution time")
queued=nil
village.jobs={}
wall_x=1
village.resource_areas={{id="path_repair",kind="path_repair",actor="village",
	min={x=2,y=-3,z=-3},max={x=19,y=4,z=24}},
	{id="quarry",kind="stone",actor="village",
	min={x=1,y=0,z=0},max={x=1,y=0,z=0}},
	{id="path_repair_0_0_0",kind="path_repair",actor="village",
	min={x=40,y=0,z=0},max={x=50,y=4,z=4}}}
village.jobs={{id=99,area_id="path_repair_0_0_0"}}
for i=1,29 do
	village.resource_areas[#village.resource_areas+1]={id="area_"..i,
		kind="wood",actor="village",min={x=100+i,y=0,z=0},
		max={x=100+i,y=0,z=0}}
end
worker.travel.job.target={x=3,y=0,z=0}
local capped_area_cut=api.plan_stuck_path_cut(worker,feet)
assert(capped_area_cut and queued and queued[2]=="path_repair",
	"a full area list must reuse an unreferenced repair area")
local referenced=false
for _,area in ipairs(village.resource_areas) do
	if area.id=="path_repair" then referenced=area.min.x==-2 and area.max.x==4 end
end
assert(referenced,"the reused repair area must be compacted around the new cut")
local active_area_preserved=false
for _,area in ipairs(village.resource_areas) do
	if area.id=="path_repair_0_0_0" then
		active_area_preserved=area.min.x==40 and area.max.x==50
	end
end
assert(active_area_preserved,
	"a repair area referenced by queued work must keep its original bounds")
-- Raised work clearance is checked during initial admission too.
queued=nil
core.get_node_or_nil=function(pos)
	if pos.x==1 or pos.y<0 then return {name="default:dirt"} end
	return {name="air"}
end
village.resource_areas={}
worker.travel={village="v",resident="worker",job={id=77,target={x=6,y=0,z=0}}}
api.plan_stuck_path_cut(worker,feet)
assert(not queued or queued[4].y~=queued[3].y+1 or
	api.stuck_path_raised_support(queued[3],"village"),
	"admission must skip unsupported raised stances, even if another stance works")
feet={x=0,y=2,z=0}
worker.travel.job.target={x=8,y=0,z=0}
core.get_node_or_nil=function(pos)
	if (pos.x==1 and (pos.y==0 or pos.y==1)) or (pos.x==0 and pos.y==1) then
		return {name="default:dirt"}
	end
	return {name=pos.y<0 and "default:dirt" or "air"}
end
assert(api.plan_stuck_path_cut(worker,feet) and queued,
	"a supported raised approach must remain admissible")
local admitted_node, admitted_standing=queued[3],queued[4]
local admitted_node_state=core.get_node_or_nil(admitted_node)
core.pos_to_string=function(pos) return string.format("(%d,%d,%d)",pos.x,pos.y,pos.z) end
core.log=function(_,message) last_log=message end
assert(api.stuck_path_cut_valid("v",{area_id=queued[2],actor="village",
	target=admitted_standing,stuck_target=worker.travel.job.target,stuck_from=feet,
	work_pos=admitted_node,expected=admitted_node_state}),
	"a shared admission predicate must satisfy final raised-step validation: "..
	tostring(last_log))
print("stuck path floor preservation checks passed")
