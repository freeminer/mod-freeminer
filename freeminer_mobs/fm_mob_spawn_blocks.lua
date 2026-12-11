-- Select candidate mapblocks around players for the native mob scheduler.
return function(core, spawn_rules, spawn_storage, spawn_block_size,
		recent_spawn_state, remember_recent_spawn_block)
local recent_spawn_blocks = recent_spawn_state.blocks
local spawn_block_offsets = {}
local spawn_block_cursor = -1
local spawn_block_player_cursor = 1
local player_region_blocks = {}
local player_region_block_keys = {}
local player_region_block_cursor = 1
local MAX_PLAYER_REGION_BLOCKS = 4096
local CACHED_BLOCKS_PER_ATTEMPT = 8
recent_spawn_state.region_block_limit = MAX_PLAYER_REGION_BLOCKS
local max_spawn_distance = 0
for _, name in ipairs(spawn_rules) do
	local rule = core.registered_native_mob_spawns[name]
	if rule then
		max_spawn_distance = math.max(max_spawn_distance,
			rule.max_player_distance or 48)
	end
end
local max_spawn_block_radius = math.ceil(max_spawn_distance / spawn_block_size) + 1
for radius = 0, max_spawn_block_radius do
	for y = -radius, radius do
		for x = -radius, radius do
			for z = -radius, radius do
				if math.max(math.abs(x), math.abs(y), math.abs(z)) == radius then
					local gap_x = math.max(math.abs(x) - 1, 0) * spawn_block_size
					local gap_y = math.max(math.abs(y) - 1, 0) * spawn_block_size
					local gap_z = math.max(math.abs(z) - 1, 0) * spawn_block_size
					-- Candidate probes span the block vertically and can spill one
					-- node across its top, so retain a one-node distance margin.
					if gap_x * gap_x + gap_y * gap_y + gap_z * gap_z <=
							(max_spawn_distance + 1) ^ 2 then
						spawn_block_offsets[#spawn_block_offsets + 1] = {x=x,y=y,z=z}
					end
				end
			end
		end
	end
end

local function block_key(block)
	return block.x .. ":" .. block.y .. ":" .. block.z
end

local function remember_region_block(block)
	local key = block_key(block)
	if player_region_block_keys[key] then return end
	if #player_region_blocks >= MAX_PLAYER_REGION_BLOCKS then
		local evicted = table.remove(player_region_blocks, player_region_block_cursor)
		if evicted then player_region_block_keys[block_key(evicted)] = nil end
		if player_region_block_cursor > #player_region_blocks then
			player_region_block_cursor = 1
		end
	end
	player_region_blocks[#player_region_blocks + 1] = block
	player_region_block_keys[key] = true
	recent_spawn_state.region_blocks = #player_region_blocks
end

local function nearest_player_for_block(block, player_positions)
	local center = {
		x = block.x * spawn_block_size + math.floor(spawn_block_size / 2),
		y = block.y * spawn_block_size + math.floor(spawn_block_size / 2),
		z = block.z * spawn_block_size + math.floor(spawn_block_size / 2),
	}
	local nearest, nearest_distance
	for _, player_pos in ipairs(player_positions) do
		local dx, dy, dz = center.x - player_pos.x, center.y - player_pos.y,
			center.z - player_pos.z
		local distance = dx * dx + dy * dy + dz * dz
		if not nearest_distance or distance < nearest_distance then
			nearest, nearest_distance = player_pos, distance
		end
	end
	-- Keep a whole block when any of its positions could still pass the exact
	-- spawn-radius check. The attempt performs that exact check before insert.
	local margin = max_spawn_distance + spawn_block_size
	if nearest_distance and nearest_distance <= margin * margin then return nearest end
	return nil
end

local function reservation_block(block, rule)
	local cell_size = rule and rule.landmark_cell_size
	if type(cell_size) ~= "number" or cell_size <= 0 then return block end
	local center = {
		x = block.x * spawn_block_size + math.floor(spawn_block_size / 2),
		y = block.y * spawn_block_size + math.floor(spawn_block_size / 2),
		z = block.z * spawn_block_size + math.floor(spawn_block_size / 2),
	}
	return {x=math.floor(center.x / cell_size),
		y=math.floor(center.y / cell_size), z=math.floor(center.z / cell_size)}
end

local function inspect_candidate(block, player_pos, seen, species, budget,
		spawn_cycle, now, block_is_active, rule)
	local reserved_block = reservation_block(block, rule)
	local key = block_key(reserved_block)
	local species_key = species .. "@" .. key
	if seen[species_key] or recent_spawn_blocks[species_key] then return nil end
	seen[species_key] = true
	local block_center = {
		x = block.x * spawn_block_size + math.floor(spawn_block_size / 2),
		y = block.y * spawn_block_size + math.floor(spawn_block_size / 2),
		z = block.z * spawn_block_size + math.floor(spawn_block_size / 2),
	}
	if not block_is_active and
			not core.is_native_mob_spawn_block_active(block_center) then
		return nil
	end
	local cooldown_expiry = spawn_storage.get_cooldown(species_key)
	if cooldown_expiry and cooldown_expiry <= now then
		spawn_storage.remove_cooldown(species_key)
		cooldown_expiry = nil
	end
	if not spawn_storage.resolve_marker(species, reserved_block, now) and
			(not cooldown_expiry or cooldown_expiry <= now) then
		remember_recent_spawn_block(species_key, spawn_cycle + 1)
		return block, player_pos, reserved_block
	end
	return nil
end


local function next_spawn_block(pos, seen, species, budget, spawn_cycle,
		player_positions, rule)
	player_positions = type(player_positions) == "table" and player_positions or {pos}
	if #player_positions == 0 or #spawn_block_offsets == 0 then return nil end
	if spawn_block_player_cursor > #player_positions then
		spawn_block_player_cursor = 1
	end
	local now = core.get_gametime()
	if not spawn_storage.valid_gametime(now) then return nil end
	-- Retain the discovered union of loaded candidate blocks across scheduler
	-- cycles. A small rotating slice gives known regions service without letting
	-- the cache starve discovery of newly activated blocks.
	local cached_checks = 0
	local cached_scan_limit = math.min(CACHED_BLOCKS_PER_ATTEMPT,
		#player_region_blocks)
	while cached_checks < cached_scan_limit and #player_region_blocks > 0 do
		if budget.block_checks >= budget.block_limit then
			budget.block_budget_exhausted = true
			return nil
		end
		if player_region_block_cursor > #player_region_blocks then
			player_region_block_cursor = 1
		end
		local index = player_region_block_cursor
		local block = player_region_blocks[index]
		player_region_block_cursor = player_region_block_cursor % #player_region_blocks + 1
		budget.block_checks = budget.block_checks + 1
		cached_checks = cached_checks + 1
		local player_pos = nearest_player_for_block(block, player_positions)
		local center = {
			x = block.x * spawn_block_size + math.floor(spawn_block_size / 2),
			y = block.y * spawn_block_size + math.floor(spawn_block_size / 2),
			z = block.z * spawn_block_size + math.floor(spawn_block_size / 2),
		}
		if not player_pos or not core.is_native_mob_spawn_block_active(center) then
			player_region_block_keys[block_key(block)] = nil
			table.remove(player_region_blocks, index)
			recent_spawn_state.region_blocks = #player_region_blocks
			player_region_block_cursor = index
		elseif player_pos then
			local found, found_player = inspect_candidate(block, player_pos, seen,
				species, budget, spawn_cycle, now, true, rule)
			if found then
				return found, found_player, reservation_block(found, rule)
			end
		end
	end
	for _ = 1, #spawn_block_offsets * #player_positions do
		if budget.block_checks >= budget.block_limit then
			budget.block_budget_exhausted = true
			return nil
		end
		budget.block_checks = budget.block_checks + 1
		local player_pos = player_positions[spawn_block_player_cursor]
		spawn_block_player_cursor = spawn_block_player_cursor + 1
		if spawn_block_player_cursor > #player_positions then
			spawn_block_player_cursor = 1
			spawn_block_cursor = (spawn_block_cursor + 1) % #spawn_block_offsets
		end
		local offset = spawn_block_offsets[spawn_block_cursor + 1]
		local center_x = math.floor(player_pos.x / spawn_block_size)
		local center_y = math.floor(player_pos.y / spawn_block_size)
		local center_z = math.floor(player_pos.z / spawn_block_size)
		local x, y, z = center_x + offset.x, center_y + offset.y,
			center_z + offset.z
		local key = x .. ":" .. y .. ":" .. z
		local species_key = species .. "@" .. key
		if not seen[species_key] and not recent_spawn_blocks[species_key] then
			local block = {x=x, y=y, z=z}
			-- Natural spawning is limited to already active mapblocks. Avoid
			-- spending terrain probes on coordinates that would have to emerge.
			local block_center = {
				x = x * spawn_block_size + math.floor(spawn_block_size / 2),
				y = y * spawn_block_size + math.floor(spawn_block_size / 2),
				z = z * spawn_block_size + math.floor(spawn_block_size / 2),
			}
			if core.is_native_mob_spawn_block_active(block_center) then
				remember_region_block(block)
				local found, found_player = inspect_candidate(block, player_pos, seen,
					species, budget, spawn_cycle, now, true, rule)
				if found then
					return found, found_player, reservation_block(found, rule)
				end
			end
		end
	end
	return nil
end

	return next_spawn_block
end
