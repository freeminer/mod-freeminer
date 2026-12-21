-- Native terrain proposals remain advisory until every cell passes the same
-- Lua ownership, support, protection and worker-approach checks as legacy plots.
local api = freeminer_villagers

local function allowed(village, pos, actor)
	return api.is_safe_node_position(pos) and api.inside_village(village,pos) and
		not core.is_protected(pos,actor) and not core.is_protected(pos,"")
end

local function valid_plan(village, plan, actor, rotation)
	local origin = plan and api._position(plan.origin)
	if not origin or type(plan.grade) ~= "number" or plan.origin.y ~= plan.grade+1 or
			not allowed(village,origin,actor) then return nil end
	local result = {origin=api._copy(origin),grade=plan.grade,rotation=rotation or 0,
		cuts={},fills={}}
	local edits = 0
	for _, proposed in ipairs(plan.cuts or {}) do
		local pos, expected = api._position(proposed.pos), proposed.expected
		if not pos or type(expected) ~= "table" or not allowed(village,pos,actor) then return nil end
		local node = core.get_node_or_nil(pos)
		if not node or node.name ~= expected.name or
				(node.param2 or 0) ~= (expected.param2 or 0) then return nil end
		local safe = api.inspect_grade_change(pos,actor,"cut")
		local standing = safe and api.find_standing(pos,actor)
		if not standing then return nil end
		edits = edits+1
		result.cuts[#result.cuts+1] = {pos=api._copy(pos),
			expected={name=node.name,param2=node.param2 or 0},standing=standing}
	end
	local planned = {}
	for _, pos in ipairs(plan.fills or {}) do
		pos = api._position(pos)
		if not pos or not allowed(village,pos,actor) then return nil end
		local node = core.get_node_or_nil(pos)
		local below = {x=pos.x,y=pos.y-1,z=pos.z}
		if not node or node.name ~= "air" then return nil end
		-- Stacked fills stand on a previous saved plan cell, not guesswork.
		local stacked = planned[below.x..":"..below.y..":"..below.z] == true
		if not api.inspect_grade_change(pos,actor,"fill",stacked) then return nil end
		planned[pos.x..":"..pos.y..":"..pos.z] = true
		edits = edits+1
		result.fills[#result.fills+1] = api._copy(pos)
	end
	for _, pos in ipairs(plan.retained_supports or {}) do
		pos = api._position(pos)
		if not pos or not allowed(village,pos,actor) or
				not api.inspect_grade_change(pos,actor,"keep") then return nil end
	end
	if edits > 16 then return nil end
	return result
end

-- Propose at most 32 origins using real loaded node definitions. A missing
-- native function leaves the conservative legacy plot survey in charge.
function api.plan_native_pads(village, template_id, origins, actor, rotation)
	if type(core.native_village_plan_pads) ~= "function" or
			type(origins) ~= "table" or #origins == 0 or #origins > 32 then return nil end
	rotation = rotation or 0
	if rotation ~= 0 and rotation ~= 90 and rotation ~= 180 and rotation ~= 270 then
		return nil
	end
	local cells, floor = api.get_template_cells(template_id,rotation), {}
	if not cells then return nil end
	for _, cell in pairs(cells) do
		if cell.pos.y == 0 then
			floor[#floor+1] = {x=cell.pos.x,y=0,z=cell.pos.z}
		end
	end
	table.sort(floor,function(a,b)
		if a.x ~= b.x then return a.x < b.x end
		return a.z < b.z
	end)
	if #floor == 0 or #floor > 64 then return nil end
	local plans = core.native_village_plan_pads(origins,floor,4,3,16)
	if type(plans) ~= "table" then return nil end
	local result = {}
	for _, proposal in ipairs(plans) do
		local plan = valid_plan(village,proposal,actor,rotation)
		if plan then result[#result+1] = plan end
	end
	table.sort(result,function(a,b)
		local edits_a,edits_b = #a.cuts+#a.fills,#b.cuts+#b.fills
		if edits_a ~= edits_b then return edits_a < edits_b end
		if a.origin.y ~= b.origin.y then return a.origin.y < b.origin.y end
		if a.origin.x ~= b.origin.x then return a.origin.x < b.origin.x end
		return a.origin.z < b.origin.z
	end)
	return result
end
