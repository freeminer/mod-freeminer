-- Sector goals observe durable project records and admit bounded ordinary work.
-- No map edit or inventory mutation is hidden inside goal reconciliation.
local api = freeminer_villagers
assert(api._sector_goal_data, "sector goal data must load first")
local data = api._sector_goal_data
local function village_view(id, fields)
	if type(core) == "table" and
			type(core.native_village_store_fields) == "function" then
		local view = core.native_village_store_fields(id, fields)
		if view then return view end
	end
	return api._load(id)
end

local function observation(sector)
	return {kind="sector_observe",target=api._copy(sector.anchor),priority=75}
end

local function reconcile(village,goal)
	local desired = goal.desired or {}
	local sector = village.sectors and village.sectors[desired.sector]
	if not sector then return {phase="blocked",blocker="authorized sector is missing",steps={}} end
	local road, road_error = data.road_receipt(village,sector)
	local houses, house_error
	if road then houses,house_error = data.houses_receipt(village,sector) end
	local population = type(desired.population_target) == "number" and
		desired.population_target or data.population(village)
	local residents = data.population(village)
	local complete = road and houses and residents >= population
	local recruit
	if complete then
		recruit = {verified=true,kind="verified_population",sector=sector.id,
			count=residents,target=population}
	end
	local phase = not road and "access" or not houses and "housing" or
		not recruit and "recruitment" or "complete"
	local steps = {
		{key="road",action=observation(sector),revision=1,
			complete=road ~= nil,receipt=road,invalid=road == nil,
			blocker=road_error},
		{key="houses",action=observation(sector),revision=1,depends_on={"road"},
			complete=houses ~= nil,receipt=houses,invalid=not road or not houses,
			blocker=house_error or road_error},
		{key="recruit",action=observation(sector),revision=1,depends_on={"houses"},
			complete=recruit ~= nil,receipt=recruit,invalid=recruit == nil,
			blocker=recruit and nil or not houses and (house_error or road_error) or
				"waiting for vacant beds, healthy food and the recruitment cooldown"},
	}
	return {phase=phase,blocker=not road and road_error or not houses and house_error or nil,
		complete=complete,steps=steps}
end

function api.plan_goal_house(village_id,sector_id,slot,origin,template,grade_retry)
	local village = village_view(village_id,
		{"goal_house_target", "id", "meeting", "resource_areas", "sectors"})
	origin = api._position(origin)
	local sector = village and village.sectors and village.sectors[sector_id]
	local plots = data.plots(village,sector_id)
	if not sector or not origin or type(slot) ~= "number" or slot % 1 ~= 0 or slot < 1 or slot > 4 or
			type(template) ~= "string" or not plots or
			plots[slot].origin.x ~= origin.x or plots[slot].origin.z ~= origin.z or
			not api.sector_for_origin(village,origin,sector_id) then
		return nil,"invalid sector house request"
	end
	local current = village.goal_house_target
	if current then
		return api.plan_plot(village_id,current.template or template)
	end
	local target = {sector_id=sector_id,slot=slot,
		origin=api._copy(origin),template=template,sector_grade_retry=grade_retry == true or nil}
	if type(core.native_village_store_set_village_fields) ~= "function" or
			not core.native_village_store_set_village_fields(village_id,
				{goal_house_target=target}) then
		return nil,"could not save sector house target"
	end
	return api.plan_plot(village_id,template)
end

local function newest_project(village,sector,slot)
	local newest,id = nil,-math.huge
	for _,project in pairs(village.projects or {}) do
		local sequence = tonumber(project.id) or 0
		if project.sector_id == sector.id and project.sector_slot == slot and sequence > id then
			newest,id = project,sequence
		end
	end
	return newest
end

local function request_house(village,sector,slot)
	local previous = newest_project(village,sector,slot)
	local plot = data.plots(village,sector.id)[slot]
	if previous then
		if not previous.complete or not previous.grade_failed and not previous.site_clearance then
			return nil,previous.grade_failed and "alternate foundation failed after grading" or
				previous.site_clearance and "site requires safe clearing or repair" or
				"construction, delivery or final inspection is pending"
		end
		if previous.grade_failed then
			if previous.sector_grade_retry then return nil,"alternate foundation already failed" end
			local lowered = math.max(-31000,previous.origin.y-3)
			plot = {slot=slot,origin={x=previous.origin.x,y=lowered,z=previous.origin.z}}
		end
	end
	local wood = village.building_wood or "default:wood"
	local template = api._house_plank_templates and api._house_plank_templates[wood]
	if not template then return nil,"house template unavailable" end
	return api.plan_goal_house(village.id,sector.id,slot,plot.origin,template,
		previous and previous.grade_failed == true)
end

local function recruit_one(village)
	local actor = village.setup_actor or ""
	local food = api.get_food_reserve(village.id,actor,api._meal_values,3)
	if not food or not food.reliable then return nil,"food reserve is unresolved" end
	if village.alarm then return nil,"village alarm is active" end
	local ids = {}
	for id in pairs(village.beds or {}) do ids[#ids+1] = tostring(id) end
	table.sort(ids)
	for _,id in ipairs(ids) do
		local bed = village.beds[id]
		if not bed.resident and bed.usable and not api.guest_bed_is_reserved(village,id) and
				api.inspect_bed(village,bed,actor) then
			return api.recruit_resident(village.id,id)
		end
	end
	return nil,"no vacant usable bed"
end

local function admit(village_id,key)
	local village = village_view(village_id, {
		"alarm", "beds", "building_wood", "goal_house_target", "goals", "id",
		"meeting", "pending_house_plot", "population_cap", "projects",
		"residents", "resource_areas", "sectors", "setup_actor"})
	local goal = village and village.goals and village.goals[key]
	local desired = goal and goal.desired
	local sector = desired and village.sectors and village.sectors[desired.sector]
	if not sector then return 0 end
	local road = data.road_receipt(village,sector)
	if not road and sector.road_ready == true then
		return nil,"road receipt is invalid; repair is required before expansion continues"
	end
	if not road then
		local pending = village.pending_house_plot
		if pending then
			return api.plan_plot(village_id,pending.template)
		end
		return request_house(village,sector,1)
	end
	local houses = data.houses_receipt(village,sector)
	if not houses then
		for slot = 1,4 do
			local witness = data.house_witness(village,sector,slot)
			if not witness then return request_house(village,sector,slot) end
		end
	end
	if (desired.population_target or data.population(village)) > data.population(village) then
		local recruited,reason = recruit_one(village)
		return recruited and 1 or nil,reason
	end
	return 0
end

assert(api.register_goal_planner("sector",reconcile))
assert(api.register_goal_admission("sector",admit))

function api.reconcile_sector_goals(village_id,budget)
	local found,err = data.ensure_all(village_id)
	if found == nil then return nil,err end
	return api.reconcile_goals(village_id,budget)
end
