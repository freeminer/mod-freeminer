-- Scheduled travel and social routines for mapped Earth pedestrians.
return function(deps)
local route_elapsed = 0
local MAX_ROUTE_ACTORS = deps.MAX_ROUTE_ACTORS
local MAX_WEEKEND_SEATS = deps.MAX_WEEKEND_SEATS
local bounded_count_setting = deps.bounded_count_setting
local bounded_integer_setting = deps.bounded_integer_setting
local change_weekend_seat = deps.change_weekend_seat
local find_indoor_rest_target = deps.find_indoor_rest_target
local find_workplace = deps.find_workplace
local has_ambient_meal = deps.has_ambient_meal
local local_calendar = deps.local_calendar
local make_resident_friends = deps.make_resident_friends
local market_visit_open = deps.market_visit_open
local maybe_feed_ambient_meal = deps.maybe_feed_ambient_meal
local meal_hunger_limit = deps.meal_hunger_limit
local native_mob_route_costs = deps.native_mob_route_costs
local native_mob_route_ready = deps.native_mob_route_ready
local nearby_anchors = deps.nearby_anchors
local nearby_food_venues = deps.nearby_food_venues
local nearby_open_parks = deps.nearby_open_parks
local nearby_street_anchors = deps.nearby_street_anchors
local next_workplace_leg = deps.next_workplace_leg
local remember_failed_workplace_leg = deps.remember_failed_workplace_leg
local remember_failed_home_leg = deps.remember_failed_home_leg
local venue_routes = deps.venue_routes
local assign_venue_leg = venue_routes.assign
local remember_failed_venue_leg = venue_routes.remember_failed
local expire_failed_venue_legs = venue_routes.expire_failed
local resident_friend = deps.resident_friend
local route_actors = deps.route_actors
local route_component_for = deps.route_component_for
local route_is_compatible = deps.route_is_compatible
local route_target = deps.route_target
local same_pos = deps.same_pos
local schedule_state = deps.schedule_state
local venue_is_open = deps.venue_is_open
local venue_reach = assert(dofile(core.get_modpath("freeminer_earth_mobs") ..
	"/fm_venue_reach.lua"))({
		route_component_for = route_component_for,
		anchor_in_route_component = deps.anchor_in_route_component,
		nearby_anchors = nearby_anchors,
		venue_is_open = venue_is_open,
		weekday_origin = function()
			return bounded_integer_setting("fm_earth_mob_weekday_origin", 0, 0, 6)
		end,
	})
local weekend_seat_count = deps.weekend_seat_count
local weekend_visit_open = deps.weekend_visit_open
local work_start_time = deps.work_start_time
local citizen_brain
local citizen_has_job_model
local citizen_brain_mode = "rules"

if type(core.native_village_brain_configured_context) == "function" then
	local ok, context, has_job_model =
		pcall(core.native_village_brain_configured_context, "earth_citizen")
	if ok and type(context) == "userdata" then
		citizen_brain = context
		citizen_has_job_model = has_job_model == true
		if type(core.native_village_brain_context_mode) == "function" then
			citizen_brain_mode = core.native_village_brain_context_mode(context)
		elseif type(core.settings.get) == "function" then
			citizen_brain_mode = core.settings:get("fm_earth_citizen_brain_mode") or "rules"
		end
	else
		core.log("warning", "[freeminer_earth_mobs] citizen brain unavailable; using rules")
	end
elseif type(core.native_village_brain_context) == "function" then
	citizen_brain_mode = type(core.settings.get) == "function" and
		core.settings:get("fm_earth_citizen_brain_mode") or "rules"
	local model = core.settings:get("fm_earth_citizen_brain_model") or ""
	local job_model = core.settings:get("fm_earth_citizen_brain_job_model") or ""
	local ok, context = pcall(core.native_village_brain_context, citizen_brain_mode,
		model, "earth_citizen", job_model)
	if ok and type(context) == "userdata" then
		citizen_brain = context
	else
		core.log("warning", "[freeminer_earth_mobs] citizen brain unavailable; using rules")
	end
end

local function defer_workplace_search(object, route, status)
	if not citizen_brain or route.destination or status == "moving" then return false end
	local ok, activity, proposal, committed, continue_jobs, social_selected,
		defer_optional_activity = pcall(core.native_village_brain_decide,
		citizen_brain, 1, object, "none", false, true)
	if ok and proposal then
		core.log("action", "[freeminer_earth_mobs] event=brain_activity home=" ..
			tostring(route.home_key) .. " selected=" .. tostring(activity) ..
			" proposed=" .. tostring(proposal))
	end
	return ok and defer_optional_activity == true
end

