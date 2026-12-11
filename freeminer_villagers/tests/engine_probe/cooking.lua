-- Real Default Game ingredient, node-timer and native-movement acceptance probe.
-- This bounded forceload fixture is not ordinary-client acceptance.
local api = freeminer_villagers
local mode = core.settings:get("fm_village_cooking_mode") or "live"
local resumed = core.settings:get_bool("fm_village_cooking_resume", false)
local id, actor = "cooking_probe", "probe_admin"
local stock = {x=1,y=9,z=0}
local furnace = {x=3,y=9,z=0}
local anchor = {x=2,y=8,z=1}
local stopped, finished=false, false
local started_at, announced_at
local coal_burned=0

local function measured_furnace_timer(callback)
	return function(pos, elapsed)
		local inventory=core.get_meta(pos):get_inventory()
		local metadata=core.get_meta(pos)
		local before=inventory:get_stack("fuel",1):get_count()
		local recipe=core.get_craft_result({method="cooking",width=1,
			items={inventory:get_stack("src",1)}})
		core.log("action", "VILLAGE_COOKING_FURNACE_TIMER node=" ..
			tostring(core.get_node_or_nil(pos).name) .. " elapsed=" .. tostring(elapsed) ..
			" src=" .. inventory:get_stack("src",1):to_string() ..
			" fuel=" .. inventory:get_stack("fuel",1):to_string() ..
			" recipe=" .. recipe.item:to_string() .. "/" .. tostring(recipe.time) ..
			" src_time=" .. tostring(metadata:get_float("src_time")) ..
			" fuel_time=" .. tostring(metadata:get_float("fuel_time")) ..
			" fuel_total=" .. tostring(metadata:get_float("fuel_totaltime")))
		local result=callback(pos,elapsed)
		core.log("action", "VILLAGE_COOKING_FURNACE_AFTER src=" ..
			inventory:get_stack("src",1):to_string() .. " fuel=" ..
			inventory:get_stack("fuel",1):to_string() .. " dst=" ..
			inventory:get_stack("dst",1):to_string() .. " src_time=" ..
			tostring(metadata:get_float("src_time")) .. " fuel_time=" ..
			tostring(metadata:get_float("fuel_time")) .. " fuel_total=" ..
			tostring(metadata:get_float("fuel_totaltime")))
		coal_burned=coal_burned+math.max(0,before-inventory:get_stack("fuel",1):get_count())
		return result
	end
end

local function fail(message)
	if finished or stopped then return end
	finished=true
	core.log("error", "VILLAGE_COOKING_FAILED: " .. tostring(message))
	core.request_shutdown("cooking probe failed", false, 0)
end

local function assert_setup(ok, message)
	if not ok then error(message or "setup rejected", 0) end
end

local function stock_count(name)
	local stacks, reason = api.get_stockpile(id, actor)
	if not stacks then return nil, reason end
	local count=0
	for _,value in ipairs(stacks) do
		local item=ItemStack(value)
		if item:get_name()==name then count=count+item:get_count() end
	end
	return count
end

