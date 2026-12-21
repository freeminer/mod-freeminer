freeminer_villagers = {}
local api = freeminer_villagers
local rotations_seen, native_calls = {}, 0
local function copy(value)
	if type(value) ~= "table" then return value end
	local result = {}
	for key, entry in pairs(value) do result[key] = copy(entry) end
	return result
end
local function rotate(pos, rotation)
	if rotation == 90 then return {x=-pos.z,y=pos.y,z=pos.x} end
	if rotation == 180 then return {x=-pos.x,y=pos.y,z=-pos.z} end
	if rotation == 270 then return {x=pos.z,y=pos.y,z=-pos.x} end
	return copy(pos)
end
local queried_template
local function template_steps(id)
	if id == "missing_house" then return {} end
	local steps = {{pos={x=0,y=0,z=0}},{pos={x=2,y=0,z=0}}}
	if id == "house_stairs" then
		table.insert(steps,2,{pos={x=-1,y=-1,z=1}})
	end
	return steps
end
local function bounds_for(rotation, id)
	local bounds
	for _, step in ipairs(template_steps(id)) do
		local pos = rotate(step.pos, rotation)
		if not bounds then
			bounds = {min_x=pos.x,min_y=pos.y,min_z=pos.z,
				max_x=pos.x,max_y=pos.y,max_z=pos.z}
		else
			bounds.min_x = math.min(bounds.min_x,pos.x)
			bounds.max_x = math.max(bounds.max_x,pos.x)
			bounds.min_y = math.min(bounds.min_y,pos.y)
			bounds.max_y = math.max(bounds.max_y,pos.y)
			bounds.min_z = math.min(bounds.min_z,pos.z)
			bounds.max_z = math.max(bounds.max_z,pos.z)
		end
	end
	return bounds
end

