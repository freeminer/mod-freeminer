-- Flexible, game-defined material palettes. A project freezes substitutions at
-- admission so stock reservations, repairs and restart recovery stay exact.
local api = freeminer_villagers
local flexible = {}
local option_cache
local sequence = 0

local function usable_block(name)
	local def = core.registered_nodes[name]
	local item = core.registered_items[name]
	if not def or not item or item.type ~= "node" or not def.walkable or
			def.buildable_to or (def.damage_per_second or 0) > 0 or
			(def.liquidtype or "none") ~= "none" or
			core.get_item_group(name, "falling_node") > 0 or
			core.get_item_group(name, "water") > 0 or
			core.get_item_group(name, "lava") > 0 then return false end
	-- Partial collision boxes are not load-bearing wall, floor or roof cells.
	return not def.node_box or def.node_box.type == "regular"
end

local function options_for(role)
	if not option_cache then
		option_cache = {}
		for name in pairs(core.registered_nodes) do
			if usable_block(name) then option_cache[name] = true end
		end
	end
	local result, seen = {role.preferred}, {[role.preferred]=true}
	for _, item in ipairs(role.items or {}) do
		if usable_block(item) and not seen[item] then
			result[#result+1], seen[item] = item, true
		end
	end
	local names = {}
	for name in pairs(option_cache) do names[#names+1] = name end
	table.sort(names)
	for _, name in ipairs(names) do
		if not seen[name] then
			for _, group in ipairs(role.groups or {}) do
				if core.get_item_group(name, group) > 0 then
					result[#result+1] = name
					seen[name] = true
					break
				end
			end
		end
	end
	return result
end

-- Keep policies separate from resolved one-off projects. The original item is
-- preferred; other registered regular cubes come from configurable item groups.
function api.register_flexible_build_template(base_id, roles)
	if type(base_id) ~= "string" or #base_id > 50 or flexible[base_id] or
			type(roles) ~= "table" then return nil, "invalid flexible template" end
	local original = api.get_build_template_definition and
		api.get_build_template_definition(base_id)
	if not original then return nil, "base construction template is unavailable" end
	local mapped, count = {}, 0
	for item, role in pairs(roles) do
		if type(item) ~= "string" or type(role) ~= "table" or
				type(role.name) ~= "string" or #role.name > 64 or role.name == "" or
				core.registered_items[item] == nil then
			return nil, "invalid flexible material role"
		end
		role = api._copy(role)
		role.preferred = item
		mapped[item] = role
		count = count+1
		if count > 16 then return nil, "too many material roles" end
	end
	local id = base_id .. "_flexible"
	local registered, err = api.register_build_template(id, original)
	if not registered then return nil, err or "could not register flexible construction template" end
	local entry = {id=id, definition=original, roles=mapped}
	flexible[base_id] = entry
	flexible[id] = entry
	return id
end

local function requirements(base_id)
	local def = flexible[base_id].definition
	local steps, roles = {}, {}
	for index, step in ipairs(def.steps) do
		local role = flexible[base_id].roles[step.item]
		steps[index] = {role=role and role.name or "", preferred_item=step.item}
		if role and not roles[role.name] then roles[role.name] = options_for(role) end
	end
	return steps, roles
end

local function allocate(steps, options, stock)
	if type(core.native_village_select_materials) == "function" then
		return core.native_village_select_materials(steps, options, stock)
	end
	-- Bounded Lua fallback for non-native test environments. Prefer a uniform
	-- option per role; fragment a role only when no one item can cover it.
	local counts, uniform = {}, {}
	for _, step in ipairs(steps) do
		if step.role ~= "" then counts[step.role] = (counts[step.role] or 0)+1 end
	end
	local remaining = api._copy(stock)
	for role, needed in pairs(counts) do
		local preferred
		for _, step in ipairs(steps) do if step.role == role then
			preferred = step.preferred_item break
		end end
		for _, item in ipairs(options[role] or {}) do
			if not uniform[role] and (remaining[item] or 0) >= needed then
				uniform[role] = item
			end
			if uniform[role] == preferred then break end
		end
	end
	local items, bill = {}, {}
	for _, step in ipairs(steps) do
		local candidates = uniform[step.role] and {uniform[step.role]} or
			(step.role ~= "" and options[step.role] or {step.preferred_item})
		local best, count
		for _, item in ipairs(candidates or {}) do
			local available = remaining[item] or 0
			if item == step.preferred_item and available >= 1 then
				best, count = item, available
				break
			elseif not best or available > count or
					available == count and item < best then best, count = item, available end
		end
		if not best or (count or 0) < 1 then
			return {complete=false, blocker="insufficient stock for material role " .. step.role,
				items={}, bill={}}
		end
		items[#items+1] = best
		bill[best] = (bill[best] or 0)+1
		remaining[best] = remaining[best]-1
	end
	return {complete=true, items=items, bill=bill, blocker=""}
end

function api.available_build_materials(village, actor)
	local stacks, locks = api.get_stockpile(village.id, actor),
		api.get_stockpile_slot_locks(village.id, actor)
	if not stacks or not locks then return nil end
	local result = {}
	for index, value in ipairs(stacks) do
		if not locks[index] then
			local stack = ItemStack(value)
			result[stack:get_name()] = (result[stack:get_name()] or 0)+stack:get_count()
		end
	end
	return result
end

function api.build_template_is_flexible(id)
	return flexible[id] ~= nil
end

local function resolve(id, stock)
	if not flexible[id] then
		local bill = api.get_template_materials(id)
		if not bill then return false, nil, nil, "unknown construction template" end
		for item, needed in pairs(bill) do
			if (stock[item] or 0) < needed then
				return false, nil, nil, "insufficient whole-template supplies"
			end
		end
		return true, bill, nil, nil
	end
	local steps, roles = requirements(id)
	local allocation, err = allocate(steps, roles, stock)
	if not allocation or not allocation.complete then
		return false, nil, nil,
			(allocation and allocation.blocker) or err or "material allocation unavailable"
	end
	local definition = api._copy(flexible[id].definition)
	for index, step in ipairs(definition.steps) do
		local item = allocation.items[index]
		if flexible[id].roles[step.item] then
			step.item = item
			step.node = {name=item, param2=(step.node and step.node.param2) or 0}
		end
	end
	definition.title = (definition.title or id) .. " (local materials)"
	return true, allocation.bill, definition, nil
end

function api.resolve_build_template_materials(id, stock)
	if type(stock) ~= "table" then return false, nil, nil, "material stock is unavailable" end
	return resolve(id, stock)
end

local function concrete_instance_id(prefix, definition)
	if type(core.native_village_template_identity) == "function" then
		return api.concrete_template_identity(prefix,definition)
	end
	local id
	repeat
		sequence = sequence+1
		id = prefix .. "_" .. sequence
	until not api.get_build_template_definition(id)
	return id
end

function api.freeze_resolved_build_template(base_id, definition)
	if not flexible[base_id] or type(definition) ~= "table" then return base_id end
	local id, identity_error = concrete_instance_id(flexible[base_id].id,definition)
	if not id then return nil,nil,identity_error end
	if not api.get_build_template_definition(id) then
		local registered, err = api.register_build_template(id, definition)
		if not registered then return nil, nil, err end
	end
	return id, definition
end

-- Road variants retain the surveyed corridor, supports and expected surface.
function api.can_supply_road_materials(count, stock)
	if type(count) ~= "number" or count % 1 ~= 0 or count < 1 or count > 64 or
			type(stock) ~= "table" then return false end
	local steps = {}
	for index = 1,count do steps[index] = {role="road",preferred_item="default:gravel"} end
	local options = {road=options_for({preferred="default:gravel",
		items={"default:cobble"},groups={"stone","gravel"}})}
	local allocation = allocate(steps,options,stock)
	return allocation ~= nil and allocation.complete == true
end

-- Road variants retain the surveyed corridor, supports and expected surface.
-- Only the ordinary, full-cube paving item is allocated flexibly.
function api.create_flexible_road_template(link, stock)
	local base = api.get_build_template_definition(link.template)
	if not base then return nil, nil, nil, "road template unavailable" end
	local steps, cells = {}, link.cells or {}
	if #cells == 0 or #cells > 64 then return nil, nil, nil, "invalid road length" end
	for index, cell in ipairs(cells) do
		steps[index] = {role="road", preferred_item="default:gravel"}
	end
	local options = {road=options_for({preferred="default:gravel",
		items={"default:cobble"}, groups={"stone","gravel"}})}
	local allocation, err = allocate(steps, options, stock)
	if not allocation or not allocation.complete then
		return nil, nil, nil, (allocation and allocation.blocker) or err or
			"insufficient road materials"
	end
	local definition = api._copy(base)
	definition.title = (base.title or "Village road") .. " (local materials)"
	definition.steps = {}
	for index, cell in ipairs(cells) do
		local pos = {x=cell.x-link.origin.x,y=cell.y-link.origin.y,z=cell.z-link.origin.z}
		local item = allocation.items[index]
		definition.steps[index] = {pos=pos,support={x=pos.x,y=pos.y-1,z=pos.z},
			item=item,node={name=item,param2=0}}
	end
	local id, identity_error = concrete_instance_id("road_flexible",definition)
	if not id then return nil,nil,nil,identity_error end
	if not api.get_build_template_definition(id) then
		local registered, register_error = api.register_build_template(id, definition)
		if not registered then return nil, nil, nil, register_error end
	end
	return id, definition, definition.steps[1].item
end

if core.register_on_mods_loaded then core.register_on_mods_loaded(function()
	local roles = {
		["default:cobble"]={name="masonry",groups={"stone"}},
		["default:stone"]={name="masonry",groups={"stone"}},
	}
	api._house_variant_families = {}
	for wood, template in pairs(api._house_plank_templates or {}) do
		local house_roles = api._copy(roles)
		house_roles[wood] = {name="planks",groups={"wood"}}
		local flexible_id = api.register_flexible_build_template(template, house_roles)
		if flexible_id then
			api._house_plank_templates[wood] = flexible_id
			api._house_variant_families[flexible_id] = {flexible_id}
			local level = template:match("^(.*)_stairs$")
			if level and api.get_build_template_definition(level) then
				local level_id = api.register_flexible_build_template(level, house_roles)
				if level_id then
					table.insert(api._house_variant_families[flexible_id],level_id)
				end
			end
		end
	end
end) end

