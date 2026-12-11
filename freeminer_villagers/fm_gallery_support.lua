-- Bounded, administrator-directed timber reinforcement for an existing
-- stone gallery. Construction itself uses the saved build-project journal.
local api = freeminer_villagers
local TEMPLATE_PREFIX = "gallery_braces_"
local MAX_COORD = 300000
local MAX_BRACES = 8

local anchors = {
	east = {x=1, y=0, z=0},
	west = {x=-1, y=0, z=0},
	north = {x=0, y=0, z=-1},
	south = {x=0, y=0, z=1},
}
local directions = {"east", "west", "north", "south"}

local function safe_solid(pos)
	if not api.is_safe_node_position(pos) then return false end
	local node = core.get_node_or_nil(pos)
	local def = node and core.registered_nodes[node.name]
	return node and node.name ~= "ignore" and def and def.walkable and
		(def.damage_per_second or 0) <= 0 and
		(def.liquidtype == nil or def.liquidtype == "none") and
		core.get_item_group(node.name, "falling_node") <= 0 and
		core.get_item_group(node.name, "water") <= 0 and
		core.get_item_group(node.name, "lava") <= 0
end

local function parse_position(args)
	local pos = {}
	for index, axis in ipairs({"x", "y", "z"}) do
		local value = args[index]
		if type(value) ~= "string" or not value:match("^%-?%d+$") then return nil end
		local number = tonumber(value)
		if not number or number < -MAX_COORD or number > MAX_COORD then return nil end
		pos[axis] = number
	end
	return pos
end

function api.validate_gallery_support_site(village, area_id, brace, actor, direction)
	if type(village) ~= "table" or type(area_id) ~= "string" or
		type(actor) ~= "string" or type(brace) ~= "table" then return false end
	local area = api.area_for(village, area_id)
	local anchor_offset = anchors[direction]
	if not area or area.kind ~= "stone" or area.actor ~= actor or not anchor_offset then return false end
	local wall = {x=brace.x+anchor_offset.x, y=brace.y, z=brace.z+anchor_offset.z}
	local floor = {x=brace.x, y=brace.y-2, z=brace.z}
	local feet = {x=brace.x, y=brace.y-1, z=brace.z}
	local overhang = {x=brace.x, y=brace.y+1, z=brace.z}
	local path = {x=brace.x-anchor_offset.x, y=brace.y-1, z=brace.z-anchor_offset.z}
	local path_head = {x=path.x, y=brace.y, z=path.z}
	local path_floor = {x=path.x, y=brace.y-2, z=path.z}
	for _, pos in ipairs({brace, wall, floor, feet, overhang,
			path, path_head, path_floor}) do
		if not api.in_approved_area(village, pos, area.id) or
				not api.inside_village(village, pos) or
				core.is_protected(pos, actor) or core.is_protected(pos, "") then
			return false
		end
	end
	local brace_node = api.is_safe_node_position(brace) and core.get_node_or_nil(brace)
	local feet_node = core.get_node_or_nil(feet)
	local path_node, path_head_node = core.get_node_or_nil(path), core.get_node_or_nil(path_head)
	return brace_node and brace_node.name == "air" and feet_node and feet_node.name == "air" and
		path_node and path_node.name == "air" and path_head_node and path_head_node.name == "air" and
		safe_solid(floor) and safe_solid(path_floor) and safe_solid(wall) and safe_solid(overhang)
end

core.register_on_mods_loaded(function()
	if not core.registered_nodes["default:stone"] or
			not core.registered_items["default:wood"] then
		core.log("warning", "[freeminer_villagers] gallery support unavailable: " ..
			"Default Game stone or wood is not registered")
		return
	end
	for _, anchor_direction in ipairs(directions) do
		local anchor_offset = anchors[anchor_direction]
		for _, path_direction in ipairs(directions) do
			local path_offset = anchors[path_direction]
			if anchor_offset.x * path_offset.x + anchor_offset.z * path_offset.z == 0 then
				for count = 1, MAX_BRACES do
					local steps = {}
					for index = 0, count - 1 do
						local distance = index * 2
						local pos = {x=path_offset.x*distance, y=0, z=path_offset.z*distance}
						steps[#steps + 1] = {
							pos = pos,
							support = {x=pos.x+anchor_offset.x, y=0,
								z=pos.z+anchor_offset.z},
							foundation = {x=pos.x, y=-2, z=pos.z},
							max_down = 1,
							item = "default:wood",
							node = {name="default:wood"},
							expected = {name="air"},
						}
					end
					local template_id = TEMPLATE_PREFIX .. anchor_direction .. "_" ..
						path_direction .. "_" .. count
					local ok, err = api.register_build_template(template_id, {
						version = 1, title = "Gallery roof braces", steps = steps,
					})
					if not ok then
						core.log("error", "[freeminer_villagers] failed to register gallery support: " ..
					 template_id .. ": " ..
							tostring(err))
					end
				end
			end
		end
	end
end)

core.register_chatcommand("village_gallery_support", {
	params = "<village> <stone_area> <brace_x> <brace_y> <brace_z> <anchor_direction> <path_direction> <count>",
	description = "Queue a bounded line of timber braces in an existing stone gallery",
	privs = {server=true},
	func = function(actor, param)
		local args = {}
		for part in param:gmatch("%S+") do args[#args + 1] = part end
		if #args ~= 8 then
			return false, "Usage: /village_gallery_support <village> <stone_area> " ..
				"<brace_x> <brace_y> <brace_z> <anchor_direction> " ..
				"<path_direction> <count 1-8>"
		end
		local brace = parse_position({args[3], args[4], args[5]})
		local anchor_offset, path_offset = anchors[args[6]], anchors[args[7]]
		local count = args[8]:match("^%d+$") and tonumber(args[8])
		if not brace or not anchor_offset or not path_offset or
				anchor_offset.x * path_offset.x + anchor_offset.z * path_offset.z ~= 0 or
				not count or count < 1 or count > MAX_BRACES then
			return false, "Invalid brace position, directions, or count"
		end
		local village, load_error = api.get(args[1])
		if not village then return false, load_error or "Unknown village" end
		local area = api.area_for(village, args[2])
		if not area or area.kind ~= "stone" then return false, "Select an approved stone resource area" end
		for index = 0, count - 1 do
			local distance = index * 2
			local position = {x=brace.x+path_offset.x*distance, y=brace.y,
				z=brace.z+path_offset.z*distance}
			if not api.validate_gallery_support_site(village, area.id,
					position, area.actor, args[6]) then
				return false, "Each brace must have an air target, stable roof and anchor, " ..
					"and clear supported walking lane inside the approved area"
			end
		end
		local template = TEMPLATE_PREFIX .. args[6] .. "_" .. args[7] .. "_" .. count
		local clear, reason = api.check_build_site(village, template, brace, area.actor, 0)
		if not clear then return false, reason or "Gallery support site is unsuitable" end
		local job, project_error = api.add_build_project(args[1], template, brace,
			area.actor, 0, function(current_village, project_id)
			current_village.projects[project_id].gallery_area = area.id
			current_village.projects[project_id].gallery_anchor_direction = args[6]
			return true
		end, "gallery_support")
		if not job then return false, project_error or "Could not queue gallery support" end
		core.log("action", "[fm_villagers] event=gallery_support actor=" .. actor ..
			" village=" .. args[1] .. " area=" .. args[2] ..
			" braces=" .. count .. " start=" .. core.pos_to_string(brace))
		return true, "Gallery support project queued: " .. count ..
			" braces, build job " .. tostring(job)
	end,
})
