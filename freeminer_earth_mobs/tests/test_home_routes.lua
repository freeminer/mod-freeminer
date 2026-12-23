local clock = 100
local timeofday = 0
local schedule = "home"
local hunger = 100
local indoor_searches = 0
local failed_home_legs = {}
local route_actors = {}
local graph_anchors = {}
local home = {x=0, y=0, z=0}

local function copy_pos(pos)
	return pos and {x=pos.x, y=pos.y, z=pos.z} or nil
end
local function same_pos(a, b)
	return a and b and a.x == b.x and a.y == b.y and a.z == b.z
end
local function default_setting(_, default) return default end

core = {
	get_modpath = function() return "mods/freeminer/freeminer_earth_mobs" end,
	settings = {get_bool = function(_, _, default) return default end},
	get_connected_players = function() return {} end,
	get_us_time = function() return clock * 1000000 end,
	get_native_mob_scalar = function() return hunger end,
	get_native_mob_task_status = function(object) return object.status end,
	set_native_mob_sleep_pose = function(object, sleeping)
		object.sleep_pose = sleeping
		return true
	end,
	set_native_mob_task_target = function(object, target)
		object.target = copy_pos(target)
		if not target then
			object.status = "idle"
		elseif same_pos(target, object.pos) then
			object.status = "arrived"
		else
			object.status = "moving"
		end
		return true
	end,
}
freeminer_earth_mobs = {
	release_route_actor = function(object) route_actors[object] = nil end,
}

local function next_leg(origin, destination, saved_home, _, _, _, failed)
	assert(same_pos(destination, saved_home) and same_pos(destination, home))
	local candidates = {
		{x=24, y=0, z=0}, {x=12, y=0, z=0}, {x=0, y=0, z=0},
	}
	for _, candidate in ipairs(candidates) do
		if candidate.x < origin.x then
			local key = candidate.x .. ":0:0"
			if not failed or not failed[key] then return copy_pos(candidate) end
		end
	end
	return nil
end