local function should_eat_meal(object, route, day, slot)
	local native_cache = type(core.native_village_brain_meal_choice) == "function" and
		type(core.native_village_brain_set_meal_choice) == "function"
	if native_cache and citizen_brain then
		local cache_ok, cached = pcall(core.native_village_brain_meal_choice,
			citizen_brain, object, day, slot)
		if cache_ok and type(cached) == "boolean" then return cached end
	elseif route.neural_meal_day == day and route.neural_meal_slot == slot and
			type(route.neural_meal_selected) == "boolean" then
		return route.neural_meal_selected
	end
	if not citizen_brain or type(core.native_village_brain_decide) ~= "function" then
		return true
	end
	local ok, activity, proposal, committed = pcall(core.native_village_brain_decide,
		citizen_brain, 1, object, "none", false, true, true, true)
	if ok and proposal then
		core.log("action", "[freeminer_earth_mobs] event=brain_activity home=" ..
			tostring(route.home_key) .. " selected=" .. tostring(activity) ..
			" proposed=" .. tostring(proposal))
	end
	if ok and committed == true then
		local selected = activity == "eat"
		if native_cache then
			local stored = pcall(core.native_village_brain_set_meal_choice,
				citizen_brain, object, day, slot, selected)
			if stored then return selected end
		end
		route.neural_meal_day = day
		route.neural_meal_slot = slot
		route.neural_meal_selected = selected
		return selected
	end
	return true
end

local function update_sleep_visibility(object, route, schedule, rain_shelter, status, pos,
		player_positions)
	local should_hide = false
	local rest_pos = route.rest_position
	local nighttime_rest = schedule == "home" and not rain_shelter and route.resting and
		rest_pos and status == "arrived" and
		(pos.x-rest_pos.x)^2 + (pos.y-rest_pos.y)^2 +
		(pos.z-rest_pos.z)^2 <= 0.25*0.25
	if nighttime_rest and core.settings:get_bool("fm_earth_mob_hide_sleeping_residents", true) then
		local radius = bounded_count_setting("fm_earth_mob_sleep_visibility_radius", 64, 256)
		local nearby_player = false
		for _, player_pos in ipairs(player_positions) do
			local dx, dy, dz = player_pos.x-pos.x, player_pos.y-pos.y,
				player_pos.z-pos.z
			if dx*dx + dy*dy + dz*dz <= radius*radius then
				nearby_player = true
				break
			end
		end
		should_hide = not nearby_player
	end
	if route.sleep_pose ~= (nighttime_rest == true) and
			type(core.set_native_mob_sleep_pose) == "function" then
		local ok = false
		if citizen_brain and
				type(core.native_village_brain_decide) == "function" then
			local mandatory = nighttime_rest and "sleep" or "wake"
			local expected = nighttime_rest and "sleep" or "work"
			local brain_ok, activity = pcall(core.native_village_brain_decide,
				citizen_brain, 0, object, mandatory)
			ok = brain_ok and activity == expected
		end
		if not ok then
			ok = pcall(core.set_native_mob_sleep_pose, object, nighttime_rest == true)
		end
		if ok then route.sleep_pose = nighttime_rest == true end
	end
	if route.sleep_hidden ~= should_hide then
		local ok = pcall(object.set_properties, object, {is_visible=not should_hide})
		if ok then route.sleep_hidden = should_hide end
	end
end

local function assign_home_leg(object, route, pos, component, graph_anchors, purpose)
	local goal_routes = type(route.home_route_id) == "string" and
		{route.home_route_id} or nil
	local leg = next_workplace_leg(pos, route.home, route.home, component,
		graph_anchors, goal_routes, route.failed_home_legs)
	if not leg then return false end
	-- Stop an older casual/work leg only after the replacement has a checked,
	-- native-path-reachable destination. Intermediate home legs are tracked
	-- separately so other routines do not mistake them for arrival at home.
	core.set_native_mob_task_target(object, nil)
	if not core.set_native_mob_task_target(object, leg, 1.5) then return false end
	route.destination, route.home_goal_pos = leg, route.home
	route.home_goal_kind = purpose
	return true
end

local function clear_home_leg(route)
	route.destination = nil
	route.home_goal_pos = nil
	route.home_goal_kind = nil
end

