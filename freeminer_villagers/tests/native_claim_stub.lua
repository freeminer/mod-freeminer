-- Pure-Lua test adapter for the native claim planning API.
if core.native_mob_plan_claim then return end

core.native_mob_plan_claim = function(candidates, resident, inherited, origin,
		route_aware)
	local planned, targets = {}, {}
	for index, candidate in ipairs(candidates) do
		local copy = {}
		for key, value in pairs(candidate) do copy[key] = value end
		local target = candidate.job.target
		if origin and target then
			local dx, dy, dz = target.x - origin.x, target.y - origin.y,
				target.z - origin.z
			copy.distance = dx * dx + dy * dy + dz * dz
		end
		if route_aware and copy.available and copy.distance and
				copy.distance <= 32 * 32 and #targets < 4 then
			targets[#targets + 1] = target
			copy.route_index = #targets
		end
		planned[index] = copy
	end
	return {candidates=planned, route_targets=targets}
end

core.native_mob_rank_claim = function(candidates, routes, inherited, resident, has_cargo)
	local has_reachable, cargo_has_work = false, false
	for _, candidate in ipairs(candidates) do
		if candidate.available then
			local route = candidate.route_index and routes and routes[candidate.route_index]
			has_reachable = has_reachable or
				(type(route) == "number" and route >= 0 and route <= 4096 and route % 1 == 0)
			cargo_has_work = cargo_has_work or candidate.job.kind ~= "deliver"
		end
	end
	local best, best_route, best_reachable, best_tier
	for index, candidate in ipairs(candidates) do
		if candidate.available then
			local job = candidate.job
			local raw_route = candidate.route_index and routes and routes[candidate.route_index]
			local reachable = type(raw_route) == "number" and raw_route >= 0 and
				raw_route <= 4096 and raw_route % 1 == 0
			local route = reachable and raw_route or nil
			local tier = has_reachable and raw_route == -1 and 2 or 0
			local priority = inherited[job.id] or job.priority
			if has_cargo and job.kind == "deliver" and not cargo_has_work then
				priority = math.max(priority, job.priority + 50)
			end
			local better = not best
			if best then
				local old = best.job
				local old_route = best_route
				local old_priority = inherited[old.id] or old.priority
				if has_cargo and old.kind == "deliver" and not cargo_has_work then
					old_priority = math.max(old_priority, old.priority + 50)
				end
				if tier ~= best_tier then
					better = tier < best_tier
				elseif priority ~= old_priority then
					better = priority > old_priority
				elseif reachable and not best_reachable then
					better = true
				elseif reachable == best_reachable then
					if route ~= old_route then
						better = reachable and best_reachable and route < old_route
					elseif candidate.distance ~= best.distance then
						better = candidate.distance and best.distance and
							candidate.distance < best.distance
					elseif candidate.gather_dig_time ~= best.gather_dig_time then
						better = candidate.gather_dig_time and best.gather_dig_time and
							candidate.gather_dig_time < best.gather_dig_time
					elseif (job.role == resident.role) ~= (old.role == resident.role) then
						better = job.role == resident.role
					else
						better = job.id < old.id
					end
				end
			end
			if better then
				best, best_route, best_reachable, best_tier = candidate, route,
					reachable, tier
			end
		end
	end
	for index, candidate in ipairs(candidates) do
		if candidate == best then return index end
	end
	return nil
end
