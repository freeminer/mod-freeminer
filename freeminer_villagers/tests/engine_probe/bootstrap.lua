-- Exercise real stockpile-only startup, native workers and construction.
local api = freeminer_villagers
local center = {x=0,y=1009,z=0}
local elapsed, report, planner_elapsed = 0, 0, 0
local scratch = core.settings:get_bool("fm_village_bootstrap_scratch_probe", false)
local full = scratch or core.settings:get_bool("fm_village_bootstrap_full", false)
local dug = {logs=0,stone=0,seeds=0}
local clear_only = core.settings:get_bool("fm_village_bootstrap_clear_probe", false)
local all_homes = core.settings:get_bool("fm_village_bootstrap_all_homes_probe", false)
local home_only = all_homes or core.settings:get_bool("fm_village_bootstrap_home_probe", false)
local food_only = core.settings:get_bool("fm_village_bootstrap_food_probe", false)
local ready, finished, cleared, food_bread_at = false, false, 0, nil

local function stop(ok, message)
	if finished then return end
	finished = true
	core.log(ok and "action" or "error", (ok and "VILLAGE_BOOTSTRAP_PASSED " or
			"VILLAGE_BOOTSTRAP_FAILED ") .. message)
	core.request_shutdown("bootstrap probe finished", false, 0)
end

core.register_on_mods_loaded(function()
	if not scratch then return end
	for _,name in ipairs({"plan_lumber","plan_default_gather","plan_default_wheat",
			"plan_default_water_fetch","plan_mining_supplies","plan_material_processing"}) do
		local original=api[name]
		if original then
			local previous
			api[name]=function(...)
				local job,reason=original(...)
				local current=tostring(job)..":"..tostring(reason)
				if job or reason ~= previous then
					previous=reason
					core.log("action","VILLAGE_SCRATCH_PLANNER "..name.." job="..tostring(job).." reason="..tostring(reason))
				end
				return job,reason
			end
		end
	end
	local original=api.queue_gather
	api.queue_gather=function(id,area,pos,standing,name,...)
		local job,reason=original(id,area,pos,standing,name,...)
		if not job then core.log("action","VILLAGE_SCRATCH_GATHER "..name.." reason="..tostring(reason).." area="..area) end
		return job,reason
	end
	local previous
	local original_retarget=api.retarget_work
	api.retarget_work=function(object,target,village_id,resident_id,...)
		local result=original_retarget(object,target,village_id,resident_id,...)
		local current=api.get_resident_job(village_id,resident_id)
		core.log("action","VILLAGE_SCRATCH_RETARGET accepted="..tostring(result).." kind="..tostring(current and current.kind)..
			" phase="..tostring(current and current.harvest_phase).." target="..core.pos_to_string(target))
		return result
	end
	local original_start=api.start_travel
	api.start_travel=function(village_id,resident_id,...)
		local travel,reason,job=original_start(village_id,resident_id,...)
		job=travel and travel.job or job
		if travel or reason ~= previous then
			previous=reason
			core.log("action","VILLAGE_SCRATCH_TRAVEL "..resident_id.." assigned="..tostring(travel~=nil)..
				" kind="..tostring(job and job.kind).." reason="..tostring(reason)..
				" target="..tostring(job and job.target and core.pos_to_string(job.target)))
		end
		return travel,reason,job
	end
	core.register_on_dignode(function(pos,node,digger)
		if digger and not digger:is_player() then
			core.log("action","VILLAGE_SCRATCH_DUG "..node.name.." at "..core.pos_to_string(pos))
		end
	end)
	local original_pickup=api.pickup_dropped_item
	api.pickup_dropped_item=function(...)
		local ok,reason=original_pickup(...)
		local village,resident_id,job_id=...
		local current=api.get_resident_job(village,resident_id)
		local carry=api.get_resident_carry(village,resident_id)
		core.log("action","VILLAGE_SCRATCH_PICKUP accepted="..tostring(ok).." reason="..tostring(reason)..
			" resident="..tostring(resident_id).." job="..tostring(job_id).." kind="..tostring(current and current.kind)..
			" phase="..tostring(current and current.harvest_phase).." carry="..tostring(carry and carry.stack))
		return ok,reason
	end
end)

