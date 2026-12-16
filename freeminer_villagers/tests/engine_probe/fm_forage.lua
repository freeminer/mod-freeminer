-- Exercise discovery, natural-node digging, pickup and delivery with real workers.
local api=freeminer_villagers
local center={x=0,y=1009,z=0}
local ready,elapsed,finished=false,0,false
local function stop(ok,why)
	if finished then return end
	finished=true
	core.log(ok and "action" or "error",(ok and "VILLAGE_FORAGE_PASSED " or
			"VILLAGE_FORAGE_FAILED ")..why)
	core.request_shutdown("forage probe finished",false,0)
end
core.register_on_mods_loaded(function()
	-- Keep this fixture focused on forage; the normal planners run in other probes.
	if core.settings:get_bool("fm_village_forage_lua_scheduler",false) then
		core.native_mob_schedule_workers=nil
		core.log("action","VILLAGE_FORAGE_LUA_SCHEDULER")
	end
	for _,name in ipairs({"plan_default_housing","plan_bootstrap_food","plan_default_wheat",
			"plan_default_wheat_harvest","plan_default_food","plan_bootstrap_paths"}) do
		api[name]=function() end
	end
	local survey_resource_area=api.survey_resource_area
	api.survey_resource_area=function(village_id,area_id,node_names,cursor,limit)
		local result,err=survey_resource_area(village_id,area_id,node_names,cursor,limit)
		if area_id=="auto_forage" then
			core.log("action","VILLAGE_FORAGE_SURVEY cursor="..tostring(cursor)..
				" names="..core.serialize(node_names).." result="..
				core.serialize(result and result.matches).." next="..
				tostring(result and result.next_cursor).." error="..tostring(err))
		end
		return result,err
	end
	local plan_default_gather=api.plan_default_gather
	api.plan_default_gather=function(village_id,...)
		local job,reason=plan_default_gather(village_id,...)
		core.log("action","VILLAGE_FORAGE_GATHER result="..tostring(job)..
			" reason="..tostring(reason))
		return job,reason
	end
	local queue_gather=api.queue_gather
	api.queue_gather=function(village_id,area_id,...)
		local job,reason=queue_gather(village_id,area_id,...)
		if area_id=="auto_forage" then
			core.log("action","VILLAGE_FORAGE_QUEUE result="..tostring(job)..
				" reason="..tostring(reason))
		end
		return job,reason
	end
	local find_reachable_standing=api.find_reachable_standing
	if find_reachable_standing then
		api.find_reachable_standing=function(origin,work,actor,max_down,accept_feet,
				accept_candidate,max_jump,max_drop,max_radius)
			local standing,reason=find_reachable_standing(origin,work,actor,max_down,
				accept_feet,accept_candidate,max_jump,max_drop,max_radius)
			if work.x==6 and work.y==1009 and work.z==0 then
				local candidates=api.find_standing_candidates(work,actor,max_down,
					accept_feet,max_radius) or {}
				local accepted={}
				for _,candidate in ipairs(candidates) do
					local ok,result=pcall(accept_candidate,candidate)
					if ok and result then
						local site,site_error=api.inspect_resource_site("forage_probe",
							"auto_forage",work,candidate,{name="default:apple"})
						accepted[#accepted+1]={pos=candidate,site=site and site.name,
							error=site_error}
					end
				end
				core.log("action","VILLAGE_FORAGE_ROUTE origin="..
					core.pos_to_string(origin).." work="..core.pos_to_string(work)..
					" standing="..tostring(standing and core.pos_to_string(standing))..
					" candidates="..#candidates.." accepted="..
					core.serialize(accepted).." reason="..tostring(reason))
			end
			return standing,reason
		end
	end
	core.after(0,function()
		core.emerge_area({x=-16,y=1000,z=-16},{x=16,y=1016,z=16},function(_,_,remaining)
			if remaining~=0 or ready then return end
			ready=true
			for _,x in ipairs({-8,8}) do for _,z in ipairs({-8,8}) do
				core.forceload_block({x=x,y=1009,z=z},true)
			end end
			for x=-12,12 do for z=-12,12 do
				core.set_node({x=x,y=1007,z=z},{name="default:dirt"})
				core.set_node({x=x,y=1008,z=z},{name="default:dirt_with_grass"})
				for y=1009,1013 do core.set_node({x=x,y=y,z=z},{name="air"}) end
			end end
			local p,err=api.force_auto_village("forage_probe",{x=0,y=1009,z=0,exact=true})
			if not p then return stop(false,"creation: "..tostring(err)) end
			local inv=core.get_meta(p):get_inventory()
			for i,stack in ipairs(inv:get_list("main")) do
				if api._meal_values[stack:get_name()] then inv:set_stack("main",i,ItemStack("")) end
			end
			core.set_node({x=6,y=1009,z=0},{name="default:apple"})
			core.log("action","VILLAGE_FORAGE_STARTED")
		end)
	end)
end)
local next_report=10
core.register_globalstep(function(dtime)
	if not ready or finished then return end
	elapsed=elapsed+dtime
	local stock=api.get_stockpile("forage_probe", "__freeminer_village__")
	for _,value in ipairs(stock or {}) do
		if ItemStack(value):get_name()=="default:apple" then return stop(true,"apple delivered to stockpile") end
	end
	if elapsed>=next_report then
		next_report=next_report+10
		local v=api.get("forage_probe")
		local apple=core.get_node_or_nil({x=6,y=1009,z=0})
		local apple_shortage
		for _,shortage in ipairs(api.get_stock_shortages("forage_probe",
				"__freeminer_village__") or {}) do
			if shortage.name=="default:apple" then apple_shortage=shortage; break end
		end
		local forage_area
		for _,area in ipairs(v and v.resource_areas or {}) do
			if area.id=="auto_forage" then forage_area=area; break end
		end
		local apple_survey=forage_area and api.survey_resource_area("forage_probe",
			"auto_forage",{"default:apple"},0,64)
		core.log("action","VILLAGE_FORAGE_PROGRESS elapsed="..math.floor(elapsed)..
				" areas="..core.serialize(v and v.resource_areas).." apple="..
				tostring(apple and apple.name).." target="..tostring(v and v.stock_targets and
				v.stock_targets["default:apple"] and
				(v.stock_targets["default:apple"].base or 0) +
				(v.stock_targets["default:apple"].per_resident or 0)*3)..
				" shortage="..core.serialize(apple_shortage).." survey="..
				core.serialize(apple_survey and apple_survey.matches).." jobs="..
				core.serialize(v and v.jobs))
	end
	if elapsed>180 then stop(false,"timed out before apple delivery") end
end)
