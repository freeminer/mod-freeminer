-- Ordered Lua eligibility, immutable C++ candidate capture, then Lua lease commit.
local function copy(value)
	if type(value) ~= "table" then return value end
	local result = {}
	for key, child in pairs(value) do result[key] = copy(child) end
	return result
end
local village = {
	id="v",residents={worker={role="builder",carried="",inventory={}}},
	jobs={
		{id=100,kind="visit",role="builder",priority=100,target={x=8,y=2,z=0}},
		{id=200,kind="visit",role="gatherer",priority=80,target={x=3,y=2,z=4}},
	},
	next_job=201,
}
local active, plan_calls, rank_calls = {}, 0, 0
core = {
	get_gametime=function() return 100 end,
	native_mob_ground_path_costs=function() error("fixture supplies cached routes") end,
	native_mob_plan_claim=function(candidates,resident,inherited,origin,route_aware)
		plan_calls=plan_calls+1
		assert(resident.role=="builder" and inherited[200]==80)
		assert(route_aware==true)
		local result=copy(candidates)
		local targets={}
		for _,candidate in ipairs(result) do
			local point=candidate.job.target
			local dx,dy,dz=point.x-origin.x,point.y-origin.y,point.z-origin.z
			candidate.distance=dx*dx+dy*dy+dz*dz
			if candidate.available and candidate.distance<=32*32 then
				candidate.route_index=#targets+1
				targets[#targets+1]=point
			end
		end
		return {candidates=result,route_targets=targets}
	end,
	native_mob_rank_claim=function(candidates,routes,inherited,resident,has_cargo)
		rank_calls=rank_calls+1
		assert(not has_cargo and #routes==2)
		assert(candidates[1].distance==65 and candidates[2].distance==26)
		assert(candidates[1].route_index==1 and candidates[2].route_index==2)
		return 2
	end,
}
dofile("mods/freeminer/freeminer_villagers/tests/test_village_native_stubs.lua").install(core)
local route_calls=0
local api={inherited_job_priorities=function() return {[200]=80} end,
	resident_inventory_size=8}
dofile("mods/freeminer/freeminer_villagers/fm_job_claim.lua")({
	api=api,copy=copy,
	load=function(id) assert(id=="v"); return village end,
	position=function(value) return type(value)=="table" and copy(value) or nil end,
	expire=function() return active,20 end,
	job_preempt_priority_delta=20,
	same_position=function(a,b) return a and b and a.x==b.x and a.y==b.y and a.z==b.z end,
	save=function() return true end,
	cached_ground_route_costs=function(origin,targets,object)
		route_calls=route_calls+1
		assert(#targets==2)
		return {3,1}
	end,
	cargo_available_for_job=function() return true end,
	route_owner_id=function() return "worker" end,
	cancel_route_queries_for_owner=function() end,
})
local job,token=assert(api.claim("v","worker",30,function() return true end,
	{x=0,y=1,z=0},true,nil))
assert(job.id==200 and token==1)
assert(active[200].expires==50 and active[200].resident=="worker")
assert(plan_calls==1 and rank_calls==1 and route_calls==1)

active={}
village.jobs={{id=300,kind="gather",role="builder",priority=100,
	managed_adapter="stuck_path_cut",area_id="path_repair",
	target={x=4,y=2,z=0},work_pos={x=4,y=1,z=0}}}
core.native_mob_plan_claim=function(candidates)
	return {candidates=candidates,route_targets={}}
end
core.native_mob_rank_claim=function(candidates)
	assert(#candidates==1 and candidates[1].available)
	return 1
end
local clearance=assert(api.claim("v","worker",30,function() return true end,
	{x=0,y=1,z=0},true,nil))
assert(clearance.id==300 and clearance.resident=="worker" and
	village.jobs[1].resident=="worker",
	"the first claimant must durably own an unassigned stuck-path cut")

-- Missing native planning fails closed instead of restoring the Lua ranking loop.
active={}
core.native_mob_plan_claim=nil
core.native_mob_rank_claim=nil
core.native_mob_select_job=function(candidates,routes,inherited)
		assert(candidates[1].distance==65 and candidates[2].distance==26)
		return 1
	end
local fallback, failure=api.claim("v","worker",30,function() return true end,
	{x=0,y=1,z=0},true,nil)
assert(not fallback and failure=="native claim planner unavailable")
assert(plan_calls==1 and rank_calls==1)
print("native village claim planning, ranking and lease boundary passed")
