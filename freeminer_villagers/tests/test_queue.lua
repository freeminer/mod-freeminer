-- Run from the repository root with lua.
DIR_DELIM = "/"
local records, serialized, sequence, now = {}, {}, 0, 0
local ticks = {}
local definitions = {}
local native_deactivate_callback
local nodes = {}
local commands = {}
route_query_count, route_probe = 0, false
ItemStack = function(value)
	local name, count = tostring(value or ""):match("^(%S+)%s*(%d*)")
	return {get_name=function() return name or "" end,
		get_count=function() return tonumber(count) or (name and 1 or 0) end}
end
local function copy(t)
	if type(t) ~= "table" then return t end
	local out = {}
	for k, v in pairs(t) do out[k] = copy(v) end
	return out
end
core = {
	settings = {get=function() return nil end, get_bool=function() return false end},
	register_on_mods_loaded = function() end,
	get_mod_storage = function() return {
		get_string = function(_, k) return records[k] or "" end,
		set_string = function(_, k, v) records[k] = v end,
		to_table = function() return {fields=records} end,
	} end,
	serialize = function(t)
		sequence = sequence + 1
		if type(t) ~= "table" then return tostring(sequence) end
		local id = "snapshot:" .. tostring(sequence)
		serialized[id] = copy(t)
		return id
	end,
	deserialize = function(s)
		if type(s) == "string" and s:match("^snapshot:") then return copy(serialized[s]) end
		return s
	end,
	get_us_time = function() return now * 1000000 end,
	get_native_mob_info = function() return nil end,
	get_connected_players = function() return {} end,
	pos_to_string = function(pos) return tostring(pos.x) .. "," .. tostring(pos.y) .. "," .. tostring(pos.z) end,
	register_globalstep = function(f) ticks[#ticks + 1] = f end,
	register_native_mob = function(name, def) definitions[name] = def end,
	register_on_native_mob_rightclick = function() end,
	register_on_native_mob_punch = function() end,
	register_on_native_mob_death = function() end,
	register_on_native_mob_deactivate = function(callback)
		native_deactivate_callback = callback
	end,
	register_node = function(name, def) nodes[name] = def end,
	register_chatcommand = function(name, def) commands[name] = def end,
	get_modpath = function() return "mods/freeminer/freeminer_villagers" end,
	log = function() end,
	get_node_or_nil = function(pos)
		if pos.x == 1 and pos.y == -1 and pos.z == 1 then return {name="default:dirt"} end
		return {name = "air"}
	end,
	get_item_group = function() return 0 end,
	native_mob_has_ground_paths = function(_, candidates)
		local reachable = {}
		for i = 1, #candidates do reachable[i] = true end
		return reachable
	end,
	native_mob_has_ground_path = function() return true end,
	native_mob_route_cache_context = function() return io.tmpfile() end,
	native_mob_route_cache_query = function()
		route_query_count = route_query_count + 1
		if not route_probe then return nil, "failed" end
		if route_query_count == 1 then return nil, "pending" end
		return {-1,8}
	end,
	native_mob_route_cache_clear = function(context) context:close() end,
	registered_nodes = {air={walkable=false},["default:dirt"]={walkable=true}},
}

dofile("mods/freeminer/freeminer_villagers/tests/test_village_native_stubs.lua").install(core)

dofile("mods/freeminer/freeminer_villagers/tests/native_claim_stub.lua")
local path = "mods/freeminer/freeminer_villagers/init.lua"
ticks = {}
dofile(path)
local v = freeminer_villagers
local function run_ticks()
	now = now + 1
	for _, worker in ipairs(freeminer_villagers and
			freeminer_villagers._active_workers or {}) do
		worker.next_step_at = now
	end
	for _, tick in ipairs(ticks) do tick(1) end
end
local function pos(x) return {x=x, y=0, z=0} end
assert(v.create("village_1", pos(0), pos(1)))
assert(not v.create("village_1", pos(0), pos(1)))
assert(not v.create("bad:name", pos(0), pos(1)))
assert(v.add_resident("village_1", "one", pos(2), "farmer"))
assert(v.add_resident("village_1", "two", pos(3), "builder"))
assert(v.add_resident("village_1", "three", pos(4), "gatherer"))
assert(not v.add_resident("village_1", "four", pos(2), "farmer"))
assert(v.create("homeless_test", pos(200), pos(201)))
assert(not v.add_resident("homeless_test", "invalid", nil, "builder"))
assert(v.add_homeless_resident("homeless_test", "b", "builder"))
assert(v.add_homeless_resident("homeless_test", "a", "farmer"))
local homeless = v._load("homeless_test")
homeless.beds = {first={pos=pos(202),usable=true}, second={pos=pos(203),usable=true}}
v._save(homeless)
local inspect_bed = v.inspect_bed
v.inspect_bed = function(_, bed) return bed.pos.x == 202 end
assert(v.assign_homeless_beds("homeless_test") == 1)
homeless = v.get("homeless_test")
assert(homeless.beds.first.resident == "a" and homeless.residents.a.bed.x == 202)
assert(not homeless.residents.b.bed and not homeless.beds.second.resident)
assert(v.assign_homeless_beds("homeless_test") == 0)
v.inspect_bed = inspect_bed
homeless.setup_actor = "test"
homeless.beds.second.usable = false
v._save(homeless)
local house_templates, add_project, house_bounds = v._house_plank_templates, v.add_build_project, v.get_template_bounds
v._house_plank_templates = {["default:wood"]="starter_house"}
v.get_template_bounds = function() return {min_x=0,max_x=3,min_y=0,max_y=3,min_z=0,max_z=3} end
local surveys = 0
v.add_build_project = function(id, template, origin)
	surveys = surveys + 1
	assert(id == "homeless_test" and template == "starter_house")
	if surveys == 2 then
		local record = v._load(id)
		record.projects = {first={complete=false,origin=origin,template=template}}
		v._save(record)
		-- The project survives even if its first job could not be queued.
		return nil, "temporarily unavailable"
	end
	return nil, "unsuitable"
end
v.plan_default_housing("homeless_test")
assert(surveys == 2 and v.get("homeless_test").projects.first)
v.plan_default_housing("homeless_test")
assert(surveys == 2)
v._house_plank_templates, v.add_build_project, v.get_template_bounds = house_templates, add_project, house_bounds
assert(v.create("quarry_retry", pos(5), pos(6)))
local quarry_retry = v._load("quarry_retry")
quarry_retry.next_job = 2
quarry_retry.jobs = {{id=1,kind="gather",role="miner",priority=90,
	target=pos(8),work_pos=pos(9),expected={name="default:stone"},
	managed_adapter="quarry_descent",planned=false}}
assert(v._save(quarry_retry))
assert(not v.record_planned_gather_failure("quarry_retry",1))
assert(not v.record_planned_gather_failure("quarry_retry",1))
assert(v.record_planned_gather_failure("quarry_retry",1))
assert(v.is_gather_site_avoided("quarry_retry",pos(9)))
assert(#v.get("quarry_retry").jobs == 0)
do
local idle_retry = v._load("quarry_retry")
idle_retry.jobs = {{id=2,kind="gather",area_id="idle_gather",planned=false,
	work_pos=pos(11),target=pos(10)}}
assert(v._save(idle_retry))
assert(not v.record_planned_gather_failure("quarry_retry",2))
assert(not v.record_planned_gather_failure("quarry_retry",2))
assert(v.record_planned_gather_failure("quarry_retry",2))
assert(v.is_gather_site_avoided("quarry_retry",pos(11)) and
	#v.get("quarry_retry").jobs == 0,
	"legacy automatic idle gathering must retire after repeated route failures")
idle_retry = v._load("quarry_retry")
idle_retry.jobs = {{id=3,kind="gather",area_id="idle_gather",planned=false,
	harvest_phase="harvested",work_pos=pos(12),target=pos(10)}}
assert(v._save(idle_retry))
for _=1,4 do assert(not v.record_planned_gather_failure("quarry_retry",3)) end
assert(#v.get("quarry_retry").jobs == 1, "harvest journals must not be discarded")
end
local definition = definitions["freeminer_villagers:villager"]
core.add_native_mob = function(_, _, options)
	local object = {set_properties = function() end}
	local self = {object = object, village_id = options.village_id,
		resident_id = options.resident_id}
	definition.on_activate(self, options.staticdata)
	object.instance = self
	return object
end
local resident = assert(v.spawn_resident("village_1", "one", {x=0,y=1.4,z=0}))
assert(v.get_active_resident("village_1", "one") == resident)
assert(not v.spawn_resident("village_1", "one", pos(0)))
native_deactivate_callback(resident, "freeminer_villagers:villager", nil, false,
	{village_id="village_1", resident_id="one"})
assert(not v.get_active_resident("village_1", "one"))
local restored = {object = {set_properties = function() end},
	village_id="village_1", resident_id="one"}
definition.on_activate(restored)
assert(v.get_active_resident("village_1", "one") == restored.object)
native_deactivate_callback(restored.object, "freeminer_villagers:villager", nil, false,
	{village_id="village_1", resident_id="one"})
core.add_native_mob = function() return nil end
assert(not v.spawn_resident("village_1", "two", pos(0)))
assert(not v.get("village_1").residents.two.spawned)
local a = assert(v.enqueue("village_1", "plant", pos(10), 50, "farmer"))
local b = assert(v.enqueue("village_1", "build", pos(11), 50, "builder"))
local c = assert(v.enqueue("village_1", "dig", pos(10), 80, "gatherer"))
local d = assert(v.enqueue("village_1", "gather", pos(12), 30, "gatherer"))
local job1, token1 = v.claim("village_1", "one", 10)
assert(job1.id == c) -- urgent work outranks preferred role
local job2, token2 = v.claim("village_1", "two", 10)
assert(job2.id == b)
local job3, token3 = v.claim("village_1", "three", 10)
assert(job3.id == d) -- shared target is reserved
assert(not v.claim("village_1", "one", 10))
assert(not v.complete("village_1", "two", c, token2))
assert(v.release("village_1", "one", c, token1))
local job4, token4 = v.claim("village_1", "one", 10)
assert(job4.id == c and token4 ~= token1)
assert(not v.complete("village_1", "one", c, token1))
assert(v.renew("village_1", "one", c, token4, 20))
now = 11
assert(not v.complete("village_1", "two", b, token2))
assert(v.complete("village_1", "one", c, token4))
local snapshot = v.get("village_1")
snapshot.residents.one.role = "corrupted"
assert(v.get("village_1").residents.one.role == "farmer")
-- Restart clears leases but retains records and unfinished jobs.
ticks = {}
dofile(path)
v = freeminer_villagers
local after, after_token = v.claim("village_1", "one", 10)
assert(after.id == a and after_token)
assert(#v.get("village_1").jobs == 3)
assert(v.release("village_1", "one", after.id, after_token))
local object = {}
core.set_native_mob_task_target = function(obj, target)
	obj.status = target and "moving" or "idle"
	obj.target = target and copy(target) or nil
	return true
end
core.get_native_mob_task_status = function(obj) return obj.status end
local travel = assert(v.start_travel("village_1", "one", object, 10, 1))
assert(not v.start_travel("village_1", "two", object, 10, 1))
assert(v.poll_travel(travel, 10) == "moving")
assert(not v.end_travel(travel, true))
object.status = "blocked"
assert(v.poll_travel(travel, 10) == "blocked")
assert(v.end_travel(travel, false))
travel = assert(v.start_travel("village_1", "one", object, 10, 1))
local old_travel = travel
now = now + 11
run_ticks()
assert(object.status == "idle")
travel = assert(v.start_travel("village_1", "one", object, 10, 1))
assert(not v.end_travel(old_travel, false))
assert(object.status == "moving")
object.status = "arrived"
assert(v.poll_travel(travel, 10) == "arrived")
assert(v.end_travel(travel, true))
assert(v.create("route_starvation",pos(400),pos(401)))
assert(v.add_homeless_resident("route_starvation","worker","builder"))
local blocked_id = assert(v.enqueue("route_starvation","visit",pos(410),100,"builder"))
local reachable_id = assert(v.enqueue("route_starvation","visit",pos(411),10,"builder"))
route_probe, route_query_count = true, 0
core.native_mob_route_cache_context = function() return io.tmpfile() end
core.native_mob_route_cache_query = function()
	route_query_count = route_query_count + 1
	if route_query_count == 1 then return nil, "pending" end
	return {-1,8}
end
core.native_mob_route_cache_clear = function(context) context:close() end
route_object = {}
local route_pending, route_pending_token = v.claim("route_starvation","worker",10,nil,pos(400),true,route_object)
assert(route_pending and route_pending.id == blocked_id)
assert(v.release("route_starvation","worker",blocked_id,route_pending_token))
local route_job, route_token = assert(v.claim("route_starvation","worker",10,nil,pos(400),true,route_object))
assert(route_job.id == reachable_id)
assert(v.release("route_starvation","worker",reachable_id,route_token))
local pending_record = assert(v.get("route_starvation"))
pending_record.jobs[1].depends_on = {reachable_id}
v._save(pending_record)
local runnable, runnable_token = v.claim("route_starvation","worker",10,nil,pos(400),true,route_object)
assert(runnable and runnable.id == reachable_id and runnable_token)
assert(v.complete("route_starvation","worker",reachable_id,runnable_token))
local fallback, fallback_token = v.claim("route_starvation","worker",10,nil,pos(400),true,route_object)
assert(fallback and fallback.id == blocked_id and fallback_token)
assert(v.release("route_starvation","worker",blocked_id,fallback_token))
assert(v.create("prerequisite_retry",pos(420),pos(421)))
local retry_record = assert(v.get("prerequisite_retry"))
local parent_job_id = assert(v.append_job(retry_record,
	{kind="build",target=pos(421),priority=90}))
local child_job_id = assert(v.append_job(retry_record,
	{kind="gather",target=pos(422),priority=30,planned=true}))
retry_record.jobs[1].depends_on = {child_job_id}
assert(v._save(retry_record))
for _=1,3 do
	retry_record = assert(v.get("prerequisite_retry"))
	v.record_planned_gather_failure("prerequisite_retry",child_job_id)
end
retry_record = assert(v.get("prerequisite_retry"))
assert(#retry_record.jobs == 2 and retry_record.jobs[1].depends_on[1] == child_job_id)
assert(retry_record.jobs[2].dependency_retry_at > 0 and
	retry_record.jobs[2].route_failure_count == 3,
	"blocked gather failure counts must persist with the prerequisite job")
assert(not v.record_planned_gather_failure("prerequisite_retry",child_job_id))
assert(v.record_planned_gather_failure("prerequisite_retry",child_job_id))
retry_record = assert(v.get("prerequisite_retry"))
assert(#retry_record.jobs == 1 and retry_record.jobs[1].id == parent_job_id and
	#(retry_record.jobs[1].depends_on or {}) == 0,
	"repeatedly unreachable prerequisite work must be retired without dropping its parent")
do
assert(v.create("assigned_retry",pos(430),pos(431)))
local assigned_record=assert(v.get("assigned_retry"))
assigned_record.jobs[1]={id=1,kind="gather",target=pos(432),planned=true,
	resident="worker",area_id="woodlot",expected={name="default:tree"}}
assigned_record.next_job=2
assert(v._save(assigned_record))
assert(not v.record_planned_gather_failure("assigned_retry",1))
assert(not v.record_planned_gather_failure("assigned_retry",1))
assert(v.record_planned_gather_failure("assigned_retry",1),
	"an assigned gather with no live lease must retire after repeated blocked routes")
assert(#v.get("assigned_retry").jobs==0,
	"retired assigned work must stop blocking the resident's job queue")
assigned_record=assert(v.get("assigned_retry"))
assigned_record.jobs[1]={id=2,kind="gather",target=pos(432),planned=false,
	resident="worker",area_id="woodlot",expected={name="default:tree"}}
assigned_record.next_job=3
assert(v._save(assigned_record))
assert(not v.record_planned_gather_failure("assigned_retry",2))
assert(not v.record_planned_gather_failure("assigned_retry",2))
assert(v.record_planned_gather_failure("assigned_retry",2),
	"repeatedly unreachable caller-assigned gather work must retire too")
assert(#v.get("assigned_retry").jobs==0,
	"unreachable assigned work must release its resident for new jobs")
assigned_record=assert(v.get("assigned_retry"))
assigned_record.jobs[1]={id=3,kind="gather",target=pos(432),planned=false,
	resident="worker",area_id="path_repair",managed_adapter="stuck_path_cut",
	expected={name="default:dirt"}}
assigned_record.next_job=4
assert(v._save(assigned_record))
assert(not v.record_planned_gather_failure("assigned_retry",3))
assert(not v.record_planned_gather_failure("assigned_retry",3))
assert(v.record_planned_gather_failure("assigned_retry",3),
	"repeatedly unreachable path-cut prerequisites must retire instead of looping")
assert(#v.get("assigned_retry").jobs==0,
	"failed path-cut work must release its dependent job")
end
core.native_mob_route_cache_context = nil
core.native_mob_route_cache_query = nil
core.native_mob_route_cache_clear = nil

assert(v.create("stock_route", pos(30), pos(31)))
assert(v.add_resident("stock_route", "worker", pos(32), "builder"))
local old_find_standing = v.find_standing
v.find_standing = function() return pos(33) end
for _, kind in ipairs({"build", "fetch_tool", "fetch_wheat_seed"}) do
	local route_id = assert(v.enqueue("stock_route", kind, pos(31), 50, "builder"))
	local route = assert(v.start_travel("stock_route", "worker", object, 10, 1))
	assert(route.job.id == route_id and route.job.target.x == 33 and route.job.stock_target.x == 33)
	assert(v.get("stock_route").jobs[1].target.x == 33)
	object.status = "arrived"
	assert(v.end_travel(route, true))
end
v.find_standing = old_find_standing
assert(v.create("carried_build", pos(40), pos(41)))
assert(v.add_homeless_resident("carried_build", "a", "builder"))
assert(v.add_homeless_resident("carried_build", "b", "builder"))
local carry_village = v._load("carried_build")
carry_village.residents.b.carried = "default:furnace"
local carried_job = assert(v.append_job(carry_village, {kind="build",role="builder",priority=50,
	target=pos(42),resident="b",build_item="default:furnace"}))
v._save(carry_village)
assert(not v.claim("carried_build", "a", 10))
local carried_claim, carried_token = v.claim("carried_build", "b", 10)
assert(carried_claim and carried_claim.id == carried_job)
assert(v.release("carried_build", "b", carried_job, carried_token))
assert(v.create("clear_retry", pos(50), pos(51)))
assert(v.add_homeless_resident("clear_retry", "a", "builder"))
assert(v.add_homeless_resident("clear_retry", "b", "farmer"))
local clear_record = v._load("clear_retry")
assert(v.append_job(clear_record, {kind="visit",role="builder",priority=50,target=pos(55),
	managed_adapter="bootstrap_flora"}))
v._save(clear_record)
local first_worker = {village="clear_retry",resident="a",object={
	get_pos=function() return pos(50) end}}
local second_worker = {village="clear_retry",resident="b",object={
	get_pos=function() return pos(50) end}}
v._step_worker(first_worker)
assert(first_worker.travel and first_worker.object.status == "moving")
first_worker.object.status = "blocked"
v._step_worker(first_worker)
assert(not first_worker.travel)
v._step_worker(second_worker)
assert(second_worker.travel and second_worker.object.status == "moving")
assert(v.end_travel(second_worker.travel, false))
assert(v.create("auto", pos(0), pos(1)))
assert(v.add_resident("auto", "worker", pos(2), "farmer"))
definition = definitions["freeminer_villagers:villager"]
core.add_native_mob = function(_, _, options)
	local object = {set_properties = function() end,
		get_pos=function() return pos(0) end}
	local self = {object = object, village_id = options.village_id,
		resident_id = options.resident_id}
	definition.on_activate(self, options.staticdata)
	object.instance = self
	return object
end
local auto_resident = assert(v.spawn_resident("auto", "worker", pos(0)))
local unused = assert(v.enqueue("auto", "unknown", pos(10), 99, "farmer"))
local visit = assert(v.enqueue("auto", "visit", pos(11), 50, "farmer"))
run_ticks()
assert(auto_resident.status == "moving")
auto_resident.status = "arrived"
run_ticks()
local jobs = v.get("auto").jobs
assert(#jobs == 1 and jobs[1].id == unused and jobs[1].id ~= visit)
local rejected_job = assert(v.enqueue("auto", "visit", pos(15), 85, "farmer"))
local alternate_job = assert(v.enqueue("auto", "visit", pos(16), 40, "farmer"))
local previous_set_target = core.set_native_mob_task_target
core.set_native_mob_task_target = function(obj, target)
	if target and target.x == 15 then
		-- The first attempted job is rejected, so keep the resident idle and
		-- let the worker retry with the next eligible queued job.
		return false
	end
	return previous_set_target(obj, target)
end
local alternate_claim, alternate_token = v.claim("auto", "worker", 10,
	function(job) return job.id == alternate_job end)
assert(alternate_claim and alternate_claim.id == alternate_job)
assert(v.release("auto", "worker", alternate_job, alternate_token))
assert(#v.get("auto").jobs == 3)
local rejected_claim, rejected_token = v.claim("auto", "worker", 10, function(job) return job.id == rejected_job end)
assert(rejected_claim and v.complete("auto", "worker", rejected_job, rejected_token))
core.set_native_mob_task_target = previous_set_target
local alternate_complete, alternate_complete_token = v.claim("auto", "worker", 10,
	function(job) return job.id == alternate_job end)
assert(alternate_complete and v.complete("auto", "worker", alternate_job,
	 alternate_complete_token))
local auto_worker
for _, worker in ipairs(v._active_workers) do
	if worker.village == "auto" then auto_worker = worker; break end
end
assert(auto_worker)
if auto_worker.travel then
	v.end_travel(auto_worker.travel, false)
	auto_worker.travel = nil
end
auto_resident.status = "idle"
local blocked = assert(v.enqueue("auto", "visit", pos(12), 80, "farmer"))
local other = assert(v.enqueue("auto", "visit", pos(13), 30, "farmer"))
local other_job, other_token = v.claim("auto", "worker", 10,
	function(job) return job.id == other end)
assert(other_job and v.complete("auto", "worker", other, other_token))
jobs = v.get("auto").jobs
assert(#jobs == 2 and jobs[2].id == blocked and jobs[2].id ~= other)
local stalled = assert(v.enqueue("auto", "visit", pos(14), 90, "farmer"))
local saved_now = now
local stalled_record = v._load("auto")
for index = #stalled_record.jobs, 1, -1 do
	if stalled_record.jobs[index].kind == "unknown" then
		table.remove(stalled_record.jobs, index)
	end
end
assert(v._save(stalled_record))
local stalled_job, stalled_token = v.claim("auto", "worker", 10, function(job) return job.id == stalled end)
assert(stalled_job and v.complete("auto", "worker", stalled, stalled_token))
-- The earlier queue-order checks intentionally retain an unhandled job and a
-- blocked high-priority visit. Remove those fixtures before testing stockpile
-- transfers so they cannot claim the worker first.
local transfer_village = v._load("auto")
for index = #transfer_village.jobs, 1, -1 do
	local job = transfer_village.jobs[index]
	if job.kind == "unknown" or job.id == blocked or job.id == other then
		table.remove(transfer_village.jobs, index)
	end
end
assert(v._save(transfer_village))
now = saved_now
for _, worker in ipairs(v._active_workers or {}) do worker.next_step_at = now end
local fields, slots = {}, {}
local inventory = {
	set_size = function(_, _, size) fields.size = size end,
	get_size = function() return fields.size end,
	is_empty = function() return not slots[1] end,
	get_stack = function(_, _, index)
		return {to_string = function() return slots[index] or "" end}
	end,
	set_stack = function(_, _, index, stack) slots[index] = stack:to_string() end,
}
local meta = {
	get_inventory = function() return inventory end,
	set_string = function(_, key, value) fields[key] = value end,
	get_string = function(_, key) return fields[key] or "" end,
}
local loaded, protected = true, false
core.get_node_or_nil = function(p)
	if not loaded then return nil end
	if p.x == 1 and p.z == 1 and p.y >= 0 then return {name="air"} end
	if p.x == 1 and p.y == -1 and p.z == 1 then return {name="default:dirt"} end
	return {name="freeminer_villagers:stockpile"}
end
core.get_meta = function() return meta end
core.is_protected = function() return protected end
local stockpile = nodes["freeminer_villagers:stockpile"]
core.registered_nodes["freeminer_villagers:stockpile"] = stockpile
stockpile.on_construct(pos(1))
assert(fields.size == 32)
slots[1] = 'example:wood 3 17 metadata'
assert(not v.get_stockpile("auto", "alice"))
assert(v.bind_stockpile("auto", "alice"))
assert(v.get_stockpile("auto", "alice")[1] == slots[1])
ItemStack = function(value)
	local name, raw_count, suffix = value:match("^(%S+)%s+(%d+)(.*)$")
	local count = tonumber(raw_count) or 0
	local function encode(n) return n > 0 and (name .. " " .. n .. suffix) or "" end
	return {is_empty = function() return count == 0 end,
		get_name = function() return name or "" end, get_count = function() return count end,
		to_string = function() return encode(count) end,
		item_fits = function(_, other)
			local oname, oc, osuffix = other:to_string():match("^(%S+)%s+(%d+)(.*)$")
			return count == 0 or (name == oname and suffix == osuffix and count + tonumber(oc) <= 99)
		end,
		add_item = function(_, other)
			local oname, oc, osuffix = other:to_string():match("^(%S+)%s+(%d+)(.*)$")
			if count == 0 then name, suffix = oname, osuffix end
			count = count + tonumber(oc)
			return ItemStack("")
		end,
		take_item = function(_, n)
			local taken = math.min(n, count)
			count = count - taken
			return ItemStack(encode(taken))
		end}
end
slots[2] = "example:wood 2 0 other_metadata"
local reserve = assert(v.get_food_reserve("auto", "alice", {["example:wood"]=2}, 3))
assert(reserve.meals == 10 and reserve.residents == 1 and reserve.daily_budget == 3)
assert(not v.get_food_reserve("auto", "alice", {["example:wood"]=-1}, 3))
assert(not v.get_food_reserve("auto", "alice", {}, 0))
assert(v.set_stock_targets("auto", {
	["example:wood"] = {base=4, per_resident=3},
	["example:stone"] = {base=2},
}))
assert(not v.set_stock_targets("auto", {["example:wood"] = {base=false}}))
assert(commands.village_stock.privs.server)
assert(commands.village_stock.func("alice", "auto default:tree 4 1"))
local stock_ok, stock_info = commands.village_stock.func("alice", "auto")
assert(stock_ok and stock_info:find("default:tree desired=5", 1, true))
assert(not commands.village_stock.func("alice", "auto default:tree -1 0"))
assert(commands.village_stock.func("alice", "auto default:tree remove"))
core.registered_items={['default:pick_wood']={type='tool'}}
local wielded = ""
auto_resident.get_pos=function() return pos(0) end
auto_resident.get_wielded_item=function() return ItemStack(wielded) end
auto_resident.set_wielded_item=function(_, value) wielded=value:to_string(); return true end
serialized[records["village:auto"]].residents.worker.carried="default:pick_wood 1 123 toolmeta"
assert(commands.village_equip.func("alice", "auto worker"))
assert(wielded == "default:pick_wood 1 123 toolmeta")
assert(not v.equip_carried_tool("auto", "worker", "alice"))
assert(commands.village_transfer.func("alice", "auto worker status"))
assert(not v.reconcile_wield_transfer("auto", "worker", "bob", true))
assert(commands.village_transfer.func("alice", "auto worker ack"))
assert(v.get_resident_carry("auto", "worker").stack == "")
wielded=""
slots[3]="default:pick_wood 1 42 preserved"
assert(commands.village_fetch_tool.func("alice", "auto worker default:pick_wood"))
assert(not commands.village_fetch_tool.func("alice", "auto worker default:pick_wood"))
run_ticks()
assert(auto_resident.status == "moving")
auto_resident.status = "arrived"
run_ticks()
assert(slots[3] == "" and v.get_resident_carry("auto", "worker").transfer.phase == "committed")
assert(commands.village_transfer.func("alice", "auto worker ack"))
run_ticks()
assert(wielded == "default:pick_wood 1 42 preserved")
assert(commands.village_transfer.func("alice", "auto worker ack"))
run_ticks()
assert(auto_resident.status == "idle")
wielded=""; slots[3]=nil
slots[3]="farming:seed_wheat 2 0 seedmeta"
assert(commands.village_fetch_seed.func("alice", "auto worker"))
assert(not commands.village_fetch_seed.func("alice", "auto worker"))
run_ticks()
auto_resident.status = "arrived"
run_ticks()
assert(ItemStack(slots[3]):get_count() == 1)
assert(v.get_resident_carry("auto", "worker").transfer.phase == "committed")
assert(commands.village_transfer.func("alice", "auto worker ack"))
run_ticks()
assert(ItemStack(v.get_resident_carry("auto", "worker").stack):get_name() == "farming:seed_wheat")
serialized[records["village:auto"]].residents.worker.carried=""
slots[3]=nil
local shortage = assert(v.get_stock_shortages("auto", "alice"))
assert(#shortage == 2 and shortage[1].name == "example:stone" and shortage[1].shortage == 2)
assert(shortage[2].name == "example:wood" and shortage[2].available == 5 and
	shortage[2].desired == 7 and shortage[2].shortage == 2)
assert(v.add_resident("auto", "second", pos(3), "builder"))
assert(v.get_stock_shortages("auto", "alice")[2].shortage == 5)
do
	local saved_templates, saved_materials, saved_bill = v._house_plank_templates,
		v.get_template_materials, v.get_build_bill
	local record = v._load("auto")
	local old_bed, old_projects = record.residents.worker.bed, record.projects
	record.residents.worker.bed = nil
	record.projects = {}
	assert(v._save(record))
	v._house_plank_templates = {["default:wood"]="test_house_flexible"}
	v.get_template_materials = function(id)
		assert(id == "test_house_flexible")
		return {["example:wood"]=20, ["example:cobble"]=8}
	end
	v.get_build_bill = function() return {} end
	local function demand()
		local found = {}
		for _, entry in ipairs(assert(v.get_stock_shortages("auto", "alice"))) do
			found[entry.name] = entry.desired
		end
		return found
	end
	local pending = demand()
	assert(pending["example:wood"] == 20 and pending["example:cobble"] == 8)
	record = v._load("auto")
	record.projects = {house={template="starter_house_flexible",complete=false}}
	assert(v._save(record))
	v.get_build_bill = function()
		return {{actor="alice",project="house",["example:cobble"]=1}}
	end
	local admitted = demand()
	assert(admitted["example:wood"] == 10 and admitted["example:cobble"] == 1,
		"pending demand must retire when the active project owns the bill")
	v.get_build_bill = function() return {} end
	record = v._load("auto")
	record.projects = {}
	record.residents.worker.bed = pos(2)
	assert(v._save(record))
	local housed = demand()
	assert(housed["example:wood"] == 10 and housed["example:cobble"] == nil,
		"housing demand must retire after the resident has a bed")
	record = v._load("auto")
	record.residents.worker.bed, record.projects = old_bed, old_projects
	assert(v._save(record))
	v._house_plank_templates, v.get_template_materials, v.get_build_bill =
		saved_templates, saved_materials, saved_bill
end
assert(not v.bind_stockpile("village_1", "alice"))
local player = {is_player=function() return true end, get_player_name=function() return "alice" end}
assert(not stockpile.can_dig(pos(1), player))
local stack = {get_count=function() return 3 end}
assert(stockpile.allow_metadata_inventory_put(pos(1), "main", 1, stack, player) == 3)
local journal_jobs=serialized[records["village:auto"]].jobs
journal_jobs[#journal_jobs+1]={id=9999,kind="process",processing_phase="prepared",
	slots={[1]={before="example:wood 3",after="example:wood 2"}},output_slot={index=2}}
local journal_locks=assert(v.get_stockpile_slot_locks("auto", "alice"))
assert(journal_locks[1] and journal_locks[2])
assert(stockpile.allow_metadata_inventory_take(pos(1), "main", 1, stack, player) == 0)
assert(stockpile.allow_metadata_inventory_put(pos(1), "main", 2, stack, player) == 0)
journal_jobs[#journal_jobs].processing_phase="committed"
assert(v.get_stockpile_slot_locks("auto", "alice")[2])
journal_jobs[#journal_jobs].processed="example:stone 1"
assert(not v.get_stockpile_slot_locks("auto", "alice")[2])
table.remove(journal_jobs)
local reserve_job_a = assert(v.enqueue("auto", "visit", pos(20), 50, "farmer"))
local reserve_job_b = assert(v.enqueue("auto", "visit", pos(21), 50, "builder"))
local job_a, token_a = v.claim("auto", "worker", 10,
	function(job) return job.id == reserve_job_a end)
local job_b, token_b = v.claim("auto", "second", 10,
	function(job) return job.id == reserve_job_b end)
assert(job_a and job_b)
assert(v.reserve_stockpile("auto", "worker", job_a.id, token_a, "alice", {["example:wood"]=2}))
local reserved = assert(v.get_stockpile_reservation("auto", "worker", job_a.id, token_a, "alice"))
assert(reserved[1].count == 2 and reserved[1].stack == slots[1])
assert(stockpile.allow_metadata_inventory_take(pos(1), "main", 1, stack, player) == 0)
assert(stockpile.allow_metadata_inventory_move(pos(1), "main", 2, "main", 1, 1, player) == 0)
assert(not v.reserve_stockpile("auto", "second", job_b.id, token_b, "alice", {["example:wood"]=3}))
assert(v.reserve_stockpile("auto", "second", job_b.id, token_b, "alice", {["example:wood"]=2}))
shortage = assert(v.get_stock_shortages("auto", "alice"))
assert(shortage[2].available == 0 and shortage[2].reserved == 4 and shortage[2].locked == 5)
serialized[records["village:auto"]].residents.worker.transfer = {index=1, phase="prepared"}
shortage = assert(v.get_stock_shortages("auto", "alice"))
assert(shortage[2].available == 0 and shortage[2].locked == 5 and shortage[2].pending_transfers == 1)
serialized[records["village:auto"]].residents.worker.transfer = nil
slots[1] = "example:wood 1 17 edited"
assert(not v.get_stockpile_reservation("auto", "worker", job_a.id, token_a, "alice"))
assert(stockpile.allow_metadata_inventory_take(pos(1), "main", 1, stack, player) == 3)
assert(v.complete("auto", "second", job_b.id, token_b))
assert(stockpile.allow_metadata_inventory_take(pos(1), "main", 2, stack, player) == 3)
slots[1] = "example:wood 3 17 metadata"
assert(v.reserve_stockpile("auto", "worker", job_a.id, token_a, "alice", {["example:wood"]=2}))
auto_resident.get_pos = function() return {x=1,y=1,z=0} end
assert(v.pickup_reserved_slot("auto", "worker", job_a.id, token_a, "alice", 1))
assert(slots[1] == "example:wood 1 17 metadata")
local pending_food = assert(v.get_food_reserve("auto", "alice", {["example:wood"]=2}, 3))
assert(not pending_food.reliable and pending_food.pending_transfers == 1 and pending_food.meals == 4)
local carry = assert(v.get_resident_carry("auto", "worker"))
assert(carry.stack == "example:wood 2 17 metadata" and carry.transfer.phase == "committed")
shortage = assert(v.get_stock_shortages("auto", "alice"))
assert(shortage[2].carried == 0 and shortage[2].pending_transfers == 1)
assert(not v.pickup_reserved_slot("auto", "worker", job_a.id, token_a, "alice", 1))
slots[1] = "example:wood 1 17 changed"
assert(not v.reconcile_carry_transfer("auto", "worker", "alice", true))
assert(v.get_resident_carry("auto", "worker").stack == "example:wood 2 17 metadata")
slots[1] = "example:wood 1 17 metadata"
assert(v.reconcile_carry_transfer("auto", "worker", "alice", true) == "committed")
assert(not v.get_resident_carry("auto", "worker").transfer)
shortage = assert(v.get_stock_shortages("auto", "alice"))
assert(shortage[2].carried == 2 and shortage[2].pending_transfers == 0 and
	shortage[2].shortage == shortage[2].desired - shortage[2].available)
for i=3,32 do slots[i] = "example:stone 99 0 full" end
slots[1] = "example:wood 99 17 metadata"
assert(not v.deposit_carried("auto", "worker", job_a.id, token_a, "alice"))
assert(v.get_resident_carry("auto", "worker").stack == "example:wood 2 17 metadata")
slots[1] = "example:wood 1 17 metadata"
protected = true
assert(not v.deposit_carried("auto", "worker", job_a.id, token_a, "alice"))
assert(v.get_resident_carry("auto", "worker").stack == "example:wood 2 17 metadata")
protected = false
assert(v.deposit_carried("auto", "worker", job_a.id, token_a, "alice"))
assert(slots[1] == "example:wood 3 17 metadata")
assert(v.get_resident_carry("auto", "worker").stack == "")
assert(v.reconcile_carry_transfer("auto", "worker", "alice", true) == "committed")
shortage = assert(v.get_stock_shortages("auto", "alice"))
assert(shortage[2].carried == 0 and shortage[2].pending_transfers == 0)
for i=3,32 do slots[i] = nil end
local persisted = serialized[records["village:auto"]]
persisted.residents.second.transfer = {id=99, phase="prepared", index=2,
	before="example:wood 2 0 other_metadata", after="example:wood 1 0 other_metadata",
	carried_before="", carried_after="example:wood 1 0 other_metadata"}
assert(v.get_stockpile_slot_locks("auto", "alice")[2])
assert(stockpile.allow_metadata_inventory_take(pos(1), "main", 2, stack, player) == 0)
assert(not v.reserve_stockpile("auto", "worker", job_a.id, token_a, "alice", {['example:wood']=4}))
assert(v.reconcile_carry_transfer("auto", "second", "alice") == "aborted")
assert(not v.get_stockpile_slot_locks("auto", "alice")[2])
persisted = serialized[records["village:auto"]]
persisted.residents.second.transfer = {id=100, phase="prepared", index=2,
	before="example:wood 2 0 other_metadata", after="example:wood 1 0 other_metadata",
	carried_before="", carried_after="example:wood 1 0 other_metadata"}
slots[2] = "example:wood 1 0 other_metadata"
assert(v.reconcile_carry_transfer("auto", "second", "alice") == "committed")
assert(v.get_resident_carry("auto", "second").stack == "example:wood 1 0 other_metadata")
assert(commands.village_transfer.privs.server)
assert(commands.village_transfer.func("alice", "auto second status"))
assert(commands.village_transfer.func("alice", "auto second reconcile"))
assert(commands.village_transfer.func("alice", "auto second ack"))
assert(not v.get_resident_carry("auto", "second").transfer)
persisted = serialized[records["village:auto"]]
persisted.residents.worker.carried = "example:wood 1 17 metadata"
assert(v.complete("auto", "worker", job_a.id, token_a))
local delivery = assert(v.queue_delivery("auto", "worker", "alice"))
assert(not v.queue_delivery("auto", "worker", "alice"))
local other_claim = v.claim("auto", "second", 10, function(job) return job.id == delivery end)
assert(not other_claim)
run_ticks()
assert(auto_resident.status == "moving")
auto_resident.status = "arrived"
run_ticks()
run_ticks()
assert(v.get_resident_carry("auto", "worker").stack == "")
assert(not v.get_resident_carry("auto", "worker").transfer,
	"an acknowledged committed delivery must not leave a transfer journal")
assert(slots[1] == "example:wood 4 17 metadata")
do
	local reconciled, reconcile_reason =
		v.reconcile_carry_transfer("auto", "worker", "alice", true)
	assert(not reconciled and reconcile_reason == "no transfer",
		"reconciling a completed delivery must be an idempotent no-op")
end
run_ticks()
for _, job in ipairs(v.get("auto").jobs) do assert(job.id ~= delivery) end
protected = true
assert(not v.get_stockpile("auto", "alice"))
assert(not v.get_stock_shortages("auto", "alice"))
assert(stockpile.allow_metadata_inventory_take(pos(1), "main", 1, stack, player) == 0)
protected = false
loaded = false
assert(not v.get_stockpile("auto", "alice"))
assert(not v.get_stock_shortages("auto", "alice"))
assert(v.set_resource_areas("auto", {{id="woodlot", kind="wood", actor="alice",
	min=pos(0), max=pos(3)}}))
assert(v.set_resource_areas("auto", {
	{id="woodlot", kind="wood", actor="alice", min=pos(0), max=pos(3)},
	{id="quarry_descent", kind="stone", actor="alice", min=pos(9), max=pos(12)},
}))
do
	local many_areas={}
	for i=1,9 do
		many_areas[i]={id="area_"..i,kind="wood",actor="alice",
			min=pos(i*2),max=pos(i*2+1)}
	end
	assert(v.set_resource_areas("auto",many_areas) and
		#v.get("auto").resource_areas==9,
		"bounded villages should accept more than the former eight resource areas")
end
assert(v.set_resource_areas("auto", {
	{id="woodlot", kind="wood", actor="alice", min=pos(0), max=pos(3)},
	{id="quarry_descent", kind="stone", actor="alice", min=pos(9), max=pos(12)},
}))
assert(not v.set_resource_areas("auto", {{id="bad", kind="wood", actor="alice",
	min=pos(0), max=pos(33)}}))
assert(v.get("auto").resource_areas[1].id == "woodlot")
core.get_node_or_nil = function(p)
	if p.x == 3 then return nil end
	return {name = (p.x == 0 or p.x == 11) and "air" or
		(p.x == 10 and "default:stone" or "default:tree"), param2=7}
end
core.is_protected = function(p, actor) assert(actor == "alice"); return p.x == 2 end
local first = assert(v.survey_resource_area("auto", "woodlot", {"default:tree"}, 0, 2))
assert(first.examined == 2 and first.next_cursor == 2 and #first.matches == 1 and
	first.matches[1].pos.x == 1 and first.matches[1].param2 == 7)
local second = assert(v.survey_resource_area("auto", "woodlot", {"default:tree"}, first.next_cursor, 2))
assert(second.examined == 2 and not second.next_cursor and #second.matches == 0 and second.unavailable == 1)
assert(not v.survey_resource_area("auto", "woodlot", {"default:tree"}, 0, 65))
assert(v.create("field_test", pos(0), pos(1)))
assert(v.set_resource_areas("field_test", {{id="field", kind="field", actor="alice",
	min=pos(0), max=pos(3)}}))
core.get_node_or_nil = function(p)
	if p.y == 0 then return {name=p.x == 1 and "farming:soil" or "farming:soil_wet"} end
	if p.x == 3 then return nil end
	return {name=({"air", "farming:wheat_4", "farming:wheat_8"})[p.x+1]}
end
core.is_protected = function() return false end
core.get_node_light = function(p) return p.x == 0 and 9 or 15 end
core.registered_nodes = core.registered_nodes or {}
core.get_item_group = function(name, group)
	if group == "soil" and (name == "farming:soil" or name == "farming:soil_wet") then return 3 end
	if group == "wheat" then return tonumber(name:match("_([0-9]+)$")) or 0 end
	return 0
end
farming = {registered_plants={wheat={steps=8}}}
local field = assert(v.survey_default_wheat_field("field_test", "field"))
assert(field.examined == 4 and field.dry == 1 and #field.empty == 1 and #field.growing == 1 and
	#field.mature == 1 and field.unavailable == 1 and field.low_light == 1)
local field_ok, field_report = commands.village_field.func("alice", "field_test field")
assert(field_ok and field_report:find("empty=1 growing=1 mature=1 unavailable=1", 1, true))
assert(not commands.village_field.func("alice", "field_test field invalid"))
assert(not v.survey_default_wheat_field("auto", "woodlot"))
core.registered_nodes = {air={walkable=false}, ["farming:soil_wet"]={walkable=true},
	["farming:soil"]={walkable=true}, ["test:floor"]={walkable=true},
	["farming:wheat_1"]={walkable=false}, ["farming:wheat_4"]={walkable=false}}
farming={registered_plants={wheat={}}}
local field_soil, field_crop, field_approach, protected_actor =
	"farming:soil_wet", "air", "air", nil
core.get_node_or_nil = function(p)
	if p.x == 0 and p.y == 0 then return {name=field_soil, param2=7} end
	if p.x == 0 and p.y == 1 then return field_crop and {name=field_crop} end
	if p.x == 1 and p.y == 0 then return {name="test:floor"} end
	if p.x == 1 and p.y == 1 then return {name=field_approach} end
	return {name="air"}
end
core.is_protected = function(p, actor) return protected_actor ~= nil and actor == protected_actor end
local site = assert(v.inspect_default_wheat_plant_site("field_test", "field",
	{x=0,y=0,z=0}, {x=1,y=1,z=0}))
assert(site.crop.y == 1 and site.soil_param2 == 7)
field_approach = "farming:wheat_4"
local clear_standing = assert(v.find_standing({x=0,y=1,z=0}, "alice", nil,
	function(_, node) return node.name == "air" end))
assert(clear_standing.x == 0 and clear_standing.z == 1)
assert(not v.inspect_default_wheat_plant_site("field_test", "field",
	{x=0,y=0,z=0}, {x=1,y=1,z=0}))
field_approach = "air"
assert(not commands.village_queue_plant.func("bob", "field_test field 0 0 0 1 1 0"))
assert(not commands.village_queue_plant.func("alice", "field_test field 0 0 0 1 1"))
assert(commands.village_queue_plant.func("alice", "field_test field 0 0 0 1 1 0"))
local plant_job = v.get("field_test").jobs[1].id
assert(not commands.village_queue_plant.func("alice", "field_test field 0 0 0 1 1 0"))
assert(not v.queue_wheat_plant("field_test", "field", {x=0,y=0,z=0}, {x=1,y=1,z=0}))
assert(v.get("field_test").jobs[1].id == plant_job)
assert(v.add_resident("field_test", "farmer", pos(10), "farmer"))
assert(not v.claim("field_test", "farmer", 30))
serialized[records["village:field_test"]].residents.farmer.carried = "farming:seed_wheat 1 0 seedmeta"
local claimed_plant, plant_token = v.claim("field_test", "farmer", 30)
assert(claimed_plant and claimed_plant.id == plant_job)
local old_active_resident = v.get_active_resident
local worker_pos = {x=1,y=1,z=0}
v.get_active_resident = function() return {get_pos=function() return worker_pos end} end
core.line_of_sight = function() return true end
assert(v.line_to_node_clear({x=0,y=1,z=0}, {x=1,y=1,z=0}))
core.line_of_sight = function() return false, {x=1,y=1,z=0} end
assert(v.line_to_node_clear({x=0,y=1,z=0}, {x=1,y=1,z=0}))
core.line_of_sight = function() return false, {x=0,y=1,z=0} end
assert(not v.line_to_node_clear({x=0,y=1,z=0}, {x=1,y=1,z=0}))
core.line_of_sight = function() return true end
assert(v.check_wheat_plant_job("field_test", "farmer", plant_job, plant_token))
core.line_of_sight = function() return false end
assert(not v.check_wheat_plant_job("field_test", "farmer", plant_job, plant_token))
core.line_of_sight = function() return true end
assert(v.prepare_wheat_plant("field_test", "farmer", plant_job, plant_token))
local plant_status, plant_report = commands.village_plant.func("alice", "field_test " .. plant_job .. " status")
assert(plant_status and plant_report:find("phase=prepared", 1, true) and
	plant_report:find("carry=matches_seed", 1, true))
assert(not commands.village_plant.func("bob", "field_test " .. plant_job .. " status"))
assert(not commands.village_plant.func("alice", "field_test invalid retry"))
assert(v.get("field_test").jobs[1].seed_before == "farming:seed_wheat 1 0 seedmeta")
assert(not v.prepare_wheat_plant("field_test", "farmer", plant_job, plant_token))
assert(not v.complete("field_test", "farmer", plant_job, plant_token))
assert(not v.deposit_carried("field_test", "farmer", plant_job, plant_token, "alice"))
assert(not v.check_wheat_plant_job("field_test", "farmer", plant_job, plant_token + 1))
worker_pos = {x=10,y=1,z=0}
assert(not v.check_wheat_plant_job("field_test", "farmer", plant_job, plant_token))
worker_pos = {x=1,y=1,z=0}
field_soil = "farming:soil"
assert(not v.check_wheat_plant_job("field_test", "farmer", plant_job, plant_token))
assert(not v.inspect_default_wheat_plant_site("field_test", "field", {x=0,y=0,z=0}, {x=1,y=1,z=0}))
field_soil, field_crop = "farming:soil_wet", "farming:wheat_1"
assert(not v.inspect_default_wheat_plant_site("field_test", "field", {x=0,y=0,z=0}, {x=1,y=1,z=0}))
field_crop = nil
assert(not v.inspect_default_wheat_plant_site("field_test", "field", {x=0,y=0,z=0}, {x=1,y=1,z=0}))
field_crop, protected_actor = "air", ""
assert(not v.inspect_default_wheat_plant_site("field_test", "field", {x=0,y=0,z=0}, {x=1,y=1,z=0}))
assert(not v.check_wheat_plant_job("field_test", "farmer", plant_job, plant_token))
v.get_active_resident = old_active_resident
assert(not v.retry_wheat_plant("field_test", plant_job, "alice"))
assert(v.release("field_test", "farmer", plant_job, plant_token))
assert(not v.claim("field_test", "farmer", 30))
assert(not v.retry_wheat_plant("field_test", plant_job, "alice"))
protected_actor = nil
do
	local resumed_plant, resumed_token = v.claim("field_test", "farmer", 30)
	assert(resumed_plant and resumed_plant.id == plant_job and resumed_plant.plant_phase == "prepared",
		"resident must reclaim a prepared planting with its original seed")
	assert(v.release("field_test", "farmer", plant_job, resumed_token))
end
assert(not v.retry_wheat_plant("field_test", plant_job, "bob"))
assert(commands.village_plant.func("alice", "field_test " .. plant_job .. " retry"))
assert(not v.get("field_test").jobs[1].plant_phase)
local _, commit_token = v.claim("field_test", "farmer", 30)
v.get_active_resident = function() return {get_pos=function() return {x=1,y=1,z=0} end} end
assert(v.prepare_wheat_plant("field_test", "farmer", plant_job, commit_token))
local placements = 0
farming = {registered_plants={wheat={}}, place_seed=function(stack, placer, pointed, name)
	assert(placer and placer:get_pos().x==1 and pointed.under.x == 0 and name == "farming:wheat_1")
	placements = placements + 1
	assert(v.set_stock_targets("field_test", {["example:wood"]={base=4, per_resident=1}}))
	field_crop = name
	stack:take_item(1)
	return stack
end}
assert(v.commit_wheat_plant("field_test", "farmer", plant_job, commit_token))
assert(placements == 1 and v.get("field_test").jobs[1].plant_phase == "committed")
assert(v.get("field_test").stock_targets["example:wood"].base == 4)
assert(v.get_resident_carry("field_test", "farmer").stack == "")
assert(not v.commit_wheat_plant("field_test", "farmer", plant_job, commit_token))
assert(not v.complete("field_test", "farmer", plant_job, commit_token))
assert(placements == 1)
v.get_active_resident = old_active_resident
assert(not v.acknowledge_wheat_plant("field_test", plant_job, "alice"))
assert(v.release("field_test", "farmer", plant_job, commit_token))
assert(not v.claim("field_test", "farmer", 30))
local followup = assert(v.enqueue("field_test", "visit", {x=4,y=1,z=0}, 50, "farmer"))
local next_job, next_token = v.claim("field_test", "farmer", 30)
assert(next_job and next_job.id == followup)
assert(v.complete("field_test", "farmer", followup, next_token))
assert(not v.acknowledge_wheat_plant("field_test", plant_job, "bob"))
serialized[records["village:field_test"]].jobs[1].actor = "__freeminer_village__"
assert(commands.village_plant.func("alice", "field_test " .. plant_job .. " ack"))
assert(#v.get("field_test").jobs == 0)
field_crop = "air"
local recovered = assert(v.queue_wheat_plant("field_test", "field", {x=0,y=0,z=0}, {x=1,y=1,z=0}))
serialized[records["village:field_test"]].residents.farmer.carried = "farming:seed_wheat 1 0 seedmeta"
local _, recovery_token = v.claim("field_test", "farmer", 30)
v.get_active_resident = function() return {get_pos=function() return {x=1,y=1,z=0} end} end
assert(v.prepare_wheat_plant("field_test", "farmer", recovered, recovery_token))
field_crop = "farming:wheat_1"
assert(not v.accept_wheat_plant("field_test", recovered, "alice"))
assert(v.release("field_test", "farmer", recovered, recovery_token))
assert(not v.accept_wheat_plant("field_test", recovered, "bob"))
serialized[records["village:field_test"]].residents.farmer.carried = ""
assert(not v.accept_wheat_plant("field_test", recovered, "alice"))
serialized[records["village:field_test"]].residents.farmer.carried = "farming:seed_wheat 1 0 seedmeta"
assert(commands.village_plant.func("alice", "field_test " .. recovered .. " accept"))
assert(not v.accept_wheat_plant("field_test", recovered, "alice"))
assert(v.get_resident_carry("field_test", "farmer").stack == "")
assert(commands.village_plant.func("alice", "field_test " .. recovered .. " ack"))
field_crop = "air"
local creative = assert(v.queue_wheat_plant("field_test", "field", {x=0,y=0,z=0}, {x=1,y=1,z=0}))
serialized[records["village:field_test"]].residents.farmer.carried = "farming:seed_wheat 1 0 seedmeta"
local _, creative_token = v.claim("field_test", "farmer", 30)
assert(v.prepare_wheat_plant("field_test", "farmer", creative, creative_token))
farming.place_seed = function(stack, _, _, name) field_crop = name; return stack end
assert(v.commit_wheat_plant("field_test", "farmer", creative, creative_token))
assert(v.get_resident_carry("field_test", "farmer").stack == "")
assert(not v.commit_wheat_plant("field_test", "farmer", creative, creative_token))
assert(v.release("field_test", "farmer", creative, creative_token))
assert(commands.village_plant.func("alice", "field_test " .. creative .. " ack"))
v.get_active_resident = old_active_resident
field_crop = "air"
assert(not v.plan_default_wheat("field_test"))
serialized[records["village:field_test"]].residents.farmer.carried = "farming:seed_wheat 1 0 seedmeta"
assert(not v.plan_default_wheat("field_test"))
local field_worker = assert(v.spawn_resident("field_test", "farmer", {x=1,y=1,z=0}))
field_worker.get_pos = function() return {x=1,y=1,z=0} end
field_worker.get_wielded_item = function() return ItemStack("") end
local failing_plant = assert(v.queue_wheat_plant("field_test", "field", {x=0,y=0,z=0}, {x=1,y=1,z=0}, true))
local _, plant_lease = v.claim("field_test", "farmer", 30)
assert(not v.record_planned_plant_failure("field_test", failing_plant))
assert(v.release("field_test", "farmer", failing_plant, plant_lease))
assert(not v.record_planned_plant_failure("field_test", failing_plant))
-- The third failed attempt must retire a plant that no longer has a usable
-- seed-fetch prerequisite.
do
	assert(v.record_planned_plant_failure("field_test", failing_plant))
	local failed_plant_jobs = v.get("field_test").jobs
	local plant_index, fetch_index
	for index, candidate in ipairs(failed_plant_jobs) do
		if candidate.id == failing_plant then plant_index = index end
		if candidate.kind == "fetch_wheat_seed" then fetch_index = index end
	end
	assert(not plant_index and (not fetch_index or
		#(failed_plant_jobs[fetch_index].depends_on or {}) == 0),
		"retiring failed planting must not leave a blocked seed fetch")
end
assert(v.is_plant_site_avoided("field_test", {x=0,y=0,z=0}))
assert(not v.plan_default_wheat("field_test"))
local before_plant_expiry = now
now = now + 301
assert(not v.is_plant_site_avoided("field_test", {x=0,y=0,z=0}))
now = before_plant_expiry
local worker_plant = assert(v.plan_default_wheat("field_test"))
assert(not v.plan_default_wheat("field_test"))
run_ticks()
assert(field_worker.status == "moving")
field_worker.status = "arrived"
run_ticks()
assert(v.get("field_test").jobs[1].id == worker_plant)
assert(v.get("field_test").jobs[1].plant_phase == "committed")
assert(not v.record_planned_plant_failure("field_test", worker_plant))
assert(v.get_resident_carry("field_test", "farmer").stack == "")
assert(commands.village_plant.func("alice", "field_test " .. worker_plant .. " ack"))
field_crop = "air"
local original_stockpile = v.get_stockpile
local original_locks = v.get_stockpile_slot_locks
v.get_stockpile_slot_locks = function() return {} end
v.get_stockpile = function() return nil, "stockpile unavailable" end
assert(not v.plan_default_wheat("field_test"))
v.get_stockpile = function() return {""} end
assert(not v.plan_default_wheat("field_test"))
v.get_stockpile = function() return {"farming:seed_wheat 2"} end
local field_record = serialized[records["village:field_test"]]
field_record.jobs[#field_record.jobs+1] = {id=999, kind="deliver", resident="farmer"}
local planned_plant = assert(v.plan_default_wheat("field_test"))
local during_delivery = v.get("field_test").jobs
local during_delivery_plant
for _, job in ipairs(during_delivery) do
	if job.id == planned_plant then during_delivery_plant = job end
end
assert(during_delivery_plant and during_delivery_plant.kind == "plant_wheat")
field_record = serialized[records["village:field_test"]]
for index = #field_record.jobs, 1, -1 do
	if field_record.jobs[index].id == 999 then table.remove(field_record.jobs, index) end
end
assert(v._save(field_record))
assert(not v.plan_default_wheat("field_test"))
local planned_jobs = v.get("field_test").jobs
assert(planned_jobs[1].id == planned_plant and planned_jobs[1].kind == "plant_wheat")
assert(planned_jobs[1].resident == "farmer" and
	#planned_jobs[1].depends_on == 1 and planned_jobs[1].depends_on[1] == planned_jobs[2].id)
assert(planned_jobs[2].kind == "fetch_wheat_seed" and
	planned_jobs[2].resident == "farmer")
assert(not v.claim("field_test", "farmer", 30,
	function(job) return job.id == planned_plant end))
assert(not v.plan_default_wheat("field_test"))
assert(v.add_resident("field_test", "helper", pos(11), "builder"))
local pickup_record = serialized[records["village:field_test"]]
pickup_record.jobs = {{id=999, kind="deliver", resident="farmer"}}
local active_before_helper = v.get_active_resident
v.get_active_resident = function(id, resident)
	if id == "field_test" and resident == "farmer" then return nil end
	if id == "field_test" and resident == "helper" then
		return {get_pos=function() return pos(11) end}
	end
	return active_before_helper(id, resident)
end
local helper_visit = assert(v.enqueue("field_test", "visit", pos(12), 40, "builder"))
local helper_job, helper_lease = v.claim("field_test", "helper", 30, function(job) return job.id == helper_visit end)
assert(helper_job and v.is_resident_busy("field_test", "helper"))
local helper_plant = assert(v.plan_default_wheat("field_test"))
local helper_jobs = v.get("field_test").jobs
local helper_plant_job
for _, job in ipairs(helper_jobs) do
	if job.id == helper_plant then helper_plant_job = job end
end
assert(helper_plant_job and helper_plant_job.kind == "plant_wheat" and
	helper_plant_job.resident == "helper" and #helper_plant_job.depends_on == 1)
assert(not v.claim("field_test", "helper", 30,
	function(job) return job.id == helper_plant end))
assert(v.complete("field_test", "helper", helper_visit, helper_lease))
assert(not v.plan_default_wheat("field_test"))
local helper_fetch, helper_fetch_token = v.claim("field_test", "helper", 30,
	function(job) return job.id == helper_plant_job.depends_on[1] end)
assert(helper_fetch and helper_fetch.kind == "fetch_wheat_seed")
assert(v.release("field_test", "helper", helper_fetch.id, helper_fetch_token))
v.get_active_resident = active_before_helper
v.get_stockpile = original_stockpile
v.get_stockpile_slot_locks = original_locks
assert(v.create("cursor_test", pos(0), pos(1)))
assert(v.set_resource_areas("cursor_test", {{id="field", kind="field", actor="alice",
	min={x=0,y=0,z=0}, max={x=31,y=1,z=0}}}))
local original_field_survey = v.survey_default_wheat_field
local observed_cursors = {}
v.survey_default_wheat_field = function(_, _, cursor)
	observed_cursors[#observed_cursors+1] = cursor
	return {plantable={}, next_cursor=32}
end
assert(not v.plan_default_wheat("cursor_test"))
assert(not v.plan_default_wheat("cursor_test"))
assert(v.set_resource_areas("cursor_test", {{id="field", kind="field", actor="alice",
	min={x=0,y=0,z=0}, max={x=30,y=1,z=0}}}))
assert(not v.plan_default_wheat("cursor_test"))
assert(observed_cursors[1] == 0 and observed_cursors[2] == 32 and observed_cursors[3] == 0)
v.survey_default_wheat_field = original_field_survey
farming = nil
assert(v.create("far", pos(0), pos(40000)))
assert(v.set_resource_areas("far", {{id="farwood", kind="wood", actor="alice",
	min=pos(40000), max=pos(40000)}}))
local old_node_lookup = core.get_node_or_nil
core.get_node_or_nil = function() error("out-of-range node lookup") end
local far_survey = assert(v.survey_resource_area("far", "farwood", {"default:tree"}))
assert(far_survey.unavailable == 1 and #far_survey.matches == 0)
assert(not v.bind_stockpile("far", "alice"))
assert(not v.get_stockpile("far", "alice"))
assert(not v.inspect_resource_site("far", "farwood", pos(40000), pos(39999)))
core.get_node_or_nil = old_node_lookup
core.registered_nodes = {air={walkable=false}, ["default:tree"]={walkable=true},
	["default:stone"]={walkable=true},
	["test:floor"]={walkable=true}}
local work_name, work_param, deny_work = "default:tree", 7, false
core.get_node_or_nil = function(p)
	if (p.x == 1 or p.x == 2) and p.y == 0 then return {name=work_name, param2=work_param} end
	if p.x == 10 and p.y == 0 then return {name="default:stone", param2=0} end
	if p.x == 9 and p.y == 1 and p.z == 1 then return {name="test:floor"} end
	if p.y == -1 then return {name="test:floor"} end
	return {name="air"}
end
core.is_protected = function() return deny_work end
assert(v.set_resource_areas("auto", {
	{id="woodlot", kind="wood", actor="alice", min=pos(0), max=pos(3)},
	{id="quarry_descent", kind="stone", actor="alice",
		min={x=9,y=0,z=0}, max={x=12,y=2,z=1}},
}))
local planned = assert(v.queue_gather("auto", "woodlot", pos(2), pos(3), "default:tree", true))
local planned_job, planned_token = v.claim("auto", "worker", 10, function(job) return job.id == planned end)
assert(planned_job and not v.record_planned_gather_failure("auto", planned))
assert(v.release("auto", "worker", planned, planned_token))
assert(not v.record_planned_gather_failure("auto", planned))
assert(not v.record_planned_gather_failure("auto", planned))
assert(v.record_planned_gather_failure("auto", planned))
assert(v.is_gather_site_avoided("auto", pos(2)))
now = now + 301
assert(not v.is_gather_site_avoided("auto", pos(2)))
local gather = assert(v.queue_gather("auto", "woodlot", pos(1), pos(0), "default:tree"))
local clearance = assert(v.queue_gather("auto", "quarry_descent", pos(10),
	{x=9,y=2,z=1},
	"default:stone", true, "default:cobble",
	{adapter="quarry_descent_clearance",role="miner",priority=91}))
local clearance_job = v.get("auto").jobs
for _, job in ipairs(clearance_job) do
	if job.id == clearance then
		assert(job.reach == 2, "quarry clearance should be diggable from the adjacent stair tread")
	end
end
assert(not v.queue_gather("auto", "woodlot", pos(1), pos(0), "default:tree"))
assert(not v.queue_gather("auto", "woodlot", pos(4), pos(3), "default:tree"))
local gather_job, gather_token = v.claim("auto", "worker", 10, function(job) return job.id == gather end)
assert(gather_job and gather_job.work_pos.x == 1)
auto_resident.get_pos = function() return pos(0) end
assert(v.check_gather_job("auto", "worker", gather, gather_token))
work_param = 8
assert(not v.check_gather_job("auto", "worker", gather, gather_token))
work_param = 7
deny_work = true
assert(not v.check_gather_job("auto", "worker", gather, gather_token))
deny_work = false
assert(v.prepare_gather_harvest("auto", "worker", gather, gather_token))
assert(not v.record_planned_gather_failure("auto", gather))
assert(not v.prepare_gather_harvest("auto", "worker", gather, gather_token))
core.get_objects_inside_radius = function() return {} end
assert(commands.village_harvest.func("alice", "auto " .. gather .. " status"))
assert(commands.village_harvest.func("alice", "auto " .. gather .. " retry"))
assert(v.prepare_gather_harvest("auto", "worker", gather, gather_token))
assert(not v.finish_gather_harvest("auto", "worker", gather, gather_token, "drop-guid"))
work_name = "air"
assert(v.finish_gather_harvest("auto", "worker", gather, gather_token, "drop-guid"))
assert(v.get_claimed_gather_job("auto", "worker", gather, gather_token).harvest_phase == "harvested")
local dropped_entity = {name="__builtin:item", itemstring="default:tree 2 3 woodmeta"}
function dropped_entity:set_item(value) self.itemstring = value end
local dropped = {get_pos=function() return pos(1) end, get_guid=function() return "drop-guid" end,
	get_luaentity=function() return dropped_entity end, remove=function() error("stack should remain") end}
core.line_of_sight = function() return true end
assert(not v.pickup_dropped_item("auto", "worker", gather, gather_token, "wrong", dropped, "default:tree"))
deny_work = true
assert(not v.pickup_dropped_item("auto", "worker", gather, gather_token, "alice", dropped, "default:tree"))
deny_work = false
core.line_of_sight = function() return false end
assert(not v.pickup_dropped_item("auto", "worker", gather, gather_token, "alice", dropped, "default:tree"))
dropped.get_pos = function() return {x=1,y=-0.3,z=0} end
local pickup_node = core.get_node_or_nil
local pickup_dirt = core.registered_nodes["default:dirt"]
core.registered_nodes["default:dirt"] = {walkable=true}
core.get_node_or_nil = function(p)
	if p.x == 1 and p.y == -1 and p.z == 0 then return {name="default:dirt"} end
	return pickup_node(p)
end
core.line_of_sight = function() return false, {x=1,y=-1,z=0} end
core.raycast = function() return function() return nil end end
assert(v.pickup_dropped_item("auto", "worker", gather, gather_token, "alice", dropped, "default:tree"))
assert(v.reconcile_dropped_transfer("auto", "worker", "alice", dropped, true) == "committed")
serialized[records["village:auto"]].residents.worker.carried = ""
serialized[records["village:auto"]].residents.worker.transfer = nil
dropped_entity.itemstring = "default:tree 2 3 woodmeta"
core.get_node_or_nil = pickup_node
core.registered_nodes["default:dirt"] = pickup_dirt
core.line_of_sight = function() return false, {x=0,y=-1,z=0} end
assert(not v.pickup_dropped_item("auto", "worker", gather, gather_token, "alice", dropped, "default:tree"))
core.line_of_sight = function() return false end
local obstruction = {x=0,y=-1,z=0}
core.raycast = function()
	local emitted = false
	return function() if not emitted then emitted=true; return {type="node",under=obstruction} end end
end
assert(v.pickup_dropped_item("auto", "worker", gather, gather_token, "alice", dropped, "default:tree"))
assert(v.reconcile_dropped_transfer("auto", "worker", "alice", dropped, true) == "committed")
serialized[records["village:auto"]].residents.worker.carried = ""
serialized[records["village:auto"]].residents.worker.transfer = nil
dropped_entity.itemstring = "default:tree 2 3 woodmeta"
obstruction = {x=1,y=-1,z=0}
assert(not v.pickup_dropped_item("auto", "worker", gather, gather_token, "alice", dropped, "default:tree", 0))
assert(v.pickup_dropped_item("auto", "worker", gather, gather_token, "alice", dropped, "default:tree"))
dropped.get_pos = function() return pos(1) end
core.raycast = nil
core.line_of_sight = function() return true end
assert(v.release("auto", "worker", gather, gather_token))
assert(not v.claim("auto", "second", 10, function(job) return job.id == gather end))
gather_job, gather_token = v.claim("auto", "worker", 10, function(job) return job.id == gather end)
assert(gather_job and gather_job.resident == "worker")
assert(not v.pickup_dropped_item("auto", "worker", gather, gather_token, "alice", dropped, "default:tree"))
assert(dropped_entity.itemstring == "default:tree 1 3 woodmeta")
assert(v.get_resident_carry("auto", "worker").stack == "default:tree 1 3 woodmeta")
assert(commands.village_transfer.func("alice", "auto worker status"))
assert(not v.reconcile_carry_transfer("auto", "worker", "alice", true))
assert(v.reconcile_dropped_transfer("auto", "worker", "alice", dropped, true) == "committed")
assert(not v.get_resident_carry("auto", "worker").transfer)
serialized[records["village:auto"]].residents.worker.carried = ""
local removed = false
dropped_entity.itemstring = "default:tree 3 3 woodmeta"
dropped.get_pos = function() if not removed then return pos(1) end end
dropped.remove = function() removed = true end
assert(v.pickup_dropped_item("auto", "worker", gather, gather_token, "alice", dropped, "default:tree", 99))
local missing = v.get_resident_carry("auto", "worker").transfer
assert(removed and missing.after == "" and missing.carried_after == "default:tree 3 3 woodmeta")
assert(not v.reconcile_dropped_transfer("auto", "worker", "alice", dropped, true))
assert(not v.acknowledge_missing_dropped_transfer("auto", "worker", "alice", missing.id + 1))
assert(commands.village_transfer.func("alice", "auto worker ack_missing " .. missing.id))
assert(not v.get_resident_carry("auto", "worker").transfer)
assert(v.release("auto", "worker", gather, gather_token))
assert(not v.check_gather_job("auto", "worker", gather, gather_token))
work_name = "default:tree"
assert(commands.village_area.privs.server and commands.village_gather.privs.server)
assert(commands.village_area.func("alice", "auto extra wood 3 0 0 0 0 0"))
assert(not commands.village_area.func("alice", "auto extra wood 0 0 0 1 0 0"))
deny_work = true
assert(not commands.village_gather.func("alice", "auto extra 2 0 0 0 0 0"))
deny_work = false
assert(commands.village_gather.func("alice", "auto extra 2 0 0 0 0 0"))
assert(not commands.village_gather.func("alice", "auto extra 2 0 0 0 0 0"))
local extra_job
for _, job in ipairs(serialized[records["village:auto"]].jobs) do
	if job.work_pos and job.work_pos.x == 2 then
		extra_job = job.id; job.harvest_phase = "prepared"; job.harvest_resident = "worker"; job.resident = "worker"
	end
end
work_name = "air"
local recover_entity = {name="__builtin:item", itemstring="default:tree 1 0 metadata"}
local recover_item = {get_guid=function() return "recovery-guid" end,
	get_luaentity=function() return recover_entity end, get_pos=function() return pos(2) end}
core.get_objects_inside_radius = function() return {recover_item} end
assert(not commands.village_harvest.func("alice", "auto " .. extra_job .. " accept wrong-guid"))
assert(commands.village_harvest.func("alice", "auto " .. extra_job .. " accept recovery-guid"))
for _, job in ipairs(v.get("auto").jobs) do
	if job.id == extra_job then assert(job.harvest_phase == "harvested" and job.source_guid == "recovery-guid") end
end
local admin = {get_pos=function() return {x=0,y=2,z=0} end,
	get_look_dir=function() return {x=1,y=0,z=0} end}
core.get_player_by_name = function() return admin end
core.is_protected = function() return false end
fields.village_id = ""
core.get_node_or_nil = function(p)
	if p.x == 10 then return {name="freeminer_villagers:stockpile"} end
	if p.x == 11 then return {name="test:bed"} end
	return {name="test:floor"}
end
core.get_item_group = function(name, group) return name == "test:bed" and group == "bed" and 1 or 0 end
core.registered_nodes = {["test:floor"]={walkable=true}}
core.get_node_boxes = function() return {{-.5,-.5,-.5,.5,.5,.5}} end
assert(commands.village_create.privs.server)
assert(commands.village_create.func("alice", "demo 10 0 0"))
assert(not commands.village_add_resident.func("alice", "demo resident farmer 12 0 0"))
assert(commands.village_add_resident.func("alice", "demo resident farmer 11 0 0"))
assert(commands.village_spawn_resident.func("alice", "demo resident"))
assert(v.get_active_resident("demo", "resident"))
assert(not commands.village_spawn_resident.func("alice", "demo resident"))
records["village:future"] = core.serialize({version=2})
assert(not v.get("future"))

-- Native lease retirement uses the same monotonic clock as acquisition. An
-- accidental global `now` passes nil and leaves stale execution sessions.
assert(v.create("lease_clock", pos(800), pos(801)))
assert(v.add_homeless_resident("lease_clock", "worker", "gatherer"))
local retire = v._native_retire_lease
local retirement_times = {}
v._native_retire_lease = function(id, active, resident, job, token, at)
	assert(type(at) == "number" and at == core.get_us_time()/1000000,
		"native lease retirement received the wrong clock: " .. tostring(at))
	retirement_times[#retirement_times + 1] = at
end
local lease_job = assert(v.enqueue("lease_clock", "visit", pos(802), 50, "gatherer"))
local lease, lease_token = assert(v.claim("lease_clock", "worker", 30))
assert(lease.id == lease_job and v.release("lease_clock", "worker", lease_job, lease_token))
lease, lease_token = assert(v.claim("lease_clock", "worker", 30))
assert(lease.id == lease_job and v.complete("lease_clock", "worker", lease_job, lease_token))
assert(#retirement_times == 2)
v._native_retire_lease = retire
print("village queue tests passed")