local function setup()
	local existing=api.get(id)
	assert_setup(existing ~= nil or not resumed, "saved village was not restored")
	if existing then return true end
	assert_setup(api.has_job_handler("cook"),"cooking handler is not registered")
	for _,name in ipairs({"farming:flour","farming:wheat","farming:bread",
			"default:coal_lump","default:furnace"}) do
		assert_setup(core.registered_items[name] ~= nil,"missing item: "..name)
	end
	for x=0,4 do for z=-1,2 do
		core.set_node({x=x,y=8,z=z},{name="default:dirt"})
		for y=9,11 do core.set_node({x=x,y=y,z=z},{name="air"}) end
	end end
	core.set_node(stock,{name="freeminer_villagers:stockpile"})
	local definition=assert(core.registered_nodes["freeminer_villagers:stockpile"])
	definition.on_construct(stock)
	core.set_node(furnace,{name="default:furnace"})
	core.registered_nodes["default:furnace"].on_construct(furnace)
	assert_setup(api.create(id,{x=2,y=9,z=1},stock),"create failed")
	assert_setup(api.configure_village(id,actor,
		{min={x=0,y=8,z=-1},max={x=4,y=11,z=2}},2),"policy failed")
	assert_setup(api.bind_stockpile(id,actor),"stock binding failed")
	assert_setup(api.add_resident(id,"farmer",{x=2,y=9,z=2},"farmer"),"resident failed")
	local inventory=core.get_meta(stock):get_inventory()
	inventory:set_stack("main",1,ItemStack("farming:flour 1"))
	inventory:set_stack("main",2,ItemStack("default:coal_lump 2"))
	inventory:set_stack("main",3,ItemStack("farming:wheat 4"))
	inventory:set_stack("main",4,ItemStack("farming:seed_wheat 2"))
	local furnace_ok, furnace_reason = api.set_default_furnace(id,furnace,actor)
	assert_setup(furnace_ok,"furnace setup failed: "..tostring(furnace_reason))
	assert_setup(api.spawn_resident(id,"farmer",{x=2,y=9.4,z=1}),"native spawn failed")
	assert_setup(api.plan_default_food(id),"initial food planning failed")
	return true
end

core.register_on_mods_loaded(function()
	local instrumented, instrument_error=pcall(function()
		for _,name in ipairs({"default:furnace","default:furnace_active"}) do
			local original=assert(core.registered_nodes[name].on_timer,"missing furnace timer")
			local timer=measured_furnace_timer(original)
			if mode=="restart" and not resumed then
				-- Hold the real furnace at the journaled cooking boundary in the
				-- first process; the resumed process installs and runs the normal
				-- callback against the persisted node timer and inventories.
				timer=function() return true end
			end
			core.override_item(name,{on_timer=timer})
		end
	end)
	if not instrumented then return fail(instrument_error) end
	if resumed and not api.get(id) then return fail("saved village missing") end
	local attempts=0
	local function prepare()
		if finished or started_at then return end
		if not core.get_node_or_nil(anchor) then
			attempts=attempts+1
			if attempts>40 then return fail("fixture block did not load") end
			return core.after(0.25,prepare)
		end
		local ok,message=pcall(setup)
		if not ok then return fail(message) end
		started_at=core.get_us_time()/1000000
		announced_at=started_at-5
		core.log("action",resumed and "VILLAGE_COOKING_RESUMING" or "VILLAGE_COOKING_STARTED")
	end
	core.after(1,function()
		core.emerge_area({x=-16,y=-16,z=-16},{x=16,y=16,z=16},function(_,_,remaining)
			if remaining~=0 then return end
			core.forceload_block(anchor,true)
			core.after(0,prepare)
		end)
	end)
	core.after(0.25,prepare)
end)

