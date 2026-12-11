-- Pure snapshot ranking helpers shared by the normal and isolated Lua states.
freeminer_villagers_async = {}

function freeminer_villagers_async.finite_number(value)
	return type(value) == "number" and value == value and
		value ~= math.huge and value ~= -math.huge
end

function freeminer_villagers_async.rank_gather_sites(snapshot)
	if type(snapshot) ~= "table" or type(snapshot.candidates) ~= "table" or
			type(snapshot.workers) ~= "table" or #snapshot.candidates > 128 or
			#snapshot.workers > 128 then
		return {}
	end
	local ranked = {}
	for index, candidate in ipairs(snapshot.candidates) do
		if type(candidate) == "table" and type(candidate.work) == "table" and
				type(candidate.standing) == "table" and
				freeminer_villagers_async.finite_number(candidate.demand) and
				candidate.demand > 0 and
				freeminer_villagers_async.finite_number(candidate.standing.x) and
				freeminer_villagers_async.finite_number(candidate.standing.y) and
				freeminer_villagers_async.finite_number(candidate.standing.z) then
			local nearest = math.huge
			for _, worker in ipairs(snapshot.workers) do
				if type(worker) == "table" and type(worker.pos) == "table" then
					local x, y, z = worker.pos.x, worker.pos.y, worker.pos.z
					if freeminer_villagers_async.finite_number(x) and
							freeminer_villagers_async.finite_number(y) and
							freeminer_villagers_async.finite_number(z) then
						local distance = math.abs(x - candidate.standing.x) +
								2 * math.abs(y - candidate.standing.y) +
								math.abs(z - candidate.standing.z)
						nearest = math.min(nearest, distance)
					end
				end
			end
			local demand = math.min(candidate.demand, 16)
			ranked[#ranked + 1] = {index = index, score = demand * 32 - nearest}
		end
	end
	table.sort(ranked, function(a, b)
		if a.score ~= b.score then return a.score > b.score end
		return a.index < b.index
	end)
	local result = {}
	for _, entry in ipairs(ranked) do
		result[#result + 1] = entry.index
	end
	return result
end
