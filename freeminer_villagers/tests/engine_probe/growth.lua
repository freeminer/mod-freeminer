-- A self-supply fixture: no initial wheat, flour, bread or logs enter the stock.
-- Native callbacks own every growth transition. Timers are accelerated, so
-- this is not real-time crop-growth or natural weather testing.
local api = freeminer_villagers
local resumed = core.settings:get_bool("fm_village_growth_resume", false)
local require_client = core.settings:get_bool("fm_village_growth_client", false)
local growth_mode = core.settings:get("fm_village_growth_mode")
local pending_replay = growth_mode == "replay"
local sapling_only = growth_mode == "sapling"
local id, actor = "growth_probe", "probe_admin"
local test_resident = "farmer"
local storage = core.get_mod_storage()
local fixture_y = 1008
local stock = {x=1,y=fixture_y+1,z=0}
local furnace = {x=3,y=fixture_y+1,z=0}
local tree = {x=-3,y=fixture_y+1,z=1}
local anchor = {x=2,y=fixture_y,z=1}
local soils = {
	{x=2,y=fixture_y,z=2},{x=3,y=fixture_y,z=2},
	{x=4,y=fixture_y,z=2},{x=2,y=fixture_y,z=3},
}
local started_at, announced_at, world_ready, prepared, stopped, finished, client_joined
local tree_growth_started
local acceleration = 16

local function fail(message)
	if finished or stopped then return end
	finished=true
	core.log("error","VILLAGE_GROWTH_FAILED: "..tostring(message))
	core.request_shutdown("growth probe failed",false,0)
end

local function setup_assert(ok,message)
	if not ok then error(message or "setup failed",0) end
end

local function count(name,change)
	local value=tonumber(storage:get_string("growth_"..name)) or 0
	if change then
		value=value+change
		storage:set_string("growth_"..name,tostring(value))
	end
	return value
end

local function stock_count(name)
	local slots,reason=api.get_stockpile(id,actor)
	if not slots then return nil,reason end
	local total=0
	for _,value in ipairs(slots) do
		local stack=ItemStack(value)
		if stack:get_name()==name then total=total+stack:get_count() end
	end
	return total
end

local function field_index(pos)
	for index,soil in ipairs(soils) do
		if pos.x==soil.x and pos.z==soil.z and pos.y==soil.y+1 then return index end
	end
end

