-- Population, household food budgets and reserve-gated expansion.
local api = freeminer_villagers
local function time() return core.get_gametime and core.get_gametime() or os.time() end
local function village_view(id, fields)
	if type(core) == "table" and
			type(core.native_village_store_fields) == "function" then
		local view = core.native_village_store_fields(id, fields)
		if view then return view end
	end
	return api._load(id)
end
local MEALS=api._meal_values
local function growth_village(id)
	return village_view(id, {
		"alarm", "beds", "boundary", "entrance", "food", "food_checked_at",
		"guest_bed_reservations", "jobs", "last_recruit", "meeting",
		"next_resident", "perimeter_expansion_blocked", "population_cap",
		"residents", "resource_areas", "sector_approach_bounds", "sectors",
		"setup_actor", "stockpile"})
end

function api.configure_village(id, actor, boundary, population_cap)
	local village=village_view(id, {
		"boundary", "food", "meeting", "population_cap", "population_cap_base",
		"sectors", "setup_actor"})
	if not village or type(actor)~="string" or #actor==0 or #actor>64 or
			type(population_cap)~="number" or population_cap%1~=0 or population_cap<1 or population_cap>128 then
		return false,"invalid village policy"
	end
	local base=village.population_cap_base
	if type(base)~="number" then
		local sector_count=0
		for _ in pairs(village.sectors or {}) do sector_count=sector_count+1 end
		base=math.max(1,population_cap-sector_count*4)
	end
	local updates={setup_actor=actor,population_cap=population_cap,
		food=village.food or {healthy_checks=0,meals=0}}
	if type(village.population_cap_base)~="number" then
		updates.population_cap_base=base
	end
	if boundary then
		local a,b=api._position(boundary.min),api._position(boundary.max)
		if not a or not b then return false end
		for _,axis in ipairs({"x","y","z"}) do
			if a[axis]>b[axis] or b[axis]-a[axis]>128 or math.abs(a[axis]-village.meeting[axis])>128 then return false end
		end
		for _,axis in ipairs({"x","z"}) do
			if village.meeting[axis]<a[axis] or village.meeting[axis]>b[axis] then return false end
		end
		updates.boundary={min=a,max=b}
	end
	if type(core.native_village_store_set_village_fields) ~= "function" or
			not core.native_village_store_set_village_fields(id, updates) then
		return false,"village storage unavailable"
	end
	return true
end

local function count(village)
	local n=0 for _ in pairs(village.residents) do n=n+1 end
	return n
end

-- Keep a saved bed assignment if any project can restore its bed node. An
-- unloaded or unknown project cannot establish that the bed is orphaned.
local function bed_has_repair_project(village, bed)
	if type(api.get_template_cells) ~= "function" then return true end
	for _, project in pairs(village.projects or {}) do
		if type(project) == "table" and type(project.template) == "string" and
				type(project.origin) == "table" and type(project.origin.x) == "number" and
				type(project.origin.y) == "number" and type(project.origin.z) == "number" then
			local cells = api.get_template_cells(project.template, project.rotation or 0,
				project.template_definition)
			if not cells then return true end
			for _, cell in pairs(cells) do
				if cell.bed and cell.pos and project.origin.x + cell.pos.x == bed.x and
						project.origin.y + cell.pos.y == bed.y and
						project.origin.z + cell.pos.z == bed.z then return true end
			end
		else
			return true
		end
	end
	return false
end

local function release_destroyed_orphan_beds(village)
	if type(core.get_node_or_nil) ~= "function" or type(core.is_protected) ~= "function" or
			type(api.is_safe_node_position) ~= "function" then return false end
	local changed = false
	for resident_id, resident in pairs(village.residents or {}) do
		local pos = resident.bed
		local node = pos and api.is_safe_node_position(pos) and core.get_node_or_nil(pos)
		local missing_bed = node and node.name == "air"
		if node and node.name ~= "ignore" and type(core.get_item_group) == "function" then
			missing_bed = core.get_item_group(node.name, "bed") ~= 1
		end
		if missing_bed and
				not core.is_protected(pos, village.setup_actor or "") and
				not core.is_protected(pos, "") and not bed_has_repair_project(village, pos) then
			for _, bed in pairs(village.beds or {}) do
				if bed.pos and api.near(bed.pos, pos, 0.01) then
					bed.usable = false
					if bed.resident == resident_id then bed.resident = nil end
				end
			end
			resident.bed = nil
			changed = true
		end
	end
	return changed
end

