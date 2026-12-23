-- Loaded-support and local drainage checks for bounded grade edits. Callers
-- separately validate the approved area, expected node and worker access.
local api = freeminer_villagers

local function loaded(pos)
	if not api.is_safe_node_position(pos) then return nil end
	local node = core.get_node_or_nil(pos)
	local def = node and core.registered_nodes[node.name]
	if not node or node.name == "ignore" or not def then return nil end
	return node, def
end

local function liquid(node, def)
	return (def.liquidtype or "none") ~= "none" or
		core.get_item_group(node.name, "water") > 0 or
		core.get_item_group(node.name, "lava") > 0
end

local function stable_support(node, def)
	return def and def.walkable and not liquid(node, def) and
			(def.damage_per_second or 0) <= 0 and
			core.get_item_group(node.name, "falling_node") <= 0
end

local NEIGHBORS = {
	{1, 0}, {-1, 0}, {0, 1}, {0, -1},
	{1, 1}, {1, -1}, {-1, 1}, {-1, -1},
}

function api.inspect_grade_change(pos, actor, mode, planned_support)
	if type(core.native_village_inspect_grade_change) == "function" then
		return core.native_village_inspect_grade_change(pos, actor, mode,
			planned_support)
	end
	if not api._position(pos) or type(actor) ~= "string" or
			(mode ~= "cut" and mode ~= "fill" and mode ~= "keep") or
			(planned_support ~= nil and type(planned_support) ~= "boolean") then
		return false, "invalid grade inspection"
	end
	local current, current_def = loaded(pos)
	local below_pos = {x=pos.x,y=pos.y-1,z=pos.z}
	local below, below_def = loaded(below_pos)
	if not current or not below or liquid(current, current_def) or liquid(below, below_def) then
		return false, "grade cell has unsafe or missing foundation support"
	end
	local support_pos = mode == "keep" and pos or below_pos
	local support, support_def = mode == "keep" and current or below,
		mode == "keep" and current_def or below_def
	local support_is_planned=mode=="fill" and planned_support==true and
		below.name=="air" and not core.is_protected(below_pos,actor) and
		not core.is_protected(below_pos,"")
	if not stable_support(support, support_def) and not support_is_planned or
			core.is_protected(support_pos, actor) or core.is_protected(support_pos,"") or
			(mode ~= "keep" and (core.is_protected(pos,actor) or core.is_protected(pos,""))) then
		return false, "grade cell has unsafe or missing foundation support"
	end
	-- Fluid can spread diagonally as well as along the axes. Every neighbor is
	-- loaded before deciding to open a cut or place a foundation fill.
	for _, offset in ipairs(NEIGHBORS) do
		local neighbor_pos = {x=pos.x+offset[1],y=pos.y,z=pos.z+offset[2]}
		local neighbor, neighbor_def = loaded(neighbor_pos)
		if not neighbor then return false, "grade drainage neighbor is unloaded" end
		if liquid(neighbor, neighbor_def) then
			return false, "grade change could admit water or lava"
		end
	end
	return true
end