local function instrument()
	-- Count actual native growth transitions. In particular, an accelerated
	-- timer cannot count as passing a farming stage that failed light/soil checks.
	for _,name in ipairs({"farming:seed_wheat","farming:wheat_1","farming:wheat_2",
			"farming:wheat_3","farming:wheat_4","farming:wheat_5","farming:wheat_6",
			"farming:wheat_7"}) do
		local original=assert(core.registered_nodes[name].on_timer,"missing farming timer")
		core.override_item(name,{on_timer=function(pos,elapsed,...)
			local before=core.get_node_or_nil(pos)
			local result=original(pos,elapsed,...)
			local after=core.get_node_or_nil(pos)
			if before and after and field_index(pos) and before.name~=after.name and
					after.name:match("^farming:wheat_%d$") then count("growth",1) end
			return result
		end})
	end
	local sapling_timer=assert(core.registered_nodes["default:sapling"].on_timer,
		"missing default sapling timer")
	core.override_item("default:sapling",{on_timer=function(pos,elapsed,...)
		local before=core.get_node_or_nil(pos)
		local result=sapling_timer(pos,elapsed,...)
		local after=core.get_node_or_nil(pos)
		if pos.x==tree.x and pos.y==tree.y and pos.z==tree.z then
			count("sapling_timer",1)
			if after and after.name=="default:tree" then count("sapling_grew",1) end
			core.log("action","VILLAGE_GROWTH_SAPLING_CALLBACK before="..
				tostring(before and before.name).." after="..tostring(after and after.name)..
				" result="..tostring(result).." count="..count("sapling_timer"))
		end
		return result
	end})
	core.register_on_dignode(function(pos,node,digger)
		if digger~=api.get_active_resident(id,test_resident) then return end
		if node.name=="farming:wheat_8" and field_index(pos) then
			count("wheat",1)
		elseif node.name=="default:tree" and pos.x==tree.x and pos.z==tree.z and
				(pos.y==tree.y or pos.y==tree.y+1) then
			count("logs",1)
		end
	end)
	local definition=assert(core.registered_native_mobs["freeminer_villagers:villager"])
	local activate,deactivate=definition.on_activate,definition.on_deactivate
	definition.on_activate=function(self,...)
		local result=activate(self,...)
		core.log("action","VILLAGE_GROWTH_NATIVE_ACTIVATE workers="..#api._active_workers..
			" registered="..tostring(api.get_active_resident(id,test_resident)~=nil))
		return result
	end
	definition.on_deactivate=function(self,...)
		local pos=self.object:get_pos()
		core.log("action","VILLAGE_GROWTH_NATIVE_DEACTIVATE_POSITION "..
			tostring(pos and core.pos_to_string(pos)))
		local result=deactivate(self,...)
		core.log("action","VILLAGE_GROWTH_NATIVE_DEACTIVATE workers="..#api._active_workers..
			" registered="..tostring(api.get_active_resident(id,test_resident)~=nil)..
			" removal="..tostring(...))
		return result
	end
	for _,name in ipairs({"default:furnace","default:furnace_active"}) do
		local original=assert(core.registered_nodes[name].on_timer,"missing furnace timer")
		core.override_item(name,{on_timer=function(pos,elapsed,...)
			local before=core.get_meta(pos):get_inventory():get_stack("fuel",1)
			local result=original(pos,elapsed,...)
			local after=core.get_meta(pos):get_inventory():get_stack("fuel",1)
			if before:get_name()=="default:tree" and after:get_count()<before:get_count() then
				count("fuel",before:get_count()-after:get_count())
			end
			return result
		end})
	end
end

local reported_retargets={}
local original_retarget_work=api.retarget_work
api.retarget_work=function(object,target,village_id,resident_id)
	local before=core.get_native_mob_task_status(object)
	local result=original_retarget_work(object,target,village_id,resident_id)
	if not reported_retargets[resident_id..core.pos_to_string(target)] or not result then
		reported_retargets[resident_id..core.pos_to_string(target)]=true
		core.log("action","VILLAGE_GROWTH_RETARGET resident="..resident_id..
			" target="..core.pos_to_string(target).." before="..tostring(before)..
			" after="..tostring(core.get_native_mob_task_status(object)).." result="..tostring(result))
	end
	return result
end

