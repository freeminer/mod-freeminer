-- Exercise recovery from a missing stockpile with one empty-handed survivor.
local api = freeminer_villagers
local center = {x=0,y=1009,z=0}
local elapsed, tick, ready, finished = 0, 0, false, false
local stockpile_restored = false
local function stop(ok, message)
	if finished then return end
	finished = true
	core.log(ok and "action" or "error", (ok and "VILLAGE_SURVIVOR_PASSED " or
		"VILLAGE_SURVIVOR_FAILED ") .. message)
	core.request_shutdown("survivor probe finished", false, 0)
end
core.register_on_mods_loaded(function()
	core.after(0, function()
		core.emerge_area({x=-16,y=1000,z=-16}, {x=16,y=1016,z=16}, function(_, _, left)
			if left ~= 0 or ready then return end
			ready = true
			for _, x in ipairs({-8,8}) do for _, z in ipairs({-8,8}) do
				core.forceload_block({x=x,y=1009,z=z}, true)
				core.forceload_block({x=x,y=1000,z=z}, true)
			end end
			for x=-12,12 do for z=-12,12 do
				core.set_node({x=x,y=1007,z=z}, {name="default:dirt"})
				core.set_node({x=x,y=1008,z=z}, {name="default:dirt_with_grass"})
				for y=1009,1013 do core.set_node({x=x,y=y,z=z}, {name="air"}) end
			end end
			for y=1009,1011 do core.set_node({x=4,y=y,z=0}, {name="default:tree"}) end
			for x=-6,-4 do
				core.set_node({x=x,y=1010,z=-4}, {name="default:leaves"})
				core.set_node({x=x,y=1009,z=-4}, {name="default:apple"})
			end
			core.fix_light({x=-12,y=999,z=-12}, {x=12,y=1013,z=12})
			if not api.create("survivor", center, center) or
					not api.configure_village("survivor", "__freeminer_village__", nil, 4) or
					not api.add_homeless_resident("survivor", "resident_3", "farmer") then
				return stop(false, "village setup failed")
			end
			local object, err = api.spawn_resident("survivor", "resident_3",
				{x=2,y=1009.4,z=0})
			if not object then return stop(false, "resident spawn: " .. tostring(err)) end
			core.log("action", "VILLAGE_SURVIVOR_STARTED")
		end)
	end)
end)
core.register_globalstep(function(dtime)
	if not ready or finished then return end
	elapsed, tick = elapsed + dtime, tick + dtime
	if tick < 2 then return end
	tick = 0
	local village = api.get("survivor")
	if not village then return stop(false, "village disappeared") end
	local node = core.get_node_or_nil(center)
	if node and node.name == "freeminer_villagers:stockpile" and
			not village.bootstrap_stockpile_pending and api.get_stockpile("survivor", village.setup_actor) then
		if not stockpile_restored then
			stockpile_restored = true
			core.log("action", "VILLAGE_SURVIVOR_STOCKPILE_RESTORED")
		end
		local inventory = core.get_meta(center):get_inventory()
		if inventory:contains_item("main", "default:apple 1") or
				(village.food and (village.food.meals or 0) > 0) then
			return stop(true, "survivor rebuilt stockpile and obtained wild food")
		end
	end
	local resident = village.residents.resident_3
	local worker = api.get_active_resident("survivor", "resident_3")
	local assigned = api.get_resident_job("survivor", "resident_3")
	local areas, jobs = {}, {}
	for _, area in ipairs(village.resource_areas or {}) do
		areas[#areas+1] = tostring(area.id) .. ":" .. tostring(area.min and area.min.y) ..
			":" .. tostring(area.max and area.max.y)
	end
	for _, entry in ipairs(village.jobs or {}) do
		jobs[#jobs+1] = tostring(entry.id) .. ":" .. tostring(entry.kind) ..
			":" .. tostring(entry.stockpile_recovery_wood)
	end
	local details = ""
	for _, entry in ipairs(api._active_workers or {}) do
		if entry.village == "survivor" and entry.resident == "resident_3" and entry.travel and
				entry.travel.job.kind == "gather" and entry.travel.job.work_pos then
			local travel = entry.travel
			local checked, check_error = api.check_gather_job("survivor", "resident_3",
				travel.job.id, travel.token)
			local visible, obstruction = core.line_of_sight(worker:get_pos(), travel.job.work_pos)
			local dig = api.worker_dig_tool(travel.job, worker, "survivor", "resident_3")
			details = " travel=" .. tostring(travel.job.kind) ..
				" target=" .. core.pos_to_string(travel.job.target) ..
				" status=" .. tostring(core.get_native_mob_task_status(worker)) ..
				" check=" .. tostring(checked ~= nil) .. ":" .. tostring(check_error) ..
				" visible=" .. tostring(visible) .. ":" ..
				tostring(obstruction and core.pos_to_string(obstruction)) ..
				" dig=" .. tostring(dig and dig.available) .. ":" .. tostring(dig and dig.time)
		end
	end
	core.log("action", "VILLAGE_SURVIVOR_PROGRESS t=" .. math.floor(elapsed) ..
		" carry=" .. tostring(resident and resident.carried) ..
		" inventory=" .. table.concat(resident and resident.inventory or {}, "|") ..
		" worker=" .. tostring(worker and worker:get_pos() and core.pos_to_string(worker:get_pos())) ..
		" assigned=" .. tostring(assigned and assigned.id) ..
		" areas=" .. table.concat(areas, ",") .. " jobs=" .. table.concat(jobs, ",") .. details)
	if elapsed > 180 then stop(false, "timed out rebuilding stockpile") end
end)
