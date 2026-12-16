-- Exercise real stockpile-only startup, native workers and construction.
local api = freeminer_villagers
local center = {x=0,y=1009,z=0}
local elapsed, report, planner_elapsed = 0, 0, 0
local scratch = core.settings:get_bool("fm_village_bootstrap_scratch_probe", false)
local continue_probe = core.settings:get_bool("fm_village_bootstrap_continue_probe", false)
local full = scratch or core.settings:get_bool("fm_village_bootstrap_full", false)
local dug = {logs=0,stone=0,seeds=0}
local clear_only = core.settings:get_bool("fm_village_bootstrap_clear_probe", false)
local all_homes = core.settings:get_bool("fm_village_bootstrap_all_homes_probe", false)
local home_only = all_homes or core.settings:get_bool("fm_village_bootstrap_home_probe", false)
local food_only = core.settings:get_bool("fm_village_bootstrap_food_probe", false)
local fast_tree_probe = core.settings:get_bool("fm_village_bootstrap_fast_tree_probe", false)
local fast_tree_timers = {}
local rough_site = core.settings:get_bool("fm_village_bootstrap_rough_probe", false)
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
					local detail = ""
					if job then
						local village = api._load("bootstrap_probe")
						for _, queued in ipairs(village and village.jobs or {}) do
							if queued.id == job then
								detail = " kind=" .. tostring(queued.kind) ..
									" resident=" .. tostring(queued.resident) ..
									" tool=" .. tostring(queued.tool) ..
									" priority=" .. tostring(queued.priority)
								break
							end
						end
					end
					core.log("action","VILLAGE_SCRATCH_PLANNER "..name.." job="..
						tostring(job)..detail.." reason="..tostring(reason))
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
	if scratch then
		local original_processing=api.plan_material_processing
		api.plan_material_processing=function(id)
			local village=api.get(id)
			local bills=api.get_build_bill(id) or {}
			local stock=api.get_stockpile(id,village and village.setup_actor or "") or {}
			local counts={}
			for _,value in ipairs(stock) do
				local stack=ItemStack(value)
				if not stack:is_empty() then
					local name=stack:get_name()
					counts[name]=(counts[name] or 0)+stack:get_count()
				end
			end
			local bill_text={}
			for _,bill in ipairs(bills) do
				local entries={"actor="..tostring(bill.actor)}
				for name,count in pairs(bill) do
					if name~="actor" and name~="project" then
						entries[#entries+1]=name.."="..tostring(count)
					end
				end
				bill_text[#bill_text+1]=table.concat(entries,",")
			end
			core.log("action","VILLAGE_SCRATCH_BILL setup_actor="..
				tostring(village and village.setup_actor).." bills="..
				table.concat(bill_text,";").." furnace_slot="..
				tostring(api.find_unreserved_stockpile_slot(id,
					village and village.setup_actor or "","default:furnace"))..
				" cobble="..tostring(counts["default:cobble"])..
				" furnace_recipe="..tostring(api.find_processing_recipe(
					{["default:cobble"]=8},"default:furnace")~=nil))
			return original_processing(id)
		end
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
	if food_only then
		-- Isolate the food cycle; the normal startup fixture covers homes and
		-- paths, whose accelerated build jobs would otherwise monopolize stock.
		api.plan_default_housing = function() end
		api.plan_bootstrap_paths = function() end
		if food_only then
			local last_build_queue, last_build_material, last_travel = {}, {}, {}
			local original_queue_build = api.queue_build
			api.queue_build = function(village_id, project_id, ...)
				local job, reason = original_queue_build(village_id, project_id, ...)
				local village = api.get(village_id)
				local project = village and village.projects and
					village.projects[tostring(project_id)]
				local step_index = project and (project.next_step or project.repair_scan)
				local template = project and api._project_template and
					api._project_template(project)
				local step = template and step_index and template.steps[step_index]
				local work = step and {x=project.origin.x+step.pos.x,
					y=project.origin.y+step.pos.y,z=project.origin.z+step.pos.z}
				local node = work and core.get_node_or_nil(work)
				local stand = work and api.find_standing(work,
					project.actor or "")
				local blockers = {}
				if work then
					for _, object in ipairs(core.get_objects_inside_radius(work, 4)) do
						local object_pos = object:get_pos()
						if object_pos then
							local label = "object"
							for _, worker in ipairs(api._active_workers or {}) do
								if worker.object == object then
									label = "villager:" .. tostring(worker.resident)
									break
								end
							end
							blockers[#blockers + 1] = label .. "@" ..
								core.pos_to_string(object_pos)
						end
					end
				end
				local state = table.concat({tostring(project and project.template),
					tostring(step_index), tostring(job), tostring(reason),
					tostring(node and node.name), tostring(node and node.param2),
					stand and core.pos_to_string(stand) or "nil",
					table.concat(blockers, ",")}, "|")
				if last_build_queue[project_id] ~= state then
					last_build_queue[project_id] = state
					core.log("action", "VILLAGE_FOOD_BUILD_QUEUE project=" ..
					tostring(project_id) .. " template=" ..
					tostring(project and project.template) .. " step=" ..
						tostring(step_index) .. " job=" ..
					tostring(job) .. " reason=" .. tostring(reason) .. " work=" ..
					(work and core.pos_to_string(work) or "nil") .. " node=" ..
					tostring(node and node.name) .. " param2=" ..
					tostring(node and node.param2) .. " stand=" ..
					(stand and core.pos_to_string(stand) or "nil") .. " blockers=" ..
					table.concat(blockers, ","))
				end
				return job, reason
			end
			local original_build_material = api.build_material_available
			api.build_material_available = function(job, village_id, resident_id)
				local available = original_build_material(job, village_id, resident_id)
				if job and job.project then
					local key = tostring(job.id) .. ":" .. resident_id
					local state = tostring(job.item) .. ":" .. tostring(available)
					if last_build_material[key] ~= state then
						last_build_material[key] = state
						core.log("action", "VILLAGE_FOOD_BUILD_MATERIAL job=" ..
						tostring(job.id) .. " item=" .. tostring(job.item) ..
							" resident=" .. tostring(resident_id) .. " available=" ..
							tostring(available))
					end
				end
				return available
			end
			local original_start_travel = api.start_travel
			api.start_travel = function(village_id, resident_id, ...)
				local travel, reason, job = original_start_travel(village_id,
					resident_id, ...)
				job = travel and travel.job or job
				local state = table.concat({tostring(job and job.id),
					tostring(job and job.kind), tostring(travel ~= nil),
					tostring(reason)}, "|")
				if last_travel[resident_id] ~= state then
					last_travel[resident_id] = state
					core.log("action", "VILLAGE_FOOD_TRAVEL resident=" ..
					resident_id .. " job=" .. tostring(job and job.id) ..
					" kind=" .. tostring(job and job.kind) .. " started=" ..
					tostring(travel ~= nil) .. " reason=" .. tostring(reason))
				end
				return travel, reason, job
			end
			local original_advance_build = api.advance_build
			api.advance_build = function(village_id, resident_id, lease)
				local ok, reason = original_advance_build(village_id, resident_id, lease)
				core.log("action", "VILLAGE_FOOD_BUILD_ADVANCE resident=" ..
					resident_id .. " job=" .. tostring(lease and lease.job_id) ..
					" result=" .. tostring(ok) .. " reason=" .. tostring(reason))
				return ok, reason
			end
			local original_inspect_build = api.inspect_build
			local last_build_inspect = {}
			api.inspect_build = function(village_id, resident_id, lease)
				local job, project, village = original_inspect_build(village_id,
					resident_id, lease)
				local inspected = job ~= nil
				local detail_job, detail_project = job, project
				local key = tostring(lease and lease.job_id) .. ":" .. resident_id
				if not detail_job and lease and lease.job_id then
					village = village or api.get(village_id)
					for _, candidate in ipairs(village and village.jobs or {}) do
						if candidate.id == lease.job_id and candidate.kind == "build" then
							detail_job = candidate
							detail_project = village.projects and village.projects[candidate.project]
							break
						end
					end
				end
				if detail_job then
					local object = api.get_active_resident(village_id, resident_id)
					local pos = object and object:get_pos()
					local work = detail_job.work_pos
					local expected = detail_job.expected
					local node = work and core.get_node_or_nil(work)
					local near = pos and api.near(pos, work, 2.6)
					local clear = pos and api.line_to_node_clear(pos, work)
					local occupied = api.object_intersects_box and api.object_intersects_box({
						min={x=work.x-0.5,y=work.y-0.5,z=work.z-0.5},
						max={x=work.x+0.5,y=work.y+2.5,z=work.z+0.5},
					}, object)
						local state = table.concat({tostring(detail_job.id),
						pos and core.pos_to_string(pos) or "nil", tostring(near),
						tostring(clear), tostring(occupied), tostring(node and node.name),
						tostring(node and node.param2), tostring(expected and expected.name),
						tostring(expected and expected.param2),
							tostring(detail_job.build_phase), tostring(village and
							village.residents[resident_id].carried)}, "|")
					if last_build_inspect[key] ~= state then
						last_build_inspect[key] = state
						core.log("action", "VILLAGE_FOOD_BUILD_INSPECT job=" ..
							tostring(detail_job.id) .. " resident=" .. resident_id ..
							" accepted=" .. tostring(inspected) ..
							" pos=" .. (pos and core.pos_to_string(pos) or "nil") ..
							" near=" .. tostring(near) .. " los=" .. tostring(clear) ..
							" occupied=" .. tostring(occupied) .. " node=" ..
							tostring(node and node.name) .. " expected=" ..
							tostring(expected and expected.name))
					end
				end
				return job, project, village
			end
		end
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
	if clear_only or scratch then
		local original = api.perform_managed_harvest
		api.perform_managed_harvest = function(job, object, village_id, resident_id, lease)
			local result = original(job, object, village_id, resident_id, lease)
			core.log("action", "VILLAGE_BOOTSTRAP_HARVEST resident=" .. resident_id ..
				" job=" .. tostring(lease and lease.job_id) .. " adapter=" ..
				tostring(job and job.managed_adapter) .. " result=" .. tostring(result) ..
				" work=" .. tostring(job and job.work_pos and core.pos_to_string(job.work_pos)) ..
				" at=" .. tostring(object and object:get_pos() and
					core.pos_to_string(object:get_pos())))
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
	core.register_on_placenode(function(pos,node,placer)
		if scratch and node.name:match("sapling") then
			core.log("action","VILLAGE_SCRATCH_SAPLING_PLACED node="..node.name..
				" at "..core.pos_to_string(pos).." by="..
				tostring(placer and placer.get_player_name and placer:get_player_name() or "resident"))
		end
	end)
	core.after(0, function()
		core.emerge_area({x=-16,y=1000,z=-16}, {x=16,y=1016,z=16}, function(_, _, remaining)
			if remaining ~= 0 or ready then return end
			ready = true
			for _, x in ipairs({-8,8}) do for _, z in ipairs({-8,8}) do
				core.forceload_block({x=x,y=1009,z=z}, true)
				-- The first stair tread stands on the mapblock below the
				-- surface block; keep that support loaded in headless probes.
				core.forceload_block({x=x,y=1000,z=z}, true)
			end end
			if continue_probe then
				if not api.get("bootstrap_probe") then
					return stop(false, "continue probe found no saved village")
				end
				core.log("action", "VILLAGE_SCRATCH_CONTINUING saved world without terrain reset")
				return
			end
			for x=-12,12 do for z=-12,12 do
				core.set_node({x=x,y=1007,z=z}, {name="default:dirt"})
				core.set_node({x=x,y=1008,z=z}, {name="default:dirt_with_grass"})
				for y=1009,1013 do core.set_node({x=x,y=y,z=z}, {name="air"}) end
			end end
			if rough_site then
				-- A raised natural block beside the stockpile makes the starter
				-- footprint uneven. Bootstrap should claim the safe center and let
				-- ordinary housing clearance prepare surrounding terrain later.
				core.set_node({x=2,y=1009,z=0}, {name="default:stone"})
			end
			-- This fixture builds terrain with set_node, which intentionally skips
			-- lighting propagation. Recalculate before testing farming suitability.
			core.fix_light({x=-12,y=999,z=-12}, {x=12,y=1013,z=12})
			core.set_timeofday(0.25)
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
			if rough_site then
				local raised = core.get_node_or_nil({x=2,y=1009,z=0})
				if not raised or raised.name ~= "default:stone" then
					return stop(false, "rough-site obstruction was unexpectedly changed")
				end
				return stop(true, "rough natural site admitted with stockpile footing validated")
			end
			if scratch then
				local inventory=core.get_meta(pos):get_inventory()
				inventory:set_list("main",{})
				for slot,item in ipairs({"default:pick_wood 1","farming:hoe_wood 1",
						"default:sapling 2","farming:bread 6","farming:seed_wheat 6"}) do
					inventory:set_stack("main",slot,ItemStack(item))
				end
				local village = api._load("bootstrap_probe")
				village.stockpile_start = false
				if not api._save(village) then
					return stop(false, "scratch village could not leave stockpile-start mode")
				end
				core.log("action","VILLAGE_SCRATCH_STARTED stock=only_tools_saplings_and_food stockpile_start=false")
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
	if fast_tree_probe then
		local village = api.get("bootstrap_probe")
		for _, area in ipairs(village and village.resource_areas or {}) do
			if area.kind == "wood" then
				for x = area.min.x-2, area.max.x+2 do
					for z = area.min.z-2, area.max.z+2 do
						for y = area.min.y, area.max.y+3 do
							local pos = {x=x,y=y,z=z}
							local node = core.get_node_or_nil(pos)
							if node and node.name:find("sapling", 1, true) then
								local key = core.pos_to_string(pos)
								if not fast_tree_timers[key] then
									fast_tree_timers[key] = true
									local floor = core.get_node_or_nil(
										{x=x,y=y-1,z=z})
									local on_timer = core.registered_nodes[node.name].on_timer
									core.log("action", "VILLAGE_BOOTSTRAP_FAST_TREE_TIMER " .. key ..
										" soil=" .. tostring(floor and
											core.get_item_group(floor.name, "soil")) ..
										" light=" .. tostring(core.get_node_light(pos)) ..
										" heat=" .. tostring(core.get_heat(pos)) ..
										" humidity=" .. tostring(core.get_humidity(pos)) ..
										" nearby_tree=" .. tostring(core.find_node_near(pos, 8,
											{"group:tree"}) or "none"))
									if on_timer then on_timer(pos, 1) end
								end
							end
						end
					end
				end
			end
		end
	end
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
		if scratch then
			for _, area in ipairs(village.resource_areas or {}) do
				if area.kind == "field" then
					local field = api.survey_default_wheat_field(
						"bootstrap_probe", area.id, 0, 64)
					local till = api.survey_default_tillable_field(
						"bootstrap_probe", area.id, 0, 64, "farming:seed_wheat")
					local soil_pos = {x=area.min.x,y=area.min.y,z=area.min.z}
					local soil = core.get_node_or_nil(soil_pos)
					local crop_pos = {x=soil_pos.x,y=soil_pos.y+1,z=soil_pos.z}
					local crop_day_light = core.get_node_light(crop_pos, 0.5)
					local crop_now_light = core.get_node_light(crop_pos)
					local crop_node = core.get_node_or_nil(crop_pos)
					local profile = soil and api.get_crop_soil_profile(soil.name)
					local climate, climate_error = api.is_default_crop_climate_suitable(
						"farming:seed_wheat", crop_pos)
					local fertile = profile and api.is_registered_crop_soil_suitable(
						"farming:seed_wheat", profile.wet)
					local irrigated = soil and api.default_wheat_irrigation_near(soil_pos)
					local candidate = "none"
					for _, entry in ipairs(field and field.plantable or {}) do
						local reasons = {}
						local crop = {x=entry.soil.x,y=entry.soil.y+1,z=entry.soil.z}
						local climate, climate_error = api.is_default_crop_climate_suitable(
							"farming:seed_wheat", crop)
						for _, offset in ipairs({{1,0},{-1,0},{0,1},{0,-1}}) do
							local standing = {x=entry.soil.x+offset[1],
								y=entry.soil.y+1,z=entry.soil.z+offset[2]}
							local site, site_error = api.inspect_default_wheat_plant_site(
								"bootstrap_probe", area.id, entry.soil, standing)
							if site then reasons[#reasons+1] = "site=ok"; break end
							reasons[#reasons+1] = tostring(site_error)
						end
						candidate = core.pos_to_string(entry.soil) ..
							" climate=" .. tostring(climate) .. ":" ..
							tostring(climate_error) .. " stands=" .. table.concat(reasons, ",")
						break
					end
					core.log("action", "VILLAGE_SCRATCH_FARM_DIAG area=" .. area.id ..
						" bounds=" .. core.pos_to_string(area.min) .. ".." ..
						core.pos_to_string(area.max) .. " plantable=" ..
						tostring(field and #field.plantable or -1) .. " empty=" ..
						tostring(field and #field.empty or -1) .. " tillable=" ..
						tostring(till and #till.tillable or -1) .. " soil=" ..
						tostring(soil and soil.name) .. " profile=" ..
						tostring(profile and profile.dry) .. "/" ..
						tostring(profile and profile.wet) .. " irrigated=" ..
						tostring(irrigated) .. " fertile=" .. tostring(fertile) ..
						" cropnode=" .. tostring(crop_node and crop_node.name) ..
						" light=" .. tostring(crop_now_light) .. "/" ..
						tostring(crop_day_light) ..
						" climate=" .. tostring(climate) .. ":" ..
						tostring(climate_error) .. " sample=" .. candidate)
					break
				end
			end
		end
		local projects = {}
		for _, project in pairs(village.projects or {}) do
			local template = api._project_template and api._project_template(project)
			local step = template and project.next_step and
				template.steps[project.next_step]
			projects[#projects+1] = project.template .. ":" .. tostring(project.next_step) ..
				":" .. tostring(project.complete) .. ":need=" .. tostring(step and step.item)
		end
		local workers = {}
		for _, worker in ipairs(api._active_workers) do
			local p = worker.object:get_pos()
			local resident = village.residents[worker.resident]
			local info = core.get_native_mob_info(worker.object) or {}
			local wielded = worker.object:get_wielded_item():to_string()
			local travel = worker.travel
			local waypoint = travel and travel.waypoints and
				travel.waypoints[travel.waypoint_index]
			workers[#workers+1] = worker.resident .. ":" .. tostring(p and core.pos_to_string(p)) ..
				":" .. tostring(worker.travel and core.get_native_mob_task_status(worker.object)) ..
				":hunger=" .. tostring(info.hunger) .. ":meal_due=" ..
				tostring(resident and resident.next_meal) .. ":transfer=" ..
				tostring(resident and resident.transfer and
					(resident.transfer.kind or resident.transfer.operation or "transfer") .. "/" ..
					tostring(resident.transfer.phase)) .. ":waypoint=" ..
				tostring(waypoint and core.pos_to_string(waypoint)) .. ":leg=" ..
				tostring(travel and travel.waypoint_index) .. "/" ..
				tostring(travel and travel.waypoints and #travel.waypoints) ..
				":carry=" .. tostring(resident and resident.carried) .. ":wield=" .. wielded ..
				":inventory=" .. tostring(resident and table.concat(resident.inventory or {}, "|")) ..
				":goal=" .. tostring(info.goal) ..
				":failure=" .. tostring(info.last_failure) .. ":job=" ..
				tostring(worker.travel and worker.travel.job.id) .. ":" ..
				tostring(worker.travel and worker.travel.job.kind)
		end
		local jobs = {}
		for _, job in ipairs(village.jobs or {}) do
			jobs[#jobs+1] = "id=" .. tostring(job.id) .. ":" .. job.kind .. ":" .. tostring(job.build_phase) .. ":item=" ..
				tostring(job.build_item) .. ":need=" .. tostring(job.item) ..
				":input=" .. tostring(job.input) .. ":output=" .. tostring(job.output) ..
				":inputs=" .. tostring(job.inputs and core.serialize(job.inputs)) ..
				":stock_slot=" .. tostring(job.item and
					api.find_unreserved_stockpile_slot(village.id, job.actor or "", job.item)) ..
				":project=" .. tostring(job.project) .. ":step=" .. tostring(job.step) ..
				":area=" .. tostring(job.area_id) ..
				":adapter=" .. tostring(job.managed_adapter) .. ":expected=" ..
				tostring(job.expected and job.expected.name) .. ":drop=" ..
				tostring(job.drop_name) .. ":target=" .. tostring(job.target and core.pos_to_string(job.target)) ..
				":harvest=" .. tostring(job.harvest_phase) .. ":guid=" .. tostring(job.source_guid) ..
				":plant=" .. tostring(job.plant_phase) .. ":sapling=" .. tostring(job.sapling) ..
				":sapling_name=" .. tostring(job.sapling_name) .. ":resident=" .. tostring(job.resident) ..
				":source=" .. tostring(job.source_job_id) .. ":depends=" ..
				tostring(job.depends_on and table.concat(job.depends_on, ",")) ..
				":retry=" .. tostring(api.job_dependency_retry_ready and
					api.job_dependency_retry_ready(job, core.get_us_time() / 1000000))
		end
		local areas = {}
		local food_diag = ""
		if scratch then
			local stock = api.get_stockpile(village.id, village.setup_actor or "") or {}
			local stock_counts = {}
			for _, value in ipairs(stock) do
				local stack = ItemStack(value)
				if not stack:is_empty() then
					local name = stack:get_name()
					stock_counts[name] = (stock_counts[name] or 0) + stack:get_count()
				end
			end
			local stock_summary = {}
			for name, count in pairs(stock_counts) do
				stock_summary[#stock_summary+1] = name .. "=" .. tostring(count)
			end
			table.sort(stock_summary)
			food_diag = " stock=" .. table.concat(stock_summary, ",")
			local tree_nodes = {}
			for x=-12,12 do for z=-12,12 do for y=1009,1014 do
				local node=core.get_node_or_nil({x=x,y=y,z=z})
				if node and (node.name:match("sapling") or node.name:match("_tree$")) then
					tree_nodes[#tree_nodes+1]=node.name.."@"..x..","..y..","..z
				end
			end end end
			core.log("action","VILLAGE_SCRATCH_TREES "..table.concat(tree_nodes,";"))
		end
		for _, area in ipairs(village.resource_areas or {}) do
			local label = area.kind
			if area.kind == "field" then
				local stats = {soil = 0, wet = 0, crop = 0, light = 0, stages = {}}
				for x=area.min.x,area.max.x do for z=area.min.z,area.max.z do
					local ground={x=x,y=area.min.y,z=z}
					local crop={x=x,y=area.min.y+1,z=z}
					local node, plant=core.get_node_or_nil(ground),core.get_node_or_nil(crop)
					if node and core.get_item_group(node.name,"soil")==1 then stats.soil=stats.soil+1 end
					if node and core.get_item_group(node.name,"wet")>0 then stats.wet=stats.wet+1 end
					if plant and (plant.name=="farming:seed_wheat" or plant.name:match("^farming:wheat_")) then
						stats.crop=stats.crop+1
						stats.stages[plant.name]=(stats.stages[plant.name] or 0)+1
					end
					stats.light=math.max(stats.light,core.get_node_light(crop) or 0)
				end end
				label=label..":"..stats.soil..":"..stats.wet..":"..stats.crop..":light="..stats.light
				if food_only then
					local stock = core.get_meta(village.stockpile):get_inventory()
					local stored = {}
					for slot=1,stock:get_size("main") do
						local stack=stock:get_stack("main",slot)
						if not stack:is_empty() then
							stored[#stored+1]=stack:get_name().."="..stack:get_count()
						end
					end
					local tools = {}
					for id,resident in pairs(village.residents or {}) do
						local object=api.get_active_resident("bootstrap_probe",id)
						local held=object and object:get_wielded_item():to_string() or ""
						tools[#tools+1]=id..":held="..held..":inventory="..
							table.concat(resident.inventory or {},"|")
					end
					local stage_counts={}
					for name,count in pairs(stats.stages) do
						stage_counts[#stage_counts+1]=name.."="..count
					end
					table.sort(stage_counts)
					food_diag=" stages="..table.concat(stage_counts,",").." stock="..
						table.concat(stored,",").." tools="..table.concat(tools,";")
				end
			end
			areas[#areas+1] = label
		end

		core.log("action", "VILLAGE_BOOTSTRAP_PROGRESS elapsed=" .. math.floor(elapsed) ..
				" workers=" .. #api._active_workers .. " furnace=" .. tostring(village.furnace ~= nil) ..
				" jobs=" .. #(village.jobs or {}) .. " projects=" .. table.concat(projects, ",") ..
				" worker_details=" .. table.concat(workers, ";") .. " job_details=" .. table.concat(jobs, ";") ..
				" areas=" .. table.concat(areas, ",") .. food_diag)
	end
	if scratch and not continue_probe and dug.logs>=1 and dug.stone>=1 and dug.seeds>=1 then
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
	if continue_probe and not home_only and village.furnace then
		local staffed_home = false
		for _, project in pairs(village.projects or {}) do
			if project.template == "starter_house" and
					(project.complete or (project.next_step or 0) > 1) then
				for _, bed in pairs(village.beds or {}) do
					if bed.usable and bed.resident then staffed_home = true; break end
				end
			end
		end
		if staffed_home then return stop(true, "continued saved village reached a staffed home") end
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
		if not source or core.get_item_group(source.name, "water") <= 0 then
			return stop(false, "cistern water missing at " ..
				core.pos_to_string(cistern.origin) .. ": " .. tostring(source and source.name))
		end
		return stop(true, full and "furnace, cistern, road and lights completed; plants cleared; house started" or
				"furnace and cistern completed and field assigned")
	end
	local timeout = scratch and 900 or
		((full or home_only or food_only) and 600 or 230)
	if elapsed >= timeout then
		stop(false,"timed out before bootstrap construction; digs="..dug.logs.."/"..dug.stone.."/"..dug.seeds)
	end
end)
