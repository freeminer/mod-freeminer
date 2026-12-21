-- Opt-in adaptive house layouts. Existing project execution supplies the
-- final geometry, protection, material and durability checks.
local api = freeminer_villagers
local rotations_all = {0,90,180,270}
local entrance_offset = {x=-1,y=1,z=1}

local function rotate(pos, rotation)
	if rotation == 90 then return {x=-pos.z,y=pos.y,z=pos.x} end
	if rotation == 180 then return {x=-pos.x,y=pos.y,z=-pos.z} end
	if rotation == 270 then return {x=pos.z,y=pos.y,z=-pos.x} end
	return {x=pos.x,y=pos.y,z=pos.z}
end

local function same_bounds(first, second)
	if not first or not second then return false end
	for _, axis in ipairs({"min_x","min_y","min_z","max_x","max_y","max_z"}) do
		if first[axis] ~= second[axis] then return false end
	end
	return true
end

local function same_pos(first, second)
	return first and second and first.x == second.x and first.y == second.y and
		first.z == second.z
end

function api.house_layout_alternatives(template_id)
	local family = api._house_variant_families and
		api._house_variant_families[template_id]
	if family then return api._copy(family) end
	for _, registered in pairs(api._house_variant_families or {}) do
		for _, variant in ipairs(registered) do
			if variant == template_id then return api._copy(registered) end
		end
	end
	return {template_id}
end

function api.house_layout_same_family(first, second)
	if first == second then return true end
	for _, variant in ipairs(api.house_layout_alternatives(first)) do
		if variant == second then return true end
	end
	return false
end

function api.adaptive_house_template(template_id)
	if api._house_variant_families and api._house_variant_families[template_id] then
		return true
	end
	for _, family in pairs(api._house_variant_families or {}) do
		for _, variant in ipairs(family) do
			if variant == template_id then return true end
		end
	end
	for _, registered in pairs(api._house_plank_templates or {}) do
		if registered == template_id then return true end
	end
	return false
end

function api.house_entrance_position(origin, rotation)
	local offset = rotate(entrance_offset,rotation or 0)
	return {x=origin.x+offset.x,y=origin.y+offset.y,z=origin.z+offset.z}
end

local function legacy_candidate(template_id, origin, rotation)
	rotation = rotation or 0
	return {variant_id=template_id,origin=api._copy(origin),origin_index=1,
		rotation=rotation,bounds=api.get_template_bounds(template_id,rotation),
		entrance=rotate(entrance_offset,rotation),floor={}}
end

local function validate_candidates(candidates, variants, rotations, origin)
	if type(candidates) ~= "table" or #candidates ~= #variants * #rotations then
		return false
	end
	for index, candidate in ipairs(candidates) do
		local variant_index = math.floor((index-1)/#rotations)+1
		local rotation = rotations[index-((variant_index-1)*#rotations)]
		local template_id = variants[variant_index]
		if type(candidate) ~= "table" or candidate.variant_id ~= template_id or
				candidate.rotation ~= rotation or candidate.origin_index ~= 1 or
				not same_pos(candidate.origin,origin) or
				not same_bounds(candidate.bounds,
					api.get_template_bounds(template_id,rotation)) or
				not same_pos(candidate.entrance,rotate(entrance_offset,rotation)) or
				type(candidate.floor) ~= "table" then return false end
	end
	return true
end

-- Generate no more than four candidates for a registered house. A fixed
-- rotation is used by durable grading/road reservations and legacy records.
function api.house_layout_candidates(template_id, origin, fixed_rotation)
	if not api._position(origin) then return {} end
	if fixed_rotation ~= nil and fixed_rotation ~= 0 and fixed_rotation ~= 90 and
			fixed_rotation ~= 180 and fixed_rotation ~= 270 then return {} end
	if not api.adaptive_house_template(template_id) then
		local candidate = legacy_candidate(template_id,origin,fixed_rotation or 0)
		return candidate.bounds and {candidate} or {}
	end
	local rotations = fixed_rotation ~= nil and {fixed_rotation} or rotations_all
	if type(core.native_village_compile_layout) ~= "function" then
		local candidate = legacy_candidate(template_id,origin,fixed_rotation or 0)
		return candidate.bounds and {candidate} or {}
	end
	local definition = api.get_build_template_definition(template_id)
	local positions = {}
	for index, step in ipairs(definition and definition.steps or {}) do
		positions[index] = step.pos
	end
	if #positions == 0 or #positions > 64 then
		local candidate = legacy_candidate(template_id,origin,fixed_rotation or 0)
		return candidate.bounds and {candidate} or {}
	end
	local ok, candidates = pcall(core.native_village_compile_layout,
		{origin},positions,entrance_offset,rotations)
	if not ok or type(candidates) ~= "table" or #candidates ~= #rotations then
		local candidate = legacy_candidate(template_id,origin,fixed_rotation or 0)
		return candidate.bounds and {candidate} or {}
	end
	for index, candidate in ipairs(candidates) do candidate.variant_id = template_id end
	if not validate_candidates(candidates,{template_id},rotations,origin) then
		local candidate = legacy_candidate(template_id,origin,fixed_rotation or 0)
		return candidate.bounds and {candidate} or {}
	end
	return candidates
end

local function family_fallback_candidates(variants, origin)
	local candidates = {}
	for _, variant in ipairs(variants) do
		for _, candidate in ipairs(api.house_layout_candidates(variant,origin)) do
			candidates[#candidates+1] = candidate
		end
	end
	return candidates
end

-- New surveys may choose between the default stair house and its smaller,
-- level counterpart. Durable plans call the single-template function above.
function api.house_layout_family_candidates(template_id, origin)
	local variants = api.house_layout_alternatives(template_id)
	if #variants == 1 then return api.house_layout_candidates(template_id,origin) end
	if not api._position(origin) or
			type(core.native_village_compile_layout_variants) ~= "function" then
		return family_fallback_candidates(variants,origin)
	end
	local inputs = {}
	for index, variant in ipairs(variants) do
		local definition = api.get_build_template_definition(variant)
		local positions = {}
		for index, step in ipairs(definition and definition.steps or {}) do
			positions[index] = step.pos
		end
		if #positions == 0 or #positions > 64 then
			return family_fallback_candidates(variants,origin)
		end
		inputs[index] = {id=variant,positions=positions,entrance=entrance_offset}
	end
	local ok, candidates = pcall(core.native_village_compile_layout_variants,
		{origin},inputs,rotations_all)
	if not ok or not validate_candidates(candidates,variants,rotations_all,origin) then
		return family_fallback_candidates(variants,origin)
	end
	return candidates
end