core.register_on_mods_loaded(function()
	if full or food_only then
		-- Isolate the food cycle; the normal startup fixture covers homes and
		-- paths, whose accelerated build jobs would otherwise monopolize stock.
		api.plan_default_housing = function() end
		api.plan_bootstrap_paths = function() end
		local pickup = api.pickup_dropped_item
		api.pickup_dropped_item = function(...)
			local ok, reason = pickup(...)
			if not ok then
				local args = {...}
				local object, worker = args[6], api.get_active_resident(args[1], args[2])
				local p, w = object and object:get_pos(), worker and worker:get_pos()
				local first
				if p and w then for hit in core.raycast(w,p,false,false) do first=hit; break end end
				local los_blocked
				if p and w then local _, blocked = core.line_of_sight(w,p); los_blocked = blocked end
				core.log("warning", "VILLAGE_BOOTSTRAP_PICKUP_REJECTED " .. tostring(reason) ..
						" item=" .. tostring(p and core.pos_to_string(p)) .. " worker=" ..
						tostring(w and core.pos_to_string(w)) .. " hit=" ..
						tostring(first and first.type) .. ":" ..
						tostring(first and first.under and core.pos_to_string(first.under)) ..
						" los=" .. tostring(los_blocked and core.pos_to_string(los_blocked)))
			end
			return ok, reason
		end
	end
	if clear_only then
		local original = api.perform_managed_harvest
		local previous
		api.perform_managed_harvest = function(job, object, village_id, resident_id, lease)
			local result = original(job, object, village_id, resident_id, lease)
			local details = resident_id .. ":" .. tostring(result)
			if details ~= previous then
				previous = details
				core.log("action", "VILLAGE_BOOTSTRAP_HARVEST " .. details)
			end
			return result
		end
	end
	if full or clear_only then core.register_on_dignode(function(pos, node, digger)
		if scratch and digger and not digger:is_player() then
			if node.name == "default:tree" then dug.logs=dug.logs+1 end
			if node.name == "default:stone" then dug.stone=dug.stone+1 end
			if node.name == "farming:seed_wheat" then dug.seeds=dug.seeds+1 end
		end
		if node.name == "default:grass_1" and pos.y == 1009 and
				((pos.z == 6 and (pos.x == 0 or pos.x == 1)) or
				(pos.z == 0 and (pos.x == 6 or pos.x == 7))) and digger and not digger:is_player() then
			cleared = cleared + 1
		end
	end) end
	core.after(0, function()
		core.emerge_area({x=-16,y=1000,z=-16}, {x=16,y=1016,z=16}, function(_, _, remaining)
			if remaining ~= 0 or ready then return end
			ready = true
			for _, x in ipairs({-8,8}) do for _, z in ipairs({-8,8}) do
				core.forceload_block({x=x,y=1009,z=z}, true)
			end end
			for x=-12,12 do for z=-12,12 do
				core.set_node({x=x,y=1007,z=z}, {name="default:dirt"})
				core.set_node({x=x,y=1008,z=z}, {name="default:dirt_with_grass"})
				for y=1009,1013 do core.set_node({x=x,y=y,z=z}, {name="air"}) end
			end end
			if full or clear_only then
				if scratch then
					-- Give the scratch village a realistic, continuous stone seam
					-- under its starter soil, so a failed quarry site can expand
					-- and the miner has room to cut a reachable descent.
					for x=-12,12 do for z=-12,12 do
						for y=999,1006 do
							core.set_node({x=x,y=y,z=z},{name="default:stone"})
						end
					end end
				-- Keep the starter surface, but leave a broad exposed seam just
				-- outside it so the quarry planner tests real overburden removal.
				for x=-12,-8 do for z=-4,0 do
					for y=1007,1008 do core.set_node({x=x,y=y,z=z},{name="default:stone"}) end
				end end
					for y=1009,1011 do core.set_node({x=-8,y=y,z=-8},{name="default:tree"}) end
					for x=-12,-8 do for z=-4,0 do for y=1006,1008 do
						core.set_node({x=x,y=y,z=z},{name="default:stone"})
					end end end
					core.set_node({x=-10,y=1008,z=0},{name="default:stone_with_coal"})
					core.set_node({x=5,y=1009,z=0},{name="default:water_source"})
					core.set_node({x=3,y=1009,z=1},{name="farming:seed_wheat"})
				end
				core.set_node({x=0,y=1009,z=6}, {name="default:grass_1"})
				core.set_node({x=1,y=1009,z=6}, {name="default:grass_1"})
				core.set_node({x=6,y=1009,z=0}, {name="default:grass_1"})
				core.set_node({x=7,y=1009,z=0}, {name="default:grass_1"})
			end
			local pos, err = api.force_auto_village("bootstrap_probe", {x=0,y=1009,z=0,exact=true})
			if not pos then return stop(false, "creation: " .. tostring(err)) end
			if scratch then
				local inventory=core.get_meta(pos):get_inventory()
				inventory:set_list("main",{})
				for slot,item in ipairs({"default:pick_wood 1","farming:hoe_wood 1",
						"default:sapling 2","farming:bread 6","farming:seed_wheat 6"}) do
					inventory:set_stack("main",slot,ItemStack(item))
				end
				core.log("action","VILLAGE_SCRATCH_STARTED stock=only_tools_saplings_and_food")
			end
			if clear_only then
				local plot = {x=6,y=1009,z=0}
				local bounds = api.get_template_bounds("starter_house",0)
				if not api.start_bootstrap_clearance("bootstrap_probe", plot, "starter_house", bounds) then
					return stop(false, "clearance was not admitted")
				end
				local village = api._load("bootstrap_probe")
				village.stockpile_start = false
				api._save(village)
			elseif home_only then
				local village = api._load("bootstrap_probe")
				village.stockpile_start = false
				api._save(village)
			elseif food_only then
				core.get_meta(pos):get_inventory():remove_item("main", "farming:bread 99")
				core.set_timeofday(0.25)
			end
			core.log("action", "VILLAGE_BOOTSTRAP_STARTED " .. core.pos_to_string(pos))
		end)
	end)
end)

