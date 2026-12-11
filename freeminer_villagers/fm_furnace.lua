-- Configured Default Game furnace sites and checked single-item fuel selection.
-- Stock transport and durable cooking work are implemented in fm_cook_job.lua.
local api = freeminer_villagers
local approved_fuels = {
	["default:coal_lump"] = true,
	["default:tree"] = true,
	["default:wood"] = true,
	["default:stick"] = true,
}

function api.inspect_default_furnace(village_id, pos, actor)
	local village = api.get(village_id)
	if not village or type(actor) ~= "string" or actor ~= village.setup_actor or
			not api.is_safe_node_position(pos) or not api.inside_village(village, pos) then
		return nil, "invalid furnace worksite"
	end
	local node = core.get_node_or_nil(pos)
	if not node or (node.name ~= "default:furnace" and node.name ~= "default:furnace_active") then
		return nil, "furnace unavailable"
	end
	if core.is_protected(pos, actor) then return nil, "furnace protected" end
	local inv = core.get_meta(pos):get_inventory()
	if inv:get_size("src") ~= 1 or inv:get_size("fuel") ~= 1 or inv:get_size("dst") ~= 4 then
		return nil, "invalid furnace inventory"
	end
	local standing = api.find_standing(pos, actor)
	if not standing or not api.line_to_node_clear(standing, pos) then return nil, "furnace inaccessible" end
	return {pos=api._copy(pos), standing=standing, actor=actor, node=node.name}
end

function api.set_default_furnace(village_id, pos, actor)
	local village = api._load(village_id)
	if not village or actor ~= village.setup_actor then return false, "village actor required" end
	for _, job in ipairs(village.jobs) do
		if job.kind == "cook" or job.kind == "return_fuel" then return false, "cooking work is pending" end
	end
	if pos then
		local site, err = api.inspect_default_furnace(village_id, pos, actor)
		if not site then return false, err end
		village.furnace = site.pos
	else
		village.furnace = nil
	end
	if not api._save(village) then
		return false, "village storage unavailable"
	end
	return true
end

function api.get_default_furnace(village_id)
	local village = api.get(village_id)
	if not village or not village.furnace then return nil, "no furnace configured" end
	return api.inspect_default_furnace(village_id, village.furnace, village.setup_actor)
end

-- Validate a replacement-free fuel against an already selected cooking time.
function api._choose_default_fuel(stacks, locks, excluded, cook_time)
	locks = locks or {}
	if type(cook_time) ~= "number" or cook_time ~= cook_time or cook_time <= 0 or
			cook_time > 86400 then return nil end
	for index, value in ipairs(stacks or {}) do
		if not locks[index] and index ~= excluded then
			local fuel = ItemStack(value)
			if approved_fuels[fuel:get_name()] and not fuel:is_empty() then
				fuel:set_count(1)
				local result, remaining = core.get_craft_result({method="fuel", width=1, items={fuel}})
				if result and type(result.time) == "number" and result.time == result.time and
						result.time >= cook_time and result.time <= 86400 and
						not next(result.replacements or {}) and remaining and remaining.items and
						(not remaining.items[1] or remaining.items[1]:is_empty()) then
					return index, fuel:get_name(), result.time
				end
			end
		end
	end
end

-- Select single-item inputs only. The furnace itself owns cooking, timing and
-- replacements; do not choose recipes that would require tracking byproducts.
function api.find_default_cooking_inputs(village_id, input_name, output_name)
	input_name = input_name or "farming:flour"
	output_name = output_name or "farming:bread"
	if type(input_name) ~= "string" or not input_name:match("^[%w_-]+:[%w_-]+$") or
			type(output_name) ~= "string" or not output_name:match("^[%w_-]+:[%w_-]+$") then
		return nil, "invalid cooking recipe"
	end
	local village = api.get(village_id)
	if not village then return nil, "unknown village" end
	local site, err = api.get_default_furnace(village_id)
	if not site then return nil, err end
	local furnace = core.get_meta(site.pos):get_inventory()
	for _, list in ipairs({"src", "fuel", "dst"}) do
		if not furnace:is_empty(list) then return nil, "furnace already in use" end
	end
	local stacks, stock_error = api.get_stockpile(village_id, site.actor)
	local locks, lock_error = api.get_stockpile_slot_locks(village_id, site.actor)
	if not stacks or not locks then return nil, stock_error or lock_error end
	local input
	for index, value in ipairs(stacks) do
		local stack = ItemStack(value)
		if not locks[index] and stack:get_name() == input_name and stack:get_count() > 0 then
			input = index; break
		end
	end
	if not input then return nil, "no available cooking input" end
	local cooked, after = core.get_craft_result({method="cooking", width=1,
		items={ItemStack(input_name)}})
	if not cooked or not cooked.item or cooked.item:get_name() ~= output_name or
			cooked.item:get_count() ~= 1 or type(cooked.time) ~= "number" or
			cooked.time ~= cooked.time or cooked.time <= 0 or cooked.time > 86400 or
			next(cooked.replacements or {}) or not after or not after.items or
			(after.items[1] and not after.items[1]:is_empty()) then
		return nil, "unsupported cooking recipe"
	end
	local index, name, time = api._choose_default_fuel(stacks, locks, input, cooked.time)
	if not index then return nil, "no suitable fuel" end
	return {site=site, input_index=input, input=stacks[input], input_name=input_name,
		output_name=output_name, fuel_index=index,
		fuel=stacks[index], fuel_name=name, output=cooked.item:to_string(),
		cook_time=cooked.time, fuel_time=time}
end
