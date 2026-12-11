-- Bounded A* search for one cardinal perimeter side around blocked cells.
local function key(x, y, z)
	return x .. "," .. y .. "," .. z
end

local function push(heap, state)
	local index = #heap + 1
	heap[index] = state
	while index > 1 do
		local parent = math.floor(index / 2)
		local previous = heap[parent]
		if previous.f < state.f or
				(previous.f == state.f and previous.g <= state.g) then
			break
		end
		heap[index] = previous
		index = parent
	end
	heap[index] = state
end

local function pop(heap)
	local first = heap[1]
	local last = heap[#heap]
	heap[#heap] = nil
	if #heap == 0 then return first end
	local index = 1
	while true do
		local left = index * 2
		if left > #heap then break end
		local right = left + 1
		local child = left
		if right <= #heap and (heap[right].f < heap[left].f or
				(heap[right].f == heap[left].f and heap[right].g < heap[left].g)) then
			child = right
		end
		local next_state = heap[child]
		if last.f < next_state.f or
				(last.f == next_state.f and last.g <= next_state.g) then
			break
		end
		heap[index] = next_state
		index = child
	end
	heap[index] = last
	return first
end

local function contains_coordinate(state, x, z)
	while state do
		if state.x == x and state.z == z then return true end
		state = state.parent
	end
	return false
end

return function(spec)
	local axis, start, goal = spec.axis, spec.start, spec.goal
	local base_y, tolerance = spec.base_y, spec.tolerance
	local low_axis, high_axis = spec.low_axis, spec.high_axis
	local center = spec.center
	local radius = spec.radius
	local can_visit = spec.can_visit
	local occupied = spec.occupied or {}
	local allowed_occupied = spec.allowed_occupied or {}
	local endpoint_y_ok = spec.endpoint_y_ok or function() return true end
	local expansion_limit = spec.expansion_limit or 4096
	local min_x, max_x, min_z, max_z
	if axis == "x" then
		min_x, max_x = low_axis, high_axis
		min_z, max_z = center - radius, center + radius
	else
		min_x, max_x = center - radius, center + radius
		min_z, max_z = low_axis, high_axis
	end
	local start_key = key(start.x, start.y, start.z)
	local initial = {x=start.x, y=start.y, z=start.z, g=0, parent=nil}
	initial.f = math.abs((axis == "x" and goal.x - start.x or goal.z - start.z)) * 10
	initial.key = start_key
	local open, best, closed = {}, {[start_key]=0}, {}
	push(open, initial)
	local expanded = 0
	local directions = {{x=1,z=0},{x=0,z=1},{x=-1,z=0},{x=0,z=-1}}
	local destination
	while #open > 0 and expanded < expansion_limit do
		local current = pop(open)
		if current.g == best[current.key] and not closed[current.key] then
			closed[current.key] = true
			expanded = expanded + 1
			if current.x == goal.x and current.z == goal.z and
					endpoint_y_ok(current.y) then
				destination = current
				break
			end
			for _, direction in ipairs(directions) do
				local x, z = current.x + direction.x, current.z + direction.z
				if x >= min_x and x <= max_x and z >= min_z and z <= max_z then
					local progress = axis == "x" and x or z
					local coord_key = x .. "," .. z
					if progress >= low_axis and progress <= high_axis and
							not contains_coordinate(current, x, z) and
							(not occupied[coord_key] or allowed_occupied[coord_key]) then
						for y = math.max(-32767, base_y - tolerance),
								math.min(32766, base_y + tolerance) do
							if math.abs(y - current.y) <= 1 and can_visit(x, y, z) then
								local next_key = key(x, y, z)
								if not closed[next_key] then
									local lateral = axis == "x" and math.abs(z - center) or
										math.abs(x - center)
									local cost = current.g + 10 + lateral * 3 +
										math.abs(y - current.y) * 2
									if best[next_key] == nil or cost < best[next_key] then
										local remaining = math.abs(axis == "x" and
											goal.x - x or goal.z - z)
										best[next_key] = cost
										push(open, {x=x, y=y, z=z, g=cost,
											f=cost + remaining * 10, parent=current,
											key=next_key})
									end
								end
							end
						end
					end
				end
			end
		end
	end
	if not destination then
		return nil, expanded >= expansion_limit and "route search budget exceeded" or
			"no safe detour fits inside the approved perimeter area"
	end
	local path = {}
	while destination do
		path[#path + 1] = {x=destination.x, y=destination.y, z=destination.z}
		destination = destination.parent
	end
	for left = 1, math.floor(#path / 2) do
		local right = #path - left + 1
		path[left], path[right] = path[right], path[left]
	end
	return path
end