core.register_globalstep(function(dtime)
	if not ready or finished then return end
	elapsed = elapsed + dtime
	report = report + dtime
	if full or clear_only or home_only or food_only then
		planner_elapsed = planner_elapsed + dtime
		if home_only or food_only then
			-- Accelerate only travel in this fixture; construction, inventory,
			-- bed placement and callbacks still run through the normal jobs.
			for _, worker in ipairs(api._active_workers) do
				local target = worker.travel and worker.travel.job.target
				if target then worker.object:set_pos({x=target.x,y=math.max(center.y+0.4,target.y+0.4),z=target.z}) end
			end
		end
		if planner_elapsed >= ((home_only or food_only) and 0.5 or 2) then
			planner_elapsed = 0
			if clear_only then
				api.advance_bootstrap_clearance("bootstrap_probe")
			elseif home_only then
				api.plan_build("bootstrap_probe")
				api.assign_homeless_beds("bootstrap_probe")
				api.plan_default_housing("bootstrap_probe")
			elseif food_only then
				api.plan_build("bootstrap_probe")
				api.plan_bootstrap_food("bootstrap_probe")
				api.plan_default_wheat("bootstrap_probe")
				api.plan_default_wheat_harvest("bootstrap_probe")
				api.plan_default_food("bootstrap_probe")
				api.plan_material_processing("bootstrap_probe")
			else
				api.plan_build("bootstrap_probe")
				api.assign_homeless_beds("bootstrap_probe")
				api.plan_bootstrap_food("bootstrap_probe")
				api.plan_bootstrap_paths("bootstrap_probe")
				api.plan_default_housing("bootstrap_probe")
			end
		end
	end
	local village = api.get("bootstrap_probe")
	if not village then return stop(false, "village disappeared") end
	if clear_only and cleared >= 2 and not village.bootstrap_clearance then
		return stop(true, "residents cleared both plants and finished the clearance plan")
	end
	if home_only then
		local completed, assigned = 0, 0
		for _, project in pairs(village.projects or {}) do
			if project.template == "starter_house" and project.complete then completed = completed + 1 end
		end
		for _, bed in pairs(village.beds or {}) do
			if bed.resident and village.residents[bed.resident] and village.residents[bed.resident].bed then
				assigned = assigned + 1
			end
		end
		local required = all_homes and 3 or 1
		if completed >= required and assigned >= required then
			return stop(true, required .. " houses completed and beds assigned; travel accelerated")
		end
	end
	if food_only then
		local soil_abm
		for _, abm in pairs(core.registered_abms) do if abm.label == "Farming soil" then soil_abm = abm; break end end
		if not soil_abm then return stop(false, "farming soil ABM missing") end
		for _, area in ipairs(village.resource_areas or {}) do
			if area.kind == "field" then
				for x=area.min.x,area.max.x do for z=area.min.z,area.max.z do
					local p = {x=x,y=area.min.y,z=z}
					local node = core.get_node_or_nil(p)
					if node and core.get_item_group(node.name,"field")>0 then soil_abm.action(p,node) end
					local crop = {x=x,y=area.min.y+1,z=z}
					local plant = core.get_node_or_nil(crop)
					if plant and (plant.name == "farming:seed_wheat" or plant.name:match("^farming:wheat_[1-7]$")) then
						local timer = core.get_node_timer(crop)
						if timer:is_started() then timer:set(timer:get_timeout(),timer:get_elapsed()*16) end
					end
				end end
			end
		end
		local stock = core.get_meta(village.stockpile):get_inventory()
		if stock:contains_item("main", "farming:bread 1") then
			food_bread_at = food_bread_at or elapsed
			local missing = false
			for _, job in ipairs(village.jobs or {}) do
				if job.kind == "gather" and job.harvest_phase == "harvested" and job.source_guid and
						job.source_guid ~= "" then
					local found = false
					for _, object in ipairs(core.get_objects_inside_radius(job.work_pos, 2.5)) do
						if object:get_guid() == job.source_guid then found = true; break end
					end
					if not found then missing = true; break end
				end
			end
			if elapsed-food_bread_at >= 5 and not missing then
				return stop(true, "wheat grown, processed and cooked without orphaned drops; travel and growth accelerated")
			end
		end
	end
	if report >= 10 then
		report = 0
		local projects = {}
		for _, project in pairs(village.projects or {}) do
			projects[#projects+1] = project.template .. ":" .. tostring(project.next_step) ..
				":" .. tostring(project.complete)
		end
		local workers = {}
		for _, worker in ipairs(api._active_workers) do
			local p = worker.object:get_pos()
			local resident = village.residents[worker.resident]
			local info = core.get_native_mob_info(worker.object) or {}
			workers[#workers+1] = worker.resident .. ":" .. tostring(p and core.pos_to_string(p)) ..
				":" .. tostring(worker.travel and core.get_native_mob_task_status(worker.object)) ..
				":carry=" .. tostring(resident and resident.carried) .. ":goal=" .. tostring(info.goal) ..
				":failure=" .. tostring(info.last_failure) .. ":job=" ..
				tostring(worker.travel and worker.travel.job.id) .. ":" ..
				tostring(worker.travel and worker.travel.job.kind)
		end
		local jobs = {}
		for _, job in ipairs(village.jobs or {}) do
			jobs[#jobs+1] = job.kind .. ":" .. tostring(job.build_phase) .. ":item=" ..
				tostring(job.build_item) .. ":area=" .. tostring(job.area_id) ..
				":adapter=" .. tostring(job.managed_adapter) .. ":expected=" ..
				tostring(job.expected and job.expected.name) .. ":drop=" ..
				tostring(job.drop_name) .. ":target=" .. tostring(job.target and core.pos_to_string(job.target)) ..
				":harvest=" .. tostring(job.harvest_phase) .. ":guid=" .. tostring(job.source_guid) ..
				":plant=" .. tostring(job.plant_phase) .. ":resident=" .. tostring(job.resident)
		end
		local areas = {}
		for _, area in ipairs(village.resource_areas or {}) do
			local label = area.kind
			if area.kind == "field" then
				local stats = {soil=0,wet=0,crop=0,light=0}
				for x=area.min.x,area.max.x do for z=area.min.z,area.max.z do
					local ground={x=x,y=area.min.y,z=z}
					local crop={x=x,y=area.min.y+1,z=z}
					local node, plant=core.get_node_or_nil(ground),core.get_node_or_nil(crop)
					if node and core.get_item_group(node.name,"soil")==1 then stats.soil=stats.soil+1 end
					if node and core.get_item_group(node.name,"wet")>0 then stats.wet=stats.wet+1 end
					if plant and (plant.name=="farming:seed_wheat" or plant.name:match("^farming:wheat_")) then stats.crop=stats.crop+1 end
					stats.light=math.max(stats.light,core.get_node_light(crop) or 0)
				end end
				label=label..":"..stats.soil..":"..stats.wet..":"..stats.crop..":light="..stats.light
			end
			areas[#areas+1] = label
		end

		core.log("action", "VILLAGE_BOOTSTRAP_PROGRESS elapsed=" .. math.floor(elapsed) ..
				" workers=" .. #api._active_workers .. " furnace=" .. tostring(village.furnace ~= nil) ..
				" jobs=" .. #(village.jobs or {}) .. " projects=" .. table.concat(projects, ",") ..
				" worker_details=" .. table.concat(workers, ";") .. " job_details=" .. table.concat(jobs, ";") ..
				" areas=" .. table.concat(areas, ","))
	end
	if scratch and dug.logs>=1 and dug.stone>=1 and dug.seeds>=1 then
		for _,project in pairs(village.projects or {}) do
			if project.complete and (project.template=="starter_house" or
					project.template=="starter_house_stairs") then
				for _,bed in pairs(village.beds or {}) do
					if bed.usable and bed.resident then
						return stop(true,string.format("gathered logs=%d stone=%d seeds=%d and built a staffed home",dug.logs,dug.stone,dug.seeds))
					end
				end
			end
		end
	end
	local cistern, road, lighting, house
	for _, project in pairs(village.projects or {}) do
		if project.template == "bootstrap_cistern" and project.complete then cistern = project end
		if project.template == "starter_path" and project.complete then road = project end
		if project.template == "starter_lighting" and project.complete then lighting = project end
		if project.template == "starter_house" and (project.complete or (project.next_step or 0)>1) then house = project end
	end
	local field = false
	for _, area in ipairs(village.resource_areas or {}) do if area.kind == "field" then field = true end end
	if not food_only and not scratch and village.furnace and cistern and field and (not full or (road and lighting and house and cleared >= 2)) then
		local source = core.get_node_or_nil(cistern.origin)
		if not source or source.name ~= "default:water_source" then return stop(false, "cistern source missing") end
		return stop(true, full and "furnace, cistern, road and lights completed; plants cleared; house started" or
				"furnace and cistern completed and field assigned")
	end
	if elapsed >= ((full or home_only or food_only) and 420 or 230) then
		stop(false,"timed out before bootstrap construction; digs="..dug.logs.."/"..dug.stone.."/"..dug.seeds)
	end
end)