local function probe_itemstrings(values)
	local result={}
	for _,value in ipairs(values) do
		local ok,text=pcall(function() return type(value).."="..ItemStack(value):to_string() end)
		result[#result+1]=ok and text or (type(value).."=<unreadable>")
	end
	return table.concat(result,";")
end

local reported_drop_mismatches={}
local original_disperse=api.disperse_harvest
api.disperse_harvest=function(village_id,resident_id,lease,before,drops,successors,...)
	local expected=probe_itemstrings(drops)
	local success,reason=original_disperse(village_id,resident_id,lease,before,drops,successors,...)
	if not success and not reported_drop_mismatches[lease.job_id] then
		reported_drop_mismatches[lease.job_id]=true
		local village=api.get(village_id)
		local work
		for _,job in ipairs(village and village.jobs or {}) do
			if job.id==lease.job_id then work=job.work_pos break end
		end
		local actual={}
		for _,object in ipairs(work and core.get_objects_inside_radius(work,2.5) or {}) do
			local entity=object:get_luaentity()
			if entity and entity.name=="__builtin:item" then
				local guid=object.get_guid and object:get_guid()
				if guid and not before[guid] then actual[#actual+1]=entity.itemstring end
			end
		end
		core.log("warning","VILLAGE_GROWTH_DROP_MISMATCH expected="..expected..
			" actual="..probe_itemstrings(actual).." reason="..tostring(reason))
	end
	return success,reason
end

local reported_travel={}
local original_start_travel=api.start_travel
api.start_travel=function(village_id,resident_id,object,duration,reach,...)
	local travel,failure,rejected=original_start_travel(village_id,resident_id,object,duration,reach,...)
	local job=travel and travel.job or rejected
	local key=tostring(job and job.id)..":"..tostring(job and job.target and core.pos_to_string(job.target))..":"..tostring(travel~=nil)
	if not reported_travel[key] then
		reported_travel[key]=true
		core.log(travel and "action" or "warning","VILLAGE_GROWTH_TRAVEL result="..
			tostring(travel and "assigned" or "rejected").." resident="..resident_id..
			" job="..tostring(job and job.id).." kind="..tostring(job and job.kind)..
			" target="..tostring(job and job.target and core.pos_to_string(job.target))..
			" reason="..tostring(failure))
	end
	return travel,failure,rejected
end

local original_poll_travel=api.poll_travel
local reported_failed_travel={}
api.poll_travel=function(travel,...)
	local status=original_poll_travel(travel,...)
	if (status=="blocked" or status=="interrupted") and travel.job and travel.job.target then
		local object=travel.object
		local pos=object and object:get_pos()
		local path=pos and type(core.native_mob_has_ground_path)=="function" and
			core.native_mob_has_ground_path(pos,travel.job.target,1,2)
		local key=travel.resident..":"..travel.job.id..":"..status..":"..
			tostring(pos and core.pos_to_string(pos))..":"..core.pos_to_string(travel.job.target)
		if not reported_failed_travel[key] then
			reported_failed_travel[key]=true
			local info=core.get_native_mob_info(object)
			local velocity=object and object.get_velocity and object:get_velocity()
			core.log("warning","VILLAGE_GROWTH_TRAVEL_FAILED status="..status..
				" job="..travel.job.id.." kind="..travel.job.kind..
				" pos="..tostring(pos and core.pos_to_string(pos))..
				" target="..core.pos_to_string(travel.job.target)..
				" work="..tostring(travel.job.work_pos and core.pos_to_string(travel.job.work_pos))..
				" ground_path="..tostring(path)..
				" native_goal="..tostring(info and info.goal)..
				" last_failure="..tostring(info and info.last_failure)..
				" velocity="..tostring(velocity and core.pos_to_string(velocity)))
		end
	end
	return status
end

local reported_pickup_rays={}
local original_raycast=core.raycast
core.raycast=function(first,last,objects,liquids,...)
	local result=original_raycast(first,last,objects,liquids,...)
	return function(...)
		local hit=result(...)
		if hit and hit.type=="node" and last and not core.line_of_sight(first,last) then
			local key=core.pos_to_string(first)..":"..core.pos_to_string(last)..
				":"..core.pos_to_string(hit.under)
			if not reported_pickup_rays[key] and first.y>fixture_y and last.y>fixture_y then
				reported_pickup_rays[key]=true
				local node=core.get_node_or_nil(hit.under)
				core.log("warning","VILLAGE_GROWTH_PICKUP_RAY from="..core.pos_to_string(first)..
					" to="..core.pos_to_string(last).." under="..core.pos_to_string(hit.under)..
					" node="..tostring(node and node.name).." distance="..tostring(vector.distance(first,last)))
			end
		end
		return hit
	end
end

local pickup_reports = {}
local function pickup_report(village_id,resident_id,job_id,status,reason)
	local key=job_id..":"..status..":"..tostring(reason)
	if pickup_reports[key] then return end
	pickup_reports[key]=true
	local village=api.get(village_id)
	if not village then return end
	local worker=api.get_active_resident(village_id,resident_id)
	local worker_pos=worker and worker:get_pos()
	local carry=api.get_resident_carry(village_id,resident_id)
	for _,job in ipairs(village.jobs) do
		if job.id==job_id and job.kind=="gather" then
			local source="none"
			if job.source_guid and job.source_guid~="" and job.work_pos then
				local objects=core.get_objects_inside_radius(job.work_pos,2.5)
				if #objects>64 then source="too_many_objects" end
				for index=1,math.min(#objects,64) do
					local object=objects[index]
					local entity=object:get_luaentity()
					if entity and entity.name=="__builtin:item" and object.get_guid and
							object:get_guid()==job.source_guid then
						local position=object.get_pos and object:get_pos()
						source=(entity.itemstring or "unknown").." at "..
							tostring(position and core.pos_to_string(position))
						if status~="accepted" and worker_pos and position then
							for hit in core.raycast(worker_pos,position,false,false) do
								source=source.." first_hit="..core.pos_to_string(hit.under)..
									" hit_type="..tostring(hit.type)
								break
							end
						end
						break
					end
				end
			end
			core.log("warning","VILLAGE_GROWTH_PICKUP status="..status.." reason="..tostring(reason)..
				" job="..job_id.." resident="..resident_id.." source="..source..
				" carry="..tostring(carry and carry.stack)..
				" transfer="..tostring(carry and carry.transfer and carry.transfer.phase)..
				" worker="..tostring(worker_pos and core.pos_to_string(worker_pos))..
				" work="..core.pos_to_string(job.work_pos))
			return
		end
	end
end

local original_pickup=api.pickup_dropped_item
api.pickup_dropped_item=function(village_id,resident_id,job_id,token,...)
	local ok,reason=original_pickup(village_id,resident_id,job_id,token,...)
	pickup_report(village_id,resident_id,job_id,ok and "accepted" or "rejected",reason)
	return ok,reason
end

local function probe_spawn_support(pos)
	local ground={}
	for _,offset in ipairs({{-.28,-.28},{.28,-.28},{-.28,.28},{.28,.28}}) do
		local below={x=math.floor(pos.x+offset[1]+.5),y=math.floor(pos.y-.9-.02+.5),
			z=math.floor(pos.z+offset[2]+.5)}
		local node=core.get_node_or_nil(below)
		ground[#ground+1]=core.pos_to_string(below).."="..(node and node.name or "unloaded")
	end
	core.log("action","VILLAGE_GROWTH_SPAWN_PROBE pos="..core.pos_to_string(pos)..
		" ground="..table.concat(ground,";"))
	return pos
end

local function setup()
	if resumed then
		setup_assert(api.get(id),"saved village is missing")
		if not pending_replay then
			setup_assert(count("wheat")>=4,"saved first harvest is missing")
		end
		return
	end
	setup_assert(not api.get(id),"fresh fixture already has a village")
	if sapling_only then
		for x=-5,5 do for z=-3,6 do
			core.set_node({x=x,y=fixture_y,z=z},{name="default:dirt"})
			for y=fixture_y+1,fixture_y+5 do core.set_node({x=x,y=y,z=z},{name="air"}) end
		end end
		core.set_node(tree,{name="default:tree"})
		core.set_node({x=tree.x,y=tree.y+1,z=tree.z},{name="default:tree"})
		core.set_node(stock,{name="freeminer_villagers:stockpile"})
		core.registered_nodes["freeminer_villagers:stockpile"].on_construct(stock)
		setup_assert(api.create(id,{x=0,y=fixture_y+1,z=2},stock),"village creation failed")
		setup_assert(api.configure_village(id,actor,
			{min={x=-5,y=fixture_y,z=-3},max={x=5,y=fixture_y+5,z=6}},1),
			"village policy failed")
		setup_assert(api.bind_stockpile(id,actor),"stockpile binding failed")
		setup_assert(api.add_homeless_resident(id,test_resident,"lumberjack"),
			"lumberjack registration failed")
		setup_assert(api.set_resource_areas(id,{{id="woodlot",kind="wood",actor=actor,
			min={x=tree.x,y=tree.y,z=tree.z},
			max={x=tree.x,y=tree.y+1,z=tree.z}}}),"woodlot setup failed")
		local inventory=core.get_meta(stock):get_inventory()
		inventory:set_stack("main",1,ItemStack("default:sapling 1"))
		setup_assert(api.queue_tree(id,"woodlot",tree,false),"tree job failed")
		core.set_timeofday(.25)
		return true
	end
	local definitions={"default:tree","default:sapling","farming:seed_wheat",
		"farming:wheat_8","farming:soil_wet","farming:bread","default:furnace"}
	for _,name in ipairs(definitions) do setup_assert(core.registered_items[name],"missing "..name) end
	for x=-5,5 do for z=-3,6 do
		core.set_node({x=x,y=fixture_y,z=z},{name="default:dirt"})
		for y=fixture_y+1,fixture_y+5 do core.set_node({x=x,y=y,z=z},{name="air"}) end
	end end
	-- Keep the irrigation source from draining into the ungenerated cell below
	-- the fixture plane before the farming probe starts.
	core.set_node({x=3,y=fixture_y-1,z=4},{name="default:dirt"})
	core.set_node({x=3,y=fixture_y,z=4},{name="default:water_source"})
	for _,soil in ipairs(soils) do core.set_node(soil,{name="farming:soil_wet"}) end
	core.set_node(tree,{name="default:tree"})
	core.set_node({x=tree.x,y=tree.y+1,z=tree.z},{name="default:tree"})
	core.set_node(stock,{name="freeminer_villagers:stockpile"})
	core.registered_nodes["freeminer_villagers:stockpile"].on_construct(stock)
	core.set_node(furnace,{name="default:furnace"})
	core.registered_nodes["default:furnace"].on_construct(furnace)
	setup_assert(api.create(id,{x=0,y=fixture_y+1,z=2},stock),"village creation failed")
	setup_assert(api.configure_village(id,actor,
		{min={x=-5,y=fixture_y,z=-3},max={x=5,y=fixture_y+5,z=6}},1),"village policy failed")
	setup_assert(api.bind_stockpile(id,actor),"stockpile binding failed")
	setup_assert(api.add_resident(id,"farmer",{x=-4,y=fixture_y+1,z=2},"farmer"),"resident failed")
	setup_assert(api.set_default_furnace(id,furnace,actor),"furnace failed")
	setup_assert(api.set_stock_targets(id,{
		["default:tree"]={base=2,per_resident=0},
		["default:sapling"]={base=1,per_resident=0},
		["farming:seed_wheat"]={base=4,per_resident=0},
	}),"stock targets failed")
	setup_assert(api.set_resource_areas(id,{
		{id="field",kind="field",actor=actor,
			min={x=2,y=fixture_y,z=2},max={x=4,y=fixture_y,z=3}},
		{id="woodlot",kind="wood",actor=actor,
			min={x=tree.x,y=tree.y,z=tree.z},max={x=tree.x,y=tree.y+1,z=tree.z}},
	}),"resource areas failed")
	local inventory=core.get_meta(stock):get_inventory()
	inventory:set_stack("main",1,ItemStack("farming:seed_wheat 4"))
	inventory:set_stack("main",2,ItemStack("default:sapling 1"))
	core.set_timeofday(.25)
	return true
end

local function activate_probe()
	if finished or stopped or prepared or (require_client and not client_joined) then return end
	if not resumed and not api.spawn_resident(id,test_resident,probe_spawn_support(
			{x=2,y=fixture_y+1.4,z=1})) then
		return fail("native spawn failed")
	end
	prepared=true
	started_at=core.get_us_time()/1000000
	core.log("action",resumed and "VILLAGE_GROWTH_RESUMING" or
		"VILLAGE_GROWTH_STARTED_TIMER_ACCELERATION=16")
end

local function accelerate_crops()
	-- Advance only the bounded fixture's crop timer clocks. All intermediate
	-- stages still pass through the original farming on_timer callbacks.
	for _,soil in ipairs(soils) do
		local pos={x=soil.x,y=soil.y+1,z=soil.z}
		local node=core.get_node_or_nil(pos)
		if node and (node.name=="farming:seed_wheat" or
				node.name:match("^farming:wheat_[1-7]$")) then
			local timer=core.get_node_timer(pos)
			if timer:is_started() then
				timer:set(timer:get_timeout(),timer:get_elapsed()*acceleration)
			end
		end
	end
end

core.register_on_mods_loaded(function()
	local ok,reason=pcall(instrument)
	if not ok then return fail(reason) end
	local attempts=0
	local function prepare()
		if prepared or stopped or finished or world_ready then return end
		if not core.get_node_or_nil(anchor) then
			attempts=attempts+1
			if attempts>120 then return fail("fixture block did not load") end
			return core.after(.25,prepare)
		end
		local setup_ok,message=pcall(setup)
		if not setup_ok then return fail(message) end
		world_ready=true
		if not require_client or client_joined then
			activate_probe()
		else
			core.log("action","VILLAGE_GROWTH_WAITING_CLIENT")
		end
	end
	core.after(1,function()
		core.emerge_area({x=-16,y=fixture_y-8,z=-16},
			{x=16,y=fixture_y+8,z=16},function(_,_,remaining)
			if remaining~=0 then return end
			for _,position in ipairs({anchor,stock,tree,{x=-4,y=fixture_y+1,z=2}}) do
				core.forceload_block(position,true)
			end
			core.after(0,prepare)
		end)
	end)
	core.after(.25,prepare)
end)

core.register_on_joinplayer(function(player)
	if not require_client or player:get_player_name()~="village_observer" then return end
	client_joined=true
	if player.set_look_horizontal then player:set_look_horizontal(math.pi) end
	activate_probe()
	core.log("action","VILLAGE_GROWTH_CLIENT_JOINED name="..player:get_player_name())
end)

core.register_on_leaveplayer(function(player)
	if require_client and player:get_player_name()=="village_observer" and not finished and not stopped then
		fail("ordinary observer disconnected")
	end
end)

local function stable_complete(village)
	for _,job in ipairs(village.jobs) do
		if job.kind~="plant_wheat" or job.plant_phase~="committed" then return false end
	end
	local resident=village.residents and village.residents.farmer
	if not resident or (resident.carried and resident.carried~="") or resident.transfer then
		return false
	end
	for _,soil in ipairs(soils) do
		local ground=core.get_node_or_nil(soil)
		local crop=core.get_node_or_nil({x=soil.x,y=soil.y+1,z=soil.z})
		if not ground or ground.name~="farming:soil_wet" or not crop or
				(crop.name~="farming:seed_wheat" and
				not crop.name:match("^farming:wheat_%d$")) then
			return false
		end
	end
	local inventory=core.get_meta(furnace):get_inventory()
	local replanted_tree=core.get_node_or_nil(tree)
	return inventory:is_empty("src") and inventory:is_empty("fuel") and
		inventory:is_empty("dst") and replanted_tree and
		(replanted_tree.name=="default:sapling" or
			(count("sapling_grew")>0 and replanted_tree.name=="default:tree"))
end

local function checkpoint(village)
	if resumed or #village.jobs>8 or count("wheat")<4 or not stable_complete(village) then
		return false
	end
	stopped=true
	core.log("action","VILLAGE_GROWTH_SAVED_FIRST_HARVEST harvested_wheat="..count("wheat")..
		" seeds="..tostring(stock_count("farming:seed_wheat"))..
		" logs="..count("logs"))
	core.request_shutdown("first harvest and replanting saved",false,0)
	return true
end

local function verify_completion(village)
	if count("wheat")~=8 or count("logs")~=2 or count("growth")<56 or
			not stable_complete(village) then return false end
	local bread,reason=stock_count("farming:bread")
	if not bread then return fail(reason) end
	local household=type(village.food)=="table" and village.food.meals or 0
	local remaining_fuel=stock_count("default:tree")
	if remaining_fuel+count("fuel")~=2 or household+bread<2 or
			stock_count("farming:flour")~=0 or stock_count("farming:wheat")~=0 or
			stock_count("farming:seed_wheat")<1 then return false end
	if not tree_growth_started then
		tree_growth_started=true
		core.get_node_timer(tree):start(.1)
		core.log("action","VILLAGE_GROWTH_SAPLING_TIMER_STARTED")
		return false
	end
	if core.get_node_or_nil(tree).name~="default:tree" then return false end
	finished=true
	local marker=require_client and "VILLAGE_GROWTH_CLIENT_PASSED" or
		(resumed and "VILLAGE_GROWTH_RESUME_PASSED" or "VILLAGE_GROWTH_PASSED")
	core.log("action",marker.." harvested_wheat=8 growth_callbacks="..count("growth")..
		" harvested_logs=2 fuel_burned="..count("fuel")..
		" fuel_remaining="..remaining_fuel.." bread="..bread.." meals="..household..
		" sapling_timer_callbacks="..count("sapling_timer")..
		" saplings_grown="..count("sapling_grew"))
	core.request_shutdown("growth probe passed",false,0)
	return true
end

local function verify_sapling_growth()
	if count("logs")<2 then return false end
	local node=core.get_node_or_nil(tree)
	if not node then return false end
	if node.name=="default:sapling" and not tree_growth_started then
		tree_growth_started=true
		local below=core.get_node_or_nil({x=tree.x,y=tree.y-1,z=tree.z})
		local can_grow=default.can_grow(tree)
		core.log("action","VILLAGE_GROWTH_SAPLING_CHECK can_grow="..tostring(can_grow)..
			" soil="..tostring(below and below.name).." light="..
			tostring(core.get_node_light(tree)).." heat="..tostring(core.get_heat(tree))..
			" humidity="..tostring(core.get_humidity(tree)).." nearby_tree="..
			tostring(core.find_node_near(tree,8,{"group:tree"}) or "none"))
		local timer=core.get_node_timer(tree)
		timer:set(.1,0)
		core.log("action","VILLAGE_GROWTH_SAPLING_TIMER_STARTED started="..
			tostring(timer:is_started()).." timeout="..tostring(timer:get_timeout())..
			" elapsed="..tostring(timer:get_elapsed()))
		-- The tree callback itself is the acceptance target; call the registered
		-- engine callback directly so this probe does not depend on clock speed.
		core.registered_nodes["default:sapling"].on_timer(tree,.1)
		return false
	end
	if node.name~="default:tree" or count("sapling_grew")==0 then return false end
	finished=true
	core.log("action","VILLAGE_GROWTH_SAPLING_CALLBACK_PASSED callbacks="..count("sapling_timer")..
		" grown="..count("sapling_grew"))
	core.request_shutdown("sapling growth probe passed",false,0)
	return true
end

core.register_globalstep(function()
	if require_client and not client_joined then accelerate_crops() end
	if finished or stopped or not prepared or not started_at then return end
	if require_client and not client_joined then return end
	accelerate_crops()
	local village=api.get(id)
	if not village then return fail("village disappeared") end
	if not resumed and not sapling_only and core.settings:get("fm_village_growth_mode")~="once" and checkpoint(village) then
		return
	end
	if sapling_only and verify_sapling_growth() then return end
	if verify_completion(village) then return end
	local now=core.get_us_time()/1000000
	if now-(announced_at or 0)>=20 then
		announced_at=now
		local job=api.get_resident_job(id,"farmer")
		local object=api.get_active_resident(id,"farmer")
		core.log("action",string.format("VILLAGE_GROWTH_PROGRESS wheat_harvested=%d growth=%d logs=%d bread=%s grain=%s fuel=%s jobs=%d phase=%s/%s workers=%d pos=%s",
			count("wheat"),count("growth"),count("logs"),tostring(stock_count("farming:bread")),
			tostring(stock_count("farming:wheat")),tostring(stock_count("default:tree")),
			#village.jobs,tostring(job and job.kind),tostring(job and
			(job.phase or job.harvest_phase or job.plant_phase)),#api._active_workers,
			object and core.pos_to_string(object:get_pos()) or "unloaded"))
		local _,stock_error=api.get_stockpile(id,actor)
		local stock_node=core.get_node_or_nil(stock)
		core.log("action","VILLAGE_GROWTH_STORAGE node="..tostring(stock_node and stock_node.name)..
			" error="..tostring(stock_error).." alarm="..tostring(village.alarm))
		for _,job in ipairs(village.jobs) do
			if job.kind == "gather" and job.harvest_phase ~= "prepared" and job.resident then
				pickup_report(id,job.resident,job.id,"waiting:"..tostring(job.harvest_phase))
			end
		end
		local carry=api.get_resident_carry(id,"farmer")
		for _,job in ipairs(village.jobs) do
			core.log("action","VILLAGE_GROWTH_JOB_STATE id="..tostring(job.id)..
				" kind="..tostring(job.kind).." adapter="..tostring(job.managed_adapter)..
				" item="..tostring(job.item)..
				" output="..tostring(job.output).." recipe="..tostring(job.recipe)..
				" work="..tostring(job.work_pos and core.pos_to_string(job.work_pos))..
				" phase="..tostring(job.harvest_phase or job.plant_phase or job.process_phase)..
				" resident="..tostring(job.resident).." harvest_owner="..tostring(job.harvest_resident)..
				" source="..tostring(job.source_guid).." drop="..tostring(job.drop_name)..
				" carried="..tostring(carry and carry.stack)..
				" transfer="..tostring(carry and carry.transfer and carry.transfer.phase))
		end
		for _,worker in ipairs(api._active_workers) do
			local travel=worker.travel
			local pos=worker.object:get_pos()
			core.log("action","VILLAGE_GROWTH_WORKER resident="..worker.resident..
				" travel="..tostring(travel and travel.job.id)..
				" target="..tostring(travel and core.pos_to_string(travel.job.target))..
				" native_status="..tostring(core.get_native_mob_task_status(worker.object))..
				" pause="..tostring(worker.pause_until).." phase="..tostring(travel and travel.phase)..
				" pos="..tostring(pos and core.pos_to_string(pos)))
		end
		local observer=core.get_player_by_name("village_observer")
		local observer_pos=observer and observer:get_pos()
		core.log("action","VILLAGE_GROWTH_OBSERVER count="..#core.get_connected_players()..
			" pos="..tostring(observer_pos and core.pos_to_string(observer_pos)))
		for _, soil in ipairs(soils) do
			local soil_node = core.get_node_or_nil(soil)
			local crop_pos = {x=soil.x,y=soil.y+1,z=soil.z}
			local crop_node = core.get_node_or_nil(crop_pos)
			local light = core.get_node_light(crop_pos, 0.5)
			local irrigated = api.default_wheat_irrigation_near(soil)
			local climate, climate_error = api.is_default_crop_climate_suitable(
				"farming:seed_wheat", crop_pos)
			local rejection
			for _, offset in ipairs({{1,0},{-1,0},{0,1},{0,-1}}) do
				local standing = {x=soil.x+offset[1],y=soil.y+1,z=soil.z+offset[2]}
				local site, site_error = api.inspect_default_wheat_plant_site(
					id, "field", soil, standing)
				if site then rejection = "accepted"; break end
				rejection = rejection or site_error
			end
			core.log("action","VILLAGE_GROWTH_FIELD_CELL soil="..core.pos_to_string(soil)..
				" node="..tostring(soil_node and soil_node.name)..
				" crop="..tostring(crop_node and crop_node.name)..
				" light="..tostring(light).." irrigated="..tostring(irrigated)..
				" climate="..tostring(climate)..":"..tostring(climate_error)..
				" reject="..tostring(rejection))
		end
	end
		if now-started_at>600 then
		core.log("warning",string.format("VILLAGE_GROWTH_STALLED wheat=%d growth=%d logs=%d fuel_burned=%d seed=%s grain=%s flour=%s fuel=%s client_joined=%s",
			count("wheat"),count("growth"),count("logs"),count("fuel"),
			tostring(stock_count("farming:seed_wheat")),tostring(stock_count("farming:wheat")),
			tostring(stock_count("farming:flour")),tostring(stock_count("default:tree")),
			tostring(client_joined)))
		for _,job in ipairs(village.jobs) do
			core.log("warning","VILLAGE_GROWTH_JOB kind="..tostring(job.kind)..
				" phase="..tostring(job.phase or job.harvest_phase or job.plant_phase)..
				" resident="..tostring(job.resident))
		end
		return fail("timed out after two native crop generations")
	end
end)