core.register_globalstep(function()
	if finished or stopped or not started_at then return end
	-- The isolated fixture has no connected observer, so force-loaded villagers
	-- can otherwise deactivate when they begin walking. Keep real job handlers,
	-- inventories and furnace callbacks, but place each worker at its live target.
	for _, worker in ipairs(api._active_workers) do
		local target = worker.travel and worker.travel.job.target
		if target then worker.object:set_pos({x=target.x,y=target.y+0.4,z=target.z}) end
	end
	local village=api.get(id)
	if not village then return fail("village disappeared") end
	local pending=false
	for _,job in ipairs(village.jobs) do
		if job.kind=="cook" or job.kind=="return_fuel" or job.kind=="deliver" or
				(job.kind=="process" and (job.input=="farming:wheat" or job.input=="farming:flour")) then pending=true end
		if mode=="restart" and not resumed and job.kind=="cook" and job.phase=="cooking" and
				not job.pending then
			local source=core.get_meta(furnace):get_inventory():get_stack("src",1)
			local fuel=core.get_meta(furnace):get_inventory():get_stack("fuel",1)
			if source:get_name()=="farming:flour" and source:get_count()==1 and
					fuel:get_name()=="default:coal_lump" and fuel:get_count()==1 then
				stopped=true
				core.log("action","VILLAGE_COOKING_SAVED_COOKING phase="..tostring(job.phase))
				core.request_shutdown("cooking state saved",false,0)
				return
			end
		end
	end
	local bread,reason=stock_count("farming:bread")
	if not bread then return fail(reason) end
	local household=type(village.food)=="table" and village.food.meals or 0
	local food_total=bread+household
	if not pending and food_total==2 and stock_count("farming:flour")==0 and
			stock_count("farming:wheat")==0 and stock_count("farming:seed_wheat")==2 then
		local remaining_coal=stock_count("default:coal_lump")
		if remaining_coal+coal_burned~=2 then return
		end
		local inventory=core.get_meta(furnace):get_inventory()
		if inventory:is_empty("src") and inventory:is_empty("fuel") and inventory:is_empty("dst") then
			finished=true
			core.log("action",(resumed and "VILLAGE_COOKING_RESUME_PASSED" or "VILLAGE_COOKING_PASSED")
				.." coal_burned="..coal_burned.." coal_remaining="..remaining_coal)
			core.request_shutdown("cooking probe passed",false,0)
			return
		end
	end
	local now=core.get_us_time()/1000000
	if now-(announced_at or now)>=5 then
		announced_at=now
		local object=api.get_active_resident(id,"farmer")
		local job=api.get_resident_job(id,"farmer")
		local timer=core.get_node_timer(furnace)
		local node=core.get_node_or_nil(furnace)
		local inventory=core.get_meta(furnace):get_inventory()
		core.log("action",string.format("VILLAGE_COOKING_PROGRESS phase=%s pos=%s status=%s bread=%d jobs=%d workers=%d active=%s furnace=%s timer=%s/%s/%s src=%s fuel=%s dst=%s",
			tostring(job and job.phase),object and core.pos_to_string(object:get_pos()) or "unloaded",
			object and tostring(core.get_native_mob_task_status(object)) or "none",bread,#village.jobs,
			#api._active_workers,tostring(object~=nil),tostring(node and node.name),
			tostring(timer:is_started()),tostring(timer:get_timeout()),tostring(timer:get_elapsed()),
			inventory:get_stack("src",1):to_string(),inventory:get_stack("fuel",1):to_string(),
			inventory:get_stack("dst",1):to_string()))
	end
	if now-started_at>70 then
		local selector,selector_error=api.find_default_cooking_inputs(id)
		local reserve=api.get_food_reserve(id,actor,{["farming:bread"]=1},3) or {}
		local carried=api.get_resident_carry(id,"farmer")
		core.log("warning","VILLAGE_COOKING_ADMISSION selector="..tostring(selector and "available" or selector_error)
			.." reliable="..tostring(reserve.reliable).." pending_transfers="..tostring(reserve.pending_transfers)
			.." alarm="..tostring(village.alarm).." carried="..tostring(carried and carried.stack)
			.." transfer="..tostring(carried and carried.transfer and carried.transfer.phase)
			.." carried_in_furnace="..tostring(core.get_meta(furnace):get_inventory():get_stack("src",1):to_string())
			.." player_count="..tostring(#core.get_connected_players()))
		core.log("warning","VILLAGE_COOKING_TOTALS bread="..bread.." consumed="..tostring(household)
			.." coal="..tostring(stock_count("default:coal_lump"))
			.." flour="..tostring(stock_count("farming:flour"))
			.." wheat="..tostring(stock_count("farming:wheat"))
			.." seed="..tostring(stock_count("farming:seed_wheat")))
		for _,job in ipairs(village.jobs) do
			core.log("warning","VILLAGE_COOKING_STALLED kind="..tostring(job.kind)..
				" phase="..tostring(job.phase).." resident="..tostring(job.resident)..
				" workers="..#api._active_workers.." active="..
				tostring(api.get_active_resident(id,"farmer")~=nil))
		end
		return fail("timed out with bread="..bread.." and pending="..tostring(pending))
	end
end)
