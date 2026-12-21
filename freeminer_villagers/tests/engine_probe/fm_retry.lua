-- Exercise real lease release and planned-site retry accounting.
local api = freeminer_villagers
local can_worker_gather
core.register_on_mods_loaded(function() core.after(0, function()
	local eligible = assert(core.native_mob_gather_recovery_eligible)
	assert(eligible({kind="gather",area_id="idle_gather",planned=false}))
	assert(eligible({kind="gather",area_id="auto_forage",planned=false}))
	assert(eligible({kind="gather",planned=true}))
	assert(not eligible({kind="gather",area_id="manual",planned=false}))
	assert(not eligible({kind="gather",area_id="idle_gather",harvest_phase="harvested"}))
	assert(not eligible({kind="gather",area_id="idle_gather",resident="worker"}))
	local mining_cut = assert(core.native_mob_stuck_cut_mining_area)
	local quarry = {resource_areas={{kind="stone",min={x=-2,y=3,z=4},
		max={x=2,y=8,z=9}}}}
	assert(mining_cut(quarry,{x=0,y=5,z=6}))
	assert(not mining_cut(quarry,{x=3,y=5,z=6}))
	assert(not mining_cut({resource_areas={{kind="wild_food",min={x=-2,y=3,z=4},
		max={x=2,y=8,z=9}}}},{x=0,y=5,z=6}))
	local p = {x=0,y=10,z=0}
	assert(api.create("retryprobe",p,p))
	assert(api.add_homeless_resident("retryprobe","worker","farmer"))
	local village = api._load("retryprobe")
	village.residents.worker.inventory={"farming:hoe_wood"}
	assert(api._save(village))
	local id = assert(api.append_job_saved(village, {kind="prepare_soil",role="farmer",
		priority=55,resident="worker",planned=true,target=p,work_pos={x=1,y=10,z=0}}))
	local start,poll,finish = api.start_travel,api.poll_travel,api.end_travel
	local defense,patrol,recover = api.step_defense,api.step_guard_patrol,api.recover_embedded_resident
	local real_time,seconds = core.get_us_time,100
	core.get_us_time = function() return seconds*1000000 end
	api.step_defense,api.step_guard_patrol,api.recover_embedded_resident = nil,nil,nil
	api.start_travel = function(village_id,resident,object,duration,reach,eligible)
		local job,token,reason = api.claim(village_id,resident,duration,eligible)
		if village_id=="retryprobe" then
			core.log("action","VILLAGE_RETRY_CLAIM job="..tostring(job and job.id)..
				" token="..tostring(token).." reason="..tostring(reason))
		end
		if job then return {village=village_id,resident=resident,object=object,job=job,token=token} end
	end
	api.poll_travel = function() return "blocked" end
	api.end_travel = function(travel)
		return api.release(travel.village,travel.resident,travel.job.id,travel.token)
	end
	local worker = {village="retryprobe",resident="worker",object={
		get_pos=function() return p end,
		get_properties=function() return {collisionbox={-.3,-.9,-.3,.3,.9,.3}} end,
		get_wielded_item=function() return ItemStack("farming:hoe_wood") end,
	}}
	-- Run starter-clearance independently of the older soil fixture below so
	-- failures in unrelated legacy coverage cannot hide this retry boundary.
	do
		assert(api.create("floraretryprobe",p,p))
		assert(api.add_homeless_resident("floraretryprobe","worker","builder"))
		local flora_village = api._load("floraretryprobe")
		local flora_id = assert(api.append_job_saved(flora_village, {kind="gather",
			role="builder",priority=50,target=p,work_pos={x=1,y=10,z=0},planned=true,
			managed_adapter="bootstrap_flora"}))
		can_worker_gather = api.can_worker_gather
		api.can_worker_gather = function() return true end
		worker.village="floraretryprobe"
		for _=1,3 do api._step_worker(worker); seconds=seconds+31 end
		local flora_result = api.get("floraretryprobe")
		for _,job in ipairs(flora_result.jobs) do
			assert(job.id~=flora_id,"starter clearance remained required forever")
		end
		api.can_worker_gather = can_worker_gather
		worker = {village="retryprobe",resident="worker",object=worker.object}
		api.can_worker_gather = function() return true end
		api.is_farming_hoe = function() return true end
		core.log("action","VILLAGE_STARTER_CLEARANCE_RETRY_PASSED")
	end

	for _=1,3 do api._step_worker(worker); seconds=seconds+16 end
	local result = api.get("retryprobe")
	assert(#result.jobs==0 and api.is_till_site_avoided("retryprobe",{x=1,y=10,z=0}))
	api.can_worker_gather = can_worker_gather

	local refresh,status = api.refresh_build_standing,core.get_native_mob_task_status
	local build_material_available = api.build_material_available
	local attempts = 0
	api.build_material_available = function() return true end
	api.refresh_build_standing = function(_, _, blocked)
		if blocked then attempts=attempts+1; return true end
	end
	core.get_native_mob_task_status = function() return "blocked" end
	result=api._load("retryprobe")
	assert(api.append_job_saved(result,{kind="build",role="builder",priority=55,target=p}))
	api._step_worker(worker)
	assert(worker.travel and attempts==1)
	api._step_worker(worker)
	assert(not worker.travel and attempts==1)
	api.refresh_build_standing,core.get_native_mob_task_status = refresh,status
	api.build_material_available = build_material_available
	assert(api.create("cookclaim",p,p))
	assert(api.add_homeless_resident("cookclaim","owner","farmer"))
	assert(api.add_homeless_resident("cookclaim","other","builder"))
	local cv=api._load("cookclaim")
	cv.residents.owner.carried="default:cobble"
	cv.residents.other.carried="default:cobble"
	local cook=assert(api.append_job_saved(cv,{kind="cook",role="farmer",priority=50,target=p,
		resident="owner",phase="to_input",input_item="default:cobble",output="default:stone"}))
	assert(not api.claim("cookclaim","other",30))
	local claimed,token=api.claim("cookclaim","owner",30)
	assert(claimed and claimed.id==cook and api.release("cookclaim","owner",cook,token))
	cv=api._load("cookclaim"); cv.residents.owner.carried="default:tree"
	assert(api._save(cv) and not api.claim("cookclaim","owner",30))
	cv=api._load("cookclaim"); cv.residents.owner.carried="default:coal_lump"
	cv.jobs[1].phase="to_fuel"; cv.jobs[1].fuel_item="default:coal_lump"
	assert(api._save(cv))
	claimed,token=api.claim("cookclaim","owner",30)
	assert(claimed and claimed.id==cook and api.release("cookclaim","owner",cook,token))
	assert(api.create("soilclaim",p,p))
	assert(api.add_homeless_resident("soilclaim","owner","farmer"))
	assert(api.add_homeless_resident("soilclaim","other","farmer"))
	local sv=api._load("soilclaim")
	sv.residents.owner.carried="farming:seed_wheat"
	sv.residents.owner.inventory={"farming:hoe_wood"}
	sv.residents.other.carried="farming:seed_wheat"
	local soil=assert(api.append_job_saved(sv,{kind="prepare_soil",role="farmer",
		priority=55,target=p,resident="owner"}))
	-- Seed cargo alone must not let a resident without a hoe claim tilling.
	assert(not api.claim("soilclaim","other",30))
	claimed,token=api.claim("soilclaim","owner",30)
	if not claimed then
		local hoe = core.registered_items["farming:hoe_wood"]
		local native_state = core.native_mob_job_claim_state(sv.jobs, {}, "owner",
			sv.residents.owner, core.get_us_time()/1000000, core.get_gametime(),
			api.resident_inventory_size, nil, sv, true)
		core.log("action", "VILLAGE_HOE_DIAGNOSTIC reason=" .. tostring(token) ..
			" type=" .. tostring(hoe and hoe.type) ..
			" group=" .. tostring(hoe and hoe.groups and hoe.groups.hoe) ..
			" inv=" .. tostring(sv.residents.owner.inventory[1]) ..
			" needs_hoe=" .. tostring(native_state.needs_hoe) ..
			" tool=" .. tostring(native_state.tool and native_state.tool[1]) ..
			" resident=" .. tostring(native_state.resident and native_state.resident[1]) ..
			" cargo=" .. tostring(native_state.cargo and native_state.cargo[1]))
	end
	assert(claimed and claimed.id==soil and api.release("soilclaim","owner",soil,token))
	assert(api.create("farmreturn",p,p))
	assert(api.add_homeless_resident("farmreturn","owner","farmer"))
	local fv=api._load("farmreturn")
	fv.residents.owner.carried="farming:seed_wheat"
	assert(api.append_job_saved(fv,{kind="plant_wheat",role="farmer",target=p,
		resident="owner",returning_seed=true,return_item="farming:seed_wheat"}))
	local _, reason = api.plan_default_wheat("farmreturn")
	assert(reason=="no field", tostring(reason))
	assert(api.create("stockretry",p,p))
	assert(api.add_homeless_resident("stockretry","owner","farmer"))
	local rv=api._load("stockretry")
	local fetch=assert(api.append_job_saved(rv,{kind="fetch_wheat_seed",role="farmer",
		priority=70,target=p,actor="",resident="owner"}))
	claimed,token=api.claim("stockretry","owner",30)
	assert(claimed and claimed.id==fetch)
	local saved_find,saved_path,saved_retarget,saved_line=api.find_standing,
		core.native_mob_has_ground_path,api.retarget_work,api.line_to_node_clear
	local alternative={x=p.x+1,y=p.y,z=p.z}
	api.find_standing=function() return alternative end
	core.native_mob_has_ground_path=function() return true end
	api.line_to_node_clear=function() return true end
	api.retarget_work=function(_,target) return target.x==alternative.x end
	local route={job=claimed,village="stockretry",resident="owner",token=token}
	assert(api.refresh_stock_standing(route,{get_pos=function() return p end}))
	assert(api._load("stockretry").jobs[1].target.x==alternative.x)
	api.find_standing,core.native_mob_has_ground_path,api.retarget_work,api.line_to_node_clear=
		saved_find,saved_path,saved_retarget,saved_line
	assert(api.release("stockretry","owner",fetch,token))
	assert(api.create("wheatretry",p,p))
	assert(api.add_homeless_resident("wheatretry","owner","farmer"))
	local wv=api._load("wheatretry")
	wv.residents.owner.carried="farming:seed_wheat"
	local plant=assert(api.append_job_saved(wv,{kind="plant_wheat",role="farmer",priority=50,
		work_pos=p,target={x=p.x+1,y=p.y+1,z=p.z},area_id="field",resident="owner"}))
	claimed,token=api.claim("wheatretry","owner",30)
	assert(claimed and claimed.id==plant)
	local saved_inspect=api.inspect_default_wheat_plant_site
	local saved_find_candidate=api.find_reachable_candidate
	saved_path,saved_retarget=core.native_mob_has_ground_path,api.retarget_work
	api.inspect_default_wheat_plant_site=function() return true end
	api.find_reachable_candidate=function(_,candidates)
		for _,candidate in ipairs(candidates) do
			if candidate.x==p.x-1 then return candidate end
		end
	end
	core.native_mob_has_ground_path=function() return true end
	api.retarget_work=function(_,target) return target.x==p.x-1 end
	assert(api.refresh_wheat_standing({job=claimed,village="wheatretry",resident="owner",token=token},
		{get_pos=function() return p end}))
	assert(api._load("wheatretry").jobs[1].target.x==p.x-1)
	api.inspect_default_wheat_plant_site,api.find_reachable_candidate,
		core.native_mob_has_ground_path,api.retarget_work=
		saved_inspect,saved_find_candidate,saved_path,saved_retarget
	assert(api.release("wheatretry","owner",plant,token))
	api.start_travel,api.poll_travel,api.end_travel = start,poll,finish
	api.step_defense,api.step_guard_patrol,api.recover_embedded_resident = defense,patrol,recover
	core.get_us_time = real_time
	core.log("action", "VILLAGE_RETRY_FIXTURE_PASSED " .. id)
	core.request_shutdown("retry probe finished",false,0)
end) end)