-- House existing residents before recruiting newcomers. Keep assignment in
-- the village record so an unloaded worker retains its claim after restart.
function api.assign_homeless_beds(id)
	local village = village_view(id, {
		"beds", "boundary", "guest_bed_reservations", "meeting", "projects",
		"residents", "resource_areas", "sector_approach_bounds", "sectors",
		"setup_actor", "stockpile"})
	if not village then return false end
	if release_destroyed_orphan_beds(village) then
		if type(core.native_village_store_set_village_fields) ~= "function" or
				not core.native_village_store_set_village_fields(id, {
					beds=village.beds, residents=village.residents,
					guest_bed_reservations=village.guest_bed_reservations}) then
			return 0
		end
	end
	local residents, beds = {}, {}
	for resident_id, resident in pairs(village.residents) do
		if not resident.bed then residents[#residents + 1] = resident_id end
	end
	for bed_id, bed in pairs(village.beds or {}) do
		if bed.usable and not bed.resident and
				not api.guest_bed_is_reserved(village, bed_id) then
			beds[#beds + 1] = bed_id
		end
	end
	table.sort(residents)
	table.sort(beds)
	local assigned = 0
	for _, bed_id in ipairs(beds) do
		local bed = village.beds[bed_id]
		local claimed = false
		for _, resident in pairs(village.residents) do
			if resident.bed and api.near(resident.bed, bed.pos, 0.01) then claimed = true; break end
		end
		if not claimed and api.inspect_bed(village, bed, village.setup_actor or "") then
			local resident_id = residents[assigned + 1]
			if not resident_id then break end
			bed.resident = resident_id
			village.residents[resident_id].bed = api._copy(bed.pos)
			assigned = assigned + 1
		end
	end
	if assigned > 0 and
			(type(core.native_village_store_set_village_fields) ~= "function" or
				not core.native_village_store_set_village_fields(id, {
					beds=village.beds, residents=village.residents,
					guest_bed_reservations=village.guest_bed_reservations})) then
		return 0
	end
	return assigned
end

function api.set_village_entrance(id, entrance, actor)
	local village=village_view(id, {
		"boundary", "meeting", "resource_areas", "sector_approach_bounds",
		"sectors", "setup_actor", "stockpile"})
	local pos=api._position(entrance)
	if not village or not pos or type(actor)~="string" or
			actor~=village.setup_actor or
			(api.inside_village and not api.inside_village(village,pos)) then
		return false,"invalid village entrance"
	end
	if type(core.native_village_store_set_village_fields) ~= "function" or
			not core.native_village_store_set_village_fields(id, {entrance=pos}) then
		return false,"village storage unavailable"
	end
	local committed=core.native_village_store_field(id, "entrance")
	if not committed or not api.near(committed,pos,0.01) then
		return false,"village entrance commit could not be verified"
	end
	return true
end

local function arrival_position(village)
	local entrance=village.entrance or village.meeting
	if not entrance or not api.find_standing then return nil end
	local standing=api.find_standing(entrance,village.setup_actor or "")
	if not standing then return nil end
	return {x=standing.x,y=standing.y+0.9,z=standing.z}
end

local function stock_counts(stacks, locks)
	local counts={}
	for index,value in ipairs(stacks or {}) do
		local stack=ItemStack(value)
		if not locks[index] and not stack:is_empty() then counts[stack:get_name()]=(counts[stack:get_name()] or 0)+stack:get_count() end
	end
	return counts
end

local function is_food_processing_job(job)
	if job.kind ~= "cook" and job.kind ~= "process" then return false end
	if type(job.output) == "string" and MEALS and MEALS[job.output] then return true end
	if job.input == "farming:flour" or job.input == "farming:wheat" then return true end
	for name in pairs(type(job.inputs) == "table" and job.inputs or {}) do
		if name == "farming:flour" or name == "farming:wheat" then return true end
	end
	return false
end

function api.plan_default_food(id)
	local village=village_view(id, {"alarm", "jobs", "residents", "setup_actor"})
	if not village or village.alarm then return end
	local reserve=api.get_food_reserve(id,village.setup_actor or "",MEALS,3)
	if not reserve or not reserve.reliable or reserve.meals<=0 then
		-- Survival food takes precedence over optional food processing. Forage
		-- scans and queues reachable wild food; retry it each planner cycle.
		if api.plan_auto_forage then
			local job=api.plan_auto_forage(id)
			if job then return job end
		end
	end
	for _,job in ipairs(village.jobs) do
		if is_food_processing_job(job) then return nil,"food work pending" end
	end
	local actor=village.setup_actor or ""
	local stacks,error=api.get_stockpile(id,actor)
	if not stacks then return nil,error end
	local locks,lock_error=api.get_stockpile_slot_locks(id,actor)
	if not locks then return nil,lock_error end
	local counts=stock_counts(stacks,locks)
	local seed_count=counts["farming:seed_wheat"] or 0
	for _,step in ipairs({{input="farming:flour",output="farming:bread",count=1},
		{input="farming:wheat",output="farming:flour",count=4}}) do
		local food=api.get_food_reserve(id,actor,MEALS,3)
		if food and food.reliable then
			local wanted=(count(village)+1)*food.daily_budget/(math.max(1,food.residents))+(food.healthy_checks or 0)
			if food.meals<=wanted and (step.input~="farming:wheat" or ((counts["farming:wheat"] or 0)>=4 and seed_count>0)) and
					(step.input~="farming:flour" or (counts["farming:flour"] or 0)>0) then
				if step.input=="farming:flour" and api.queue_default_cooking then
					local cooking_id=api.queue_default_cooking(id)
					if cooking_id then return cooking_id end
				end
				local recipe=api.find_processing_recipe(step.input,step.output,step.count)
				if recipe then return api.queue_processing(id,actor,recipe) end
			end
		end
	end
	return nil,"no eligible food processing"
end

function api.tick_village_growth(id)
	local village=growth_village(id)
	if not village then return false,"unknown village" end
	local actor=village.setup_actor or ""
	local now=time()
	-- A rejected insertion clears its spawned marker. Retry one such durable
	-- resident per planner pass so it cannot consume a bed forever.
	local pending={}
	for resident_id,resident in pairs(village.residents) do
		if (not resident.spawned or api.resident_spawn_rejected(id,resident_id,resident)) and
				not api.get_active_resident(id,resident_id) then
			pending[#pending+1]=resident_id
		end
	end
	table.sort(pending)
	if #pending>0 then
		local spawn=arrival_position(village)
		if spawn then
			local resident=village.residents[pending[1]]
			if resident and api.resident_spawn_rejected(id,pending[1],resident) then
				api.retry_rejected_resident(id,pending[1],spawn)
			else
				api.spawn_resident(id,pending[1],spawn)
			end
		end
	end
	for rid,resident in pairs(village.residents) do api.consume_household_food(id,rid) end
	village=growth_village(id)
	local food=api.get_food_reserve(id,actor,MEALS,3)
	if food and (village.food_checked_at or 0)+60<=now then
		village.food=village.food or {}
		village.food.healthy_checks=food.reliable and food.meals>(count(village)+1)*3 and
			(village.food.healthy_checks or 0)+1 or 0
		village.food_checked_at=now
		core.native_village_store_set_village_fields(id,
			{food=village.food, food_checked_at=now})
		if api.observe_food_reserve then api.observe_food_reserve(id,food,now) end
	end
	village=growth_village(id)
	local residents = count(village)
	local population_cap = village.population_cap or 4
	if residents >= population_cap then
		return false,"population cap reached (" .. residents .. "/" .. population_cap .. ")"
	end
	if not village.food or village.food.healthy_checks < 3 then
		return false,"food reserve needs 3 healthy checks (" ..
			tostring(village.food and village.food.healthy_checks or 0) .. "/3)"
	end
	if (village.last_recruit or 0)+600>now then
		return false,"recruit cooldown active"
	end
	if village.food and village.food.healthy_checks>=3 and residents<population_cap then
		local vacant
		local bed_ids = {}
		for bedid in pairs(village.beds or {}) do bed_ids[#bed_ids+1]=bedid end
		table.sort(bed_ids,function(a,b) return tostring(a)<tostring(b) end)
		for _,bedid in ipairs(bed_ids) do
			local bed=village.beds[bedid]
			if not bed.resident and not api.guest_bed_is_reserved(village, bedid) and
					api.inspect_bed(village,bed,actor) then vacant=bedid;break end
		end
		if vacant then
			local recruited, reason = api.recruit_resident(id,vacant)
			return recruited or false, reason or (recruited and "recruited resident" or "recruitment failed")
		end
		return false,"no vacant usable bed"
	end
end

function api.recruit_resident(id,bedid)
	local village=village_view(id, {
		"alarm", "beds", "boundary", "entrance", "food", "food_checked_at",
		"guest_bed_reservations", "jobs", "last_recruit", "meeting",
		"next_resident", "perimeter_expansion_blocked", "population_cap",
		"residents", "resource_areas", "sector_approach_bounds", "sectors",
		"setup_actor", "stockpile"})
	if village and village.perimeter_expansion_blocked then
		return nil,"perimeter handoff blocks village recruitment"
	end
	if village then
		for _, resident in pairs(village.residents) do
			if not resident.bed then return nil, "existing resident needs a bed" end
		end
	end
	local bed=village and village.beds and village.beds[bedid]
	local resident_count=village and count(village) or 0
	if not bed or bed.resident or bed.usable~=true or
			api.guest_bed_is_reserved(village, bedid) or
			not api.inspect_bed(village,bed,village.setup_actor or "") or
			resident_count>=(village.population_cap or 4) then return nil,"no vacant bed" end
	local food=api.get_food_reserve(id,village.setup_actor or "", MEALS,3)
	if not food or not food.reliable or food.meals<(resident_count+1)*3 or
			(village.food_checked_at or 0)+120<time() or
			(village.food and village.food.healthy_checks or 0)<3 or
			village.last_recruit~=nil and village.last_recruit+600>time() then return nil,"insufficient healthy reserve" end
	local sequence=village.next_resident or 1
	if sequence>2147483647 then return nil,"resident limit reached" end
	local spawn=arrival_position(village)
	if not spawn then return nil,"no safe public entrance position" end
	local rid="arrival_"..sequence
	if village.residents[rid] then return nil,"resident ID already exists" end
	local role=api.select_resident_role(village,resident_count+1,food)
	-- Commit the new resident, bed claim, and recruitment cooldown together.
	-- A failed write must not leave the bed reserved for an unregistered ID.
	local recruited_at=time()
	local resident={bed=api._copy(bed.pos),role=role}
	village.residents[rid]=resident
	bed.resident=rid
	if type(core.native_village_store_set_village_fields) ~= "function" or
			not core.native_village_store_set_village_fields(id, {
				next_resident=sequence+1, last_recruit=recruited_at,
				beds=village.beds, residents=village.residents}) then
		return nil,"village storage unavailable"
	end
	local object=api.spawn_resident(id,rid,spawn)
	if not object then return nil,"resident registered; spawn deferred" end
	return object,rid
end

function api.create_settlement(id,meeting,stockpile,actor,beds)
	local ok,err=api.create(id,meeting,stockpile)
	if not ok then return false,err end
	if not api.configure_village(id,actor,nil,4) or not api.bind_stockpile(id,actor) then return false,"invalid settlement" end
	local roles={"lumberjack","farmer","guard"}
	for index=1,3 do
		local bed=beds[index] or {x=meeting.x+index+1,y=meeting.y,z=meeting.z}
		local rid="resident_"..index
		if not api.add_resident(id,rid,bed,roles[index]) then return false,"invalid starter bed" end
		local spawn=api.find_standing({x=meeting.x+index,y=meeting.y,z=meeting.z},actor)
		if not spawn or not api.spawn_resident(id,rid,{x=spawn.x,y=spawn.y+.9,z=spawn.z}) then
			return false,"resident registered; spawn deferred for "..rid
		end
	end
	local targets = {["default:tree"]={base=4,per_resident=1},
		["default:sapling"]={base=1,per_resident=0},["default:cobble"]={base=38,per_resident=0},
		["default:wood"]={base=16,per_resident=0},
		["farming:seed_wheat"]={base=2,per_resident=1},["farming:bread"]={base=3,per_resident=0}}
	if core.registered_items["stairs:stair_cobble"] then
		targets["stairs:stair_cobble"]={base=1,per_resident=0}
	end
	if core.registered_items["doors:door_wood"] then
		targets["doors:door_wood"]={base=1,per_resident=0}
	end
	api.set_stock_targets(id,targets)
	return true
end

if core.register_on_mods_loaded then core.register_on_mods_loaded(function()
	local plank=core.registered_nodes["default:wood"]
	local stone=core.registered_nodes["default:stone"]
	local bed=core.registered_nodes["beds:bed_bottom"]
	local cobble=core.registered_nodes["default:cobble"]
	if plank and stone and bed and cobble then
		api.register_build_template("grade_fill", {version=1,title="Plot foundation fill",steps={
			{pos={x=0,y=0,z=0},support={x=0,y=-1,z=0},item="default:cobble",
				node={name="default:cobble",param2=0}},
		}})
		for _, material in ipairs({"default:dirt", "default:stone"}) do
			local definition = core.registered_nodes[material]
			if definition and definition.walkable and core.registered_items[material] and
					core.get_item_group(material, "falling_node") <= 0 and
					core.get_item_group(material, "water") <= 0 and
					core.get_item_group(material, "lava") <= 0 then
				local suffix = material:match(":([%w_]+)$")
				api.register_build_template("grade_fill_" .. suffix, {
					version=1, title="Plot foundation fill", steps={{
						pos={x=0,y=0,z=0}, support={x=0,y=-1,z=0}, item=material,
						node={name=material,param2=0},
					}},
				})
			end
		end
		-- A bounded, roofed 4x4 home. The entry is two nodes high; the bed
		-- occupies the inner 2x2 area and always faces toward its free half.
		local function house_steps(wood_node, with_stair)
			local steps = {}
			for x=0,3 do for z=0,3 do
				steps[#steps+1]={pos={x=x,y=0,z=z},support={x=x,y=-1,z=z},
					item=wood_node,node={name=wood_node,param2=0}}
			end end
			if with_stair and core.registered_items["stairs:stair_cobble"] and
					core.registered_nodes["stairs:stair_cobble"] then
				steps[#steps+1]={pos={x=-1,y=-1,z=1},support={x=-1,y=-2,z=1},
					item="stairs:stair_cobble",
					node={name="stairs:stair_cobble",
						param2=core.dir_to_facedir({x=1,y=0,z=0})}}
			end
			for y=1,2 do for x=0,3 do for z=0,3 do
				local perimeter=x==0 or x==3 or z==0 or z==3
				local doorway=x==0 and z==1
				if perimeter and not doorway then
					steps[#steps+1]={pos={x=x,y=y,z=z},support={x=x,y=y-1,z=z},
						item="default:cobble",node={name="default:cobble",param2=0}}
				end
			end end end
			if core.registered_items["doors:door_wood"] and
					core.registered_nodes["doors:door_wood_a"] then
				steps[#steps+1]={pos={x=0,y=1,z=1},support={x=0,y=0,z=1},
					item="doors:door_wood",node={name="doors:door_wood_a",param2=0},
					door=true}
			end
			steps[#steps+1]={pos={x=1,y=1,z=1},support={x=1,y=0,z=1},
				item="beds:bed_bottom",node={name="beds:bed_bottom",param2=0},bed=true,bed_id="house"}
			-- Chain roof supports through earlier roof cells, including over the entry.
			for x=0,3 do for z=0,3 do
				local support
				if x>0 then
					support={x=x-1,y=3,z=z}
				elseif z>0 then
					support={x=0,y=3,z=z-1}
				else
					support={x=0,y=2,z=0}
				end
				steps[#steps+1]={pos={x=x,y=3,z=z},support=support,
					item="default:cobble",node={name="default:cobble",param2=0}}
			end end
			return steps
		end
		local house_planks = {
			["default:wood"]="starter_house",
			["default:junglewood"]="starter_house_junglewood",
			["default:pine_wood"]="starter_house_pine_wood",
			["default:acacia_wood"]="starter_house_acacia_wood",
			["default:aspen_wood"]="starter_house_aspen_wood",
		}
		for wood_node, legacy_template_id in pairs(house_planks) do
			if core.registered_nodes[wood_node] then
				-- Keep the original step sequence addressable for projects saved by
				-- older versions; stair houses use a distinct template ID.
				api.register_build_template(legacy_template_id, {version=1,
					title="One-bed village house",steps=house_steps(wood_node, false)})
				if core.registered_items["stairs:stair_cobble"] and
						core.registered_nodes["stairs:stair_cobble"] then
					local stair_template_id = legacy_template_id .. "_stairs"
					if api.register_build_template(stair_template_id, {version=1,
							title="One-bed village house with entrance stair",
							steps=house_steps(wood_node, true)}) then
						house_planks[wood_node] = stair_template_id
					end
				end
			end
		end
		api._house_plank_templates = house_planks

		api.register_build_template("starter_room", {version=1,title="One-bed room extension",steps={
			{pos={x=0,y=0,z=0},support={x=0,y=-1,z=0},item="default:wood",node={name="default:wood",param2=0}},
			{pos={x=1,y=0,z=0},support={x=0,y=0,z=0},item="default:wood",node={name="default:wood",param2=0}},
			{pos={x=0,y=1,z=0},support={x=0,y=0,z=0},item="default:stone",node={name="default:stone",param2=0}},
			{pos={x=0,y=2,z=0},support={x=0,y=1,z=0},item="default:stone",node={name="default:stone",param2=0}},
			{pos={x=1,y=1,z=0},support={x=1,y=0,z=0},item="beds:bed_bottom",node={name="beds:bed_bottom",param2=0},bed=true,bed_id="starter"},
			{pos={x=0,y=3,z=0},support={x=0,y=2,z=0},item="default:stone",node={name="default:stone",param2=0}},
			{pos={x=1,y=3,z=0},support={x=0,y=3,z=0},item="default:stone",node={name="default:stone",param2=0}},
		}})
	end
	local gravel=core.registered_nodes["default:gravel"]
	if gravel then
		local steps={}
		for x=0,3 do
			steps[#steps+1]={pos={x=x,y=0,z=0},support={x=x,y=-1,z=0},
				item="default:gravel",node={name="default:gravel",param2=0}}
		end
		api.register_build_template("starter_path", {version=1,
			title="Four-node village path",steps=steps})
	end
	local torch=core.registered_nodes["default:torch"]
	if torch then
		api.register_build_template("starter_lighting", {version=1,
			title="Two entrance torches",steps={
				{pos={x=0,y=0,z=0},support={x=0,y=-1,z=0},item="default:torch",
					node={name="default:torch",param2=1}},
				{pos={x=3,y=0,z=0},support={x=3,y=-1,z=0},item="default:torch",
					node={name="default:torch",param2=1}},
			}})
		api.register_build_template("road_light", {version=1,
			title="Roadside torch",steps={
				{pos={x=0,y=0,z=0},support={x=0,y=-1,z=0},item="default:torch",
					node={name="default:torch",param2=1}},
			}})
	end
end) end

-- Starter homes are for residents already present, so they cannot depend on
-- the food, spare capacity, and road checks used for recruiting expansions.
function api.plan_initial_housing(village_id)
	local village = village_view(village_id, {
		"alarm", "beds", "bootstrap_clearance", "building_wood",
		"guest_bed_reservations", "initial_house_cursor", "meeting",
		"pending_house_plot", "projects", "residents", "resource_areas",
		"setup_actor"})
	if not village or village.alarm or type(village.setup_actor) ~= "string" then return nil end
	local homeless = false
	for _, resident in pairs(village.residents) do
		if not resident.bed then homeless = true; break end
	end
	if not homeless then return nil end
	for bed_id, bed in pairs(village.beds or {}) do
		if bed.usable and not bed.resident and
				not api.guest_bed_is_reserved(village, bed_id) and
				api.inspect_bed(village, bed, village.setup_actor) then return nil end
	end
	if village.bootstrap_clearance and api.advance_bootstrap_clearance then
		return api.advance_bootstrap_clearance(village_id)
	end
	if village.pending_house_plot and api.plan_plot then
		return api.plan_plot(village_id,village.pending_house_plot.template,true)
	end
	local template = api._house_plank_templates and
		api._house_plank_templates[village.building_wood or "default:wood"]
	if not template then return nil, "no starter house template" end
	-- Keep shelter construction from being starved by an unrelated utility
	-- project, while preventing repeated planner passes from queuing duplicate
	-- starter homes (including a project saved under an older wood template).
	for _, project in pairs(village.projects or {}) do
		if not project.complete and type(project.template) == "string" and
				project.template:match("^starter_house") then
			return nil, "starter housing is already under construction"
		end
	end
	local level_template
	local templates={}
	local family = api.house_layout_alternatives and
		api.house_layout_alternatives(template)
	local has_family = family and #family > 1
	if has_family then
		level_template=family[2]
	else
		level_template=template:match("^(.*)_stairs$")
	end
	local seen={}
	local function add_candidate(candidate)
		if candidate and not seen[candidate] then
			templates[#templates+1]=candidate
			seen[candidate]=true
		end
	end
	if level_template and api.get_template_bounds(level_template,0) then
		-- The level template sits directly on the surveyed surface. Prefer it
		-- where the starter world's natural dirt uses Freeminer flowing-sand
		-- physics; the stair variant cuts one node into that unstable layer.
		add_candidate(level_template)
	else
		level_template=nil
	end
	add_candidate(template)
	if has_family then
		for _,variant in ipairs(family) do
			if variant ~= family[2] then add_candidate(variant) end
		end
	end
	-- Survey a few plots per pass. Project admission checks the entire
	-- footprint, foundation, protection and objects before saving a project.
	local offsets = {{6,0},{0,6},{-9,0},{0,-9},{6,6},{-9,6},{6,-9},{-9,-9},
		{15,0},{0,15},{-15,0},{0,-15},{15,15},{-15,15},{15,-15},{-15,-15},
		{24,0},{0,24},{-24,0},{0,-24},{24,12},{-24,12},{24,-12},{-24,-12},
		{12,24},{-12,24},{12,-24},{-12,-24}}
	local cursor = village.initial_house_cursor or 0
	for index = 1, 2 do
		local offset = offsets[(cursor + index - 1) % #offsets + 1]
		local origin = {x=village.meeting.x+offset[1], y=village.meeting.y,
			z=village.meeting.z+offset[2]}
		for _,candidate in ipairs(templates) do
			local clearance_bounds
			local layouts = api.house_layout_candidates and
				api.house_layout_candidates(candidate,origin) or
				{{rotation=0,bounds=api.get_template_bounds(candidate,0)}}
			for _,layout in ipairs(layouts) do
			local bounds = layout.bounds
			if not bounds then return nil, "starter house bounds unavailable" end
			local free = true
			for _, area in ipairs(village.resource_areas or {}) do
				if origin.x+bounds.max_x >= area.min.x and origin.x+bounds.min_x <= area.max.x and
						origin.z+bounds.max_z >= area.min.z and origin.z+bounds.min_z <= area.max.z and
						origin.y+bounds.max_y >= area.min.y and origin.y+bounds.min_y-1 <= area.max.y then
					free = false; break
				end
			end
		if free then
			for _, project in pairs(village.projects or {}) do
				if not project.complete and project.origin then
					local occupied = api.get_template_bounds(project.template,
						project.rotation or 0, project.template_definition)
					if occupied and origin.x+bounds.max_x >= project.origin.x+occupied.min_x and
							origin.x+bounds.min_x <= project.origin.x+occupied.max_x and
							origin.z+bounds.max_z >= project.origin.z+occupied.min_z and
							origin.z+bounds.min_z <= project.origin.z+occupied.max_z and
							origin.y+bounds.max_y >= project.origin.y+occupied.min_y and
							origin.y+bounds.min_y-1 <= project.origin.y+occupied.max_y then
						free = false
						break
					end
				end
			end
		end
			local job
			local existing_projects={}
			for id in pairs(village.projects or {}) do existing_projects[id]=true end
			if free then job = api.add_build_project(village_id, candidate, origin,
				village.setup_actor, layout.rotation, nil, nil, nil, true) end
			local updated = village_view(village_id, {"projects"})
			-- Admission may save a project even when its first job cannot yet be
			-- queued; plan_build will retry it, so do not create a second one.
			for id, project in pairs(updated.projects or {}) do
				if not project.complete and not existing_projects[id] then return job, origin end
			end
			if free and layout.rotation == 0 then clearance_bounds = bounds end
			end
			if clearance_bounds and api.start_bootstrap_clearance and
					api.start_bootstrap_clearance(village_id, origin, candidate,
						clearance_bounds, nil, true) then return nil, "clearing starter plot" end
		end
	end
	core.native_village_store_set_village_fields(village_id,
		{initial_house_cursor=(cursor + 2) % #offsets})
	if api.plan_plot then return api.plan_plot(village_id, level_template or template, true) end
	return nil, "no starter house plot found in this survey"
end

function api.plan_default_housing(village_id)
	local village = village_view(village_id, {
		"alarm", "bootstrap_clearance", "building_wood", "grade_plan", "meeting",
		"pending_house_plot", "perimeter_expansion_blocked", "plot_cursor",
		"population_cap", "projects", "residents", "room_extension",
		"sector_plot_order_version", "sectors"})
	if not village then return nil, "unknown village" end
	if village.perimeter_expansion_blocked then
		return false, "perimeter handoff blocks village housing expansion"
	end
	for _, resident in pairs(village.residents) do
		if not resident.bed then return api.plan_initial_housing(village_id) end
	end
	local population = count(village)
	local capacity = village.population_cap or 4
	local project_active = false
	for _, project in pairs(village.projects or {}) do
		if not project.complete then project_active = true; break end
	end
	if population >= math.max(1, capacity - 1) and not village.alarm and
			not village.pending_house_plot and not village.bootstrap_clearance and
			not village.room_extension and not project_active and api.plan_sector_expansion and
			core.settings and core.settings:get_bool("fm_village_auto_sectors", true) then
		local expanded, reason = api.plan_sector_expansion(village_id)
		return expanded, reason or "sector expansion survey pending"
	end
	local wood = village.building_wood or "default:wood"
	local template = api._house_plank_templates and api._house_plank_templates[wood]
	if not template then return nil, "no matching house template for village timber" end
	-- After a sector is admitted, try its reserved house plots before attaching
	-- another room to the central house. Keep that priority until every sector
	-- plot has had one bounded survey pass; unusable sector terrain can then
	-- fall back to the existing room and central-plot options.
	local sector_offsets = api.sector_housing_offsets and
		api.sector_housing_offsets(village) or {}
	if #sector_offsets > 0 and not project_active and not village.pending_house_plot and
			not village.bootstrap_clearance and not village.grade_plan and
			population < capacity and api.plan_plot then
		local project, origin, reason = api.plan_plot(village_id, template)
		if project then return project, origin end
		village = village_view(village_id, {
			"bootstrap_clearance", "grade_plan", "pending_house_plot",
			"plot_cursor", "sector_plot_order_version"})
		if not village then return nil, "village unavailable after sector plot survey" end
		if village.pending_house_plot or village.bootstrap_clearance or village.grade_plan then
			return nil, reason or "preparing an admitted sector house plot"
		end
		local surveyed = village.plot_cursor or 0
		if village.sector_plot_order_version ~= 1 or surveyed < #sector_offsets then
			return nil, reason or "surveying admitted sector house plots"
		end
	end
	if not village.pending_house_plot and api.plan_room_extension then
		local extension, origin = api.plan_room_extension(village_id)
		if extension then return extension, origin end
	end
	return api.plan_plot(village_id, template)
end

function api.consume_household_food(id,resident_id)
	local village=village_view(id,
		{"alarm", "next_transfer", "residents", "setup_actor", "stockpile"})
	local resident=village and village.residents[resident_id]
	if not resident or village.alarm then return false end
	if resident.transfer then
		api.resolve_transfer(id,resident_id,village.setup_actor or "")
		return false
	end
	local object=api.get_active_resident(id,resident_id)
	if not object then return false end
	local info_query=core.get_native_mob_summary or core.get_native_mob_info
	local info=info_query(object,{"name","guid","hunger"})
	if not info or info.name~="freeminer_villagers:villager" or
			type(info.hunger)~="number" or type(info.guid)~="string" or info.guid=="" then return false end
	local now=time()
	if (resident.next_meal or 0)>now then return false end
	if info.hunger>70 then
		core.native_village_store_set_resident_fields(id, resident_id,
			{next_meal=now+60})
		return false
	end
	local actor=village.setup_actor or ""
	local slots=api.get_stockpile(id,actor)
	if not slots then return false end
	local locks=api.get_stockpile_slot_locks(id,actor)
	if not locks then return false end
	local inventory=core.get_meta(village.stockpile):get_inventory()
	for index,value in ipairs(slots) do
		local stack=ItemStack(value)
		if not locks[index] and stack:get_count()>0 then
			local meal=ItemStack(value)
			meal:set_count(1)
			if core.can_feed_native_mob(object,meal) then
				local definition=core.registered_native_mobs[info.name]
				local gain=definition and definition.food_hunger
				local maximum=definition and definition.hunger_max
				if type(gain)~="number" or gain<=0 or type(maximum)~="number" or maximum<=0 then
					return false
				end
				local transfer_id=village.next_transfer or 1
				if transfer_id>2147483647 then return false end
				local after_stack=ItemStack(value)
				after_stack:take_item(1)
				local expected_hunger=math.min(maximum,info.hunger+gain)
				village.next_transfer=transfer_id+1
				resident.transfer={id=transfer_id,kind="meal",phase="prepared",index=index,
					before=value,after=after_stack:to_string(),guid=info.guid,
					hunger_before=info.hunger,hunger_after=expected_hunger,meal_time=now}
				if not core.native_village_store_set_village_fields(id, {
						next_transfer=transfer_id+1, residents=village.residents}) then
					resident.transfer=nil
					village.next_transfer=transfer_id
					return false
				end
				if api.get_active_resident(id,resident_id)~=object or
						object:get_guid()~=info.guid or inventory:get_stack("main",index):to_string()~=value or
						not core.can_feed_native_mob(object,meal) then return false end
				inventory:set_stack("main",index,after_stack)
				resident.transfer.phase="stockpile_committed"
				if not core.native_village_store_set_resident_fields(id,
						resident_id, {transfer=resident.transfer}) then return false end
				if not core.feed_native_mob(object,meal) then return false end
				resident.transfer.phase="mob_committed"
				if not core.native_village_store_set_resident_fields(id,
						resident_id, {transfer=resident.transfer}) then return false end
				return api.reconcile_household_meal(id,resident_id,actor)=="committed"
			end
		end
	end
	core.native_village_store_set_resident_fields(id, resident_id,
		{next_meal=now+60})
	return false
end

-- Finish a meal only when its saved stock and mob effects agree with the
-- durable intent. Any split outcome remains journaled and keeps its slot locked.
function api.reconcile_household_meal(id,resident_id,actor)
	local village=village_view(id, {"food", "residents", "stockpile"})
	if not village then return nil,"unknown village" end
	local resident=village.residents[resident_id]
	local transfer=resident and resident.transfer
	if not transfer or transfer.kind~="meal" then return nil,"no meal transfer" end
	local stacks,stock_error=api.get_stockpile(id,actor)
	if not stacks then return nil,stock_error end
	local object=api.get_active_resident(id,resident_id)
	local info_query=core.get_native_mob_summary or core.get_native_mob_info
	local info=object and info_query(object,{"guid","hunger"})
	if not info or info.guid~=transfer.guid or type(info.hunger)~="number" then
		return nil,"meal resident unavailable or changed"
	end
	local source=stacks[transfer.index]
	if type(transfer.before)~="string" or type(transfer.after)~="string" or
			type(transfer.hunger_before)~="number" or type(transfer.hunger_after)~="number" then
		return nil,"invalid meal transfer"
	end
	if source==transfer.before and info.hunger==transfer.hunger_before then
		if not core.native_village_store_clear_resident_fields(id,
				resident_id, {"transfer"}) then return nil,"could not save meal abort" end
		return "aborted"
	end
	if source==transfer.after and info.hunger==transfer.hunger_before and
			(transfer.phase=="prepared" or transfer.phase=="stockpile_committed") then
		-- Stock may have reached map storage before the journal phase or mob
		-- hunger did. Complete only the exact one-item transition recorded by
		-- this intent, and only while the same resident can still eat it.
		local before_stack,after_stack=ItemStack(transfer.before),ItemStack(transfer.after)
		local meal=ItemStack(transfer.before)
		meal:set_count(1)
		local expected_after=ItemStack(transfer.before)
		expected_after:take_item(1)
		local inventory=core.get_meta(village.stockpile):get_inventory()
		if before_stack:is_empty() or before_stack:get_count()~=after_stack:get_count()+1 or
				expected_after:to_string()~=transfer.after or meal:get_count()~=1 or
				api.get_active_resident(id,resident_id)~=object or
				object:get_guid()~=transfer.guid or
				inventory:get_stack("main",transfer.index):to_string()~=transfer.after or
				not core.can_feed_native_mob(object,meal) then
			return nil,"partial meal state no longer matches its intent"
		end
		if not core.feed_native_mob(object,meal) then
			return nil,"could not finish the prepared meal"
		end
		transfer.phase="mob_committed"
		if not core.native_village_store_set_resident_fields(id,resident_id,
				{transfer=transfer}) then return nil,"could not save recovered meal phase" end
		return api.reconcile_household_meal(id,resident_id,actor)
	end
	if source==transfer.after and (transfer.phase=="mob_committed" or
			math.abs(info.hunger-transfer.hunger_after)<0.0001) then
		-- The inventory and native mob state are persisted independently. A
		-- crash may save both effects while the journal still says "prepared";
		-- allow float rounding when checking that state. Once mob_committed was
		-- saved, hunger can change again before this receipt is recovered.
		resident.next_meal=(transfer.meal_time or time())+1200
		village.food=village.food or {meals=0,healthy_checks=0}
		if not transfer.meal_counted then
			village.food.meals=(village.food.meals or 0)+1
		end
		resident.transfer=nil
		if not core.native_village_store_set_village_fields(id, {
				 residents=village.residents, food=village.food}) then
			return nil,"could not save meal completion"
		end
		return "committed"
	end
	return nil,"meal transfer conflict"
end
