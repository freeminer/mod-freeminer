-- Advisory provisioning for one resident's next gallery face, with a bounded
-- preview of the next eight actual cuts. Durable jobs and stock locks remain
-- owned by the ordinary gather/fetch/delivery workflows.
local api = freeminer_villagers

local function near_position(first, second)
	if not first or not second then return false end
	local dx, dy, dz = first.x-second.x, first.y-second.y, first.z-second.z
	return dx*dx+dy*dy+dz*dz <= 4
end

function api.gallery_shift_cut_preview(plan)
	local cuts = {}
	for offset=plan.column,math.min(plan.length,plan.column+8) do
		local phases = offset ~= plan.column and {"lower","upper"} or
			(plan.phase == "lower" and {"lower","upper"} or {"upper"})
		for _,phase in ipairs(phases) do
			local y = plan.start.y + (phase == "upper" and 2 or 1)
			local work = {x=plan.start.x+offset*plan.direction_x,y=y,
				z=plan.start.z+offset*plan.direction_z}
			local node = core.get_node_or_nil(work)
			if not node or node.name == "ignore" then return nil end
			if node.name ~= "air" then
				local drop = node.name == "default:stone" and "default:cobble" or
					(api.gallery_ore_drops and api.gallery_ore_drops[node.name])
				if not drop then return cuts end
				cuts[#cuts+1] = {node=node.name,drop=drop,count=1}
				if #cuts >= 8 then return cuts end
			end
		end
	end
	return cuts
end

function api.evaluate_gallery_shift(village, plan, worker)
	if type(core.native_village_plan_mine_shift) ~= "function" or
			type(worker) ~= "table" or not worker.object then return nil end
	local resident = village.residents and village.residents[worker.resident]
	if not resident then return nil, "resident record is unavailable" end
	local cuts = api.gallery_shift_cut_preview(plan)
	if not cuts or #cuts == 0 then return nil, "loaded gallery shift is unavailable" end
	local position = worker.object:get_pos()
	local entry = api.gallery_plan_return_position(village,plan)
	local at_entrance = near_position(position,entry)
	local stock, locks = {}, {}
	if at_entrance and api.get_stockpile and api.get_stockpile_slot_locks then
		stock = api.get_stockpile(village.id,plan.actor)
		locks = api.get_stockpile_slot_locks(village.id,plan.actor)
		if not stock or not locks then return nil, "shift stockpile is unavailable" end
	end
	local snapshot = {
		inventory=resident.inventory or {}, stock=stock, locks=locks,
		at_entrance=at_entrance, route_valid=true, return_route_valid=true,
		light_valid=true, cuts=cuts,
		transaction_pending=resident.transfer ~= nil or resident.survival_meal ~= nil or
			(resident.carried or "") ~= "",
	}
	local ok, decision, detail = pcall(core.native_village_plan_mine_shift,
		worker.object,snapshot)
	if not ok then return nil, tostring(decision) end
	if type(decision) ~= "table" then
		return nil, detail or "native shift budget is invalid"
	end
	local actions = {work=true,resupply=true,["return"]=true,evacuate=true,blocked=true}
	if not actions[decision.action] or type(decision.reason) ~= "string" or
			type(decision.admitted_cuts) ~= "number" or
			decision.admitted_cuts % 1 ~= 0 or decision.admitted_cuts < 0 or
			decision.admitted_cuts > 8 or type(decision.deficits) ~= "table" then
		return nil, "native shift budget returned malformed advice"
	end
	decision.resident_id = worker.resident
	decision.worker = worker
	return decision
end

function api.gallery_shift_worker_available(village_id, worker)
	if type(worker) ~= "table" or not worker.object or worker.travel or
			worker.gallery_retreat then return nil end
	local village = api.get and api.get(village_id)
	local resident = village and village.residents and village.residents[worker.resident]
	if not resident or resident.transfer or resident.survival_meal or
			resident.gallery_retreat or (resident.carried or "") ~= "" then return nil end
	if api.is_resident_busy and api.is_resident_busy(village_id,worker.resident) then
		return nil
	end
	return resident
end

function api.gallery_shift_resupply(village_id, resident_id, reason, actor)
	local queued
	if reason == "cargo_capacity" and api.queue_delivery then
		queued = api.queue_delivery(village_id,resident_id,actor,nil,true) and "delivery"
	elseif api.plan_mining_supplies then
		queued = api.plan_mining_supplies(village_id)
	end
	return queued
end