local function update_pedestrian_routes(dtime)
	route_elapsed = route_elapsed + math.min(dtime, 10)
	if route_elapsed < 2 then return end
	route_elapsed = 0
	local sleep_players = {}
	if core.settings:get_bool("fm_earth_mob_hide_sleeping_residents", true) then
		for _, player in ipairs(core.get_connected_players()) do
			local player_pos = player:get_pos()
			if player_pos then sleep_players[#sleep_players + 1] = player_pos end
		end
	end
	local tracked = 0
	for object, route in pairs(route_actors) do
		tracked = tracked + 1
		if tracked > MAX_ROUTE_ACTORS then break end
		local pos = object:get_pos()
		if not pos then
			freeminer_earth_mobs.release_route_actor(object, route)
		else
			maybe_feed_ambient_meal(object, route, pos, function(day, slot)
				return should_eat_meal(object, route, day, slot)
			end)
			local route_graph, route_anchors = route_component_for(
				route.home, route.home_route_id)
			local schedule, roam_radius, rain_shelter =
				schedule_state(pos, route.longitude)
			local venue_reach_radius = math.max(roam_radius,
				bounded_integer_setting("fm_earth_mob_venue_radius", 128, 10, 1024))
			local schedule_changed = route.schedule ~= schedule
			if schedule_changed then
				route.schedule = schedule
				route.retry = 0
				route.work_retry = 0
				route.weekend_retry = 0
				if route.weekend_venue_key then
					core.set_native_mob_task_target(object, nil)
					route.weekend_venue_key, route.weekend_venue_pos = nil, nil
					route.weekend_venue_opening_hours = nil
				end
			end
			if route.resting and schedule ~= "home" then
				core.set_native_mob_task_target(object, nil)
				route.destination = nil
				route.resting = nil
				route.rest_position = nil
			end
			route.retry = math.max(0, route.retry - 2)
			route.work_retry = math.max(0, (route.work_retry or 0) - 2)
			route.weekend_retry = math.max(0, (route.weekend_retry or 0) - 2)
			local route_now = core.get_us_time() / 1000000
			for key, expires in pairs(route.failed_workplace_legs or {}) do
				if expires <= route_now then route.failed_workplace_legs[key] = nil end
			end
			for key, expires in pairs(route.failed_home_legs or {}) do
				if expires <= route_now then route.failed_home_legs[key] = nil end
			end
			expire_failed_venue_legs(route, route_now)
	local status = core.get_native_mob_task_status(object) local day,
		  timeofday = local_calendar(route.longitude) local weekday_origin = bounded_integer_setting(
				  "fm_earth_mob_weekday_origin", 0, 0, 6) local market_day = bounded_integer_setting("fm_earth_mob_market_day", 6, 0, 6)
local weekend_mask = bounded_integer_setting("fm_earth_mob_weekend_mask", 65, 0, 127)
local weekday, weekend_day, market_workday, market_shopping_day =
	core.native_village_brain_calendar(day, weekday_origin, market_day, weekend_mask,
		route.workplace_kind, schedule == "weekend") local breakfast_open, lunch_open, dinner_open, early_slot = core.native_village_brain_meal_windows(timeofday) local weekend_visits_enabled = core
																																												   .settings : get_bool(
																																																	   "fm_earth_mob_weekend_visits", true) local market_shopping_visit = market_shopping_day and weekend_visits_enabled and market_visit_open(route, day, timeofday) local weekend_visit = schedule ==
																																																																																																	"weekend" and
																																																																																															not market_workday and
																																																																																															not market_shopping_day and weekend_visits_enabled and weekend_visit_open(route, day, timeofday) local social_visit = market_shopping_visit or weekend_visit
local native_social_choice
local native_social_cache = citizen_brain and
	type(core.native_village_brain_social_choice) == "function" and
	type(core.native_village_brain_set_social_choice) == "function"
if native_social_cache then
	local cache_ok, cached = pcall(core.native_village_brain_social_choice,
		citizen_brain, object, day)
	if cache_ok and type(cached) == "boolean" then native_social_choice = cached end
elseif route.neural_social_day == day and type(route.neural_social_selected) == "boolean" then
	native_social_choice = route.neural_social_selected
end
if social_visit and not route.weekend_venue_key and citizen_brain and
		citizen_brain_mode ~= "rules" and type(native_social_choice) ~= "boolean" then
	local fvn2_job_choice = false
	if citizen_has_job_model ~= false then
		local category_ok, category, category_proposal, has_fvn2, category_committed,
			native_selected = pcall(core.native_village_brain_job_category, citizen_brain,
				{{kind="visit"}, {kind="earth_workplace"}}, object)
		if category_ok and has_fvn2 == true then
			fvn2_job_choice = true
			local allow_social = not category_committed or native_selected ~= false
			if native_social_cache then
				pcall(core.native_village_brain_set_social_choice, citizen_brain,
					object, day, allow_social)
			else
				route.neural_social_day = day
				route.neural_social_selected = allow_social
			end
			native_social_choice = allow_social
			core.log("action", "[freeminer_earth_mobs] event=brain_job_category home=" ..
				tostring(route.home_key) .. " selected=" .. tostring(category) ..
				" proposed=" .. tostring(category_proposal))
		end
	end
	if not fvn2_job_choice then
		local brain_ok, activity, proposal, committed, _, selected, deferred =
			pcall(core.native_village_brain_decide, citizen_brain, 1, object,
				"none", true, true)
		if brain_ok and (committed or deferred) then
			local allow_social = selected ~= false
			if native_social_cache then
				pcall(core.native_village_brain_set_social_choice, citizen_brain,
					object, day, allow_social)
			else
				route.neural_social_day = day
				route.neural_social_selected = allow_social
			end
			native_social_choice = allow_social
			if proposal then
				core.log("action", "[freeminer_earth_mobs] event=brain_activity home=" ..
					tostring(route.home_key) .. " selected=" .. tostring(activity) ..
					" proposed=" .. tostring(proposal))
			end
		end
	end
end
if native_social_choice == false then social_visit = false end
																																																																																																																																				   local
																																																																																																																																						   work_open = core.native_village_brain_work_open(day, timeofday, weekday_origin,
	market_day, weekend_mask, route.workplace_kind, route.work_shift == "evening",
	schedule == "home", schedule == "day", schedule == "weekend", rain_shelter,
	work_start_time(route, day), core.settings:get_bool("fm_earth_mob_schedule", true),
	core.settings:get_bool("fm_earth_mob_workplaces", true)) local hunger if type (core
																																																																																																																																																																						.get_native_mob_scalar) == "function" then
																																																																																																																																																																														   hunger = core.get_native_mob_scalar(
																																																																																																																																											   object,
																																																																																																																																											   "hunger") else local info_query = core
																																																																																																																																																						 .get_native_mob_summary or
																																																																																																																																																				 core.get_native_mob_info
																																																																																																																																																						 local info =
																																																																																																																																																						 info_query(object, {"hunger"}) hunger = info and info
																																																																																																																																																																		 .hunger end
																																																																																																																																																																				 local needs_lunch, needs_dinner, needs_early_meal = core.native_village_brain_meal_needs(
	timeofday, hunger, core.settings:get_bool("fm_earth_mob_meals", true),
	weekend_day, route.work_shift == "evening",
	has_ambient_meal(route, "lunch"), has_ambient_meal(route, "dinner"),
	has_ambient_meal(route, early_slot), social_visit, route.workplace_pos ~= nil,
	route.weekend_venue_key ~= nil, route.meal_venue_key ~= nil,
	meal_hunger_limit("fm_earth_mob_meal_hunger_limit", 70),
	meal_hunger_limit("fm_earth_mob_emergency_meal_hunger_limit", 10))
if not needs_dinner then route.dinner_paused = nil end
local home_goal_active = 																																																																																																																																																																																																																																								   (route.home_goal_kind ==
																																																																																																																																																																																																																																												   "rest" and
																																																																																																																																																																																																																																										   schedule ==
																																																																																																																																																																																																																																												   "home") or
																																																																																																																																																																																																																																								   (route.home_goal_kind ==
																																																																																																																																																																																																																																												   "emergency" and
																																																																																																																																																																																																																																										   needs_early_meal) or
																																																																																																																																																																																																																																								   (route.home_goal_kind ==
																																																																																																																																																																																																																																												   "dinner" and
																																																																																																																																																																																																																																										   needs_dinner) or
																																																																																																																																																																																																																																								   (route.home_goal_kind ==
																																																																																																																																																																																																																																														   "lunch_home" and
																																																																																																																																																																																																																																												   needs_lunch and
																																																																																																																																																																																																																																												   type(route.meal_venue_key) ==
																																																																																																																																																																																																																																														   "string" and
																																																																																																																																																																																																																																												   route.meal_venue_key
																																																																																																																																																																																																																																										   : match("^home:") ~=
																																																																																																																																																																																																																																													 nil) if route
																																																																																																																																																																																																																																												   .home_goal_pos and
																																																																																																																																																																																																																																										   not home_goal_active then core
																																																																																																																																																																																																																																													   .set_native_mob_task_target(object, nil) clear_home_leg(route)
																																																																																																																																																																																																																																															   end if route
																																																																																																																																																																																																																																													   .home_goal_pos and
																																																																																																																																																																																																																																										   (status == "blocked" or status == "interrupted") then local failed_kind = route
																																																																																																																																																																																																																																																															 .home_goal_kind
																																																																																																																																																																																																																																																															 remember_failed_home_leg(
																																																																																																																																																																																																																																																																	 route,
																																																																																																																																																																																																																																																																	 route.destination, route_now + 30)
																																																																																																																																																																																																																																																																	 core
																																																																																																																																																																																																																																																															 .set_native_mob_task_target(object, nil) clear_home_leg(
																																																																																																																																																																																																																																																																	 route) route
																																																																																																																																																																																																																																																															 .retry = 4 if failed_kind ==
																																																																																																																																																																																																																																																																	  "emergency" then route
																																																																																																																																																																																																																																																																			  .emergency_meal_retry =
																																																																																																																																																																																																																																																																			  4 end elseif
																																																																																																																																																																																																																																																																					  route.home_goal_pos and
																																																																																																																																																																																																																																																																			  status ==
																																																																																																																																																																																																																																																																					  "arrived" then-- Keep the commitment but release this completed
-- leg.The current-- controller
-- pass can select
-- the next bounded leg immediately
																																																																																																																																																																																																																																																																													  clear_home_leg(
																																																																																																																																																																																																																																																																															  route)
																																																																																																																																																																																																																																																																															  end if route
																																																																																																																																																																																																																																																																													  .emergency_meal_day ~= nil and (not needs_early_meal or
																																																																																																																																																																																																																																																																																									  route
																																																																																																																																																																																																																																																																																											  .emergency_meal_day ~= day or
																																																																																																																																																																																																																																																																																																	  route.emergency_meal_slot ~=
																																																																																																																																																																																																																																																																																																			  early_slot)
																																																																																																																																																																																																																																																																																									  then core
																																																																																																																																																																																																																																																																																											  .set_native_mob_task_target(object, nil) if route
																																																																																																																																																																																																																																																																																											  .home_goal_kind == "emergency" then
																																																																																																																																																																																																																																																																																																		 clear_home_leg(
																																																																																																																																																																																																																																																																																																				 route) end
				route.emergency_meal_day, route.emergency_meal_slot = nil, nil
			end
			if not lunch_open and route.meal_venue_key then
				core.set_native_mob_task_target(object, nil)
				if not route.meal_venue_key:match("^home:") then
					change_weekend_seat("lunch:" .. route.meal_venue_key, route.home_key,
						route.meal_venue_day or day, false)
				end
				route.meal_venue_key, route.meal_venue_pos = nil, nil
			end
			local workplace_hours_open = not route.workplace_opening_hours or
					venue_is_open({opening_hours=route.workplace_opening_hours}, day, timeofday)
			if route.workplace_pos and (not work_open or not workplace_hours_open) then
				core.set_native_mob_task_target(object, nil)
				route.workplace_key, route.workplace_pos = nil, nil
				route.workplace_goal_pos = nil
				route.workplace_goal_routes = nil
				route.workplace_opening_hours = nil
				route.destination = nil
				if work_open then route.work_retry = 10 end
			end
			if not social_visit and route.weekend_venue_key then
				core.set_native_mob_task_target(object, nil)
				change_weekend_seat(route.weekend_venue_key, route.home_key,
					route.weekend_venue_day or day, false)
				route.weekend_venue_key, route.weekend_venue_pos = nil, nil
				route.weekend_venue_opening_hours = nil
				route.destination = nil
			end
			local weekend_venue_open = not route.weekend_venue_opening_hours or
					venue_is_open({opening_hours=route.weekend_venue_opening_hours}, day, timeofday)
			if social_visit and route.weekend_venue_key and not weekend_venue_open then
				core.set_native_mob_task_target(object, nil)
				change_weekend_seat(route.weekend_venue_key, route.home_key,
					route.weekend_venue_day or day, false)
				route.weekend_venue_key, route.weekend_venue_pos = nil, nil
				route.weekend_venue_opening_hours = nil
				route.destination = nil
				route.weekend_retry = 10
			end
			local visiting_weekend = social_visit and not route.weekend_venue_key and
				((market_shopping_visit and route.market_visit_day == day) or
					(weekend_visit and route.weekend_visit_day == day))
			if needs_early_meal then
				if route.emergency_meal_day ~= day or
						route.emergency_meal_slot ~= early_slot then
					route.emergency_meal_day, route.emergency_meal_slot = day, early_slot
					route.emergency_meal_retry = 0
				end
				route.emergency_meal_retry = math.max(0,
					(route.emergency_meal_retry or 0) - 2)
				local hx, hy, hz = pos.x-route.home.x, pos.y-route.home.y,
					pos.z-route.home.z
				if hx*hx+hy*hy+hz*hz > 1.5*1.5 and
						(status == "blocked" or status == "interrupted") then
					core.set_native_mob_task_target(object, nil)
					route.destination = nil
					route.emergency_meal_retry = 4
				elseif hx*hx+hy*hy+hz*hz > 1.5*1.5 and
						route.emergency_meal_retry == 0 and not route.home_goal_pos then
					if not assign_home_leg(object, route, pos, route_graph,
							route_anchors, "emergency") then
						route.emergency_meal_retry = 10
					end
				end
			elseif needs_dinner then
				local hx, hy, hz = pos.x-route.home.x, pos.y-route.home.y,
					pos.z-route.home.z
				if hx*hx+hy*hy+hz*hz <= 1.5*1.5 then
					if not route.dinner_paused then
						core.set_native_mob_task_target(object, nil)
						if core.set_native_mob_task_target(object, pos, 0.25) then
							route.destination = pos
							route.dinner_paused = true
						end
					end
				elseif status == "blocked" or status == "interrupted" then
					core.set_native_mob_task_target(object, nil)
					route.destination = nil
					route.retry = 4
				elseif route.retry == 0 and not route.home_goal_pos then
					if not assign_home_leg(object, route, pos, route_graph,
							route_anchors, "dinner") then
						route.retry = 10
					end
				end
			else
			if social_visit and route.weekend_venue_key then
				local dx, dy, dz = pos.x-route.weekend_venue_pos.x,
					pos.y-route.weekend_venue_pos.y, pos.z-route.weekend_venue_pos.z
				local distance2 = dx*dx + dy*dy + dz*dz
				if status == "blocked" then
					remember_failed_venue_leg(route, route.destination,
						route_now + 30)
					core.set_native_mob_task_target(object, nil)
					route.destination = nil
					route.weekend_retry = 4
				elseif status == "interrupted" then
					core.set_native_mob_task_target(object, nil)
					change_weekend_seat(route.weekend_venue_key, route.home_key,
						route.weekend_venue_day or day, false)
					route.weekend_venue_key, route.weekend_venue_pos = nil, nil
					route.weekend_venue_opening_hours = nil
					route.destination = nil
					route.weekend_retry = 10
				elseif distance2 > 1.5*1.5 and route.weekend_retry == 0 and
						(status == "arrived" or not route.destination) then
					if not assign_venue_leg(object, route, route.weekend_venue_pos,
							pos, route_graph, route_anchors) then
						core.set_native_mob_task_target(object, nil)
						change_weekend_seat(route.weekend_venue_key, route.home_key,
							route.weekend_venue_day or day, false)
						route.weekend_venue_key, route.weekend_venue_pos = nil, nil
						route.weekend_venue_opening_hours = nil
						route.destination = nil
						route.weekend_retry = 10
					end
				end
				if distance2 <= 1.5*1.5 then
					for other_object, other_route in pairs(route_actors) do
						if other_object ~= object and
								other_route.weekend_venue_key == route.weekend_venue_key and
								other_route.home_key ~= route.home_key then
							local other_pos = other_object:get_pos()
							if other_pos then
								local ox, oy, oz = pos.x-other_pos.x,
									pos.y-other_pos.y, pos.z-other_pos.z
								if ox*ox+oy*oy+oz*oz <= 4*4 then
									make_resident_friends(route.home_key,
										other_route.home_key)
									break
								end
							end
						end
					end
				end
			end
			if needs_lunch and route.meal_venue_key then
				local dx, dy, dz = pos.x-route.meal_venue_pos.x, pos.y-route.meal_venue_pos.y,
					pos.z-route.meal_venue_pos.z
				local distance2 = dx*dx + dy*dy + dz*dz
				local home_meal = route.meal_venue_key:match("^home:") ~= nil
				if home_meal then
					if (status == "blocked" or status == "interrupted") and
							route.home_goal_pos then
						core.set_native_mob_task_target(object, nil)
						clear_home_leg(route)
						route.retry = 4
					elseif distance2 > 1.5*1.5 and route.retry == 0 and
							not route.home_goal_pos then
						if not assign_home_leg(object, route, pos, route_graph,
								route_anchors, "lunch_home") then
							route.retry = 4
						end
					end
				elseif status == "blocked" then
					remember_failed_venue_leg(route, route.destination, route_now + 30)
					core.set_native_mob_task_target(object, nil)
					route.destination = nil
					route.retry = 4
				elseif status == "interrupted" then
					core.set_native_mob_task_target(object, nil)
					change_weekend_seat("lunch:" .. route.meal_venue_key, route.home_key,
						route.meal_venue_day or day, false)
					route.meal_venue_key, route.meal_venue_pos = nil, nil
					route.destination = nil
					route.retry = 4
				elseif distance2 > 1.5*1.5 and route.retry == 0 and
						(status == "arrived" or not route.destination) then
					if not assign_venue_leg(object, route, route.meal_venue_pos,
							pos, route_graph, route_anchors) then
						core.set_native_mob_task_target(object, nil)
						change_weekend_seat("lunch:" .. route.meal_venue_key,
							route.home_key, route.meal_venue_day or day, false)
						route.meal_venue_key, route.meal_venue_pos = nil, nil
						route.destination = nil
						route.retry = 4
					end
				end
			elseif visiting_weekend and route.weekend_retry == 0 and
					not route.weekend_venue_key then
				local preferred_venue
				local friend_key = resident_friend(route)
				if friend_key then
					for _, friend_route in pairs(route_actors) do
						if friend_route.home_key == friend_key and
								friend_route.weekend_venue_day == day then
							preferred_venue = friend_route.weekend_venue_key
							break
						end
					end
				end
				local selected
				local capacity
				local route_pending = false
				if market_shopping_visit then
					capacity = bounded_integer_setting(
						"fm_earth_mob_market_stalls", 4, 1, MAX_WEEKEND_SEATS)
					local markets, targets = {},
	{
	}
					for
						_,
								market in ipairs(venue_reach.entries(route, 7,
										venue_reach_radius, 32, 16)) do local
								anchor = market.anchor local key =
										"market:"..market.key local seats =
												weekend_seat_count(key, day) local p,
								home = anchor.pos, route.home local hx, hy,
								hz = p.x - home.x, p.y - home.y,
								p.z - home.z if anchor.workplace_kind == 7 and
										seats and seats <
												capacity and route_is_compatible(
														route_graph, anchor.route_id, p.y,
														home.y) and
										hx *hx + hy *hy + hz *hz
												<= venue_reach_radius *venue_reach_radius
														   and venue_is_open(anchor, day,
																   timeofday) and
										freeminer_earth_mobs.check_site(anchor, "")
												then markets[#markets + 1] = {key = key,
										anchor = anchor} targets[#targets + 1] =
										p end end local selected_index
								selected_index = native_mob_route_costs(
										pos, targets, true) route_pending =
										selected_index == nil
										if selected_index then selected =
												markets[selected_index] end
								else local venues =
										venue_reach.entries(route, 6, venue_reach_radius,
											32, 16) if preferred_venue
										then table.sort(venues,
												function(a, b) return (
														a.key == preferred_venue) and
														(b.key ~= preferred_venue) end)
												end capacity = bounded_integer_setting(
												"fm_earth_mob_cafe_seats", 2, 1,
												MAX_WEEKEND_SEATS) local eligible_venues,
								venue_targets = {},
						{
						}
					for
						_,
								venue in ipairs(venues) do local
								seats = weekend_seat_count(venue.key, day) local p,
								home = venue.anchor.pos, route.home local hx, hy,
								hz = p.x - home.x, p.y - home.y,
								p.z - home.z if seats and seats <
												capacity and route_is_compatible(
														route_graph,
														venue.anchor.route_id, p.y,
														route.home.y) and
										hx *hx + hy *hy + hz *hz
												<= venue_reach_radius *venue_reach_radius
														   and venue_is_open(venue.anchor,
																   day, timeofday) and
										freeminer_earth_mobs.check_site(
												venue.anchor, "") then
										eligible_venues[#eligible_venues + 1] =
										venue venue_targets[#venue_targets + 1] =
												p end end local selected_index
								selected_index = native_mob_route_costs(
										pos, venue_targets, true) route_pending =
										selected_index == nil
										if selected_index then selected =
												eligible_venues[selected_index] end
								if not selected and not route_pending then local parks =
										venue_reach.parks(route, day, timeofday,
											venue_reach_radius, 32, 16) if preferred_venue then
										table.sort(parks,
												function(a, b) return (
														a.key == preferred_venue) and
														(b.key ~= preferred_venue) end)
												end local eligible_parks,
								park_targets = {},
						{
						}
						for
							_,
									park in ipairs(parks) do local
									visitors = weekend_seat_count(park.key, day) local p,
									home = park.anchor.pos, route.home local hx, hy,
									hz = p.x - home.x, p.y - home.y,
									p.z - home.z if visitors and visitors <
													capacity and route_is_compatible(
															route_graph,
															park.anchor.route_id, p.y,
															route.home.y) and
											hx *hx + hy *hy + hz *hz <=
													venue_reach_radius *venue_reach_radius
															and freeminer_earth_mobs
																	.check_site(
																			park.anchor,
																			"") then
													eligible_parks[#eligible_parks + 1] =
											park park_targets[#park_targets + 1] =
													p end end local park_index
									park_index = native_mob_route_costs(
											pos, park_targets, true) route_pending =
											park_index == nil
											if park_index then selected =
													eligible_parks[park_index] end end end
													if selected
													and
													change_weekend_seat(selected.key,
															route.home_key, day, true) and
													core.set_native_mob_task_target(
																object,
																selected.anchor.pos, 1.5)
															then route.weekend_venue_key,
									route.weekend_venue_day = selected.key,
									day
									route.weekend_venue_pos = selected.anchor.pos
															  route.weekend_venue_opening_hours =
											selected.anchor.opening_hours route
													.destination =
													selected.anchor
															.pos else if selected then
													change_weekend_seat(selected.key,
																	route.home_key, day,
																	false) end route
															.weekend_retry =
															route_pending and 1 or
															10 end elseif
																	needs_lunch and route
																			.retry
																	==
																	0 then local venues =
																	venue_reach.entries(route, 6,
																		venue_reach_radius, 32, 16)
																			local
									candidates,
									targets = {},
							{
							}
				for
					_,
							venue in ipairs(venues) do local
							seats = weekend_seat_count(
									"lunch:"..venue.key, day) local home =
									route.home local p = venue.anchor.pos local hx,
							hy, hz = p.x - home.x, p.y - home.y,
							p.z - home.z local capacity =
									bounded_integer_setting("fm_earth_mob_cafe_seats", 2,
											1, MAX_WEEKEND_SEATS) if seats
									and seats < capacity and
									route_is_compatible(route_graph,
											venue.anchor.route_id, p.y, route.home.y) and
									hx * hx + hy * hy + hz * hz
											<= venue_reach_radius * venue_reach_radius
									and venue_is_open(venue.anchor, day, timeofday) and
									freeminer_earth_mobs.check_site(venue.anchor,
											"") then candidates[#candidates + 1] =
											venue targets[#targets + 1] = p end end local
							selected_index = native_mob_route_costs(
									pos, targets, true) local route_pending =
									selected_index == nil local venue =
											selected_index and
											candidates[selected_index] if route_pending
											then route.retry =
													1 elseif venue and
													change_weekend_seat(
															"lunch:"..venue.key,
															route.home_key, day, true) and
													core.set_native_mob_task_target(
																object, venue.anchor.pos,
																1.5) then route
															.meal_venue_key,
							route.meal_venue_day = venue.key, day route.meal_venue_pos,
							route.destination = venue.anchor.pos,
							venue.anchor.pos else if venue then change_weekend_seat(
									"lunch:"..venue.key, route.home_key, day, false) end
							-- A closed,
-- full, missing,
-- or unreachable venue falls back to-- the
-- citizen's saved home approach for this meal window.
									if assign_home_leg(
											object, route, pos, route_graph,
											route_anchors,
											"lunch_home") then route.meal_venue_key,
							route.meal_venue_day = "home:"..route.home_key,
							day route.meal_venue_pos = route.home else route.retry =
									4 end end elseif work_open
									and route.workplace_pos then local dx,
							dy, dz = pos.x - route.workplace_pos.x,
							pos.y - route.workplace_pos.y,
							pos.z - route.workplace_pos.z local goal =
									route.workplace_goal_pos
									or route.workplace_pos local workplace_task =
											same_pos(route.destination,
													route.workplace_pos) if workplace_task
											and
											status ==
													"blocked" then
													remember_failed_workplace_leg(route,
															route.workplace_pos,
															route_now + 30) core
															.set_native_mob_task_target(
																	object,
																	nil) local next_leg =
													next_workplace_leg(pos, goal,
															route.home, route_graph,
															route_anchors,
															route.workplace_goal_routes,
															route.failed_workplace_legs) if next_leg
													and core.set_native_mob_task_target(
																	object, next_leg, 1.5)
																then route.workplace_pos,
							route.destination = next_leg,
							next_leg else route.destination = nil route.work_retry =
									10 end elseif workplace_task
									and status == "interrupted" then
												  core.set_native_mob_task_target(object,
															  nil) route.workplace_key,
							route.workplace_pos = nil,
							nil
							route.workplace_goal_pos = nil route.workplace_goal_routes =
									nil route.workplace_opening_hours =
											nil route.destination = nil route.work_retry =
													10 elseif dx * dx + dy * dy + dz * dz
															<= 1.5 * 1.5 or
													(status == "arrived" and
															workplace_task) then
													if not same_pos(route.workplace_pos,
															goal) then local next_leg =
															next_workplace_leg(pos, goal,
																	route.home,
																	route_graph,
																	route_anchors,
																	route.workplace_goal_routes,
																	route.failed_workplace_legs) if next_leg
															and
															core.set_native_mob_task_target(
																		object, next_leg,
																		1.5) then route
																	.workplace_pos,
							route.destination = next_leg,
							next_leg
							else core.set_native_mob_task_target(
											 object, nil) route.workplace_key,
							route.workplace_pos = nil,
							nil
							route.workplace_goal_pos = nil route.workplace_goal_routes =
									nil route.workplace_opening_hours =
											nil route.destination = nil route.work_retry =
													10 end end elseif
													not workplace_task and route
															.work_retry
													== 0 then local next_leg =
															next_workplace_leg(pos, goal,
																	route.home,
																	route_graph,
																	route_anchors,
																	route.workplace_goal_routes,
																	route.failed_workplace_legs) if next_leg
															and
															core.set_native_mob_task_target(
																		object, next_leg,
																		1.5) then route
																	.workplace_pos,
							route.destination = next_leg,
							next_leg else route.workplace_key, route.workplace_pos = nil,
							nil
							route.workplace_goal_pos = nil route.workplace_goal_routes =
									nil route.workplace_opening_hours =
											nil route.destination = nil route.work_retry =
													10 end end elseif work_open and
													route.work_retry ==
															0 then
															if defer_workplace_search (
																	object, route, status,
																	"none") then route
																	.work_retry =
															6 else local workplace,
							leg = find_workplace(pos, route.home, route.workplace_kind,
										  day, timeofday, route_graph, route_anchors,
										  route) if workplace
								  and core.set_native_mob_task_target(object, leg,
												  1.5) then route.workplace_key =
										  workplace.key route.workplace_pos,
							route.workplace_goal_pos = leg,
							workplace.anchor.pos route.workplace_opening_hours =
									workplace.anchor.opening_hours route.destination =
											leg else route.work_retry =
													10 end end elseif schedule ==
													"home" then local hx,
							hy, hz = pos.x - route.home.x, pos.y - route.home.y,
							pos.z - route.home.z local home_distance2 =
									hx *hx + hy *hy +
									hz * hz -- Bed and shelter discovery is local to home.
											-- Do not issue direct
									-- path requests from a distant workplace to those
									-- indoor points.
									local indoor_target =
											home_distance2 <= 18 * 18 and
													find_indoor_rest_target(
															route, pos, rain_shelter) or
											nil local rest_target =
													indoor_target or route.home local dx,
							dy, dz = pos.x - rest_target.x, pos.y - rest_target.y,
							pos.z - rest_target.z if dx *dx + dy *dy + dz *dz <=
									1.5 * 1.5 then local resting_here =
									route.resting and route.rest_position
											and status == "arrived" and
											(pos.x - route.rest_position.x) ^
													2 + (pos.y - route.rest_position.y) ^
													2 + (pos.z - route.rest_position.z) ^
													2 <= 0.25 * 0.25 if not resting_here
																			then if status
															== "moving" or
									status == "arrived" then core
													  .set_native_mob_task_target(
															  object, nil) end
											  if core.set_native_mob_task_target(
															 object, pos, 0.25) then
											  route.destination = pos route.home_goal_pos,
							route.home_goal_kind = nil,
							nil route.rest_position = {x = pos.x, y = pos.y,
									z = pos.z} route.resting = true else route.resting =
									nil route.rest_position = nil route.destination =
											nil end end elseif not route.home_goal_pos and
											route.retry
													==
													0 then
													if route.resting then
													core.set_native_mob_task_target(
																object, nil) route
															.resting = nil route
																			   .rest_position =
													nil end
													if not assign_home_leg(object, route,
															pos, route_graph,
															route_anchors,
															"rest") then route.retry =
															10 end end
															elseif(schedule_changed or
																	not route.destination or
																	status == "arrived" or
																	status == "blocked" or
																	status ==
																			"interrupted") and
															route.retry ==
																	0 then
																	if route.destination
																	then
																	core.set_native_mob_task_target(
																				object,
																				nil) end
																	route.destination =
																	nil local
							candidates = nearby_street_anchors(route.home) local target,
							target_key, route_status,
							target_route_id = route_target(pos, candidates, route.key,
													  route.home, roam_radius,
													  route.route_id,
													  route_graph) if target
											  and core.set_native_mob_task_target(object,
															  target,
															  1.5) then route.anchor,
							route.key, route.destination, route.retry = target,
							target_key, target,
							4 route.route_id = target_route_id else route.retry =
									(route_status == "ranking pending" or
											route_status == "route pending") and
											1 or
									10 end end end
									update_sleep_visibility(object, route, schedule,
											rain_shelter, status, pos, sleep_players)
				end end end

						return update_pedestrian_routes end