core = {
	get_gametime = function() return 1000 end,
	registered_nodes = {air={walkable=false},["default:dirt"]={walkable=true}},
	get_node_or_nil = function(pos)
		return {name=pos.y == 0 and "default:dirt" or "air",param2=0}
	end,
	get_us_time = function() return 1000000 end,
	is_protected = function() return false end,
	native_mob_has_ground_paths_to = function() return true end,
	native_village_compile_layout = function(origins, positions, entrance, rotations)
		native_calls = native_calls + 1
		local result = {}
		for index, origin in ipairs(origins) do
			for _, rotation in ipairs(rotations) do
				local floor = {}
				for _, pos in ipairs(positions) do
					if pos.y == 0 then floor[#floor+1] = rotate(pos,rotation) end
				end
				result[#result+1] = {
					origin=copy(origin),origin_index=index,rotation=rotation,
					bounds=bounds_for(rotation,queried_template),floor=floor,
					entrance=rotate(entrance,rotation),
				}
			end
		end
		return result
	end,
	native_village_plan_pads = function() return true end,
}
core.native_village_compile_layout_variants = function(origins, variants, rotations)
	native_calls = native_calls + 1
	local result = {}
	for _, variant in ipairs(variants) do
		queried_template = variant.id
		for _, candidate in ipairs(core.native_village_compile_layout(origins,
			variant.positions,variant.entrance,rotations)) do
			candidate.variant_id=variant.id
			result[#result+1]=candidate
		end
	end
	return result
end
ItemStack = function()
	return {get_name=function() return "" end,get_count=function() return 0 end}
end

local origin = {x=4,y=0,z=-5}
local road_area = {id="road",kind="road",actor="alice",
	min={x=0,y=1,z=0},max={x=0,y=1,z=0}}
local blocked_area = {id="blocked",kind="stone",actor="alice",
	min={x=6,y=-1,z=-5},max={x=6,y=1,z=-5}}
local village
local allow_stair_materials = true
local admitted, road_requests = {}, {}
local function reset_village()
	village = {
		id="layout",setup_actor="alice",meeting={x=0,y=0,z=0},
		residents={},projects={},jobs={},beds={},resource_areas={copy(road_area)},
		food={healthy_checks=3,meals=30},food_checked_at=1000,
		population_cap=4,stock_targets={},
	}
	api._load = function() return village end
end

api = freeminer_villagers
api._meal_values = {"farming:bread"}
api._house_plank_templates = {["default:wood"]="house"}
api._copy = copy
api._position = function(pos)
	return type(pos) == "table" and type(pos.x) == "number" and
		type(pos.y) == "number" and type(pos.z) == "number" and pos or nil
end
api._save = function() return true end
api.get_build_template_definition = function(id)
	queried_template = id
	return {steps=template_steps(id)}
end
api.get_template_bounds = function(id, rotation) return bounds_for(rotation,id) end
api.get_template_materials = function(id)
	if id == "grade_fill" or id == "grade_fill_dirt" then
		return {["default:dirt"]=1}
	end
	if id == "grade_fill_stone" then return {["default:stone"]=1} end
	if id == "house_stairs" then
		return {["stairs:stair_cobble"]=1,["default:dirt"]=1}
	end
	if id == "missing_house" then return nil end
	return {}
end
api.get_template_cells = function(_, rotation)
	local cells = {}
	for index, step in ipairs({{x=0,y=0,z=0},{x=2,y=0,z=0}}) do
		cells[tostring(index)] = {pos=rotate(step,rotation or 0)}
	end
	return cells
end
api.get_stockpile = function() return {} end
api.get_stockpile_slot_locks = function() return {} end
api.resolve_build_template_materials = function(id)
	local supplied = id ~= "house_stairs" or allow_stair_materials
	return supplied,supplied and api.get_template_materials(id) or nil
end
api.get_food_reserve = function() return {reliable=true,meals=30} end
api.guest_bed_is_reserved = function() return false end
api.inspect_bed = function() return true end
api.inside_village = function() return true end
api.is_safe_node_position = function() return true end
api.find_reachable_origin = function() return {} end
api.plan_native_pads = function(_, _, origins, _, rotation)
	rotations_seen[#rotations_seen+1] = rotation
	return {{origin=copy(origins[1]),grade=origins[1].y-1,cuts={},fills={}}}
end
api.check_build_site = function(_, _, plot_origin, _, rotation)
	return true
end
api.add_build_project = function(_, template, plot_origin, actor, rotation)
	admitted[#admitted+1] = {template=template,origin=copy(plot_origin),rotation=rotation}
	return "build-job",plot_origin
end
api.start_house_road_link = function(_, template, plot_origin, actor, sector, rotation)
	road_requests[#road_requests+1] = {rotation=rotation,origin=copy(plot_origin)}
	return "road-job"
end
api.set_resource_areas = function(_, areas)
	village.resource_areas=copy(areas)
	local grade = village.grade_plan and village.grade_plan.area
	local present = false
	for _,area in ipairs(village.resource_areas) do
		if grade and area.id==grade.id then present=true end
	end
	if grade and not present then village.resource_areas[#village.resource_areas+1]=copy(grade) end
	return true
end

-- fm_plots refers to helpers installed by later modules at call time.
dofile("mods/freeminer/freeminer_villagers/fm_flexible_layout.lua")
dofile("mods/freeminer/freeminer_villagers/fm_plots.lua")

reset_village()
table.insert(village.resource_areas,blocked_area)
local job = assert(api.plan_plot("layout","house",true))
assert(job == "build-job" and #admitted == 1 and admitted[1].rotation == 90)
assert(admitted[1].origin.x == origin.x and admitted[1].origin.z == origin.z)
local saw_rotated_floor = false
for _, rotation in ipairs(rotations_seen) do
	if rotation == 90 then saw_rotated_floor = true end
end
assert(saw_rotated_floor,"the obstructed zero-turn footprint must try a rotated floor")

-- Equal-edit alternatives remain available for actual site clearance checks.
reset_village()
local site_rotations = {}
api.check_build_site = function(_, _, _, _, rotation)
	site_rotations[#site_rotations+1] = rotation
	return rotation == 90
end
assert(api.plan_plot("layout","house",true) == "build-job")
assert(site_rotations[1] == 0 and site_rotations[2] == 90 and
	admitted[#admitted].rotation == 90,
	"commit-side site validation must try equal-score rotations")
api.check_build_site = function() return true end

-- Durable road reservations resume one fixed rotation without another compile.
reset_village()
village.pending_house_plot = {template="house",origin=copy(origin),actor="alice",
	road_ready=true,rotation=90}
local before = native_calls
assert(api.plan_plot("layout","house",true) == "build-job")
assert(native_calls == before and admitted[#admitted].rotation == 90)

-- The same fixed rotation is used by the road-to-house handoff.
table.insert(village.resource_areas,blocked_area)
village.pending_house_plot = nil
village.plot_cursor = 0
local reaches = api.find_reachable_origin
api.find_reachable_origin = function() return nil end
local before_road = #road_requests
api.plan_plot("layout","house",true)
assert(#road_requests > before_road and road_requests[#road_requests].rotation == 90)
api.find_reachable_origin = reaches

-- A finished grading plan retains its rotation and releases only its own area.
reset_village()
local grade_area = {id="grade_done",kind="grade",actor="alice",min=copy(origin),max=copy(origin)}
village.resource_areas = {copy(grade_area),copy(road_area)}
village.grade_plan = {
	id="grade_done",template="house",origin=copy(origin),actor="alice",rotation=90,
	cuts={},fills={},phase="finish",cut_index=1,fill_index=1,area=grade_area,
	for_existing_residents=true,
}
local before_grade = native_calls
assert(api.plan_plot("layout","house",true) == "build-job")
assert(native_calls == before_grade and admitted[#admitted].rotation == 90)
assert(#village.resource_areas == 1 and village.resource_areas[1].kind == "road")

-- Starter housing uses the same rotated resource-overlap checks.
reset_village()
village.residents = {{}}
village.next_project = 1
local initial_origin = {x=6,y=0,z=0}
village.resource_areas = {
	{id="initial_obstruction",kind="stone",actor="alice",
		min={x=8,y=0,z=0},max={x=8,y=2,z=0}},
}
api.add_build_project = function(_, template, plot_origin, actor, rotation)
	local id = tostring(village.next_project)
	village.next_project = village.next_project + 1
	village.projects[id] = {template=template,origin=copy(plot_origin),
		rotation=rotation,complete=false}
	return "initial-job",plot_origin
end
core.register_on_mods_loaded = function() end
dofile("mods/freeminer/freeminer_villagers/fm_growth.lua")
assert(api.plan_initial_housing("layout") == "initial-job")
assert(village.projects["1"].rotation == 90 and
	village.projects["1"].origin.x == initial_origin.x)

-- Road and house rotations are independent in both pending-road cases.
ItemStack = function(value)
	local name, count = tostring(value or ""):match("^(%S+)%s+(%d+)$")
	return {get_name=function() return name or "" end,
		get_count=function() return tonumber(count) or 0 end}
end
local entrance_used, road_project_rotation
local road_cells = {{x=2,y=1,z=1}}
local road_helpers = {
	same_area = function() return true end,
	request_road_stock = function() return true end,
	release_pending_house_plot = function() return nil end,
	ROAD_ITEM = "default:gravel", STAIR_ITEM = "stairs:stair_cobble",
	find_road_link = function(_, entrance)
		entrance_used = copy(entrance)
		return {template="road",origin={x=1,y=1,z=1},rotation=270,cells=road_cells,
			entrance=copy(entrance),source_road={x=0,y=1,z=0},
			area={id="road-link",kind="road",actor="alice",
				min={x=1,y=1,z=1},max={x=2,y=1,z=1}}}
	end,
}
local road_module = dofile("mods/freeminer/freeminer_villagers/fm_village_roads_house.lua")
road_module(api,road_helpers)
api.get_stockpile = function() return {"default:gravel 1"} end
api.near = function(first, second) return first.x == second.x and first.y == second.y and
	first.z == second.z end
api.add_build_project = function(_, template, road_origin, actor, road_rotation, on_create)
	road_project_rotation = road_rotation
	local created_id = tostring(village.next_project)
	village.next_project = village.next_project + 1
	assert(on_create(village,created_id) ~= false)
	return created_id
end
local function start_road(clearance)
	village.pending_house_plot = clearance and {
		template="house",origin=copy(initial_origin),actor="alice",rotation=90,
		clearance_ready=true,
	} or nil
	return assert(api.start_house_road_link("layout","house",initial_origin,"alice",nil,90))
end
start_road(false)
assert(road_project_rotation == 270 and village.pending_house_plot.rotation == 90)
local safe_entrance = api.house_entrance_position(initial_origin,90)
assert(entrance_used.x == safe_entrance.x and entrance_used.y == safe_entrance.y and
	entrance_used.z == safe_entrance.z)
start_road(true)
assert(road_project_rotation == 270 and village.pending_house_plot.rotation == 90)

-- The ordinary stair house and its smaller level variant are independent
-- candidates, sharing the same stock snapshot without duplicate reservations.
api._house_variant_families = {house_stairs={"house_stairs","house"}}
api.add_build_project = function(_, template, plot_origin, actor, rotation)
	admitted[#admitted+1] = {template=template,origin=copy(plot_origin),rotation=rotation}
	return "build-job",plot_origin
end
reset_village()
allow_stair_materials = true
api.check_build_site = function(_, template) return template ~= "house_stairs" end
assert(api.plan_plot("layout","house_stairs",true) == "build-job")
assert(admitted[#admitted].template == "house",
	"a rejected stair foundation must select the compact house variant")

reset_village()
allow_stair_materials = false
api.check_build_site = function() return true end
assert(api.plan_plot("layout","house_stairs",true) == "build-job")
assert(admitted[#admitted].template == "house",
	"an unavailable stair bill must not block its level counterpart")

reset_village()
allow_stair_materials = true
village.pending_house_plot = {template="house",origin=copy(origin),actor="alice",
	road_ready=true,rotation=0}
local pending_compiles = native_calls
assert(api.plan_plot("layout","house_stairs",true) == "build-job")
assert(native_calls == pending_compiles and admitted[#admitted].template == "house",
	"a pending compact house must survive a caller requesting the default family")

-- Without the plural compiler, every family member keeps variant/turn order.
local plural_compiler = core.native_village_compile_layout_variants
core.native_village_compile_layout_variants = nil
local fallback = api.house_layout_family_candidates("house_stairs",origin)
assert(#fallback==8)
for index,candidate in ipairs(fallback) do
	local expected_id = index<=4 and "house_stairs" or "house"
	local expected_rotation = ((index-1)%4)*90
	assert(candidate.variant_id==expected_id and candidate.rotation==expected_rotation,
		"family fallback must retain variant-major and quarter-turn order")
	local expected_bounds = api.get_template_bounds(expected_id,expected_rotation)
	for _,axis in ipairs({"min_x","min_y","min_z","max_x","max_y","max_z"}) do
		assert(candidate.bounds[axis]==expected_bounds[axis],
			"fallback candidates must retain actual template bounds")
	end
end
reset_village()
allow_stair_materials = false
api.check_build_site = function() return true end
assert(api.plan_plot("layout","house_stairs",true)=="build-job" and
	admitted[#admitted].template=="house",
	"the plural-compiler fallback must admit the feasible compact alternative")

-- Older engines without either compiler still get one real zero-turn per variant.
local single_compiler = core.native_village_compile_layout
core.native_village_compile_layout = nil
local zero_turn = api.house_layout_family_candidates("house_stairs",origin)
assert(#zero_turn==2 and zero_turn[1].variant_id=="house_stairs" and
	zero_turn[1].rotation==0 and zero_turn[2].variant_id=="house" and
	zero_turn[2].rotation==0)
reset_village()
assert(api.plan_plot("layout","house_stairs",true)=="build-job" and
	admitted[#admitted].template=="house",
	"zero-turn family fallbacks must still select the compact alternative")
local legacy = api.house_layout_family_candidates("legacy_house",origin)
assert(#legacy==1 and legacy[1].variant_id=="legacy_house" and legacy[1].rotation==0,
	"legacy IDs must retain their single-candidate fallback semantics")
api._house_variant_families.house_stairs={"house_stairs","missing_house","house"}
local valid_only = api.house_layout_family_candidates("house_stairs",origin)
assert(#valid_only==2 and valid_only[1].variant_id=="house_stairs" and
	valid_only[2].variant_id=="house",
	"fallbacks must not invent candidates for templates without real bounds")
api._house_variant_families.house_stairs={"house_stairs","house"}
core.native_village_compile_layout = single_compiler
core.native_village_compile_layout_variants = plural_compiler

-- A compact house's actual bill, not the unavailable stair bill, reserves fill.
reset_village()
allow_stair_materials = false
api.get_stockpile = function() return {"default:dirt 1"} end
api.inspect_grade_change = function() return true end
api.plan_native_pads = function(_, _, origins)
	return {{origin=copy(origins[1]),grade=origins[1].y-1,cuts={},fills={{
		x=origins[1].x,y=origins[1].y+1,z=origins[1].z,
	}}}}
end
local before_fill = #admitted
local fill_job,fill_reason = api.plan_plot("layout","house_stairs",true)
assert(fill_job=="build-job",tostring(fill_reason))
assert(village.grade_plan and village.grade_plan.template=="house" and
	village.grade_plan.fill_template=="grade_fill_dirt" and
	#village.grade_plan.fills==1,
	"the compact grade plan must admit its fill against the compact material bill")
assert(#admitted==before_fill+1 and admitted[#admitted].template=="grade_fill_dirt",
	"the admitted fill project must use the stock-compatible fill template")

print("adaptive layout planning and rotation recovery checks passed")
