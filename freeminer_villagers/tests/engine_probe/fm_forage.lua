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
	for _,name in ipairs({"plan_default_housing","plan_bootstrap_food","plan_default_wheat",
			"plan_default_wheat_harvest","plan_default_food","plan_bootstrap_paths"}) do
		api[name]=function() end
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
		core.log("action","VILLAGE_FORAGE_PROGRESS elapsed="..math.floor(elapsed)..
				" areas="..core.serialize(v and v.resource_areas).." jobs="..core.serialize(v and v.jobs))
	end
	if elapsed>180 then stop(false,"timed out before apple delivery") end
end)