local dependencies = {
	MAX_ROUTE_ACTORS = 64, MAX_WEEKEND_SEATS = 16,
	bounded_count_setting = default_setting,
	bounded_integer_setting = default_setting,
	change_weekend_seat = function() return true end,
	find_indoor_rest_target = function()
		indoor_searches = indoor_searches + 1
		return nil
	end,
	find_workplace = function(origin, _, workplace_kind)
		if workplace_kind ~= 9 then return nil end
		return {key="7:w:9", anchor={pos={x=36, y=0, z=0}, workplace_kind=9}},
			{x=24, y=0, z=0}
	end,
	has_ambient_meal = function() return false end,
	local_calendar = function() return 1, timeofday end,
	make_resident_friends = function() return true end,
	market_visit_open = function() return false end,
	maybe_feed_ambient_meal = function() end,
	meal_hunger_limit = function(_, default) return default end,
	native_mob_route_costs = function(_, targets, first_reachable)
		if first_reachable then return false end
		local costs = {}
		for index = 1, #targets do costs[index] = -1 end
		return costs
	end,
	native_mob_route_ready = function()
		error("home trips must use bounded legs instead of a direct path probe")
	end,
	nearby_anchors = function() return {} end,
	nearby_food_venues = function() return {} end,
	nearby_open_parks = function() return {} end,
	nearby_street_anchors = function() return {} end,
	next_workplace_leg = next_leg,
	venue_routes = assert(dofile(
		"mods/freeminer/freeminer_earth_mobs/fm_venue_routes.lua"))({
			next_workplace_leg=next_leg}),
	remember_failed_workplace_leg = function() end,
	remember_failed_home_leg = function(route, pos, expires)
		assert(pos and expires > clock)
		failed_home_legs[#failed_home_legs + 1] = copy_pos(pos)
	end,
	resident_friend = function() return nil end,
	route_actors = route_actors,
	route_component_for = function() return {["10"]=true}, graph_anchors end,
	anchor_in_route_component = function(anchor) return anchor.route_id == "10" end,
	route_is_compatible = function() return true end,
	route_target = function() return nil end,
	same_pos = same_pos,
	schedule_state = function() return schedule, 9 end,
	venue_is_open = function() return true end,
	weekend_seat_count = function() return 0 end,
	weekend_visit_open = function() return false end,
	work_start_time = function() return 1 end,
}
local function make_update()
	return dofile("mods/freeminer/freeminer_earth_mobs/fm_pedestrian_routes.lua")(dependencies)
end
local update = make_update()


local function new_actor(overrides)
	local object = {
		pos = {x=36, y=0, z=0}, status = "idle",
		get_pos = function(self) return copy_pos(self.pos) end,
		set_properties = function() end,
	}
	local route = {
		home=copy_pos(home), home_key="1:n:1", home_route_id="10",
		schedule=schedule, retry=0, workplace_kind=1,
	}
	for key, value in pairs(overrides or {}) do route[key] = value end
	route_actors[object] = route
	return object, route
end
local function arrive(object, pos)
	object.pos = copy_pos(pos)
	object.status = "arrived"
end

local object, route = new_actor()
update(2)
assert(object.target.x == 24 and route.home_goal_kind == "rest",
	"night rest must begin with a bounded home leg")
assert(indoor_searches == 0, "distant rest must not query indoor destinations")
arrive(object, object.target)
update(2)
assert(object.target.x == 12 and route.home_goal_kind == "rest",
	"an arrived intermediate leg must immediately advance toward home")
arrive(object, object.target)
update(2)
assert(object.target.x == 0 and route.home_goal_kind == "rest")
arrive(object, object.target)
update(2)
assert(route.resting and route.rest_position.x == 0 and not route.home_goal_pos,
	"the final home leg must enter ordinary stationary rest")
assert(object.sleep_pose == true,
	"settled nighttime rest must request the native lying-down pose")
schedule = "day"
update(2)
assert(object.sleep_pose == false,
	"leaving the nighttime schedule must clear the native sleep pose")
schedule = "home"
route_actors[object] = nil

object, route = new_actor()
update(2)
local blocked_pos = copy_pos(object.target)
object.status = "blocked"
update(2)
assert(#failed_home_legs == 1 and same_pos(failed_home_legs[1], blocked_pos) and
	not object.target and not route.home_goal_pos and route.retry == 4,
	"a blocked home leg must be remembered and retried with a delay")
route.failed_home_legs = {["24:0:0"]=clock+30}
update(2)
update(2)
assert(object.target and object.target.x == 12,
	"home retry must skip the recently blocked position")
route_actors[object] = nil
failed_home_legs = {}

timeofday, schedule = 0.26, "day"
object, route = new_actor()
update(2)
assert(not object.target,
	"an ordinary resident should not receive an early farm-shift task")
route_actors[object] = nil
object, route = new_actor({workplace_kind=9})
update(2)
assert(object.target and object.target.x == 24 and route.workplace_kind == 9 and
	route.workplace_key == "7:w:9" and not route.home_goal_kind,
	"a farmland resident should start a workplace leg at 06:00")
route_actors[object] = nil

local function assert_meal_home_leg(name, at_time, day_schedule, satiety, overrides)
	for actor in pairs(route_actors) do route_actors[actor] = nil end
	timeofday, schedule, hunger = at_time, day_schedule, satiety
	local actor, actor_route = new_actor(overrides)
	update(2)
	assert(actor.target and actor.target.x == 24 and
		actor_route.home_goal_kind == name,
		name .. " must travel home through a bounded leg")
end
assert_meal_home_leg("dinner", 0.77, "day", 20, {work_shift="evening"})
assert_meal_home_leg("emergency", 0.3, "day", 5)
assert_meal_home_leg("lunch_home", 0.5, "day", 20)

for actor in pairs(route_actors) do route_actors[actor] = nil end
timeofday, schedule, hunger = 0.26, "day", 100
local brain_calls = 0
local brain_timing = {}
core.settings.get = function(_, key)
	if key == "fm_earth_citizen_brain_mode" then return "active" end
	return "fixture.fvn"
end
core.native_village_brain_context = function() return io.stdout end
core.native_village_brain_decide = function(_, _, actor)
	local timing = brain_timing[actor] or {next_check=0, rest_until=0}
	brain_timing[actor] = timing
	if clock < timing.rest_until then return "rest" end
	if clock < timing.next_check then return "work" end
	timing.next_check = clock + 30
	timing.rest_until = clock + 5
	brain_calls = brain_calls + 1
	return "rest", "rest", false, true, false, true
end
core.log = function() end
update = make_update()
object, route = new_actor({workplace_kind=9})
update(2)
assert(brain_calls == 1 and not object.target and route.work_retry == 6,
	"the activity model may defer an unassigned workplace search")
clock = clock + 2; update(2)
clock = clock + 2; update(2)
clock = clock + 2; update(2)
assert(brain_calls == 1 and object.target and object.target.x == 24,
	"workplace search must resume after the bounded rest")
clock = clock + 30
update(2)
assert(brain_calls == 1, "an active workplace route must not be interrupted")
route_actors[object] = nil
timeofday, schedule, hunger = 0.3, "day", 5
object, route = new_actor({workplace_kind=9})
update(2)
assert(brain_calls == 1 and route.home_goal_kind == "emergency" and object.target,
	"urgent meals must take precedence over the activity model")
route_actors[object] = nil
timeofday, hunger = 0.26, 100
core.settings.get = function(_, key)
	if key == "fm_earth_citizen_brain_mode" then return "shadow" end
	return "fixture.fvn"
end
core.native_village_brain_decide = function(_, _, actor)
	local timing = brain_timing[actor] or {next_check=0, rest_until=0}
	brain_timing[actor] = timing
	if clock < timing.rest_until then return "rest" end
	if clock < timing.next_check then return "work" end
	timing.next_check = clock + 30
	brain_calls = brain_calls + 1
	return "work", "rest", false, true, false, false
end
update = make_update()
object, route = new_actor({workplace_kind=9})
update(2)
assert(brain_calls == 2 and object.target and object.target.x == 24,
	"shadow proposals must not delay the rule-based workplace search")

print("Earth multihop home, blocked-leg, and meal return checks passed")
